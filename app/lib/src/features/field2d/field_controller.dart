// State of the "Field 2D" page: template, inputs, the last field map, R_ac(f) sweep or
// capacitance, and the "Apply to project" action.
//
// The field solves run in Rust on the bridge's worker pool (async `field2d_*` calls), so the
// UI never blocks; a newer request (or "Cancel") drops the result of an older one. No
// physics here: the sweep frequencies are only log-spaced inputs, every result is Rust's.
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../platform_android.dart';
import '../../rust/api.dart';
import '../../rust/field_probe.dart';
import '../../rust/stray.dart';
import '../../widgets/colormap.dart';
import '../../widgets/field_map_view.dart' show fieldMapSupport;
import '../project/project_controller.dart';
import '../project/project_edit.dart';
import '../plot/plot_data_source.dart';
import '../results/results_providers.dart';
import 'field_probe.dart';
import 'field_templates.dart';
import '../../messages.dart';

/// Cancel flag and progress of one field solve (the Rust `FieldControl`, or a test fake).
abstract class FieldRunControl {
  /// Asks the solve to stop; it then fails with "cancelled by the caller".
  void cancel();

  /// Latest progress reported by the solver.
  FieldProgress get progress;
}

class _RustFieldControl implements FieldRunControl {
  _RustFieldControl() : inner = FieldControl();

  final FieldControl inner;

  @override
  void cancel() => inner.cancel();

  @override
  FieldProgress get progress => inner.progress;
}

/// A solved field that can be probed at points (the Rust `FieldProbeSession`, or a test fake).
abstract class FieldProbeHandle {
  /// What the probe values are (fixes symbols and units).
  FieldProbeKind get kind;

  /// Field values at (x, y) in m (axisymmetric: r, z); fails outside the model.
  Future<FieldProbeDto> probe(double x, double y);

  /// Frees the solution in Rust.
  void dispose();
}

class _RustFieldProbe implements FieldProbeHandle {
  _RustFieldProbe(this._s);

  final FieldProbeSession _s;

  @override
  FieldProbeKind get kind => _s.kind;

  @override
  Future<FieldProbeDto> probe(double x, double y) => _s.probe(x: x, y: y);

  @override
  void dispose() => _s.dispose();
}

/// Bridge calls of the field page; tests override [fieldApiProvider].
class FieldApi {
  const FieldApi();

  /// A new control for one solve.
  FieldRunControl newControl() => _RustFieldControl();

  static FieldControl _inner(FieldRunControl c) =>
      (c as _RustFieldControl).inner;

  Future<FieldMapsDto> eddyFieldMap(
    EddyTemplateDto template, {
    required double f,
    required FieldQuantityDto quantity,
    required double currentPeak,
    required int refinement,
    required int maxTriangles,
    required int isoLines,
    required FieldRunControl control,
  }) => field2DEddyFieldMapControlled(
    template: template,
    f: f,
    quantity: quantity,
    currentPeak: currentPeak,
    refinement: refinement,
    maxTriangles: maxTriangles,
    isoLines: isoLines,
    control: _inner(control),
  );

  Future<RacSweepDto> racSweep(
    EddyTemplateDto template,
    List<double> frequencies,
    int refinement, {
    required FieldRunControl control,
  }) => field2DRacSweepControlled(
    template: template,
    frequencies: Float64List.fromList(frequencies),
    refinement: refinement,
    control: _inner(control),
  );

  Future<ElectrostaticMapsDto> electrostatic(
    ElectrostaticTemplateDto template, {
    required FieldQuantityDto quantity,
    required double voltage,
    required int refinement,
    required int maxTriangles,
    required int isoLines,
    required FieldRunControl control,
  }) => field2DElectrostaticControlled(
    template: template,
    quantity: quantity,
    voltage: voltage,
    refinement: refinement,
    maxTriangles: maxTriangles,
    isoLines: isoLines,
    control: _inner(control),
  );

  /// Flux density along a line and the voltage induced in a loop (`field2d_stray`).
  Future<StrayResultDto> strayField(
    StraySourceDto source,
    StrayRequestDto request,
  ) => field2DStray(source: source, request: request);

  /// F6 temperature field of a thermal template (`field2d_thermal_controlled`).
  Future<ThermalResultDto> thermal(
    ThermalTemplateDto template,
    ThermalSourceDto source, {
    required int refinement,
    required int maxTriangles,
    required int isoLines,
    required FieldRunControl control,
  }) => field2DThermalControlled(
    template: template,
    source: source,
    refinement: refinement,
    maxTriangles: maxTriangles,
    isoLines: isoLines,
    control: _inner(control),
  );

  /// F5 transient run (`field2d_transient_controlled`); the waveforms stay in Rust.
  Future<TransientRunResult> transient(
    TransientTemplateDto template,
    TransientDriveDto drive, {
    required int refinement,
    required TransientLimitsDto limits,
    required FieldRunControl control,
  }) async {
    final run = await field2DTransientControlled(
      template: template,
      drive: drive,
      refinement: refinement,
      limits: limits,
      control: _inner(control),
    );
    return TransientRunResult(
      source: RustTransientSource(run),
      summary: run.summary,
    );
  }

  /// Builds a free-geometry model (`field2d_custom_check`).
  Future<CustomCheckDto> customCheck(String modelJson) =>
      field2DCustomCheck(modelJson: modelJson);

  /// Solves a free-geometry model with F2, F3, F4, F6 or the non-linear L(I)
  /// (`field2d_custom_solve_controlled`).
  Future<CustomSolveResultDto> customSolve(
    String modelJson,
    CustomSolveDto solve, {
    required int maxTriangles,
    required int isoLines,
    required FieldRunControl control,
  }) => field2DCustomSolveControlled(
    modelJson: modelJson,
    solve: solve,
    maxTriangles: maxTriangles,
    isoLines: isoLines,
    control: _inner(control),
  );

  /// F5 transient run of a free-geometry model (`field2d_custom_transient_controlled`);
  /// the waveforms stay in Rust.
  Future<TransientRunResult> customTransient(
    String modelJson, {
    String? coil,
    required double rDc,
    required TransientDriveDto drive,
    required TransientLimitsDto limits,
    required FieldRunControl control,
  }) async {
    final run = await field2DCustomTransientControlled(
      modelJson: modelJson,
      coil: coil,
      rDc: rDc,
      drive: drive,
      limits: limits,
      control: _inner(control),
    );
    return TransientRunResult(
      source: RustTransientSource(run),
      summary: run.summary,
    );
  }

  /// Closed outlines of a DXF text, drawing units × [scale] = m (`field2d_dxf_import`).
  Future<DxfImportDto> dxfImport(String text, double scale) =>
      field2DDxfImport(text: text, scale: scale);

  /// F2 or F6 on an imported Gmsh mesh with a material per region
  /// (`field2d_gmsh_solve_controlled`).
  Future<CustomSolveResultDto> gmshSolve(
    String text,
    double scale, {
    required bool axisymmetric,
    required GmshSolveKind kind,
    required List<GmshMaterialDto> regions,
    required List<GmshBoundarySetupDto> boundaries,
    required double currentPeak,
    required FieldQuantityDto quantity,
    required FieldRunControl control,
  }) => field2DGmshSolveControlled(
    text: text,
    scale: scale,
    axisymmetric: axisymmetric,
    kind: kind,
    regions: regions,
    boundaries: boundaries,
    currentPeak: currentPeak,
    quantity: quantity,
    maxTriangles: fieldMaxTriangles,
    isoLines: fieldIsoLines,
    control: _inner(control),
  );

  /// Parses a Gmsh `.msh` text for display (`field2d_gmsh_preview`).
  Future<GmshPreviewDto> gmshPreview(String text, double scale) =>
      field2DGmshPreview(
        text: text,
        scale: scale,
        maxTriangles: fieldMaxTriangles,
      );

  /// F4 on an imported Gmsh mesh (`field2d_gmsh_electrostatic_controlled`).
  Future<CustomSolveResultDto> gmshElectrostatic(
    String text,
    double scale,
    List<GmshRegionSetupDto> regions, {
    required FieldQuantityDto quantity,
    required FieldRunControl control,
  }) => field2DGmshElectrostaticControlled(
    text: text,
    scale: scale,
    regions: regions,
    quantity: quantity,
    maxTriangles: fieldMaxTriangles,
    isoLines: fieldIsoLines,
    control: _inner(control),
  );

  /// Field probe of an eddy-current template result (`field2d_probe_eddy_template`).
  Future<FieldProbeHandle> probeEddyTemplate(
    EddyTemplateDto template, {
    required double f,
    required double currentPeak,
    required int refinement,
    required FieldRunControl control,
  }) async => _RustFieldProbe(
    await field2DProbeEddyTemplate(
      template: template,
      f: f,
      currentPeak: currentPeak,
      refinement: refinement,
      control: _inner(control),
    ),
  );

  /// Field probe of an electrostatic template result
  /// (`field2d_probe_electrostatic_template`).
  Future<FieldProbeHandle> probeElectrostaticTemplate(
    ElectrostaticTemplateDto template, {
    required double voltage,
    required int refinement,
    required FieldRunControl control,
  }) async => _RustFieldProbe(
    await field2DProbeElectrostaticTemplate(
      template: template,
      voltage: voltage,
      refinement: refinement,
      control: _inner(control),
    ),
  );

  /// Field probe of a free-geometry result (`field2d_probe_custom`).
  Future<FieldProbeHandle> probeCustom(
    String modelJson,
    CustomSolveDto solve, {
    required FieldRunControl control,
  }) async => _RustFieldProbe(
    await field2DProbeCustom(
      modelJson: modelJson,
      solve: solve,
      control: _inner(control),
    ),
  );

  /// Field probe of the F4 result of a Gmsh mesh (`field2d_probe_gmsh_electrostatic`).
  Future<FieldProbeHandle> probeGmshElectrostatic(
    String text,
    double scale,
    List<GmshRegionSetupDto> regions, {
    required FieldRunControl control,
  }) async => _RustFieldProbe(
    await field2DProbeGmshElectrostatic(
      text: text,
      scale: scale,
      regions: regions,
      control: _inner(control),
    ),
  );

  /// Field probe of the planar F2 result of a Gmsh mesh (`field2d_probe_gmsh`).
  Future<FieldProbeHandle> probeGmsh(
    String text,
    double scale, {
    required bool axisymmetric,
    required GmshSolveKind kind,
    required List<GmshMaterialDto> regions,
    required double currentPeak,
    required FieldRunControl control,
  }) async => _RustFieldProbe(
    await field2DProbeGmsh(
      text: text,
      scale: scale,
      axisymmetric: axisymmetric,
      kind: kind,
      regions: regions,
      currentPeak: currentPeak,
      control: _inner(control),
    ),
  );
}

/// A finished transient run: its waveforms (decimated in Rust per view) and end values.
class TransientRunResult {
  const TransientRunResult({required this.source, required this.summary});

  final WaveformSource source;
  final FieldTransientSummaryDto summary;
}

/// [WaveformSource] backed by the opaque `FieldTransientRun` of jouleon-ffi (x range 0 …
/// t_end); also the data of the plot screen ([PlotDataSource]).
class RustTransientSource implements WaveformSource, PlotDataSource {
  RustTransientSource(this._r) : signals = _r.signals;

  final FieldTransientRun _r;

  @override
  final List<SignalInfo> signals;

  @override
  double get period => _r.tEnd;

  @override
  int get sampleCount => _r.sampleCount;

  @override
  DecimatedSeries decimate(int index, double xMin, double xMax, int width) =>
      _r.decimate(index: index, xMin: xMin, xMax: xMax, width: width);

  @override
  double get xStart => 0;

  @override
  double get xEnd => _r.tEnd;

  @override
  SignalReadout readout(
    int index,
    double? xA,
    double? xB,
    double xMin,
    double xMax,
  ) => _r.readout(index: index, xA: xA, xB: xB, xMin: xMin, xMax: xMax);

  @override
  DecimatedSeries samplesIn(int index, double xMin, double xMax) =>
      _r.samplesIn(index: index, xMin: xMin, xMax: xMax);

  @override
  ComputedSignal computeSignal(String expr) => _r.computeSignal(expr: expr);

  @override
  void dispose() => _r.dispose();
}

final fieldApiProvider = Provider<FieldApi>((ref) => const FieldApi());

/// Whether the contour lines of a map of [q] are drawn unless the user switches them: yes for
/// field quantities (B, A, E, φ, T …), no for the current and the loss density, which the
/// lines would cover.
bool isoLinesByDefault(FieldQuantityDto q) =>
    q != FieldQuantityDto.currentDensity && q != FieldQuantityDto.lossDensity;

/// Largest number of triangles of a shown field map (decimated in Rust).
const int fieldMaxTriangles = 10000;

/// Number of contour lines (flux lines or equipotentials) requested from Rust.
const int fieldIsoLines = 16;

/// [n] log-spaced frequencies from [fMin] to [fMax] (Hz, both included).
List<double> logFrequencies(double fMin, double fMax, int n) {
  if (n <= 1) return [fMin];
  final a = math.log(fMin), b = math.log(fMax);
  return [
    for (var k = 0; k < n; k++)
      k == 0
          ? fMin
          : k == n - 1
          ? fMax
          : math.exp(a + (b - a) * k / (n - 1)),
  ];
}

/// A finished R_ac(f) sweep with the inputs that produced it (for "Apply to project").
class FieldSweep {
  const FieldSweep({
    required this.template,
    required this.values,
    required this.frequencies,
    required this.refinement,
    required this.result,
  });

  final FieldTemplate template;
  final Map<String, double> values;
  final List<double> frequencies;
  final int refinement;
  final RacSweepDto result;
}

/// Immutable snapshot of the page.
class FieldState {
  const FieldState({
    required this.template,
    required this.values,
    required this.frequency,
    required this.currentPeak,
    required this.voltage,
    required this.quantity,
    required this.refinement,
    required this.fMin,
    required this.fMax,
    required this.points,
    required this.scale,
    this.fieldErrors = const {},
    this.mapBusy = false,
    this.map,
    this.isoLines = const [],
    this.showIsoLines = false,
    this.focus,
    this.mapError,
    this.electrostatic,
    this.probeSource,
    this.sweepBusy = false,
    this.sweep,
    this.sweepError,
  });

  factory FieldState.initial() => FieldState(
    template: FieldTemplate.roundWire,
    values: {for (final t in fieldTemplates) t.template: t.defaults},
    frequency: 100e3,
    currentPeak: 1,
    voltage: 1,
    quantity: FieldQuantityDto.currentDensity,
    refinement: 0,
    fMin: 1e3,
    fMax: 10e6,
    points: 13,
    scale: ColorScale.linear,
  );

  final FieldTemplate template;

  /// Entered values per template (SI units), kept when switching templates.
  final Map<FieldTemplate, Map<String, double>> values;

  /// Frequency of the field map in Hz.
  final double frequency;

  /// Peak loop current of the field map in A.
  final double currentPeak;

  /// Conductor voltage of the electrostatic field map in V.
  final double voltage;
  final FieldQuantityDto quantity;

  /// Refinement level of the solves (0 … 3).
  final int refinement;

  /// Sweep range in Hz and number of points.
  final double fMin, fMax;
  final int points;
  final ColorScale scale;

  /// Keys of input fields whose text is not a valid number.
  final Set<String> fieldErrors;

  final bool mapBusy;
  final FieldMapDto? map;

  /// Contour lines of [map] from Rust: flux lines (eddy current) or equipotentials
  /// (electrostatics).
  final List<IsoLineDto> isoLines;

  /// Whether [isoLines] are drawn: preselected for field quantities (B, A, E, φ …), not for
  /// the current and loss density, where the lines would hide the distribution
  /// ([isoLinesByDefault]); the user's choice holds until the quantity changes.
  final bool showIsoLines;

  /// The conductors (m, map coordinates): where the current-density or loss-density map of
  /// the current inputs is not zero ([fieldMapSupport]). A new map shows this part first;
  /// `null` until such a map was computed, and after the inputs change.
  final Rect? focus;
  final String? mapError;

  /// Capacitance result of the electrostatic templates (its `maps` hold [map]).
  final ElectrostaticMapsDto? electrostatic;

  /// Field probe of [map] (the inputs of its solve).
  final FieldProbeSource? probeSource;

  final bool sweepBusy;
  final FieldSweep? sweep;
  final String? sweepError;

  FieldTemplateInfo get info => templateInfo(template);
  Map<String, double> get currentValues => values[template]!;
  bool get valid => fieldErrors.isEmpty;

  FieldState copyWith({
    FieldTemplate? template,
    Map<FieldTemplate, Map<String, double>>? values,
    double? frequency,
    double? currentPeak,
    double? voltage,
    FieldQuantityDto? quantity,
    int? refinement,
    double? fMin,
    double? fMax,
    int? points,
    ColorScale? scale,
    Set<String>? fieldErrors,
    bool? mapBusy,
    FieldMapDto? Function()? map,
    List<IsoLineDto>? isoLines,
    bool? showIsoLines,
    Rect? Function()? focus,
    String? Function()? mapError,
    ElectrostaticMapsDto? Function()? electrostatic,
    FieldProbeSource? Function()? probeSource,
    bool? sweepBusy,
    FieldSweep? Function()? sweep,
    String? Function()? sweepError,
  }) => FieldState(
    template: template ?? this.template,
    values: values ?? this.values,
    frequency: frequency ?? this.frequency,
    currentPeak: currentPeak ?? this.currentPeak,
    voltage: voltage ?? this.voltage,
    quantity: quantity ?? this.quantity,
    refinement: refinement ?? this.refinement,
    fMin: fMin ?? this.fMin,
    fMax: fMax ?? this.fMax,
    points: points ?? this.points,
    scale: scale ?? this.scale,
    fieldErrors: fieldErrors ?? this.fieldErrors,
    mapBusy: mapBusy ?? this.mapBusy,
    map: map != null ? map() : this.map,
    isoLines: isoLines ?? this.isoLines,
    showIsoLines: showIsoLines ?? this.showIsoLines,
    focus: focus != null ? focus() : this.focus,
    mapError: mapError != null ? mapError() : this.mapError,
    electrostatic: electrostatic != null ? electrostatic() : this.electrostatic,
    probeSource: probeSource != null ? probeSource() : this.probeSource,
    sweepBusy: sweepBusy ?? this.sweepBusy,
    sweep: sweep != null ? sweep() : this.sweep,
    sweepError: sweepError != null ? sweepError() : this.sweepError,
  );
}

/// What "Apply to project" writes into the buck inductor.
enum ApplyKind {
  /// The F_R(f) table of the last sweep.
  table,

  /// The foil-winding template, re-solved on every project evaluation.
  fem2d,
}

final fieldProvider = NotifierProvider<FieldController, FieldState>(
  FieldController.new,
);

class FieldController extends Notifier<FieldState> {
  int _mapToken = 0;
  int _sweepToken = 0;
  FieldRunControl? _mapControl;
  FieldRunControl? _sweepControl;

  /// Progress of the running field solve or sweep (the sweep's when both run); `null` when
  /// nothing runs.
  FieldProgress? get progress {
    final c = state.sweepBusy
        ? _sweepControl
        : state.mapBusy
        ? _mapControl
        : null;
    return c?.progress;
  }

  @override
  FieldState build() => FieldState.initial();

  FieldApi get _api => ref.read(fieldApiProvider);

  /// Selects another template; its last values stay. Results of the old one are cleared.
  void selectTemplate(FieldTemplate t) {
    if (t == state.template) return;
    _stopRuns();
    final eddy = templateInfo(t).eddy;
    final quantity = eddy
        ? FieldQuantityDto.currentDensity
        : FieldQuantityDto.electricField;
    state = state.copyWith(
      template: t,
      quantity: quantity,
      showIsoLines: isoLinesByDefault(quantity),
      focus: () => null,
      fieldErrors: const {},
      mapBusy: false,
      map: () => null,
      isoLines: const [],
      mapError: () => null,
      electrostatic: () => null,
      probeSource: () => null,
      sweepBusy: false,
      sweep: () => null,
      sweepError: () => null,
    );
  }

  /// Sets input [key] of the current template (SI unit).
  void setValue(String key, double v) {
    final values = {...state.values};
    values[state.template] = {...state.currentValues, key: v};
    // Other dimensions: the conductors are found again on the next map.
    state = state.copyWith(values: values, focus: () => null);
  }

  void setFrequency(double f) => state = state.copyWith(frequency: f);
  void setCurrentPeak(double i) => state = state.copyWith(currentPeak: i);
  void setVoltage(double v) => state = state.copyWith(voltage: v);
  void setQuantity(FieldQuantityDto q) => state = state.copyWith(
    quantity: q,
    showIsoLines: q == state.quantity ? null : isoLinesByDefault(q),
  );
  void setRefinement(int r) => state = state.copyWith(refinement: r);
  void setSweepRange({double? fMin, double? fMax, int? points}) =>
      state = state.copyWith(fMin: fMin, fMax: fMax, points: points);
  void setScale(ColorScale s) => state = state.copyWith(scale: s);
  void setShowIsoLines(bool v) => state = state.copyWith(showIsoLines: v);

  /// Marks input field [key] as (not) holding an invalid number.
  void setFieldError(String key, bool hasError) {
    if (!ref.mounted) return;
    if (state.fieldErrors.contains(key) == hasError) return;
    final e = {...state.fieldErrors};
    hasError ? e.add(key) : e.remove(key);
    state = state.copyWith(fieldErrors: e);
  }

  /// Solves the field of the current template and shows its map with contour lines.
  Future<void> computeField() async {
    if (!state.valid) return;
    final token = ++_mapToken;
    _mapControl?.cancel();
    final control = _mapControl = _api.newControl();
    final s = state;
    state = s.copyWith(mapBusy: true, mapError: () => null);
    final FieldProbeSource probe;
    if (s.info.eddy) {
      final t = eddyTemplateDto(s.template, s.currentValues);
      probe = FieldProbeSource(
        (api, c) => api.probeEddyTemplate(
          t,
          f: s.frequency,
          currentPeak: s.currentPeak,
          refinement: s.refinement,
          control: c,
        ),
      );
    } else {
      final t = electrostaticTemplateDto(s.template, s.currentValues);
      probe = FieldProbeSource(
        (api, c) => api.probeElectrostaticTemplate(
          t,
          voltage: s.voltage,
          refinement: s.refinement,
          control: c,
        ),
      );
    }
    try {
      final FieldMapsDto maps;
      ElectrostaticMapsDto? es;
      if (s.info.eddy) {
        maps = await BackgroundRuns.guard(
          _api.eddyFieldMap(
            eddyTemplateDto(s.template, s.currentValues),
            f: s.frequency,
            quantity: s.quantity,
            currentPeak: s.currentPeak,
            refinement: s.refinement,
            maxTriangles: fieldMaxTriangles,
            isoLines: fieldIsoLines,
            control: control,
          ),
        );
      } else {
        es = await BackgroundRuns.guard<ElectrostaticMapsDto>(
          _api.electrostatic(
            electrostaticTemplateDto(s.template, s.currentValues),
            quantity: s.quantity,
            voltage: s.voltage,
            refinement: s.refinement,
            maxTriangles: fieldMaxTriangles,
            isoLines: fieldIsoLines,
            control: control,
          ),
        );
        maps = es.maps;
      }
      if (token != _mapToken) return;
      // The current and loss density are zero in air: their non-zero part is the conductors,
      // which a new map shows first (also a later B or A map of the same inputs).
      final conductors =
          s.quantity == FieldQuantityDto.currentDensity ||
              s.quantity == FieldQuantityDto.lossDensity
          ? fieldMapSupport(maps.map)
          : state.focus;
      state = state.copyWith(
        mapBusy: false,
        focus: () => conductors,
        map: () => maps.map,
        isoLines: maps.isoLines,
        electrostatic: () => es,
        probeSource: () => probe,
      );
    } catch (e) {
      if (token != _mapToken) return;
      state = state.copyWith(mapBusy: false, mapError: () => localizedError(e));
    }
  }

  /// Runs the R_ac(f) sweep of the current (eddy-current) template.
  Future<void> computeSweep() async {
    if (!state.valid || !state.info.eddy) return;
    final token = ++_sweepToken;
    _sweepControl?.cancel();
    final control = _sweepControl = _api.newControl();
    final s = state;
    final freqs = logFrequencies(s.fMin, s.fMax, s.points);
    final values = Map.of(s.currentValues);
    state = s.copyWith(sweepBusy: true, sweepError: () => null);
    try {
      final r = await BackgroundRuns.guard(
        _api.racSweep(
          eddyTemplateDto(s.template, values),
          freqs,
          s.refinement,
          control: control,
        ),
      );
      if (token != _sweepToken) return;
      state = state.copyWith(
        sweepBusy: false,
        sweep: () => FieldSweep(
          template: s.template,
          values: values,
          frequencies: freqs,
          refinement: s.refinement,
          result: r,
        ),
      );
    } catch (e) {
      if (token != _sweepToken) return;
      state = state.copyWith(
        sweepBusy: false,
        sweepError: () => localizedError(e),
      );
    }
  }

  /// Stops the running solves in Rust and drops their results.
  void _stopRuns() {
    _mapToken++;
    _sweepToken++;
    _mapControl?.cancel();
    _sweepControl?.cancel();
    _mapControl = _sweepControl = null;
  }

  /// "Cancel": stops the running field and sweep solves in Rust (`FieldControl.cancel`).
  void cancel() {
    _stopRuns();
    state = state.copyWith(mapBusy: false, sweepBusy: false);
  }

  /// "Apply to project": writes the last sweep into the buck inductor of the open
  /// project, as an F_R table or (foil winding only) as the field-solver specification.
  /// Returns `false` if there is nothing to apply or the project is not a buck study.
  bool apply(ApplyKind kind) {
    final sw = state.sweep;
    if (sw == null) return false;
    final AcFactorDto ac;
    switch (kind) {
      case ApplyKind.table:
        ac = tableAcFactor(sw.result.points.map((p) => p.fHz).toList(), [
          for (final p in sw.result.points) p.fR,
        ]);
      case ApplyKind.fem2d:
        if (sw.template != FieldTemplate.foilWinding) return false;
        ac = fem2dAcFactor(
          foilWindingDto(sw.values),
          sw.frequencies,
          sw.refinement,
        );
    }
    return ref.read(projectProvider.notifier).applyAcFactor(ac);
  }
}

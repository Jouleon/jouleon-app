// State of the "Feld 2D" page: template, inputs, the last field map, R_ac(f) sweep or
// capacitance, and the "In Projekt übernehmen" action.
//
// The field solves run in Rust on the bridge's worker pool (async `field2d_*` calls), so the
// UI never blocks; a newer request (or "Abbrechen") drops the result of an older one. No
// physics here: the sweep frequencies are only log-spaced inputs, every result is Rust's.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../rust/api.dart';
import '../../widgets/colormap.dart';
import '../project/project_controller.dart';
import '../project/project_edit.dart';
import 'field_templates.dart';
import '../../messages.dart';

/// Bridge calls of the field page; tests override [fieldApiProvider].
class FieldApi {
  const FieldApi();

  Future<FieldMapDto> eddyFieldMap(
    EddyTemplateDto template, {
    required double f,
    required FieldQuantityDto quantity,
    required double currentPeak,
    required int refinement,
    required int maxTriangles,
  }) => field2DEddyFieldMap(
    template: template,
    f: f,
    quantity: quantity,
    currentPeak: currentPeak,
    refinement: refinement,
    maxTriangles: maxTriangles,
  );

  Future<RacSweepDto> racSweep(
    EddyTemplateDto template,
    List<double> frequencies,
    int refinement,
  ) => field2DRacSweep(
    template: template,
    frequencies: Float64List.fromList(frequencies),
    refinement: refinement,
  );

  Future<ElectrostaticResultDto> electrostatic(
    ElectrostaticTemplateDto template, {
    required FieldQuantityDto quantity,
    required double voltage,
    required int refinement,
    required int maxTriangles,
  }) => field2DElectrostatic(
    template: template,
    quantity: quantity,
    voltage: voltage,
    refinement: refinement,
    maxTriangles: maxTriangles,
  );
}

final fieldApiProvider = Provider<FieldApi>((ref) => const FieldApi());

/// Largest number of triangles of a shown field map (decimated in Rust).
const int fieldMaxTriangles = 10000;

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

/// A finished R_ac(f) sweep with the inputs that produced it (for "In Projekt übernehmen").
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
    this.mapError,
    this.electrostatic,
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
  final String? mapError;

  /// Capacitance result of the electrostatic templates.
  final ElectrostaticResultDto? electrostatic;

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
    String? Function()? mapError,
    ElectrostaticResultDto? Function()? electrostatic,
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
    mapError: mapError != null ? mapError() : this.mapError,
    electrostatic: electrostatic != null ? electrostatic() : this.electrostatic,
    sweepBusy: sweepBusy ?? this.sweepBusy,
    sweep: sweep != null ? sweep() : this.sweep,
    sweepError: sweepError != null ? sweepError() : this.sweepError,
  );
}

/// What "In Projekt übernehmen" writes into the buck inductor.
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

  @override
  FieldState build() => FieldState.initial();

  FieldApi get _api => ref.read(fieldApiProvider);

  /// Selects another template; its last values stay. Results of the old one are cleared.
  void selectTemplate(FieldTemplate t) {
    if (t == state.template) return;
    _mapToken++;
    _sweepToken++;
    final eddy = templateInfo(t).eddy;
    state = state.copyWith(
      template: t,
      quantity: eddy
          ? FieldQuantityDto.currentDensity
          : FieldQuantityDto.electricField,
      fieldErrors: const {},
      mapBusy: false,
      map: () => null,
      mapError: () => null,
      electrostatic: () => null,
      sweepBusy: false,
      sweep: () => null,
      sweepError: () => null,
    );
  }

  /// Sets input [key] of the current template (SI unit).
  void setValue(String key, double v) {
    final values = {...state.values};
    values[state.template] = {...state.currentValues, key: v};
    state = state.copyWith(values: values);
  }

  void setFrequency(double f) => state = state.copyWith(frequency: f);
  void setCurrentPeak(double i) => state = state.copyWith(currentPeak: i);
  void setVoltage(double v) => state = state.copyWith(voltage: v);
  void setQuantity(FieldQuantityDto q) => state = state.copyWith(quantity: q);
  void setRefinement(int r) => state = state.copyWith(refinement: r);
  void setSweepRange({double? fMin, double? fMax, int? points}) =>
      state = state.copyWith(fMin: fMin, fMax: fMax, points: points);
  void setScale(ColorScale s) => state = state.copyWith(scale: s);

  /// Marks input field [key] as (not) holding an invalid number.
  void setFieldError(String key, bool hasError) {
    if (state.fieldErrors.contains(key) == hasError) return;
    final e = {...state.fieldErrors};
    hasError ? e.add(key) : e.remove(key);
    state = state.copyWith(fieldErrors: e);
  }

  /// Solves the field of the current template and shows its map.
  Future<void> computeField() async {
    if (!state.valid) return;
    final token = ++_mapToken;
    final s = state;
    state = s.copyWith(mapBusy: true, mapError: () => null);
    try {
      FieldMapDto? map;
      ElectrostaticResultDto? es;
      if (s.info.eddy) {
        map = await _api.eddyFieldMap(
          eddyTemplateDto(s.template, s.currentValues),
          f: s.frequency,
          quantity: s.quantity,
          currentPeak: s.currentPeak,
          refinement: s.refinement,
          maxTriangles: fieldMaxTriangles,
        );
      } else {
        es = await _api.electrostatic(
          electrostaticTemplateDto(s.template, s.currentValues),
          quantity: s.quantity,
          voltage: s.voltage,
          refinement: s.refinement,
          maxTriangles: fieldMaxTriangles,
        );
        map = es.fieldMap;
      }
      if (token != _mapToken) return;
      state = state.copyWith(
        mapBusy: false,
        map: () => map,
        electrostatic: () => es,
      );
    } catch (e) {
      if (token != _mapToken) return;
      state = state.copyWith(mapBusy: false, mapError: () => germanError(e));
    }
  }

  /// Runs the R_ac(f) sweep of the current (eddy-current) template.
  Future<void> computeSweep() async {
    if (!state.valid || !state.info.eddy) return;
    final token = ++_sweepToken;
    final s = state;
    final freqs = logFrequencies(s.fMin, s.fMax, s.points);
    final values = Map.of(s.currentValues);
    state = s.copyWith(sweepBusy: true, sweepError: () => null);
    try {
      final r = await _api.racSweep(
        eddyTemplateDto(s.template, values),
        freqs,
        s.refinement,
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
        sweepError: () => germanError(e),
      );
    }
  }

  /// Drops the running field and sweep requests (their results are ignored when they come).
  void cancel() {
    _mapToken++;
    _sweepToken++;
    state = state.copyWith(mapBusy: false, sweepBusy: false);
  }

  /// "In Projekt übernehmen": writes the last sweep into the buck inductor of the open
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

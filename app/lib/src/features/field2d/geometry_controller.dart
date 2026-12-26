// State of the "Geometry" tab: the edited model, its validation by Rust
// (`CustomModel::build` through `field2d_custom_check`, debounced while typing), the
// F2/L(I)/F3/F4/F6 solve and the F5 transient of the model, JSON save/load, the DXF import of
// outlines and the Gmsh `.msh` import with an F4, F2 or F6 solve per region.
//
// No physics: Rust builds, meshes, validates and solves; Dart edits data and shows results.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../device_limits.dart';
import '../../messages.dart';
import '../../platform_android.dart';
import '../../rust/api.dart';
import 'field_controller.dart';
import 'field_probe.dart';
import 'geometry_files.dart';
import 'geometry_model.dart';
import '../../../l10n/l10n.dart';

/// Delay between the last edit and the validation in Rust.
const geometryCheckDelay = Duration(milliseconds: 400);

/// Display text of a solve formulation.
String customSolveLabel(CustomSolveKind k) => switch (k) {
  CustomSolveKind.magnetostatic => currentL10n.field2dSolveMagnetostatic,
  CustomSolveKind.eddyCurrent => currentL10n.field2dSolveEddy,
  CustomSolveKind.electrostatic => currentL10n.field2dSolveElectrostatic,
  CustomSolveKind.thermal => currentL10n.field2dSolveThermal,
  CustomSolveKind.inductanceCurve => currentL10n.field2dSolveInductanceCurve,
};

/// Whether formulation [k] solves an axisymmetric model (F3 is planar only).
bool customSolveAllowed(CustomSolveKind k, {required bool axisymmetric}) =>
    !axisymmetric || k != CustomSolveKind.eddyCurrent;

/// The map quantities of a formulation (axisymmetric F2: |B| or the flux Φ).
List<FieldQuantityDto> customQuantities(
  CustomSolveKind k, {
  bool axisymmetric = false,
}) => switch (k) {
  CustomSolveKind.magnetostatic => [
    FieldQuantityDto.fluxDensity,
    axisymmetric
        ? FieldQuantityDto.magneticFlux
        : FieldQuantityDto.vectorPotential,
  ],
  CustomSolveKind.inductanceCurve => const [FieldQuantityDto.fluxDensity],
  CustomSolveKind.eddyCurrent => const [
    FieldQuantityDto.currentDensity,
    FieldQuantityDto.lossDensity,
  ],
  CustomSolveKind.electrostatic => const [
    FieldQuantityDto.electricField,
    FieldQuantityDto.potential,
  ],
  CustomSolveKind.thermal => const [
    FieldQuantityDto.temperature,
    FieldQuantityDto.heatFluxDensity,
  ],
};

/// The coil currents of an L(I) table: [n] equal steps up to [iMax] (A), I_max·k/n for
/// k = 1 … n. Input spacing only; the table itself comes from Rust.
List<double> inductanceCurveCurrents(double iMax, int n) => [
  for (var k = 1; k <= n; k++) iMax * k / n,
];

/// Largest number of points of an L(I) table (`CustomSolveDto.bhCurrents`).
const maxInductanceCurvePoints = 64;

/// Drawing unit of a DXF file: label and factor to m; `null` factor: from `$INSUNITS`, else mm.
List<(String, double?)> get dxfScales => [
  (currentL10n.field2dGeoDxfUnitAuto, null),
  ('m', 1),
  ('mm', 1e-3),
  ('µm', 1e-6),
  ('in', 25.4e-3),
];

/// The last DXF import: file name, scale used (m per drawing unit), the Rust result and the
/// names of the added shapes.
typedef DxfImportInfo = ({
  String name,
  double scale,
  DxfImportDto result,
  List<String> added,
});

/// Immutable snapshot of the geometry editor.
class GeometryState {
  const GeometryState({
    required this.model,
    this.nextId = 3,
    this.selected,
    this.generation = 0,
    this.loads = 0,
    this.added = 0,
    this.bhRevision = 0,
    this.fieldErrors = const {},
    this.checking = false,
    this.check,
    this.checkError,
    this.solveKind = CustomSolveKind.magnetostatic,
    this.coil,
    this.frequency = 100e3,
    this.current = 1,
    this.curveMax = 10,
    this.curvePoints = 8,
    this.quantity = FieldQuantityDto.fluxDensity,
    this.busy = false,
    this.result,
    this.probeSource,
    this.solveError,
    this.path,
    this.notes = const [],
    this.fileError,
    this.bhError,
    this.dxfScale,
    this.dxf,
    this.showIsoLines = true,
  });

  final GeoModel model;

  /// Next free shape id (editor only).
  final int nextId;

  /// Id of the selected shape (highlighted in the preview).
  final int? selected;

  /// Increased when the model is replaced (new, open) or rows move, to re-create the inputs.
  final int generation;

  /// Number of models loaded so far (new, open): changes when another model is shown.
  final int loads;

  /// Number of shapes and conductors added with their buttons: the new one is shown open.
  final int added;

  /// Increased when B-H rows are removed or replaced, to re-create their inputs.
  final int bhRevision;

  /// Keys of input fields whose text is not valid.
  final Set<String> fieldErrors;

  final bool checking;
  final CustomCheckDto? check;

  /// Message of `CustomModel::build` for the current model.
  final String? checkError;
  final CustomSolveKind solveKind;

  /// Coil of the F3 solve (`null`: the first one).
  final String? coil;

  /// F3 frequency in Hz; coil current in A.
  final double frequency, current;

  /// Largest current of the L(I) table in A and its number of points.
  final double curveMax;
  final int curvePoints;
  final FieldQuantityDto quantity;
  final bool busy;
  final CustomSolveResultDto? result;

  /// Field probe of [result] (the inputs of its solve; `null`: the result has none).
  final FieldProbeSource? probeSource;
  final String? solveError;

  /// File of the model (path or content URI); `null` before the first save.
  final String? path;

  /// Notes from loading a file (parts that were changed).
  final List<String> notes;
  final String? fileError;

  /// Error of a B-H CSV import: material index and message.
  final (int, String)? bhError;

  /// Scale of the next DXF import (m per drawing unit); `null`: automatic.
  final double? dxfScale;
  final DxfImportInfo? dxf;
  final bool showIsoLines;

  bool get valid => fieldErrors.isEmpty;

  /// Whether an input whose key starts with [prefix] has an invalid text.
  bool hasErrorIn(String prefix) =>
      fieldErrors.any((k) => k.startsWith(prefix));

  /// Whether the chosen formulation solves the model (F3/F4 not axisymmetric).
  bool get solveAllowed =>
      customSolveAllowed(solveKind, axisymmetric: model.axisymmetric);

  GeometryState copyWith({
    GeoModel? model,
    int? nextId,
    int? Function()? selected,
    int? generation,
    int? loads,
    int? added,
    int? bhRevision,
    Set<String>? fieldErrors,
    bool? checking,
    CustomCheckDto? Function()? check,
    String? Function()? checkError,
    CustomSolveKind? solveKind,
    String? Function()? coil,
    double? frequency,
    double? current,
    double? curveMax,
    int? curvePoints,
    FieldQuantityDto? quantity,
    bool? busy,
    CustomSolveResultDto? Function()? result,
    FieldProbeSource? Function()? probeSource,
    String? Function()? solveError,
    String? Function()? path,
    List<String>? notes,
    String? Function()? fileError,
    (int, String)? Function()? bhError,
    double? Function()? dxfScale,
    DxfImportInfo? Function()? dxf,
    bool? showIsoLines,
  }) => GeometryState(
    model: model ?? this.model,
    nextId: nextId ?? this.nextId,
    selected: selected != null ? selected() : this.selected,
    generation: generation ?? this.generation,
    loads: loads ?? this.loads,
    added: added ?? this.added,
    bhRevision: bhRevision ?? this.bhRevision,
    fieldErrors: fieldErrors ?? this.fieldErrors,
    checking: checking ?? this.checking,
    check: check != null ? check() : this.check,
    checkError: checkError != null ? checkError() : this.checkError,
    solveKind: solveKind ?? this.solveKind,
    coil: coil != null ? coil() : this.coil,
    frequency: frequency ?? this.frequency,
    current: current ?? this.current,
    curveMax: curveMax ?? this.curveMax,
    curvePoints: curvePoints ?? this.curvePoints,
    quantity: quantity ?? this.quantity,
    busy: busy ?? this.busy,
    result: result != null ? result() : this.result,
    probeSource: probeSource != null ? probeSource() : this.probeSource,
    solveError: solveError != null ? solveError() : this.solveError,
    path: path != null ? path() : this.path,
    notes: notes ?? this.notes,
    fileError: fileError != null ? fileError() : this.fileError,
    bhError: bhError != null ? bhError() : this.bhError,
    dxfScale: dxfScale != null ? dxfScale() : this.dxfScale,
    dxf: dxf != null ? dxf() : this.dxf,
    showIsoLines: showIsoLines ?? this.showIsoLines,
  );
}

/// The solve request of [s] (formulation, coil, frequency, current, map, L(I) currents).
CustomSolveDto customSolveDto(GeometryState s) {
  final curve = s.solveKind == CustomSolveKind.inductanceCurve;
  final eddy = s.solveKind == CustomSolveKind.eddyCurrent;
  final quantities = customQuantities(
    s.solveKind,
    axisymmetric: s.model.axisymmetric,
  );
  return CustomSolveDto(
    kind: s.solveKind,
    coil: eddy ? s.coil : null,
    fHz: eddy ? s.frequency : null,
    currentPeak: s.current,
    quantity: quantities.contains(s.quantity) ? s.quantity : quantities.first,
    bhCurrents: Float64List.fromList(
      curve ? inductanceCurveCurrents(s.curveMax, s.curvePoints) : const [],
    ),
  );
}

/// Whether the field probe reads results of formulation [k] (`jouleon_fem2d::probe`: planar
/// F2 and L(I), F3, planar and axisymmetric F4).
bool customProbeAllowed(CustomSolveKind k, {required bool axisymmetric}) =>
    switch (k) {
      CustomSolveKind.magnetostatic ||
      CustomSolveKind.inductanceCurve => !axisymmetric,
      CustomSolveKind.eddyCurrent || CustomSolveKind.electrostatic => true,
      CustomSolveKind.thermal => false,
    };

/// The field probe of the solve of [s], or `null` if its formulation has none.
FieldProbeSource? customProbeSource(GeometryState s) {
  if (!customProbeAllowed(s.solveKind, axisymmetric: s.model.axisymmetric)) {
    return null;
  }
  final json = s.model.toJsonText();
  final solve = customSolveDto(s);
  return FieldProbeSource((api, c) => api.probeCustom(json, solve, control: c));
}

final geometryProvider = NotifierProvider<GeometryController, GeometryState>(
  GeometryController.new,
);

class GeometryController extends Notifier<GeometryState> {
  Timer? _timer;
  int _checkToken = 0;
  int _solveToken = 0;
  FieldRunControl? _control;

  FieldProgress? get progress => state.busy ? _control?.progress : null;

  @override
  GeometryState build() {
    ref.onDispose(() => _timer?.cancel());
    // The first check runs right away (no timer pending in an idle editor).
    Future.microtask(checkNow);
    return GeometryState(model: exampleGeoModel());
  }

  FieldApi get _api => ref.read(fieldApiProvider);
  GeometryFileSystem get _files => ref.read(geometryFileSystemProvider);

  /// Replaces the model and validates it again after [geometryCheckDelay].
  void _edit(GeoModel m) {
    state = state.copyWith(model: m);
    _fixQuantity();
    _schedule();
  }

  /// Keeps the map quantity one of the formulation's (model kind switch).
  void _fixQuantity() {
    final q = customQuantities(
      state.solveKind,
      axisymmetric: state.model.axisymmetric,
    );
    if (!q.contains(state.quantity)) {
      state = state.copyWith(quantity: q.first);
    }
  }

  void _schedule() {
    _timer?.cancel();
    _timer = Timer(geometryCheckDelay, checkNow);
  }

  /// Validates the current model in Rust now (the editor does this after each edit).
  Future<void> checkNow() async {
    _timer?.cancel();
    final token = ++_checkToken;
    final json = state.model.toJsonText();
    state = state.copyWith(checking: true);
    try {
      final c = await _api.customCheck(json);
      if (token != _checkToken) return;
      state = state.copyWith(
        checking: false,
        check: () => c,
        checkError: () => null,
      );
    } catch (e) {
      if (token != _checkToken) return;
      state = state.copyWith(
        checking: false,
        check: () => null,
        checkError: () => localizedError(e),
      );
    }
  }

  // --- shapes ---

  /// Adds a shape of [kind] with a unique name and selects it.
  void addShape(GeoShapeKind kind) {
    final names = {for (final s in state.model.shapes) s.name};
    final base = switch (kind) {
      GeoShapeKind.rectangle => currentL10n.field2dGeoShapeRectangle,
      GeoShapeKind.circle => currentL10n.field2dGeoShapeCircle,
      GeoShapeKind.polygon => currentL10n.field2dGeoShapePolygon,
    };
    var n = 1;
    while (names.contains('$base $n')) {
      n++;
    }
    final id = state.nextId;
    final mats = state.model.materials;
    final shape = GeoShape(
      id: id,
      name: '$base $n',
      kind: kind,
      material: mats.isEmpty ? null : mats.first.name,
    );
    state = state.copyWith(
      nextId: id + 1,
      selected: () => id,
      added: state.added + 1,
    );
    _edit(state.model.copyWith(shapes: [...state.model.shapes, shape]));
  }

  /// Changes shape [id] with [f]; a rename also renames it in the conductors, the A = 0
  /// selection and the boundary conditions.
  void updateShape(int id, GeoShape Function(GeoShape) f) {
    var m = state.model;
    final old = m.shapes.firstWhere((s) => s.id == id);
    final now = f(old);
    m = m.copyWith(
      shapes: [
        for (final s in m.shapes)
          if (s.id == id) now else s,
      ],
    );
    if (old.name != now.name) m = m.renameShapeRefs(old.name, now.name);
    _edit(m);
  }

  /// Deletes shape [id] and the references to it.
  void deleteShape(int id) {
    final m = state.model;
    final gone = m.shapes.firstWhere((s) => s.id == id);
    _dropErrors('geo.shape.$id.');
    state = state.copyWith(selected: state.selected == id ? () => null : null);
    _edit(
      m
          .copyWith(
            shapes: [
              for (final s in m.shapes)
                if (s.id != id) s,
            ],
          )
          .dropShapeRefs(gone.name),
    );
    if (state.model.conductors.length < m.conductors.length) {
      _conductorsMoved();
    }
  }

  void select(int? id) => state = state.copyWith(selected: () => id);

  // --- conductors ---

  /// Makes shape [name] a conductor of its own (coil "Coil"), or removes it from every
  /// conductor (conductors left without shapes are deleted).
  void setShapeConductor(String name, bool on) {
    final m = state.model;
    if (on) {
      if (m.conductorsOf(name).isNotEmpty) return;
      _edit(
        m.copyWith(
          conductors: [
            ...m.conductors,
            GeoConductor(
              name: _uniqueConductorName(name),
              coil: currentL10n.field2dGeoExampleCoil,
              shapes: [name],
            ),
          ],
        ),
      );
    } else {
      _edit(m.dropShapeRefsFromConductors(name));
      _conductorsMoved();
    }
  }

  /// The conductors after a deleted one have other positions, by which their inputs are known.
  void _conductorsMoved() {
    _dropErrors('geo.conductor.');
    state = state.copyWith(generation: state.generation + 1);
  }

  String _uniqueConductorName(String base) {
    final names = {for (final c in state.model.conductors) c.name};
    if (!names.contains(base)) return base;
    var n = 2;
    while (names.contains('$base $n')) {
      n++;
    }
    return '$base $n';
  }

  /// Adds a conductor of the first shape that is in no conductor yet (or the first shape).
  void addConductor() {
    final m = state.model;
    if (m.shapes.isEmpty) return;
    final free = m.shapes.firstWhere(
      (s) => m.conductorsOf(s.name).isEmpty,
      orElse: () => m.shapes.first,
    );
    state = state.copyWith(added: state.added + 1);
    _edit(
      m.copyWith(
        conductors: [
          ...m.conductors,
          GeoConductor(
            name: _uniqueConductorName(
              currentL10n.field2dGeoConductorName(m.conductors.length + 1),
            ),
            coil: currentL10n.field2dGeoExampleCoil,
            shapes: [free.name],
          ),
        ],
      ),
    );
  }

  void updateConductor(int index, GeoConductor Function(GeoConductor) f) {
    final m = state.model;
    _edit(
      m.copyWith(
        conductors: [
          for (final (i, c) in m.conductors.indexed)
            if (i == index) f(c) else c,
        ],
      ),
    );
  }

  void deleteConductor(int index) {
    _dropErrors('geo.conductor.');
    final m = state.model;
    _edit(m.copyWith(conductors: [...m.conductors]..removeAt(index)));
    state = state.copyWith(generation: state.generation + 1);
  }

  // --- boundary conditions ---

  /// Adds a boundary condition of [kind] on the first shape.
  void addBoundary(GeoBoundaryKind kind) {
    final m = state.model;
    final names = {
      for (final b in m.boundaries) b.name,
      if (m.dirichletTarget != null) m.dirichletName,
    };
    var n = m.boundaries.length + 1;
    while (names.contains(currentL10n.field2dGeoBoundaryName(n))) {
      n++;
    }
    _edit(
      m.copyWith(
        boundaries: [
          ...m.boundaries,
          GeoBoundary(
            name: currentL10n.field2dGeoBoundaryName(n),
            shape: m.airBox
                ? airBoxName
                : (m.shapes.isEmpty ? '' : m.shapes.first.name),
            kind: kind,
          ),
        ],
      ),
    );
  }

  void updateBoundary(int index, GeoBoundary Function(GeoBoundary) f) {
    final m = state.model;
    _edit(
      m.copyWith(
        boundaries: [
          for (final (i, b) in m.boundaries.indexed)
            if (i == index) f(b) else b,
        ],
      ),
    );
  }

  void deleteBoundary(int index) {
    _dropErrors('geo.boundary.');
    final m = state.model;
    _edit(m.copyWith(boundaries: [...m.boundaries]..removeAt(index)));
    state = state.copyWith(generation: state.generation + 1);
  }

  // --- materials ---

  void addMaterial() {
    final names = {for (final m in state.model.materials) m.name};
    var n = 1;
    while (names.contains(currentL10n.field2dGeoMaterialName(n))) {
      n++;
    }
    _edit(
      state.model.copyWith(
        materials: [
          ...state.model.materials,
          GeoMaterial(name: currentL10n.field2dGeoMaterialName(n)),
        ],
      ),
    );
  }

  /// Changes material [index] with [f]; a rename also renames it in the shapes and air box.
  void updateMaterial(int index, GeoMaterial Function(GeoMaterial) f) {
    final m = state.model;
    final old = m.materials[index];
    final now = f(old);
    final renamed = old.name != now.name;
    _edit(
      m.copyWith(
        materials: [
          for (final (i, x) in m.materials.indexed)
            if (i == index) now else x,
        ],
        shapes: renamed
            ? [
                for (final s in m.shapes)
                  s.material == old.name
                      ? s.copyWith(material: () => now.name)
                      : s,
              ]
            : null,
        airMaterial: renamed && m.airMaterial == old.name
            ? () => now.name
            : null,
      ),
    );
  }

  void deleteMaterial(int index) {
    _dropErrors('geo.material.$index.');
    final m = state.model;
    _edit(
      m.copyWith(
        materials: [
          for (final (i, x) in m.materials.indexed)
            if (i != index) x,
        ],
      ),
    );
    // Later rows move up; their inputs are re-created with the new indices.
    state = state.copyWith(generation: state.generation + 1);
  }

  // --- B-H curves ---

  /// Replaces the B-H curve of material [index] (`null` or empty: linear).
  void setBhCurve(int index, List<BhPoint>? curve) {
    _dropErrors('geo.material.$index.bh.');
    updateMaterial(
      index,
      (x) => x.copyWith(
        bhCurve: () => curve == null || curve.isEmpty ? null : curve,
      ),
    );
    state = state.copyWith(
      bhRevision: state.bhRevision + 1,
      bhError: () => null,
    );
  }

  /// Sets point [row] of the B-H curve of material [index].
  void setBhPoint(int index, int row, BhPoint p) => updateMaterial(
    index,
    (x) => x.copyWith(bhCurve: () => [...x.bhCurve!]..[row] = p),
  );

  /// Appends a point after the last one (2·H and B + 0.1 T; (0, 0) for an empty curve), to
  /// be edited.
  void addBhPoint(int index) {
    final c = state.model.materials[index].bhCurve ?? const <BhPoint>[];
    final next = c.isEmpty
        ? (h: 0.0, b: 0.0)
        : (h: c.last.h > 0 ? 2 * c.last.h : 100.0, b: c.last.b + 0.1);
    updateMaterial(index, (x) => x.copyWith(bhCurve: () => [...c, next]));
  }

  void removeBhPoint(int index, int row) {
    final c = [...state.model.materials[index].bhCurve!]..removeAt(row);
    setBhCurve(index, c);
  }

  /// "Import CSV…": reads a B-H table (H in A/m; B in T) into material [index].
  Future<void> importBhCsv(int index) async {
    try {
      final path = await _files.pickOpen(
        label: currentL10n.field2dGeoFileTypeCsv,
        extensions: const ['csv', 'txt'],
      );
      if (path == null) return;
      setBhCurve(index, parseBhCsv(await _files.read(path)));
    } on FormatException catch (e) {
      state = state.copyWith(bhError: () => (index, e.message));
    } catch (e) {
      state = state.copyWith(bhError: () => (index, localizedError(e)));
    }
  }

  // --- model settings ---

  void setModel(GeoModel Function(GeoModel) f) => _edit(f(state.model));

  void setFieldError(String key, bool hasError) {
    if (!ref.mounted) return;
    if (state.fieldErrors.contains(key) == hasError) return;
    final e = {...state.fieldErrors};
    hasError ? e.add(key) : e.remove(key);
    state = state.copyWith(fieldErrors: e);
  }

  void _dropErrors(String prefix) {
    final e = {
      for (final k in state.fieldErrors)
        if (!k.startsWith(prefix)) k,
    };
    if (e.length != state.fieldErrors.length) {
      state = state.copyWith(fieldErrors: e);
    }
  }

  // --- solve ---

  void setSolveKind(CustomSolveKind k) {
    state = state.copyWith(
      solveKind: k,
      quantity: customQuantities(
        k,
        axisymmetric: state.model.axisymmetric,
      ).first,
    );
  }

  void setCoil(String? c) => state = state.copyWith(coil: () => c);
  void setFrequency(double f) => state = state.copyWith(frequency: f);
  void setCurrent(double i) => state = state.copyWith(current: i);
  void setCurveMax(double i) => state = state.copyWith(curveMax: i);
  void setCurvePoints(int n) => state = state.copyWith(curvePoints: n);
  void setQuantity(FieldQuantityDto q) => state = state.copyWith(quantity: q);
  void setShowIsoLines(bool v) => state = state.copyWith(showIsoLines: v);

  /// Solves the model with the chosen formulation and shows its map.
  Future<void> solve() async {
    if (!state.valid || !state.solveAllowed) return;
    final token = ++_solveToken;
    _control?.cancel();
    final control = _control = _api.newControl();
    final s = state;
    state = s.copyWith(busy: true, solveError: () => null);
    final probe = customProbeSource(s);
    try {
      final r = await BackgroundRuns.guard(
        _api.customSolve(
          s.model.toJsonText(),
          customSolveDto(s),
          maxTriangles: fieldMaxTriangles,
          isoLines: fieldIsoLines,
          control: control,
        ),
      );
      if (token != _solveToken) return;
      state = state.copyWith(
        busy: false,
        result: () => r,
        probeSource: () => probe,
      );
    } catch (e) {
      if (token != _solveToken) return;
      state = state.copyWith(busy: false, solveError: () => localizedError(e));
    }
  }

  void cancel() {
    _solveToken++;
    _control?.cancel();
    _control = null;
    if (state.busy) state = state.copyWith(busy: false);
  }

  // --- files ---

  void _replace(GeoModel m, {String? path, List<String> notes = const []}) {
    cancel();
    final shapes = [for (final (i, s) in m.shapes.indexed) s.copyWith(id: i)];
    state = GeometryState(
      model: m.copyWith(shapes: shapes),
      nextId: shapes.length,
      generation: state.generation + 1,
      loads: state.loads + 1,
      bhRevision: state.bhRevision + 1,
      solveKind: state.solveKind,
      quantity: state.quantity,
      frequency: state.frequency,
      current: state.current,
      curveMax: state.curveMax,
      curvePoints: state.curvePoints,
      dxfScale: state.dxfScale,
      path: path,
      notes: notes,
    );
    _fixQuantity();
    _schedule();
  }

  /// "New": the example coax.
  void newModel() => _replace(exampleGeoModel());

  /// "Open…": reads a JSON model.
  Future<void> open() async {
    try {
      final path = await _files.pickOpen(
        label: currentL10n.field2dGeoFileTypeGeometry,
        extensions: const ['json'],
      );
      if (path == null) return;
      final (m, notes) = GeoModel.fromJsonText(await _files.read(path));
      _replace(m, path: path, notes: notes);
    } on FormatException catch (e) {
      state = state.copyWith(fileError: () => e.message);
    } catch (e) {
      state = state.copyWith(fileError: () => localizedError(e));
    }
  }

  /// "Save as…": writes the model as JSON; returns the path or `null`.
  Future<String?> saveAs() async {
    try {
      final path = await _files.pickSave(
        suggestedName: currentL10n.field2dGeoSuggestedFile,
      );
      if (path == null) return null;
      await _files.write(path, state.model.toJsonText());
      state = state.copyWith(path: () => path, fileError: () => null);
      return path;
    } catch (e) {
      state = state.copyWith(fileError: () => localizedError(e));
      return null;
    }
  }

  void setDxfScale(double? scale) =>
      state = state.copyWith(dxfScale: () => scale);

  /// "Import DXF…": adds the closed outlines of a DXF file as shapes named
  /// `dxf_<layer>_<n>` with the first material. The scale is [GeometryState.dxfScale], or
  /// the one `$INSUNITS` suggests, else mm.
  Future<void> importDxf() async {
    try {
      final path = await _files.pickOpen(
        label: currentL10n.field2dGeoFileTypeDxf,
        extensions: const ['dxf'],
      );
      if (path == null) return;
      final text = await _files.read(path);
      final scale =
          state.dxfScale ??
          (await _api.dxfImport(text, 1)).suggestedScale ??
          1e-3;
      final imp = await _api.dxfImport(text, scale);
      final m = state.model;
      final names = {for (final s in m.shapes) s.name};
      final material = m.materials.isEmpty ? null : m.materials.first.name;
      final perLayer = <String, int>{};
      var id = state.nextId;
      final added = <GeoShape>[];
      for (final d in imp.shapes) {
        var n = perLayer[d.layer] ?? 0;
        String name;
        do {
          n++;
          name = 'dxf_${d.layer}_$n';
        } while (names.contains(name));
        perLayer[d.layer] = n;
        names.add(name);
        final geometry = jsonDecode(d.geometryJson);
        if (geometry is! Map) {
          throw FormatException(currentL10n.field2dGeoPointExpected(name));
        }
        added.add(
          GeoShape.fromJson(geometry, id: id++, name: name, material: material),
        );
      }
      state = state.copyWith(
        nextId: id,
        fileError: () => null,
        dxf: () => (
          name: displayPath(path),
          scale: scale,
          result: imp,
          added: [for (final s in added) s.name],
        ),
      );
      _edit(m.copyWith(shapes: [...m.shapes, ...added]));
    } on FormatException catch (e) {
      state = state.copyWith(fileError: () => e.message);
    } catch (e) {
      state = state.copyWith(fileError: () => localizedError(e));
    }
  }
}

extension on GeoModel {
  /// Removes shape [name] from every conductor (dropping conductors left empty).
  GeoModel dropShapeRefsFromConductors(String name) => copyWith(
    conductors: [
      for (final c in conductors)
        if (!c.shapes.contains(name))
          c
        else if (c.shapes.length > 1)
          c.copyWith(shapes: [...c.shapes]..remove(name)),
    ],
  );
}

// ---------------------------------------------------------------------------------------------
// F5 transient of the free geometry
// ---------------------------------------------------------------------------------------------

/// Immutable snapshot of the F5 run of the geometry editor.
class GeoTransientState {
  const GeoTransientState({
    this.coil,
    this.rDc = 0,
    this.drive = TransientDriveKind.voltageStep,
    this.amplitude = 1,
    this.frequency = 10e3,
    this.rSeries = 0.1,
    this.tStop = 500e-6,
    this.h = 5e-6,
    this.fieldErrors = const {},
    this.busy = false,
    this.result,
    this.error,
  });

  /// Winding coil (`null`: the first coil).
  final String? coil;

  /// DC resistance of the stranded parts in Ω (in series with the winding).
  final double rDc;
  final TransientDriveKind drive;

  /// Amplitude (A, or V for the voltage step), sine frequency in Hz, series resistance in Ω,
  /// end time and step in s.
  final double amplitude, frequency, rSeries, tStop, h;
  final Set<String> fieldErrors;
  final bool busy;
  final TransientRunResult? result;
  final String? error;

  bool get valid => fieldErrors.isEmpty;

  GeoTransientState copyWith({
    String? Function()? coil,
    double? rDc,
    TransientDriveKind? drive,
    double? amplitude,
    double? frequency,
    double? rSeries,
    double? tStop,
    double? h,
    Set<String>? fieldErrors,
    bool? busy,
    TransientRunResult? Function()? result,
    String? Function()? error,
  }) => GeoTransientState(
    coil: coil != null ? coil() : this.coil,
    rDc: rDc ?? this.rDc,
    drive: drive ?? this.drive,
    amplitude: amplitude ?? this.amplitude,
    frequency: frequency ?? this.frequency,
    rSeries: rSeries ?? this.rSeries,
    tStop: tStop ?? this.tStop,
    h: h ?? this.h,
    fieldErrors: fieldErrors ?? this.fieldErrors,
    busy: busy ?? this.busy,
    result: result != null ? result() : this.result,
    error: error != null ? error() : this.error,
  );

  /// The excitation of the run.
  TransientDriveDto get driveDto => TransientDriveDto(
    kind: drive,
    amplitude: amplitude,
    fHz: drive == TransientDriveKind.currentSine ? frequency : null,
    rSeriesOhm: drive == TransientDriveKind.voltageStep ? rSeries : null,
    tStop: tStop,
    h: h,
  );
}

final geoTransientProvider =
    NotifierProvider<GeoTransientController, GeoTransientState>(
      GeoTransientController.new,
    );

class GeoTransientController extends Notifier<GeoTransientState> {
  int _token = 0;
  FieldRunControl? _control;
  TransientRunResult? _shown;

  FieldProgress? get progress => state.busy ? _control?.progress : null;

  @override
  GeoTransientState build() {
    ref.onDispose(() => _shown?.source.dispose());
    return const GeoTransientState();
  }

  void setCoil(String? c) => state = state.copyWith(coil: () => c);
  void setRDc(double v) => state = state.copyWith(rDc: v);
  void setDrive(TransientDriveKind k) => state = state.copyWith(drive: k);
  void setAmplitude(double v) => state = state.copyWith(amplitude: v);
  void setFrequency(double v) => state = state.copyWith(frequency: v);
  void setRSeries(double v) => state = state.copyWith(rSeries: v);
  void setTStop(double v) => state = state.copyWith(tStop: v);
  void setH(double v) => state = state.copyWith(h: v);

  void setFieldError(String key, bool hasError) {
    if (!ref.mounted) return;
    if (state.fieldErrors.contains(key) == hasError) return;
    final e = {...state.fieldErrors};
    hasError ? e.add(key) : e.remove(key);
    state = state.copyWith(fieldErrors: e);
  }

  void _setResult(TransientRunResult? r) {
    final old = _shown;
    _shown = r;
    state = state.copyWith(result: () => r);
    if (old != null && !identical(old, r)) old.source.dispose();
  }

  /// Runs F5 on the editor's model with the platform's limits.
  Future<void> compute() async {
    final geo = ref.read(geometryProvider);
    if (!state.valid || !geo.valid) return;
    final token = ++_token;
    _control?.cancel();
    final api = ref.read(fieldApiProvider);
    final control = _control = api.newControl();
    final s = state;
    final coils = geo.check?.coils ?? const <String>[];
    state = s.copyWith(busy: true, error: () => null);
    final clock = Stopwatch()..start();
    try {
      final r = await BackgroundRuns.guard(
        api.customTransient(
          geo.model.toJsonText(),
          coil: coils.contains(s.coil) ? s.coil : coils.firstOrNull,
          rDc: s.rDc,
          drive: s.driveDto,
          limits: transientLimits(),
          control: control,
        ),
      );
      if (token != _token) {
        r.source.dispose();
        return;
      }
      recordTransientRun(r.summary.steps, r.summary.triangles, clock.elapsed);
      state = state.copyWith(busy: false);
      _setResult(r);
    } catch (e) {
      if (token != _token) return;
      state = state.copyWith(busy: false, error: () => localizedError(e));
    }
  }

  void cancel() {
    _token++;
    _control?.cancel();
    _control = null;
    if (state.busy) state = state.copyWith(busy: false);
  }
}

// ---------------------------------------------------------------------------------------------
// Gmsh import
// ---------------------------------------------------------------------------------------------

/// Unit of the coordinates of an imported mesh: label and factor to m.
const gmshScales = <(String, double)>[('m', 1), ('mm', 1e-3), ('µm', 1e-6)];

/// What the Gmsh mesh is solved for.
enum GmshMode {
  /// F4 with a role per region (C' and |E| / φ).
  electrostatic,

  /// F2 with μ_r and a coil per region (L and |B| / A_z / Φ).
  magnetostatic,

  /// F6 with λ and q per region and conditions per 1D group (T or |q|).
  thermal,
}

/// The settings of one imported region (as edited): F4 role, ε_r and voltage in V; F2 μ_r,
/// coil (empty: no current), turns and direction; F6 λ in W/(m·K) and q in W/m³.
class GmshRegionSetup {
  const GmshRegionSetup({
    this.role = GmshRegionRole.dielectric,
    this.epsR = 1,
    this.voltage = 1,
    this.muR = 1,
    this.coil = '',
    this.turns = 1,
    this.positive = true,
    this.lambda = 1,
    this.q = 0,
  });

  final GmshRegionRole role;
  final double epsR, voltage, muR;
  final String coil;
  final double turns;
  final bool positive;
  final double lambda, q;

  GmshRegionSetup copyWith({
    GmshRegionRole? role,
    double? epsR,
    double? voltage,
    double? muR,
    String? coil,
    double? turns,
    bool? positive,
    double? lambda,
    double? q,
  }) => GmshRegionSetup(
    role: role ?? this.role,
    epsR: epsR ?? this.epsR,
    voltage: voltage ?? this.voltage,
    muR: muR ?? this.muR,
    coil: coil ?? this.coil,
    turns: turns ?? this.turns,
    positive: positive ?? this.positive,
    lambda: lambda ?? this.lambda,
    q: q ?? this.q,
  );
}

/// The thermal condition of one 1D group (as edited): temperature in °C, h in W/(m²·K).
class GmshBoundarySetup {
  const GmshBoundarySetup({
    this.role = GmshBoundaryRole.adiabatic,
    this.tC = 25,
    this.h = 10,
  });

  final GmshBoundaryRole role;
  final double tC, h;

  GmshBoundarySetup copyWith({GmshBoundaryRole? role, double? tC, double? h}) =>
      GmshBoundarySetup(
        role: role ?? this.role,
        tC: tC ?? this.tC,
        h: h ?? this.h,
      );
}

/// The map quantities of a Gmsh solve.
List<FieldQuantityDto> gmshQuantities(
  GmshMode mode, {
  required bool axisymmetric,
}) => switch (mode) {
  GmshMode.electrostatic => const [
    FieldQuantityDto.electricField,
    FieldQuantityDto.potential,
  ],
  GmshMode.magnetostatic => customQuantities(
    CustomSolveKind.magnetostatic,
    axisymmetric: axisymmetric,
  ),
  GmshMode.thermal => customQuantities(CustomSolveKind.thermal),
};

/// The material list of an F2/F6 Gmsh solve: one entry per region of [regions] in order.
List<GmshMaterialDto> gmshMaterialDtos(
  List<GmshRegionDto> regions,
  Map<int, GmshRegionSetup> setup,
) => [
  for (final r in regions)
    if (setup[r.id] ?? const GmshRegionSetup() case final s)
      GmshMaterialDto(
        id: r.id,
        muR: s.muR,
        coil: s.coil.trim().isEmpty ? null : s.coil.trim(),
        turns: s.turns,
        positive: s.positive,
        lambda: s.lambda,
        qWPerM3: s.q,
      ),
];

/// The thermal conditions of an F6 Gmsh solve, one per 1D group (adiabatic ones included).
List<GmshBoundarySetupDto> gmshBoundaryDtos(
  List<GmshBoundaryDto> groups,
  Map<int, GmshBoundarySetup> setup,
) => [
  for (final g in groups)
    if (setup[g.tag] ?? const GmshBoundarySetup() case final b)
      GmshBoundarySetupDto(tag: g.tag, role: b.role, tC: b.tC, h: b.h),
];

/// Immutable snapshot of the Gmsh import.
class GmshState {
  const GmshState({
    this.text,
    this.name,
    this.scale = 1e-3,
    this.loading = false,
    this.preview,
    this.error,
    this.mode = GmshMode.electrostatic,
    this.axisymmetric = false,
    this.current = 1,
    this.setup = const {},
    this.boundarySetup = const {},
    this.fieldErrors = const {},
    this.quantity = FieldQuantityDto.electricField,
    this.busy = false,
    this.result,
    this.probeSource,
    this.solveError,
  });

  /// File text and display name.
  final String? text, name;

  /// Factor from file units to m.
  final double scale;
  final bool loading;
  final GmshPreviewDto? preview;
  final String? error;
  final GmshMode mode;

  /// The mesh is the r–z half plane (F2/F6 only).
  final bool axisymmetric;

  /// Coil current of F2 in A.
  final double current;

  /// Setup per region id and per 1D group tag.
  final Map<int, GmshRegionSetup> setup;
  final Map<int, GmshBoundarySetup> boundarySetup;
  final Set<String> fieldErrors;
  final FieldQuantityDto quantity;
  final bool busy;
  final CustomSolveResultDto? result;

  /// Field probe of [result] (the inputs of its solve; `null`: the result has none).
  final FieldProbeSource? probeSource;
  final String? solveError;

  /// Whether the mesh is solved as axisymmetric (F4 is planar only).
  bool get solvesAxisymmetric => axisymmetric && mode != GmshMode.electrostatic;

  GmshState copyWith({
    String? text,
    String? name,
    double? scale,
    bool? loading,
    GmshPreviewDto? Function()? preview,
    String? Function()? error,
    GmshMode? mode,
    bool? axisymmetric,
    double? current,
    Map<int, GmshRegionSetup>? setup,
    Map<int, GmshBoundarySetup>? boundarySetup,
    Set<String>? fieldErrors,
    FieldQuantityDto? quantity,
    bool? busy,
    CustomSolveResultDto? Function()? result,
    FieldProbeSource? Function()? probeSource,
    String? Function()? solveError,
  }) => GmshState(
    text: text ?? this.text,
    name: name ?? this.name,
    scale: scale ?? this.scale,
    loading: loading ?? this.loading,
    preview: preview != null ? preview() : this.preview,
    error: error != null ? error() : this.error,
    mode: mode ?? this.mode,
    axisymmetric: axisymmetric ?? this.axisymmetric,
    current: current ?? this.current,
    setup: setup ?? this.setup,
    boundarySetup: boundarySetup ?? this.boundarySetup,
    fieldErrors: fieldErrors ?? this.fieldErrors,
    quantity: quantity ?? this.quantity,
    busy: busy ?? this.busy,
    result: result != null ? result() : this.result,
    probeSource: probeSource != null ? probeSource() : this.probeSource,
    solveError: solveError != null ? solveError() : this.solveError,
  );
}

/// The F4 region roles of the Gmsh solve of [s] (one per region of the preview).
List<GmshRegionSetupDto> gmshRegionSetupDtos(GmshState s) => [
  for (final reg in s.preview!.regions)
    GmshRegionSetupDto(
      id: reg.id,
      role: s.setup[reg.id]!.role,
      epsR: s.setup[reg.id]!.epsR,
      voltage: s.setup[reg.id]!.voltage,
    ),
];

/// The field probe of the Gmsh solve of [s] (F4, planar F2), or `null` if it has none.
FieldProbeSource? gmshProbeSource(GmshState s) {
  final text = s.text!, scale = s.scale;
  switch (s.mode) {
    case GmshMode.electrostatic:
      final regions = gmshRegionSetupDtos(s);
      return FieldProbeSource(
        (api, c) =>
            api.probeGmshElectrostatic(text, scale, regions, control: c),
      );
    case GmshMode.magnetostatic when !s.axisymmetric:
      final regions = gmshMaterialDtos(s.preview!.regions, s.setup);
      final current = s.current;
      return FieldProbeSource(
        (api, c) => api.probeGmsh(
          text,
          scale,
          axisymmetric: false,
          kind: GmshSolveKind.magnetostatic,
          regions: regions,
          currentPeak: current,
          control: c,
        ),
      );
    case GmshMode.magnetostatic || GmshMode.thermal:
      return null;
  }
}

final gmshProvider = NotifierProvider<GmshController, GmshState>(
  GmshController.new,
);

class GmshController extends Notifier<GmshState> {
  int _token = 0;
  FieldRunControl? _control;

  FieldProgress? get progress => state.busy ? _control?.progress : null;

  @override
  GmshState build() => const GmshState();

  FieldApi get _api => ref.read(fieldApiProvider);

  /// "Import Gmsh mesh…": reads a `.msh` file and shows its mesh and regions.
  Future<void> import() async {
    final files = ref.read(geometryFileSystemProvider);
    try {
      final path = await files.pickOpen(
        label: currentL10n.field2dGeoFileTypeMesh,
        extensions: const ['msh'],
      );
      if (path == null) return;
      final text = await files.read(path);
      state = GmshState(
        text: text,
        name: displayPath(path),
        scale: state.scale,
        mode: state.mode,
        axisymmetric: state.axisymmetric,
        current: state.current,
        quantity: state.quantity,
      );
      await _parse();
    } catch (e) {
      state = state.copyWith(error: () => localizedError(e));
    }
  }

  /// Changes the file unit and parses the mesh again.
  Future<void> setScale(double scale) async {
    state = state.copyWith(scale: scale, result: () => null);
    if (state.text != null) await _parse();
  }

  Future<void> _parse() async {
    final text = state.text!;
    state = state.copyWith(loading: true, error: () => null);
    try {
      final p = await _api.gmshPreview(text, state.scale);
      state = state.copyWith(
        loading: false,
        preview: () => p,
        setup: {
          for (final r in p.regions)
            r.id: state.setup[r.id] ?? const GmshRegionSetup(),
        },
        boundarySetup: {
          for (final b in p.boundaries)
            b.tag: state.boundarySetup[b.tag] ?? const GmshBoundarySetup(),
        },
      );
    } catch (e) {
      state = state.copyWith(
        loading: false,
        preview: () => null,
        error: () => localizedError(e),
      );
    }
  }

  void setRegion(int id, GmshRegionSetup Function(GmshRegionSetup) f) =>
      state = state.copyWith(setup: {...state.setup, id: f(state.setup[id]!)});

  void setBoundary(int tag, GmshBoundarySetup Function(GmshBoundarySetup) f) =>
      state = state.copyWith(
        boundarySetup: {
          ...state.boundarySetup,
          tag: f(state.boundarySetup[tag] ?? const GmshBoundarySetup()),
        },
      );

  void _fixQuantity() {
    final q = gmshQuantities(
      state.mode,
      axisymmetric: state.solvesAxisymmetric,
    );
    if (!q.contains(state.quantity)) {
      state = state.copyWith(quantity: q.first);
    }
  }

  void setMode(GmshMode m) {
    state = state.copyWith(mode: m, result: () => null);
    _fixQuantity();
  }

  void setAxisymmetric(bool v) {
    state = state.copyWith(axisymmetric: v, result: () => null);
    _fixQuantity();
  }

  void setCurrent(double i) => state = state.copyWith(current: i);
  void setQuantity(FieldQuantityDto q) => state = state.copyWith(quantity: q);

  void setFieldError(String key, bool hasError) {
    if (!ref.mounted) return;
    if (state.fieldErrors.contains(key) == hasError) return;
    final e = {...state.fieldErrors};
    hasError ? e.add(key) : e.remove(key);
    state = state.copyWith(fieldErrors: e);
  }

  /// Solves F4 (C' of the electrodes), F2 (L of the coils) or F6 (temperatures) on the mesh.
  Future<void> solve() async {
    final s = state;
    if (s.text == null || s.preview == null || s.fieldErrors.isNotEmpty) return;
    final token = ++_token;
    _control?.cancel();
    final control = _control = _api.newControl();
    state = s.copyWith(busy: true, solveError: () => null);
    final p = s.preview!;
    final probe = gmshProbeSource(s);
    try {
      final r = await BackgroundRuns.guard(switch (s.mode) {
        GmshMode.electrostatic => _api.gmshElectrostatic(
          s.text!,
          s.scale,
          gmshRegionSetupDtos(s),
          quantity: s.quantity,
          control: control,
        ),
        GmshMode.magnetostatic || GmshMode.thermal => _api.gmshSolve(
          s.text!,
          s.scale,
          axisymmetric: s.axisymmetric,
          kind: s.mode == GmshMode.thermal
              ? GmshSolveKind.thermal
              : GmshSolveKind.magnetostatic,
          regions: gmshMaterialDtos(p.regions, s.setup),
          // F2 has A = 0 on the outer boundary and takes no conditions.
          boundaries: s.mode == GmshMode.thermal
              ? gmshBoundaryDtos(p.boundaries, s.boundarySetup)
              : const [],
          currentPeak: s.current,
          quantity: s.quantity,
          control: control,
        ),
      });
      if (token != _token) return;
      state = state.copyWith(
        busy: false,
        result: () => r,
        probeSource: () => probe,
      );
    } catch (e) {
      if (token != _token) return;
      state = state.copyWith(busy: false, solveError: () => localizedError(e));
    }
  }

  void cancel() {
    _token++;
    _control?.cancel();
    _control = null;
    if (state.busy) state = state.copyWith(busy: false);
  }
}

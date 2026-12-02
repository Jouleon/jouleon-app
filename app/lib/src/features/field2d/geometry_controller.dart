// State of the "Geometrie" tab: the edited model, its validation by Rust
// (`CustomModel::build` through `field2d_custom_check`, debounced while typing), the F2/F3/F4
// solve, JSON save/load, and the Gmsh `.msh` import with an electrostatic solve per region.
//
// No physics: Rust builds, meshes, validates and solves; Dart edits data and shows results.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../messages.dart';
import '../../platform_android.dart';
import '../../rust/api.dart';
import 'field_controller.dart';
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
};

/// The map quantities of a formulation.
List<FieldQuantityDto> customQuantities(CustomSolveKind k) => switch (k) {
  CustomSolveKind.magnetostatic => const [
    FieldQuantityDto.fluxDensity,
    FieldQuantityDto.vectorPotential,
  ],
  CustomSolveKind.eddyCurrent => const [
    FieldQuantityDto.currentDensity,
    FieldQuantityDto.lossDensity,
  ],
  CustomSolveKind.electrostatic => const [
    FieldQuantityDto.electricField,
    FieldQuantityDto.potential,
  ],
  CustomSolveKind.thermal => const [FieldQuantityDto.temperature],
};

/// Immutable snapshot of the geometry editor.
class GeometryState {
  const GeometryState({
    required this.model,
    this.nextId = 3,
    this.selected,
    this.generation = 0,
    this.fieldErrors = const {},
    this.checking = false,
    this.check,
    this.checkError,
    this.solveKind = CustomSolveKind.magnetostatic,
    this.coil,
    this.frequency = 100e3,
    this.current = 1,
    this.quantity = FieldQuantityDto.fluxDensity,
    this.busy = false,
    this.result,
    this.solveError,
    this.path,
    this.notes = const [],
    this.fileError,
    this.showIsoLines = true,
  });

  final GeoModel model;

  /// Next free shape id (editor only).
  final int nextId;

  /// Id of the selected shape (highlighted in the preview).
  final int? selected;

  /// Increased when the model is replaced (new, open), to re-create the input fields.
  final int generation;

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
  final FieldQuantityDto quantity;
  final bool busy;
  final CustomSolveResultDto? result;
  final String? solveError;

  /// File of the model (path or content URI); `null` before the first save.
  final String? path;

  /// Notes from loading a file (parts that were not kept).
  final List<String> notes;
  final String? fileError;
  final bool showIsoLines;

  bool get valid => fieldErrors.isEmpty;

  GeometryState copyWith({
    GeoModel? model,
    int? nextId,
    int? Function()? selected,
    int? generation,
    Set<String>? fieldErrors,
    bool? checking,
    CustomCheckDto? Function()? check,
    String? Function()? checkError,
    CustomSolveKind? solveKind,
    String? Function()? coil,
    double? frequency,
    double? current,
    FieldQuantityDto? quantity,
    bool? busy,
    CustomSolveResultDto? Function()? result,
    String? Function()? solveError,
    String? Function()? path,
    List<String>? notes,
    String? Function()? fileError,
    bool? showIsoLines,
  }) => GeometryState(
    model: model ?? this.model,
    nextId: nextId ?? this.nextId,
    selected: selected != null ? selected() : this.selected,
    generation: generation ?? this.generation,
    fieldErrors: fieldErrors ?? this.fieldErrors,
    checking: checking ?? this.checking,
    check: check != null ? check() : this.check,
    checkError: checkError != null ? checkError() : this.checkError,
    solveKind: solveKind ?? this.solveKind,
    coil: coil != null ? coil() : this.coil,
    frequency: frequency ?? this.frequency,
    current: current ?? this.current,
    quantity: quantity ?? this.quantity,
    busy: busy ?? this.busy,
    result: result != null ? result() : this.result,
    solveError: solveError != null ? solveError() : this.solveError,
    path: path != null ? path() : this.path,
    notes: notes ?? this.notes,
    fileError: fileError != null ? fileError() : this.fileError,
    showIsoLines: showIsoLines ?? this.showIsoLines,
  );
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
    _schedule();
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
      coil: currentL10n.field2dGeoExampleCoil,
      kind: kind,
      material: mats.isEmpty ? null : mats.first.name,
    );
    state = state.copyWith(nextId: id + 1, selected: () => id);
    _edit(state.model.copyWith(shapes: [...state.model.shapes, shape]));
  }

  /// Changes shape [id] with [f]; a rename also moves the A = 0 selection.
  void updateShape(int id, GeoShape Function(GeoShape) f) {
    final m = state.model;
    String? renamedFrom, renamedTo;
    final shapes = [
      for (final s in m.shapes)
        if (s.id == id) f(s) else s,
    ];
    final old = m.shapes.firstWhere((s) => s.id == id);
    final now = shapes.firstWhere((s) => s.id == id);
    if (old.name != now.name) (renamedFrom, renamedTo) = (old.name, now.name);
    _edit(
      m.copyWith(
        shapes: shapes,
        dirichletShape: renamedFrom != null && m.dirichletShape == renamedFrom
            ? () => renamedTo
            : null,
      ),
    );
  }

  /// Deletes shape [id] (and the A = 0 selection on it).
  void deleteShape(int id) {
    final m = state.model;
    final gone = m.shapes.firstWhere((s) => s.id == id);
    _dropErrors('geo.shape.$id.');
    state = state.copyWith(selected: state.selected == id ? () => null : null);
    _edit(
      m.copyWith(
        shapes: [
          for (final s in m.shapes)
            if (s.id != id) s,
        ],
        dirichletShape: m.dirichletShape == gone.name ? () => null : null,
      ),
    );
  }

  void select(int? id) => state = state.copyWith(selected: () => id);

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

  // --- model settings ---

  void setModel(GeoModel Function(GeoModel) f) => _edit(f(state.model));

  void setFieldError(String key, bool hasError) {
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

  void setSolveKind(CustomSolveKind k) =>
      state = state.copyWith(solveKind: k, quantity: customQuantities(k).first);
  void setCoil(String? c) => state = state.copyWith(coil: () => c);
  void setFrequency(double f) => state = state.copyWith(frequency: f);
  void setCurrent(double i) => state = state.copyWith(current: i);
  void setQuantity(FieldQuantityDto q) => state = state.copyWith(quantity: q);
  void setShowIsoLines(bool v) => state = state.copyWith(showIsoLines: v);

  /// Solves the model with the chosen formulation and shows its map.
  Future<void> solve() async {
    if (!state.valid) return;
    final token = ++_solveToken;
    _control?.cancel();
    final control = _control = _api.newControl();
    final s = state;
    state = s.copyWith(busy: true, solveError: () => null);
    try {
      final r = await BackgroundRuns.guard(
        _api.customSolve(
          s.model.toJsonText(),
          CustomSolveDto(
            kind: s.solveKind,
            coil: s.solveKind == CustomSolveKind.eddyCurrent ? s.coil : null,
            fHz: s.solveKind == CustomSolveKind.eddyCurrent
                ? s.frequency
                : null,
            currentPeak: s.current,
            quantity: s.quantity,
          ),
          maxTriangles: fieldMaxTriangles,
          isoLines: fieldIsoLines,
          control: control,
        ),
      );
      if (token != _solveToken) return;
      state = state.copyWith(busy: false, result: () => r);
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
    final shapes = [
      for (final (i, s) in m.shapes.indexed)
        GeoShape(
          id: i,
          name: s.name,
          kind: s.kind,
          material: s.material,
          rect: s.rect,
          center: s.center,
          radius: s.radius,
          vertices: s.vertices,
          conductor: s.conductor,
          electrode: s.electrode,
          coil: s.coil,
          positive: s.positive,
          turns: s.turns,
          voltage: s.voltage,
        ),
    ];
    state = GeometryState(
      model: m.copyWith(shapes: shapes),
      nextId: shapes.length,
      generation: state.generation + 1,
      solveKind: state.solveKind,
      quantity: state.quantity,
      frequency: state.frequency,
      current: state.current,
      path: path,
      notes: notes,
    );
    _schedule();
  }

  /// "Neu": the example coax.
  void newModel() => _replace(exampleGeoModel());

  /// "Öffnen…": reads a JSON model.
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

  /// "Speichern unter…": writes the model as JSON; returns the path or `null`.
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
}

// ---------------------------------------------------------------------------------------------
// Gmsh import
// ---------------------------------------------------------------------------------------------

/// Unit of the coordinates of an imported mesh: label and factor to m.
const gmshScales = <(String, double)>[('m', 1), ('mm', 1e-3), ('µm', 1e-6)];

/// Role, ε_r and voltage of one imported region (as edited).
typedef GmshRegionSetup = ({GmshRegionRole role, double epsR, double voltage});

/// Immutable snapshot of the Gmsh import.
class GmshState {
  const GmshState({
    this.text,
    this.name,
    this.scale = 1e-3,
    this.loading = false,
    this.preview,
    this.error,
    this.setup = const {},
    this.fieldErrors = const {},
    this.quantity = FieldQuantityDto.electricField,
    this.busy = false,
    this.result,
    this.solveError,
  });

  /// File text and display name.
  final String? text, name;

  /// Factor from file units to m.
  final double scale;
  final bool loading;
  final GmshPreviewDto? preview;
  final String? error;

  /// Setup per region id.
  final Map<int, GmshRegionSetup> setup;
  final Set<String> fieldErrors;
  final FieldQuantityDto quantity;
  final bool busy;
  final CustomSolveResultDto? result;
  final String? solveError;

  GmshState copyWith({
    String? text,
    String? name,
    double? scale,
    bool? loading,
    GmshPreviewDto? Function()? preview,
    String? Function()? error,
    Map<int, GmshRegionSetup>? setup,
    Set<String>? fieldErrors,
    FieldQuantityDto? quantity,
    bool? busy,
    CustomSolveResultDto? Function()? result,
    String? Function()? solveError,
  }) => GmshState(
    text: text ?? this.text,
    name: name ?? this.name,
    scale: scale ?? this.scale,
    loading: loading ?? this.loading,
    preview: preview != null ? preview() : this.preview,
    error: error != null ? error() : this.error,
    setup: setup ?? this.setup,
    fieldErrors: fieldErrors ?? this.fieldErrors,
    quantity: quantity ?? this.quantity,
    busy: busy ?? this.busy,
    result: result != null ? result() : this.result,
    solveError: solveError != null ? solveError() : this.solveError,
  );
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

  /// "Gmsh-Netz importieren…": reads a `.msh` file and shows its mesh and regions.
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
            r.id:
                state.setup[r.id] ??
                (role: GmshRegionRole.dielectric, epsR: 1.0, voltage: 1.0),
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

  void setQuantity(FieldQuantityDto q) => state = state.copyWith(quantity: q);

  void setFieldError(String key, bool hasError) {
    if (state.fieldErrors.contains(key) == hasError) return;
    final e = {...state.fieldErrors};
    hasError ? e.add(key) : e.remove(key);
    state = state.copyWith(fieldErrors: e);
  }

  /// Solves F4 with the region roles (C' of the electrodes and the field map).
  Future<void> solve() async {
    final s = state;
    if (s.text == null || s.preview == null || s.fieldErrors.isNotEmpty) return;
    final token = ++_token;
    _control?.cancel();
    final control = _control = _api.newControl();
    state = s.copyWith(busy: true, solveError: () => null);
    try {
      final r = await BackgroundRuns.guard(
        _api.gmshElectrostatic(
          s.text!,
          s.scale,
          [
            for (final reg in s.preview!.regions)
              GmshRegionSetupDto(
                id: reg.id,
                role: s.setup[reg.id]!.role,
                epsR: s.setup[reg.id]!.epsR,
                voltage: s.setup[reg.id]!.voltage,
              ),
          ],
          quantity: s.quantity,
          control: control,
        ),
      );
      if (token != _token) return;
      state = state.copyWith(busy: false, result: () => r);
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

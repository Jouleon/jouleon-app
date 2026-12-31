// State of the open project: the edited DTO, its file, dirty flag and validation.
//
// No physics here: validation and (de)serialisation are Rust calls (`projectFileValidate`,
// `projectFileToJson`, `projectFileFromJson`); this controller only keeps their results.
// The project inputs and the simulation section (mode, solver options; format v4) are kept
// separately, so the editors stay simple, and are saved together.
import 'dart:async' show scheduleMicrotask;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart'
    show EditableTextState, FocusManager, FocusNode, Key, SnackBar, Text;

import '../../error_log.dart' show ErrorReporter;
import '../../rust/api.dart';
import '../../rust/optimizer.dart';
import '../../rust/schematic.dart';
import '../datasheet/datasheet_import.dart';
import '../schematic/schematic_model.dart';
import '../workspace/sync_controller.dart';
import '../workspace/vcs_service.dart';
import 'project_edit.dart';
import '../../messages.dart';
import '../../../l10n/l10n.dart';

/// Library parts from Rust (all kinds); pickers filter by kind.
final libraryComponentsProvider = Provider<List<ComponentInfo>>(
  (ref) => listComponents(),
);

/// Text of the user library file (`user_library.json`, datasheet import); `null` while it
/// loads, when there is none, or when it is broken (its error is shown on the datasheet page).
///
/// With an active Git workspace the parts of its pinned team libraries (read-only, at their
/// tags) are joined in after the own records (`vcs_join_libraries`; an own record wins on the
/// same id).
final userLibraryJsonProvider = Provider<String?>((ref) {
  final lib = ref.watch(userLibraryProvider).value;
  final own = lib == null || lib.error != null ? null : lib.json;
  final team = [
    for (final t
        in ref.watch(teamLibrariesProvider).value ?? const <TeamLibraryEntry>[])
      ?t.library?.libraryJson,
  ];
  if (team.isEmpty) return own;
  try {
    return ref.read(vcsServiceProvider).joinLibraries(own, team);
  } catch (_) {
    return own;
  }
});

/// Every component a placement of the open project may use (`project_part_choices`): the
/// built-in library, the components embedded in the project and the user library's records.
/// Falls back to built-in plus embedded if the user library cannot be read, and to the
/// built-in library alone if the embedded components cannot be read either.
final partChoicesProvider = Provider<List<ComponentInfo>>((ref) {
  ref.watch(projectProvider.select((s) => s.project.componentsJson));
  // A built-in part that a placement uses stays listed instead of an own record of that name.
  ref.watch(
    projectProvider.select(
      (s) => s.project.parts.map((p) => p.libraryId).join('\n'),
    ),
  );
  final project = ref.read(projectProvider).project;
  final user = ref.watch(userLibraryJsonProvider);
  try {
    return projectPartChoices(project: project, userLibraryJson: user);
  } catch (_) {
    try {
      return projectPartChoices(project: project, userLibraryJson: null);
    } catch (_) {
      return ref.watch(libraryComponentsProvider);
    }
  }
});

/// Display text of where a non-built-in component comes from: “custom part” plus its
/// datasheet source, or `null` for a built-in part.
String? componentSourceText(ComponentInfo c) {
  final l = currentL10n;
  final lead = switch (c.origin) {
    ComponentOriginDto.builtin => null,
    ComponentOriginDto.project => l.projectComponentOriginProject,
    ComponentOriginDto.userLibrary => l.projectComponentOriginUserLibrary,
  };
  if (lead == null) return null;
  final d = c.datasheet;
  if (d == null) return l.projectComponentSourceExample(lead);
  final doc = d.documentNumber == null ? '' : ', ${d.documentNumber}';
  return l.projectComponentSource(
    lead,
    '${d.manufacturer}, ${d.title}$doc, ${d.revision}, ${d.page}',
  );
}

/// Magnetic core materials of the built-in library, for the inductor editor.
final magneticMaterialsProvider = Provider<List<MagneticMaterialInfo>>(
  (ref) => listMagneticMaterials(),
);

/// [p] after a save/load round trip through Rust (`project_to_json` / `project_from_json`):
/// for a buck study with L given (format v6), `i_ripple` is then the ripple the core computes
/// from L. Returns [p] unchanged if it cannot be serialised.
ProjectDto projectAsStored(ProjectDto p) {
  try {
    return projectFromJson(json: projectToJson(project: p));
  } catch (_) {
    return p;
  }
}

/// Peak-to-peak ripple in A that the core computes from the buck inductance L of [p]; `null`
/// if L is not given or the operating point is invalid.
double? buckRippleFromL(ProjectDto p) {
  if (p.study.buck?.l == null) return null;
  final r = projectAsStored(p).study.buck?.iRipple;
  return r == null || r.isNaN ? null : r;
}

/// Immutable snapshot of the workspace.
class ProjectState {
  const ProjectState({
    required this.project,
    required this.simulation,
    required this.path,
    required this.savedJson,
    required this.generation,
    required this.dirty,
    required this.validationError,
    required this.fieldErrors,
    required this.calculated,
    required this.calculation,
    this.formRevision = 0,
    this.canUndo = false,
    this.canRedo = false,
    this.readOnlyVersion,
    this.readOnlyOrigin,
  });

  /// The project as currently edited.
  final ProjectDto project;

  /// Simulation mode and solver options as currently edited.
  final SimulationDto simulation;

  /// [project] and [simulation] as one file.
  ProjectFileDto get file =>
      ProjectFileDto(project: project, simulation: simulation);

  /// File the project was loaded from or last saved to; `null` for a new project.
  final String? path;

  /// `projectFileToJson` output at the last new/open/save; the baseline for [dirty].
  final String savedJson;

  /// Bumped whenever another document is loaded, so the forms re-initialise their text.
  final int generation;

  /// `true` if the project differs from [savedJson].
  final bool dirty;

  /// Error text of `projectFileValidate`, `null` if the file is structurally valid.
  final String? validationError;

  /// Keys of input fields whose text is not a number.
  final Set<String> fieldErrors;

  /// Project file of the last "Calculate", shown in the results pane; `null` before.
  final ProjectFileDto? calculated;

  /// Counts "Calculate" presses, so the results view re-evaluates each time.
  final int calculation;

  /// Bumped by undo and redo: the form re-creates its fields, so their text shows the restored
  /// values. Unlike [generation] the document stays the same (a linked schematic editor stays
  /// linked).
  final int formRevision;

  /// Whether [ProjectController.undo] / [ProjectController.redo] have a step to apply.
  final bool canUndo;
  final bool canRedo;

  /// Display name of the released version shown read-only (the tag's version, e.g. `1.2.0`,
  /// or the tag name), or `null` for an editable project. A read-only project takes no edits
  /// ([ProjectController.editCopy] makes it an unsaved editable copy) but can be calculated.
  final String? readOnlyVersion;

  /// File of the project whose version is shown read-only, to go back to its current state.
  final String? readOnlyOrigin;

  /// Whether the project is a released version shown read-only.
  bool get readOnly => readOnlyVersion != null;

  /// Keys (`sim.cOut`, `sim.fOut`) of the empty simulation inputs that the chosen mode
  /// needs ([requiredSimulationInputs]); the fields show them as errors.
  Set<String> get missingInputs => missingSimulationInputs(file);

  /// Whether "Calculate" is enabled.
  bool get canCalculate =>
      validationError == null && fieldErrors.isEmpty && missingInputs.isEmpty;

  /// File name of [path] without directories, or `null`.
  String? get fileName => path?.split(RegExp(r'[/\\]')).last;
}

/// Field keys of the simulation inputs that a study of [topology] needs in the switching and
/// shooting modes (modes 2 and 3): the template mappings of `jouleon-io` (`evaluate.rs`,
/// `evaluate/boost.rs`, function `required`) reject an empty one ("simulation.c_out (F) is
/// required for the buck study in the switching / shooting modes"). The analytic mode needs
/// none; push-pull and full bridge take a nominal C_out when it is empty. Form bookkeeping
/// only: the values are checked by Rust.
Set<String> requiredSimulationInputs(
  Topology topology,
  SimulationModeDto mode,
) {
  if (mode == SimulationModeDto.analytic) return const {};
  return switch (topology) {
    Topology.buck ||
    Topology.halfBridge ||
    Topology.flyback ||
    Topology.boost => const {'sim.cOut'},
    Topology.b6 => const {'sim.fOut'},
    _ => const {},
  };
}

/// The keys of [requiredSimulationInputs] whose value is empty in [file].
Set<String> missingSimulationInputs(ProjectFileDto file) {
  final sim = file.simulation;
  return {
    for (final k in requiredSimulationInputs(
      file.project.study.topology,
      sim.mode,
    ))
      if ((k == 'sim.cOut' ? sim.cOut : sim.fOut) == null) k,
  };
}

final projectProvider = NotifierProvider<ProjectController, ProjectState>(
  ProjectController.new,
);

class ProjectController extends Notifier<ProjectState> {
  /// Last heat-sink resistance (K/W) seen, restored when switching back to a shared heat sink.
  double? _lastRSinkAmbient;

  @override
  ProjectState build() =>
      _loaded(projectFileNew(topology: Topology.buck), null, 0);

  /// [f] with the stored schematic of its template study laid out again from the study
  /// (`project_file_refresh_template_schematic`, Rust); a template project without a layout
  /// (yet) or with an operating point the core rejects keeps no schematic. An own-circuit
  /// project is returned unchanged.
  static ProjectFileDto withTemplateSchematic(ProjectFileDto f) {
    final s = f.project.study;
    if (s.topology == Topology.circuit) return f;
    try {
      return projectFileRefreshTemplateSchematic(file: f);
    } catch (_) {
      if (s.schematic == null) return f;
      return ProjectFileDto(
        project: f.project.copyWith(study: s.copyWith(schematic: () => null)),
        simulation: f.simulation,
      );
    }
  }

  ProjectState _loaded(ProjectFileDto file, String? path, int generation) {
    final f = withTemplateSchematic(file);
    _lastRSinkAmbient = f.project.thermal.rSinkAmbient ?? _lastRSinkAmbient;
    final json = projectFileToJson(file: f);
    _clearHistory(json);
    return ProjectState(
      project: f.project,
      simulation: f.simulation,
      path: path,
      savedJson: json,
      generation: generation,
      dirty: false,
      validationError: _validate(f),
      fieldErrors: const {},
      calculated: null,
      calculation: 0,
    );
  }

  static String? _validate(ProjectFileDto f) {
    try {
      projectFileValidate(file: f);
      return null;
    } catch (e) {
      return localizedError(e);
    }
  }

  /// Heat-sink resistance (K/W) to use when switching to a shared heat sink, if known.
  double? get lastRSinkAmbient => _lastRSinkAmbient;

  /// Replaces the workspace with a new default project of [topology].
  void newProject(Topology topology) => state = _loaded(
    projectFileNew(topology: topology),
    null,
    state.generation + 1,
  );

  /// Replaces the workspace with the new, unsaved project [f] (an app action). It counts as
  /// changed if it differs from the default project of its topology.
  void newFromFile(ProjectFileDto f) {
    final s = _loaded(f, null, state.generation + 1);
    final baseline = projectFileToJson(
      file: withTemplateSchematic(
        projectFileNew(topology: f.project.study.topology),
      ),
    );
    state = ProjectState(
      project: s.project,
      simulation: s.simulation,
      path: null,
      savedJson: baseline,
      generation: s.generation,
      dirty: s.savedJson != baseline,
      validationError: s.validationError,
      fieldErrors: const {},
      calculated: null,
      calculation: 0,
    );
  }

  /// Replaces the workspace with a new own-circuit project (format v9) holding [schematic]
  /// (default: empty) and [analysis] (default: Rust's defaults) at the ambient temperature [tAmbient] in °C
  /// (default: Rust's default), named [name] (default: the schematic title, else Rust's default name).
  /// Returns the new generation.
  int newCircuit({
    SchematicDto? schematic,
    SchematicSimDto? analysis,
    double? tAmbient,
    String? name,
  }) {
    final f = projectFileNew(topology: Topology.circuit);
    final c = f.project.study.circuit!;
    final title = schematic?.title.trim() ?? '';
    final project = f.project.copyWith(
      name: name ?? (title.isEmpty ? null : title),
      thermal: tAmbient == null
          ? null
          : f.project.thermal.withTAmbient(tAmbient),
      study: StudyDto(
        topology: Topology.circuit,
        circuit: CircuitStudyDto(
          schematic: schematic ?? c.schematic,
          analysis: analysis ?? c.analysis,
          junctionTemperature: c.junctionTemperature,
        ),
      ),
    );
    state = _loaded(
      ProjectFileDto(project: project, simulation: f.simulation),
      null,
      state.generation + 1,
    );
    // A new project is unsaved: the baseline is the empty template, so it is dirty unless it
    // is that template.
    final json = projectFileToJson(file: f);
    state = ProjectState(
      project: state.project,
      simulation: state.simulation,
      path: null,
      savedJson: json,
      generation: state.generation,
      dirty: projectFileToJson(file: state.file) != json,
      validationError: state.validationError,
      fieldErrors: const {},
      calculated: null,
      calculation: state.calculation,
    );
    return state.generation;
  }

  /// Replaces the open template project by the own-circuit project made from it
  /// (`project_file_template_to_circuit`, Rust): its stored schematic with a periodic
  /// steady-state analysis, the parts it uses and their thermal setup. The new project is
  /// unsaved. Returns the new generation, or `null` if the open project is not a template
  /// project; throws the Rust error text if the circuit cannot be made.
  int? newCircuitFromTemplate() {
    if (state.project.study.topology == Topology.circuit) return null;
    final c = projectFileTemplateToCircuit(file: state.file);
    state = _loaded(c, null, state.generation + 1);
    // A new project is unsaved: the baseline is the empty template.
    final json = projectFileToJson(
      file: projectFileNew(topology: Topology.circuit),
    );
    state = ProjectState(
      project: state.project,
      simulation: state.simulation,
      path: null,
      savedJson: json,
      generation: state.generation,
      dirty: true,
      validationError: state.validationError,
      fieldErrors: const {},
      calculated: null,
      calculation: state.calculation,
    );
    return state.generation;
  }

  /// Replaces the own-circuit study with [f] of the current one; does nothing for other
  /// topologies. [project] (default: the current project) supplies parts and thermal setup.
  void _editCircuit(
    CircuitStudyDto Function(CircuitStudyDto c) f, {
    ProjectDto? project,
  }) {
    final p = project ?? state.project;
    final c = p.study.circuit;
    if (c == null) return;
    final n = f(c);
    if (n == c && project == null) return;
    update(
      p.copyWith(
        study: StudyDto(topology: Topology.circuit, circuit: n),
      ),
    );
  }

  /// Sets the schematic of an own-circuit project; does nothing for other topologies.
  /// Part placements (and their thermal entries) that no symbol uses any more are dropped.
  /// [analysis]: new analysis settings in the same edit.
  void setCircuitSchematic(
    SchematicDto schematic, {
    SchematicSimDto? analysis,
  }) {
    final c = state.project.study.circuit;
    if (c == null) return;
    if (identical(c.schematic, schematic)) {
      if (analysis != null) setCircuitAnalysis(analysis);
      return;
    }
    final used = {
      for (final s in schematic.symbols)
        if (s.part_.isNotEmpty) s.part_,
    };
    final p = state.project;
    final cleaned = p.parts.every((x) => used.contains(x.id))
        ? p
        : p.copyWith(
            parts: [
              for (final x in p.parts)
                if (used.contains(x.id)) x,
            ],
            thermal: p.thermal.withDevices([
              for (final d in p.thermal.devices)
                if (used.contains(d.part_)) d,
            ]),
          );
    _editCircuit(
      (c) => c.copyWith(schematic: schematic, analysis: analysis),
      project: cleaned,
    );
  }

  /// Sets the analysis settings of an own-circuit project; does nothing for other
  /// topologies.
  void setCircuitAnalysis(SchematicSimDto analysis) {
    if (state.project.study.circuit?.analysis == analysis) return;
    _editCircuit((c) => c.copyWith(analysis: analysis));
  }

  /// Fixed junction temperature in °C of every library part, or `null` for the
  /// electro-thermal coupling through the thermal setup (format v10).
  void setCircuitJunctionTemperature(double? tJ) =>
      _editCircuit((c) => c.copyWith(junctionTemperature: () => tJ));

  /// The project's sweep section (format 13; 1 to 3 axes over project parameters or
  /// own-circuit symbol parameters), `null` for none.
  void setSweep(ProjectSweepDto? sweep) =>
      update(state.project.copyWith(sweep: () => sweep));

  /// Default case-to-ambient (or case-to-sink) thermal resistance in K/W of a new library
  /// part in an own circuit.
  static const double defaultCircuitRTh = 1.0;

  /// Uses library component [c] for symbol [index] of the own circuit, or the ideal element
  /// drawn in the schematic for `null`. The symbol gets a part placement named after it (and
  /// a thermal entry with [defaultCircuitRTh]); a user-library record is embedded first, as
  /// in [usePart]. Throws the Rust error text if embedding fails.
  void setCircuitSymbolPart(int index, ComponentInfo? c) {
    final circuit = state.project.study.circuit;
    if (circuit == null || index >= circuit.schematic.symbols.length) return;
    final sym = circuit.schematic.symbols[index];
    final kind = switch (sym.kind) {
      SchematicSymbolKind.mosfet => DeviceKind.mosfet,
      SchematicSymbolKind.igbt => DeviceKind.igbt,
      SchematicSymbolKind.diode => DeviceKind.diode,
      SchematicSymbolKind.thyristor => DeviceKind.thyristor,
      _ => null,
    };
    if (kind == null) return;
    var p = state.project;
    final old = sym.part_;
    String id = old;
    if (c == null) {
      id = '';
    } else {
      p = _embedded(p, [c]);
      if (id.isEmpty) {
        final taken = {for (final x in p.parts) x.id};
        final base = sym.name.isEmpty ? 'part${index + 1}' : sym.name;
        id = base;
        for (var k = 2; taken.contains(id); k++) {
          id = '$base-$k';
        }
      }
    }
    final parts = [
      for (final x in p.parts)
        if (x.id != old) x,
      if (c != null) PartDto(id: id, libraryId: c.id, kind: kind),
    ];
    final devices = [
      for (final d in p.thermal.devices)
        if (d.part_ != old || c != null) d,
      if (c != null && !p.thermal.devices.any((d) => d.part_ == id))
        ThermalDeviceDto(part_: id, rTh: defaultCircuitRTh),
    ];
    final symbols = [
      for (final (i, s) in circuit.schematic.symbols.indexed)
        i == index ? s.copyWith(part: id) : s,
    ];
    _editCircuit(
      (c) => c.copyWith(schematic: c.schematic.copyWith(symbols: symbols)),
      project: p.copyWith(
        parts: parts,
        thermal: p.thermal.withDevices(devices),
      ),
    );
  }

  /// Loads a project from `.jouleon` [json]; throws the Rust error text if it is invalid.
  void open(String json, String path) {
    state = _loaded(
      projectFileFromJson(json: json),
      path,
      state.generation + 1,
    );
    _disk = (path: path, text: json);
  }

  /// Text of the project's file when this editor last read or wrote it, `null` for a project
  /// without a file. A file that differs from it was changed by something else, e.g. a sync.
  String? get diskText => _disk?.path == state.path ? _disk?.text : null;

  ({String path, String text})? _disk;

  /// Loads a bundled example from its `.jouleon` [json] as a new, unsaved project (no path,
  /// so "Save" asks where to write it); throws the Rust error text if it is invalid.
  ///
  /// [name], if given, replaces the project name of the file (the example files are
  /// English; the German interface names the project like the example's card).
  void openExample(String json, {String? name}) {
    final f = projectFileFromJson(json: json);
    state = _loaded(
      name == null
          ? f
          : ProjectFileDto(
              project: f.project.copyWith(name: name),
              simulation: f.simulation,
            ),
      null,
      state.generation + 1,
    );
  }

  /// Loads the released version [version] (display name, see [ProjectState.readOnlyVersion]) of a project from its `.jouleon`
  /// [json] read-only: no path, no edits, "Calculate" works. Throws the Rust error text if the
  /// file is invalid. [origin] is the project's own file ([ProjectState.readOnlyOrigin]).
  void openVersion(String json, String version, {String? origin}) {
    final s = _loaded(
      projectFileFromJson(json: json),
      null,
      state.generation + 1,
    );
    state = ProjectState(
      project: s.project,
      simulation: s.simulation,
      path: null,
      savedJson: s.savedJson,
      generation: s.generation,
      dirty: false,
      validationError: s.validationError,
      fieldErrors: const {},
      calculated: null,
      calculation: 0,
      readOnlyVersion: version,
      readOnlyOrigin: origin,
    );
  }

  /// Turns a read-only version into an editable, unsaved copy (no path, so "Save" asks where
  /// to write it). Does nothing for an editable project.
  void editCopy() {
    if (!state.readOnly) return;
    state = ProjectState(
      project: state.project,
      simulation: state.simulation,
      path: null,
      savedJson: '',
      generation: state.generation + 1,
      dirty: true,
      validationError: state.validationError,
      fieldErrors: const {},
      calculated: state.calculated,
      calculation: state.calculation,
    );
  }

  /// Serialises the project for saving; throws the Rust error text if that is not possible.
  ///
  /// Embedded components that no placement uses any more are left out
  /// (`project_drop_unused_components`): they stay selectable while the project is open, but
  /// the file holds only what it uses.
  String toJson() => projectFileToJson(
    file: ProjectFileDto(
      project: projectDropUnusedComponents(project: state.project),
      simulation: state.simulation,
    ),
  );

  /// Uses component [c] for placement [partId]. A record of the user library is embedded
  /// into the project first (`project_embed_component`), so the file stays self-contained;
  /// throws the Rust error text if that fails.
  void usePart(String partId, ComponentInfo c) {
    final cur = _embedded(state.project, [c]);
    update(cur.withPartLibraryId(partId, c.id));
  }

  /// Changes the device class of placement [partId] to [kind] (a role that allows several,
  /// e.g. MOSFET or diode as the boost rectifier). The library part is kept if it has the
  /// record kind of [kind], else the first component of that kind is used.
  ///
  /// [library] is the list of choices the picker shows (`partChoicesProvider`); the controller
  /// does not read it itself, the provider depends on the project.
  void usePartKind(
    String partId,
    DeviceKind kind,
    List<ComponentInfo> library,
  ) {
    final cur = state.project;
    final part = cur.parts.where((p) => p.id == partId).firstOrNull;
    if (part == null || part.kind == kind) return;
    final options = library
        .where((c) => c.kind == libraryKindOf(kind))
        .toList();
    if (options.isEmpty) return;
    final keep = options.where((c) => c.id == part.libraryId).firstOrNull;
    update(cur.withPartKind(partId, kind, (keep ?? options.first).id));
  }

  /// "B6 from one IGBT + one diode" with components [igbt] and [diode], embedding user
  /// library records like [usePart].
  void useB6Parts(ComponentInfo igbt, ComponentInfo diode) {
    final cur = _embedded(state.project, [igbt, diode]);
    update(cur.withB6Parts(igbt.id, diode.id));
  }

  ProjectDto _embedded(ProjectDto p, List<ComponentInfo> cs) {
    for (final c in cs) {
      if (c.origin != ComponentOriginDto.userLibrary) continue;
      final json = ref.read(userLibraryJsonProvider);
      if (json == null) {
        throw currentL10n.projectUserLibraryNotLoaded;
      }
      p = projectEmbedComponent(
        project: p,
        userLibraryJson: json,
        componentId: c.id,
      );
    }
    return p;
  }

  /// Records that [json] was written to [path] (the project without unused embedded
  /// components, as [toJson] wrote it).
  void markSaved(String path, String json) {
    _json = json;
    _disk = (path: path, text: json);
    state = ProjectState(
      project: _withoutUnused(state.project),
      simulation: state.simulation,
      path: path,
      savedJson: json,
      generation: state.generation,
      dirty: false,
      validationError: state.validationError,
      fieldErrors: state.fieldErrors,
      calculated: state.calculated,
      calculation: state.calculation,
      formRevision: state.formRevision,
      canUndo: state.canUndo,
      canRedo: state.canRedo,
    );
  }

  static ProjectDto _withoutUnused(ProjectDto p) {
    try {
      return projectDropUnusedComponents(project: p);
    } catch (_) {
      return p;
    }
  }

  /// Tells the user why an edit from outside the locked form (assistant, optimizer, schematic
  /// editor, field page) had no effect on a released version.
  static void _refuseEdit() {
    final messenger = ErrorReporter.instance.messengerKey.currentState;
    if (messenger == null) return;
    scheduleMicrotask(
      () => messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            key: const Key('project.readOnly.refused'),
            content: Text(currentL10n.projectReadOnlyEdit),
          ),
        ),
    );
  }

  /// Applies an edit of the project inputs.
  void update(ProjectDto p) => _edit(p, state.simulation);

  /// Applies a whole confirmed proposal (project and simulation section), e.g. an assistant
  /// proposal after the user confirmed its diff. The file path and saved state stay, so the
  /// workspace becomes dirty. With [ownStep] it is always an undo step of its own, also while
  /// the user is typing in a text field (an app action).
  void applyFile(ProjectFileDto f, {bool ownStep = false}) =>
      _edit(f.project, f.simulation, ownStep: ownStep);

  /// Applies an edit of the simulation section.
  void updateSimulation(SimulationDto sim) => _edit(state.project, sim);

  void _edit(
    ProjectDto edited,
    SimulationDto editedSim, {
    bool ownStep = false,
  }) {
    // The stored template schematic follows the operating point, the parts and the
    // simulation inputs (c_out, f_out).
    final f = withTemplateSchematic(
      ProjectFileDto(project: edited, simulation: editedSim),
    );
    final json = _jsonOf(f);
    if (state.readOnly) {
      if (json != _json) _refuseEdit();
      return;
    }
    _record(json, ownStep: ownStep);
    _set(f, json, fieldErrors: state.fieldErrors);
  }

  // -------------------------------------------------------------------------------------------
  // Undo and redo of edits (Ctrl+Z, Ctrl+Shift+Z / Ctrl+Y of the project page)

  /// Largest number of undo steps kept.
  static const maxUndo = 200;

  /// Earlier and undone states of the project inputs and the simulation section, each with
  /// its `projectFileToJson` text (`null` if it cannot be serialised).
  final List<_Snapshot> _undo = [];
  final List<_Snapshot> _redo = [];

  /// Number of the last undo step made.
  int _steps = 0;

  /// The step that [undo] takes back now (undo and redo keep its number), `null` if none:
  /// tells an app action whether its own step is still the last one.
  int? get lastStep => _undo.lastOrNull?.step;

  _Snapshot _snapshot(int step) =>
      _Snapshot(state.project, state.simulation, _json, step);

  /// `projectFileToJson` text of the current state, to tell an edit that changes nothing.
  String? _json;

  /// The text field that made the last edit and its text then: further typing in the same
  /// field joins that undo step.
  _Typing? _lastTyping;

  void _clearHistory(String? json) {
    _undo.clear();
    _redo.clear();
    _json = json;
    _lastTyping = null;
  }

  static String? _jsonOf(ProjectFileDto f) {
    try {
      return projectFileToJson(file: f);
    } catch (_) {
      return null; // Not serialisable: compared as "changed".
    }
  }

  /// `projectFileToJson` text of the current state: tells whether the project is still as an
  /// app action left it.
  String? get currentJson => _json;

  /// Puts the current state on the undo stack before an edit to the state of [json], unless
  /// the edit changes nothing or continues the typing in one text field.
  void _record(String? json, {bool ownStep = false}) {
    if (json != null && json == _json) return;
    final typing = ownStep ? null : _Typing.current();
    final last = _lastTyping;
    final continues =
        typing != null &&
        last != null &&
        identical(typing.node, last.node) &&
        typing.text != last.text &&
        _redo.isEmpty &&
        _undo.isNotEmpty;
    _lastTyping = typing;
    if (continues) return;
    _undo.add(_snapshot(++_steps));
    if (_undo.length > maxUndo) _undo.removeAt(0);
    _redo.clear();
  }

  /// Applies [f] (already laid out by [withTemplateSchematic]) with its text [json].
  void _set(
    ProjectFileDto f,
    String? json, {
    required Set<String> fieldErrors,
    int? formRevision,
  }) {
    // A released version shown read-only takes no edits (the form does not take input either).
    if (state.readOnly) return;
    final (p, sim) = (f.project, f.simulation);
    _lastRSinkAmbient = p.thermal.rSinkAmbient ?? _lastRSinkAmbient;
    _json = json;
    state = ProjectState(
      project: p,
      simulation: sim,
      path: state.path,
      savedJson: state.savedJson,
      generation: state.generation,
      dirty: json == null || json != state.savedJson,
      validationError: _validate(f),
      fieldErrors: fieldErrors,
      calculated: state.calculated,
      calculation: state.calculation,
      formRevision: formRevision ?? state.formRevision,
      canUndo: _undo.isNotEmpty,
      canRedo: _redo.isNotEmpty,
    );
  }

  /// Re-creates the form fields with the current values, after an edit made outside them
  /// (a value applied from the L/C calculator); the edit itself is an undo step already.
  void refreshForm() => _set(
    ProjectFileDto(project: state.project, simulation: state.simulation),
    _json,
    fieldErrors: state.fieldErrors,
    formRevision: state.formRevision + 1,
  );

  /// Ctrl+Z: goes back to the state before the last edit (typing in one field is one step).
  /// The form fields are re-created with the restored values; field errors are cleared,
  /// because the text they were about is gone.
  void undo() {
    if (_undo.isEmpty) return;
    final s = _undo.removeLast();
    _redo.add(_snapshot(s.step));
    _restore(s);
  }

  /// Ctrl+Shift+Z / Ctrl+Y: applies the last undone edit again.
  void redo() {
    if (_redo.isEmpty) return;
    final s = _redo.removeLast();
    _undo.add(_snapshot(s.step));
    _restore(s);
  }

  void _restore(_Snapshot s) {
    _lastTyping = null;
    _set(
      ProjectFileDto(project: s.project, simulation: s.simulation),
      s.json,
      fieldErrors: const {},
      formRevision: state.formRevision + 1,
    );
  }

  /// Sets (or with `null` removes) the filter inductor of the study; does nothing for a
  /// topology without one ([studyHasInductor]).
  void setInductor(InductorDto? inductor) {
    final s = state.project.study;
    if (!studyHasInductor(topology: s.topology)) return;
    update(state.project.copyWith(study: s.copyWith(inductor: () => inductor)));
  }

  /// "Apply to project" of the field page: writes [ac] as F_R(f) of the inductor,
  /// adding the default inductor (`inductor_new`) if the study has none. Returns `false` (and
  /// changes nothing) if the topology has no filter inductor or for a read-only version.
  bool applyAcFactor(AcFactorDto ac) {
    final s = state.project.study;
    if (state.readOnly) {
      _refuseEdit();
      return false;
    }
    if (!studyHasInductor(topology: s.topology)) return false;
    final ind = s.inductor ?? inductorNew();
    clearFieldErrors('inductor.');
    setInductor(ind.withAcFactor(ac));
    return true;
  }

  /// Marks input field [key] as (not) holding unparsable text.
  void setFieldError(String key, bool hasError) {
    if (state.fieldErrors.contains(key) == hasError) return;
    final errors = {...state.fieldErrors};
    hasError ? errors.add(key) : errors.remove(key);
    state = ProjectState(
      project: state.project,
      simulation: state.simulation,
      path: state.path,
      savedJson: state.savedJson,
      generation: state.generation,
      dirty: state.dirty,
      validationError: state.validationError,
      fieldErrors: errors,
      calculated: state.calculated,
      calculation: state.calculation,
      formRevision: state.formRevision,
      canUndo: state.canUndo,
      canRedo: state.canRedo,
      readOnlyVersion: state.readOnlyVersion,
      readOnlyOrigin: state.readOnlyOrigin,
    );
  }

  /// Clears the field errors whose key starts with [prefix] (fields that are re-created).
  void clearFieldErrors(String prefix) {
    for (final k
        in state.fieldErrors.where((k) => k.startsWith(prefix)).toList()) {
      setFieldError(k, false);
    }
  }

  /// Hands the current project to the results pane, if it can be calculated.
  void calculate() {
    if (!state.canCalculate) return;
    state = ProjectState(
      project: state.project,
      simulation: state.simulation,
      path: state.path,
      savedJson: state.savedJson,
      generation: state.generation,
      dirty: state.dirty,
      validationError: state.validationError,
      fieldErrors: state.fieldErrors,
      calculated: state.file,
      calculation: state.calculation + 1,
      formRevision: state.formRevision,
      canUndo: state.canUndo,
      canRedo: state.canRedo,
      readOnlyVersion: state.readOnlyVersion,
      readOnlyOrigin: state.readOnlyOrigin,
    );
  }
}

/// One state of the undo history.
class _Snapshot {
  const _Snapshot(this.project, this.simulation, this.json, this.step);

  final ProjectDto project;
  final SimulationDto simulation;

  /// `projectFileToJson` of the state, `null` if it cannot be serialised.
  final String? json;

  /// Number of the edit between this state and the next one.
  final int step;
}

/// The text field that has the keyboard focus and its text, `null` if the focus is not in a
/// text field. Successive edits from one field while its text changes are one undo step.
class _Typing {
  const _Typing(this.node, this.text);

  final FocusNode node;
  final String text;

  static _Typing? current() {
    final FocusNode? node;
    try {
      node = FocusManager.instance.primaryFocus;
    } catch (_) {
      return null; // No widgets binding (a controller test without widgets).
    }
    final context = node?.context;
    if (node == null || context == null || !context.mounted) return null;
    final field = context.findAncestorStateOfType<EditableTextState>();
    if (field == null) return null;
    return _Typing(node, field.textEditingValue.text);
  }
}

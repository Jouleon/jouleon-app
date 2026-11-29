// State of the open project: the edited DTO, its file, dirty flag and validation.
//
// No physics here: validation and (de)serialisation are Rust calls (`projectFileValidate`,
// `projectFileToJson`, `projectFileFromJson`); this controller only keeps their results.
// The project inputs and the simulation section (mode, solver options; format v4) are kept
// separately, so the editors stay simple, and are saved together.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../rust/api.dart';
import 'project_edit.dart';
import '../../messages.dart';

/// Library parts from Rust (all kinds); pickers filter by kind.
final libraryComponentsProvider = Provider<List<ComponentInfo>>(
  (ref) => listComponents(),
);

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

  /// Whether "Calculate" is enabled.
  bool get canCalculate => validationError == null && fieldErrors.isEmpty;

  /// File name of [path] without directories, or `null`.
  String? get fileName => path?.split(RegExp(r'[/\\]')).last;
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

  ProjectState _loaded(ProjectFileDto f, String? path, int generation) {
    _lastRSinkAmbient = f.project.thermal.rSinkAmbient ?? _lastRSinkAmbient;
    return ProjectState(
      project: f.project,
      simulation: f.simulation,
      path: path,
      savedJson: projectFileToJson(file: f),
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
      return germanError(e);
    }
  }

  bool _differs(ProjectFileDto f) {
    try {
      return projectFileToJson(file: f) != state.savedJson;
    } catch (_) {
      return true; // Not serialisable, so certainly not the saved state.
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

  /// Loads a project from `.jouleon` [json]; throws the Rust error text if it is invalid.
  void open(String json, String path) => state = _loaded(
    projectFileFromJson(json: json),
    path,
    state.generation + 1,
  );

  /// Loads a bundled example from its `.jouleon` [json] as a new, unsaved project (no path,
  /// so "Speichern" asks where to write it); throws the Rust error text if it is invalid.
  void openExample(String json) => state = _loaded(
    projectFileFromJson(json: json),
    null,
    state.generation + 1,
  );

  /// Serialises the project for saving; throws the Rust error text if that is not possible.
  String toJson() => projectFileToJson(file: state.file);

  /// Records that [json] was written to [path].
  void markSaved(String path, String json) => state = ProjectState(
    project: state.project,
    simulation: state.simulation,
    path: path,
    savedJson: json,
    generation: state.generation,
    dirty: false,
    validationError: state.validationError,
    fieldErrors: state.fieldErrors,
    calculated: state.calculated,
    calculation: state.calculation,
  );

  /// Applies an edit of the project inputs.
  void update(ProjectDto p) => _edit(p, state.simulation);

  /// Applies an edit of the simulation section.
  void updateSimulation(SimulationDto sim) => _edit(state.project, sim);

  void _edit(ProjectDto p, SimulationDto sim) {
    _lastRSinkAmbient = p.thermal.rSinkAmbient ?? _lastRSinkAmbient;
    final f = ProjectFileDto(project: p, simulation: sim);
    state = ProjectState(
      project: p,
      simulation: sim,
      path: state.path,
      savedJson: state.savedJson,
      generation: state.generation,
      dirty: _differs(f),
      validationError: _validate(f),
      fieldErrors: state.fieldErrors,
      calculated: state.calculated,
      calculation: state.calculation,
    );
  }

  /// Sets (or with `null` removes) the inductor of a buck study; does nothing for other
  /// topologies.
  void setInductor(InductorDto? inductor) {
    final b = state.project.study.buck;
    if (b == null) return;
    update(
      state.project.copyWith(
        study: StudyDto(
          topology: Topology.buck,
          buck: b.withInductor(inductor),
        ),
      ),
    );
  }

  /// "In Projekt übernehmen" of the field page: writes [ac] as F_R(f) of the buck inductor,
  /// adding the default inductor (`inductor_new`) if the study has none. Returns `false` (and
  /// changes nothing) if the project is not a buck study.
  bool applyAcFactor(AcFactorDto ac) {
    final b = state.project.study.buck;
    if (b == null) return false;
    final ind = b.inductor ?? inductorNew();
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
    );
  }
}

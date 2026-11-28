// State of the open project: the edited DTO, its file, dirty flag and validation.
//
// No physics here: validation and (de)serialisation are Rust calls (`projectValidate`,
// `projectToJson`, `projectFromJson`); this controller only keeps their results.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../rust/api.dart';

/// Library parts from Rust (all kinds); pickers filter by kind.
final libraryComponentsProvider = Provider<List<ComponentInfo>>(
  (ref) => listComponents(),
);

/// Immutable snapshot of the workspace.
class ProjectState {
  const ProjectState({
    required this.project,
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

  /// File the project was loaded from or last saved to; `null` for a new project.
  final String? path;

  /// `projectToJson` output at the last new/open/save; the baseline for [dirty].
  final String savedJson;

  /// Bumped whenever another document is loaded, so the forms re-initialise their text.
  final int generation;

  /// `true` if the project differs from [savedJson].
  final bool dirty;

  /// Error text of `projectValidate`, `null` if the project is structurally valid.
  final String? validationError;

  /// Keys of input fields whose text is not a number.
  final Set<String> fieldErrors;

  /// Project of the last "Calculate", shown in the results pane; `null` before.
  final ProjectDto? calculated;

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
  ProjectState build() => _loaded(projectNew(topology: Topology.buck), null, 0);

  ProjectState _loaded(ProjectDto p, String? path, int generation) {
    _lastRSinkAmbient = p.thermal.rSinkAmbient ?? _lastRSinkAmbient;
    return ProjectState(
      project: p,
      path: path,
      savedJson: projectToJson(project: p),
      generation: generation,
      dirty: false,
      validationError: _validate(p),
      fieldErrors: const {},
      calculated: null,
      calculation: 0,
    );
  }

  static String? _validate(ProjectDto p) {
    try {
      projectValidate(project: p);
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  bool _differs(ProjectDto p) {
    try {
      return projectToJson(project: p) != state.savedJson;
    } catch (_) {
      return true; // Not serialisable, so certainly not the saved state.
    }
  }

  /// Heat-sink resistance (K/W) to use when switching to a shared heat sink, if known.
  double? get lastRSinkAmbient => _lastRSinkAmbient;

  /// Replaces the workspace with a new default project of [topology].
  void newProject(Topology topology) => state = _loaded(
    projectNew(topology: topology),
    null,
    state.generation + 1,
  );

  /// Loads a project from `.jouleon` [json]; throws the Rust error text if it is invalid.
  void open(String json, String path) =>
      state = _loaded(projectFromJson(json: json), path, state.generation + 1);

  /// Serialises the project for saving; throws the Rust error text if that is not possible.
  String toJson() => projectToJson(project: state.project);

  /// Records that [json] was written to [path].
  void markSaved(String path, String json) => state = ProjectState(
    project: state.project,
    path: path,
    savedJson: json,
    generation: state.generation,
    dirty: false,
    validationError: state.validationError,
    fieldErrors: state.fieldErrors,
    calculated: state.calculated,
    calculation: state.calculation,
  );

  /// Applies an edit.
  void update(ProjectDto p) {
    _lastRSinkAmbient = p.thermal.rSinkAmbient ?? _lastRSinkAmbient;
    state = ProjectState(
      project: p,
      path: state.path,
      savedJson: state.savedJson,
      generation: state.generation,
      dirty: _differs(p),
      validationError: _validate(p),
      fieldErrors: state.fieldErrors,
      calculated: state.calculated,
      calculation: state.calculation,
    );
  }

  /// Marks input field [key] as (not) holding unparsable text.
  void setFieldError(String key, bool hasError) {
    if (state.fieldErrors.contains(key) == hasError) return;
    final errors = {...state.fieldErrors};
    hasError ? errors.add(key) : errors.remove(key);
    state = ProjectState(
      project: state.project,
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
      path: state.path,
      savedJson: state.savedJson,
      generation: state.generation,
      dirty: state.dirty,
      validationError: state.validationError,
      fieldErrors: state.fieldErrors,
      calculated: state.project,
      calculation: state.calculation + 1,
    );
  }
}

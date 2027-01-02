// Link between the schematic editor and the open project (own-circuit study, format v9).
//
// A project of topology `circuit` holds a schematic and its analysis settings. The editor can
// show that schematic "linked": every edit and every change of the run settings goes straight
// into the project (so "Datei › Speichern" of the project saves it), and the editor can turn
// its current drawing into a new own-circuit project. Only data is moved here; the run is
// Rust's (`schematic_simulate`).
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../rust/api.dart';
import '../../rust/schematic.dart';
import '../../shell/app_view.dart';
import '../project/project_controller.dart';
import '../start/start_panel.dart' show ExampleProject;
import 'schematic_api.dart';
import 'schematic_controller.dart';
import 'schematic_run.dart';

/// A request to show [view]; [seq] makes every request a new value, so asking for the same view
/// twice switches twice (Riverpod drops a state equal to the previous one).
typedef NavigationRequest = ({AppView view, int seq});

/// Last request to show a view; the shell listens and opens its tab.
final navigationRequestProvider =
    NotifierProvider<NavigationRequests, NavigationRequest?>(
      NavigationRequests.new,
    );

class NavigationRequests extends Notifier<NavigationRequest?> {
  var _seq = 0;

  @override
  NavigationRequest? build() => null;

  void show(AppView view) => state = (view: view, seq: ++_seq);
}

/// Whether the editor holds unsaved changes of a drawing that is not part of a project. One that
/// was linked belongs to its project, also after that was replaced.
final unsavedDrawingProvider = Provider<bool>(
  (ref) => ref.watch(
    schematicProvider.select((s) => s.dirty && s.linkedGeneration == null),
  ),
);

/// Workspace actions that other pages call (registered by the project workspace while it
/// exists): save the project, and ask before the open project is replaced.
class ProjectActions {
  /// File › Save of the project; `true` if written.
  Future<bool> Function()? save;

  /// `true` if the open project may be replaced (clean, saved or discarded).
  Future<bool> Function()? confirmDiscard;

  /// Opens a bundled example as the project and shows the page its content belongs to
  /// (`ExampleProject.page`), e.g. from the empty optimizer page.
  Future<void> Function(ExampleProject example)? openExample;

  /// Opens the project file at a path (asks about unsaved changes): `true` if it is open,
  /// `false` if it could not be read, `null` if the user cancelled.
  Future<bool?> Function(String path)? openPath;
}

final projectActionsProvider = Provider<ProjectActions>(
  (ref) => ProjectActions(),
);

/// Whether the editor's document is the open project's own circuit: it was linked to the
/// project of the current generation and that project is an own-circuit study.
final schematicLinkedProvider = Provider<bool>((ref) {
  final linked = ref.watch(schematicProvider.select((s) => s.linkedGeneration));
  final (generation, topology) = ref.watch(
    projectProvider.select((s) => (s.generation, s.project.study.topology)),
  );
  return linked != null && linked == generation && topology == Topology.circuit;
});

/// The editor ↔ project operations (`ref.read(schematicProjectLinkProvider)`).
final schematicProjectLinkProvider = Provider<SchematicProjectLink>(
  SchematicProjectLink.new,
);

class SchematicProjectLink {
  SchematicProjectLink(this.ref);

  final Ref ref;

  /// Shows the open project's own circuit in the editor (linked) with its analysis settings,
  /// and switches to the editor. Does nothing if the project is not an own circuit.
  void editProjectCircuit() {
    if (!_loadProjectCircuit()) return;
    ref.read(navigationRequestProvider.notifier).show(AppView.schematic);
  }

  /// Links the editor to the open project's own circuit without being asked, when such a
  /// project was opened. `false` if the project has none, or if the editor holds an unsaved
  /// drawing of its own, which must not be lost.
  bool followProject() {
    final editor = ref.read(schematicProvider);
    final ownDrawing = editor.dirty && editor.linkedGeneration == null;
    if (ownDrawing && !ref.read(schematicLinkedProvider)) return false;
    return _loadProjectCircuit();
  }

  bool _loadProjectCircuit() {
    final p = ref.read(projectProvider);
    final c = p.project.study.circuit;
    if (c == null) return false;
    if (ref.read(schematicLinkedProvider)) return true;
    ref
        .read(schematicProvider.notifier)
        .load(c.schematic, linkedGeneration: p.generation);
    final run = ref.read(schematicRunProvider.notifier);
    run.set(ref.read(schematicRunProvider).withSettings(c.analysis));
    return true;
  }

  /// Replaces the open project by a new own-circuit project made of the editor's drawing and
  /// run settings, links the editor to it and switches to the project. The caller has asked
  /// about unsaved changes of the old project.
  void adoptEditorAsProject() {
    final st = ref.read(schematicProvider);
    final run = ref.read(schematicRunProvider);
    final generation = ref
        .read(projectProvider.notifier)
        .newCircuit(
          schematic: st.doc,
          analysis: run.settings,
          // The editor has a field for it only next to such a network.
          tAmbient:
              ref.read(schematicApiProvider).thermalUse(st.doc) ==
                  ThermalNetworkUse.alone
              ? run.tAmbient
              : null,
        );
    ref.read(schematicProvider.notifier).linkTo(generation);
    ref.read(navigationRequestProvider.notifier).show(AppView.project);
  }

  /// Shows the linked project's circuit and run settings in the editor after the project
  /// changed them without the editor (undo / redo on the project page): the circuit becomes
  /// an undoable edit of the editor. Does nothing when the editor is not linked or already
  /// shows them.
  void syncProjectToEditor() {
    if (!ref.read(schematicLinkedProvider)) return;
    final c = ref.read(projectProvider).project.study.circuit;
    if (c == null) return;
    final editor = ref.read(schematicProvider.notifier);
    if (!identical(ref.read(schematicProvider).doc, c.schematic)) {
      editor.commit(c.schematic);
    }
    final run = ref.read(schematicRunProvider);
    if (run.settings != c.analysis) {
      ref.read(schematicRunProvider.notifier).set(run.withSettings(c.analysis));
    }
  }

  /// Sets the analysis settings of the project's own circuit from the project page; the editor
  /// shows the same settings while it is linked.
  void setAnalysis(SchematicSimDto analysis) {
    ref.read(projectProvider.notifier).setCircuitAnalysis(analysis);
    if (!ref.read(schematicLinkedProvider)) return;
    final run = ref.read(schematicRunProvider);
    ref.read(schematicRunProvider.notifier).set(run.withSettings(analysis));
  }

  /// Writes an editor change into the linked project: the schematic [doc], the run [settings],
  /// or both as one edit. Does nothing when the editor is not linked.
  void syncEditorToProject({SchematicDto? doc, SchematicSimDto? settings}) {
    if (!ref.read(schematicLinkedProvider)) return;
    final ctl = ref.read(projectProvider.notifier);
    if (doc != null) {
      ctl.setCircuitSchematic(doc, analysis: settings);
    } else if (settings != null) {
      ctl.setCircuitAnalysis(settings);
    }
    // A released version took nothing: the editor goes back to it, so that both show the same.
    if (ref.read(projectProvider).readOnly) {
      Future.microtask(syncProjectToEditor);
    }
  }
}

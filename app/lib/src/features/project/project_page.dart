// Project workspace: File menu and shortcuts, parameter editor, results pane.
import 'dart:ui' show AppExitResponse;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../platform_android.dart';
import '../../rust/api.dart';
import 'project_controller.dart';
import 'project_edit.dart';
import 'project_form.dart';
import 'project_io.dart';
import '../start/start_panel.dart';
import '../../error_log.dart';
import '../../messages.dart';

/// Message for a project file that a newer Jouleon wrote (`project_json_is_newer_version`).
String newerVersionMessage(String path) =>
    '$path wurde mit einer neueren Jouleon-Version erstellt und kann hier nicht '
    'geöffnet werden. Bitte Jouleon aktualisieren.';

/// Builds the results view for a calculated project (hook for P2-APP-04, see `app.dart`).
typedef ResultsBuilder = Widget Function(ProjectFileDto file);

enum _Unsaved { save, discard, cancel }

const _newKey = SingleActivator(LogicalKeyboardKey.keyN, control: true);
const _openKey = SingleActivator(LogicalKeyboardKey.keyO, control: true);
const _saveKey = SingleActivator(LogicalKeyboardKey.keyS, control: true);
const _saveAsKey = SingleActivator(
  LogicalKeyboardKey.keyS,
  control: true,
  shift: true,
);

/// The start screen: create, open, edit and save a `.jouleon` project.
class ProjectWorkspace extends ConsumerStatefulWidget {
  const ProjectWorkspace({required this.resultsBuilder, super.key});

  /// Shows the results of the project last handed over by "Calculate".
  final ResultsBuilder resultsBuilder;

  @override
  ConsumerState<ProjectWorkspace> createState() => ProjectWorkspaceState();
}

class ProjectWorkspaceState extends ConsumerState<ProjectWorkspace> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // Ask before the window closes with unsaved changes (desktop).
    _lifecycle = AppLifecycleListener(
      onExitRequested: () async => await confirmDiscard()
          ? AppExitResponse.exit
          : AppExitResponse.cancel,
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  ProjectController get _ctl => ref.read(projectProvider.notifier);
  ProjectFileSystem get _fs => ref.read(projectFileSystemProvider);

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  /// `true` if the current project may be replaced: it is clean, or the user saved or
  /// discarded the changes.
  Future<bool> confirmDiscard() async {
    if (!ref.read(projectProvider).dirty) return true;
    final name = ref.read(projectProvider).project.name;
    final choice = await showDialog<_Unsaved>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('dialog.unsaved'),
        title: const Text('Ungespeicherte Änderungen'),
        content: Text('„$name“ wurde geändert. Änderungen speichern?'),
        actions: [
          TextButton(
            key: const Key('dialog.unsaved.cancel'),
            onPressed: () => Navigator.pop(context, _Unsaved.cancel),
            child: const Text('Abbrechen'),
          ),
          TextButton(
            key: const Key('dialog.unsaved.discard'),
            onPressed: () => Navigator.pop(context, _Unsaved.discard),
            child: const Text('Verwerfen'),
          ),
          FilledButton(
            key: const Key('dialog.unsaved.save'),
            onPressed: () => Navigator.pop(context, _Unsaved.save),
            child: const Text('Speichern'),
          ),
        ],
      ),
    );
    return switch (choice) {
      _Unsaved.save => save(),
      _Unsaved.discard => true,
      _Unsaved.cancel || null => false,
    };
  }

  /// File › New: asks for the topology and starts a default project.
  Future<void> newProject() async {
    if (!await confirmDiscard() || !mounted) return;
    final t = await showDialog<Topology>(
      context: context,
      builder: (context) => SimpleDialog(
        key: const Key('dialog.new'),
        title: const Text('Neues Projekt'),
        children: [
          for (final t in Topology.values)
            SimpleDialogOption(
              key: Key('dialog.new.${t.name}'),
              onPressed: () => Navigator.pop(context, t),
              child: Text(topologyLabel(t)),
            ),
        ],
      ),
    );
    if (t != null) {
      _ctl.newProject(t);
      _hideStart();
    }
  }

  void _hideStart() => ref.read(startVisibleProvider.notifier).hide();

  /// "Beispiel öffnen" of the start page: [json] becomes a new, unsaved project.
  Future<void> openExample(ExampleProject example, String json) async {
    if (!await confirmDiscard()) return;
    try {
      _ctl.openExample(json);
      _hideStart();
    } catch (e, st) {
      ErrorReporter.instance.reportFfi(e, st, 'Beispiel ${example.id}');
      _snack('Beispiel „${example.title}“ nicht geöffnet: ${germanError(e)}');
    }
  }

  /// "Berechnen" (button and Ctrl+Enter): shows the results instead of the start page.
  void calculate() {
    if (!ref.read(projectProvider).canCalculate) return;
    _hideStart();
    _ctl.calculate();
  }

  /// File › Open (or a recent file when [path] is given).
  Future<void> open([String? path]) async {
    if (!await confirmDiscard()) return;
    final fromRecent = path != null;
    path ??= await _fs.pickOpenPath();
    if (path == null) return;
    String? text;
    try {
      text = await _fs.read(path);
      _ctl.open(text, path);
      _hideStart();
      await ref.read(recentFilesProvider.notifier).add(path);
    } catch (e, st) {
      ErrorReporter.instance.reportFfi(e, st, 'Öffnen von $path');
      // A file of a newer Jouleon stays in the recent list: it opens after an update.
      if (text != null && projectJsonIsNewerVersion(json: text)) {
        _snack(newerVersionMessage(path));
        return;
      }
      if (fromRecent) await ref.read(recentFilesProvider.notifier).remove(path);
      _snack(
        'Öffnen von ${displayPath(path)} fehlgeschlagen: ${germanError(e)}',
      );
    }
  }

  /// File › Save; asks for a path if the project has none. `true` if written.
  Future<bool> save() async {
    final path = ref.read(projectProvider).path;
    return path == null ? saveAs() : _writeTo(path);
  }

  /// File › Save as. `true` if written.
  Future<bool> saveAs() async {
    final name = ref.read(projectProvider).project.name;
    final safe = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    var path = await _fs.pickSavePath(
      suggestedName: '${safe.isEmpty ? 'projekt' : safe}.$projectExtension',
    );
    if (path == null) return false;
    if (!isContentUri(path) && !path.endsWith('.$projectExtension')) {
      path = '$path.$projectExtension';
    }
    return _writeTo(path);
  }

  Future<bool> _writeTo(String path) async {
    try {
      final json = _ctl.toJson();
      await _fs.write(path, json);
      _ctl.markSaved(path, json);
      await ref.read(recentFilesProvider.notifier).add(path);
      return true;
    } catch (e, st) {
      ErrorReporter.instance.reportFfi(e, st, 'Speichern nach $path');
      _snack('Speichern fehlgeschlagen: ${germanError(e)}');
      return false;
    }
  }

  Widget _fileMenu(List<String> recent) => MenuBar(
    children: [
      SubmenuButton(
        key: const Key('menu.file'),
        menuChildren: [
          MenuItemButton(
            key: const Key('menu.new'),
            shortcut: _newKey,
            onPressed: newProject,
            child: const Text('Neu…'),
          ),
          MenuItemButton(
            key: const Key('menu.open'),
            shortcut: _openKey,
            onPressed: open,
            child: const Text('Öffnen…'),
          ),
          SubmenuButton(
            key: const Key('menu.recent'),
            menuChildren: [
              if (recent.isEmpty) const MenuItemButton(child: Text('(keine)')),
              for (final (i, p) in recent.indexed)
                MenuItemButton(
                  key: Key('menu.recent.$i'),
                  onPressed: () => open(p),
                  child: Text(displayPath(p)),
                ),
            ],
            child: const Text('Zuletzt geöffnet'),
          ),
          MenuItemButton(
            key: const Key('menu.start'),
            onPressed: ref.read(startVisibleProvider.notifier).show,
            child: const Text('Startseite (Beispiele, erste Schritte)'),
          ),
          MenuItemButton(
            key: const Key('menu.save'),
            shortcut: _saveKey,
            onPressed: save,
            child: const Text('Speichern'),
          ),
          MenuItemButton(
            key: const Key('menu.saveAs'),
            shortcut: _saveAsKey,
            onPressed: saveAs,
            child: const Text('Speichern unter…'),
          ),
        ],
        child: const Text('Datei'),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(projectProvider);
    final recent = ref.watch(recentFilesProvider).value ?? const [];
    final theme = Theme.of(context);

    // Validation message and "Calculate" stay visible; only the form scrolls.
    final editor = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (s.validationError != null)
                Card(
                  color: theme.colorScheme.errorContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      s.validationError!,
                      key: const Key('project.validation'),
                      style: TextStyle(
                        color: theme.colorScheme.onErrorContainer,
                      ),
                    ),
                  ),
                ),
              FilledButton.icon(
                key: const Key('project.calculate'),
                onPressed: s.canCalculate ? calculate : null,
                icon: const Icon(Icons.play_arrow),
                label: const Text('Berechnen (Ctrl+Enter)'),
              ),
            ],
          ),
        ),
        const Expanded(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: ProjectForm(),
          ),
        ),
      ],
    );

    final results = ref.watch(startVisibleProvider)
        ? StartPanel(onOpenExample: openExample, onNew: newProject)
        : s.calculated == null
        ? const Center(child: Text('Parameter eingeben und berechnen.'))
        : KeyedSubtree(
            // A new subtree per "Calculate", so the view evaluates again.
            key: ValueKey(s.calculation),
            child: widget.resultsBuilder(s.calculated!),
          );

    return CallbackShortcuts(
      bindings: {
        _newKey: newProject,
        _openKey: open,
        _saveKey: save,
        _saveAsKey: saveAs,
        const SingleActivator(LogicalKeyboardKey.enter, control: true):
            calculate,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          appBar: AppBar(
            title: Text(
              '${s.dirty ? '• ' : ''}${s.project.name}'
              ' — ${s.fileName ?? 'nicht gespeichert'}',
              key: const Key('project.title'),
            ),
          ),
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [_fileMenu(recent)]),
              const Divider(height: 1),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(width: 440, child: editor),
                    const VerticalDivider(width: 1),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: results,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// Project workspace: File menu and shortcuts, parameter editor, results pane.
import 'dart:async' show scheduleMicrotask, unawaited;
import 'dart:io' show Directory, File, Platform;
import 'dart:ui' show AppExitResponse;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../platform_android.dart';
import '../../rust/api.dart';
import 'project_controller.dart';
import 'project_form.dart';
import 'new_project_templates.dart';
import 'project_io.dart';
import '../schematic/schematic_api.dart';
import '../schematic/schematic_controller.dart';
import '../schematic/schematic_project.dart';
import '../settings/tab_settings.dart' show AppTab;
import '../start/start_panel.dart';
import '../workspace/sync_controller.dart';
import '../workspace/sync_status_chip.dart';
import '../workspace/vcs_service.dart';
import '../workspace/workspace_screen.dart' show reloadOpenProject;
import '../../error_log.dart';
import '../../layout.dart';
import '../../web/web_services.dart' show webDemoProvider;
import '../../messages.dart';
import '../../../l10n/l10n.dart';

/// Message for a project file that a newer Jouleon wrote (`project_json_is_newer_version`).
String newerVersionMessage(String path) =>
    currentL10n.projectNewerVersion(path);

/// Builds the results view for a calculated project (hook for P2-APP-04, see `app.dart`).
typedef ResultsBuilder = Widget Function(ProjectFileDto file);

enum _Unsaved { save, discard, cancel }

/// Choices of File › New besides the templates.
enum _NewCircuit { empty, fromEditor, fromSchematicFile, fromSpice }

const _newKey = SingleActivator(LogicalKeyboardKey.keyN, control: true);
const _openKey = SingleActivator(LogicalKeyboardKey.keyO, control: true);
const _saveKey = SingleActivator(LogicalKeyboardKey.keyS, control: true);
const _saveAsKey = SingleActivator(
  LogicalKeyboardKey.keyS,
  control: true,
  shift: true,
);
const _undoKey = SingleActivator(LogicalKeyboardKey.keyZ, control: true);
const _redoKey = SingleActivator(
  LogicalKeyboardKey.keyZ,
  control: true,
  shift: true,
);
const _redoKeyY = SingleActivator(LogicalKeyboardKey.keyY, control: true);

/// The start screen: create, open, edit and save a `.jouleon` project.
class ProjectWorkspace extends ConsumerStatefulWidget {
  const ProjectWorkspace({
    required this.resultsBuilder,
    this.appBarActions = const [],
    this.focusNode,
    this.child,
    this.editKeys = true,
    super.key,
  });

  /// Shown instead of the workspace's own page: the assistant layout, whose tabs show
  /// [ProjectInputView] and [ProjectResultsView]. The workspace then only provides the file
  /// actions ([ProjectWorkspace.of]) and their shortcuts.
  final Widget? child;

  /// Whether Ctrl+Z, Ctrl+Y and Ctrl+Enter act on the project (only with [child]: not while a
  /// tab of another page is active, where they would change the project unseen).
  final bool editKeys;

  /// The workspace around [context].
  static ProjectWorkspaceState of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_WorkspaceScope>()!.workspace;

  /// Focus of the workspace, the node under its keyboard shortcuts (Ctrl+N/O/S, Ctrl+Enter).
  /// The shell requests it when it shows the project page again, so the shortcuts work
  /// without a click into a field. `null`: a node of its own.
  final FocusNode? focusNode;

  /// Shows the results of the project last handed over by "Calculate".
  final ResultsBuilder resultsBuilder;

  /// Extra actions of the app bar (e.g. the help button on phones, where there is no rail).
  final List<Widget> appBarActions;

  @override
  ConsumerState<ProjectWorkspace> createState() => ProjectWorkspaceState();
}

class ProjectWorkspaceState extends ConsumerState<ProjectWorkspace>
    with SingleTickerProviderStateMixin {
  late final AppLifecycleListener _lifecycle;

  /// Tabs "Input" / "Results" of the narrow layout (below [expandedWidth]). The second tab
  /// shows the start page while it is visible, so it is selected first then.
  late final TabController _tabs;

  /// Where this workspace registered its save / confirm actions for other pages.
  late final ProjectActions _actions;

  /// Focus node under the shortcuts: [ProjectWorkspace.focusNode] or one of its own.
  late final FocusNode _focus =
      widget.focusNode ?? FocusNode(debugLabel: 'project workspace');

  @override
  void initState() {
    super.initState();
    _tabs = TabController(
      length: 2,
      vsync: this,
      initialIndex: ref.read(startVisibleProvider) ? 1 : 0,
    );
    // Other pages (the schematic editor) save the project and ask before replacing it.
    _actions = ref.read(projectActionsProvider)
      ..save = save
      ..confirmDiscard = confirmDiscard
      ..openExample = openBundledExample
      ..openPath = open;
    // Ask before the window closes with unsaved changes (desktop).
    _lifecycle = AppLifecycleListener(
      onExitRequested: () async => await confirmDiscard()
          ? AppExitResponse.exit
          : AppExitResponse.cancel,
    );
  }

  @override
  void dispose() {
    if (_actions.save == save) _actions.save = null;
    if (_actions.confirmDiscard == confirmDiscard) {
      _actions.confirmDiscard = null;
    }
    if (_actions.openExample == openBundledExample) {
      _actions.openExample = null;
    }
    if (_actions.openPath == open) _actions.openPath = null;
    if (widget.focusNode == null) _focus.dispose();
    _lifecycle.dispose();
    _tabs.dispose();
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
        title: Text(context.l10n.projectUnsavedTitle),
        content: Text(context.l10n.projectUnsavedMessage(name)),
        actions: [
          TextButton(
            key: const Key('dialog.unsaved.cancel'),
            onPressed: () => Navigator.pop(context, _Unsaved.cancel),
            child: Text(context.l10n.projectUnsavedCancel),
          ),
          TextButton(
            key: const Key('dialog.unsaved.discard'),
            onPressed: () => Navigator.pop(context, _Unsaved.discard),
            child: Text(context.l10n.projectUnsavedDiscard),
          ),
          FilledButton(
            key: const Key('dialog.unsaved.save'),
            onPressed: () => Navigator.pop(context, _Unsaved.save),
            child: Text(context.l10n.projectUnsavedSave),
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

  /// File › New: a template (topology with default values) or an own circuit: empty, the
  /// schematic editor's drawing, or a schematic / SPICE file.
  Future<void> newProject() async {
    if (!await confirmDiscard() || !mounted) return;
    final editorHasDrawing = ref.read(schematicProvider).doc.symbols.isNotEmpty;
    final webDemo = ref.read(webDemoProvider);
    Widget option(Object value, String key, String text, {bool on = true}) =>
        SimpleDialogOption(
          key: Key('dialog.new.$key'),
          onPressed: on ? () => Navigator.pop(context, value) : null,
          child: Text(
            text,
            style: on
                ? null
                : TextStyle(color: Theme.of(context).disabledColor),
          ),
        );
    final choice = await showDialog<Object>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('dialog.new'),
        title: Text(context.l10n.projectNewTitle),
        contentPadding: const EdgeInsets.only(top: 12, bottom: 8),
        // Three tiles per row on a desktop window, fewer on narrow screens.
        content: SizedBox(
          width: 3 * templateTileWidth + 2 * 12 + 48,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                ...newProjectTemplateOptions(context),
                _DialogHeading(context.l10n.projectNewCircuitHeading),
                // Web demo: own circuits need the schematic editor of the desktop app.
                if (webDemo)
                  option(
                    _NewCircuit.empty,
                    'circuit',
                    context.l10n.webDemoDesktopOnly,
                    on: false,
                  )
                else ...[
                  option(
                    _NewCircuit.empty,
                    'circuit',
                    context.l10n.projectNewEmptySchematic,
                  ),
                  option(
                    _NewCircuit.fromEditor,
                    'fromEditor',
                    editorHasDrawing
                        ? context.l10n.projectNewFromEditor
                        : context.l10n.projectNewFromEditorEmpty,
                    on: editorHasDrawing,
                  ),
                  option(
                    _NewCircuit.fromSchematicFile,
                    'fromSchematicFile',
                    context.l10n.projectNewFromSchematicFile,
                  ),
                  option(
                    _NewCircuit.fromSpice,
                    'fromSpice',
                    context.l10n.projectNewFromSpice,
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            key: const Key('dialog.new.cancel'),
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.projectNewCancel),
          ),
        ],
      ),
    );
    switch (choice) {
      case Topology t:
        _ctl.newProject(t);
        _hideStart();
      case _NewCircuit.empty:
        _ctl.newCircuit();
        _hideStart();
      case _NewCircuit.fromEditor:
        ref.read(schematicProjectLinkProvider).adoptEditorAsProject();
        _hideStart();
      case _NewCircuit.fromSchematicFile || _NewCircuit.fromSpice:
        await _newCircuitFromFile(choice == _NewCircuit.fromSpice);
    }
  }

  /// New own-circuit project from a schematic file or (with [spice]) a SPICE netlist; the
  /// netlist is placed automatically by Rust (`schematic_from_spice`).
  Future<void> _newCircuitFromFile(bool spice) async {
    final fs = ref.read(schematicFileSystemProvider);
    final api = ref.read(schematicApiProvider);
    final path = await fs.pickOpen(
      spice ? SchematicFileKind.spice : SchematicFileKind.schematic,
    );
    if (path == null) return;
    try {
      final text = await fs.read(path);
      final doc = spice ? api.fromSpice(text) : api.fromJson(text);
      _ctl.newCircuit(schematic: doc);
      _hideStart();
    } catch (e, st) {
      ErrorReporter.instance.reportFfi(e, st, 'circuit from $path');
      _snack(
        currentL10n.projectCircuitFileNotApplied(
          displayPath(path),
          localizedError(e),
        ),
      );
    }
  }

  void _hideStart() => ref.read(startVisibleProvider.notifier).hide();

  /// "Open an example" of the start page: [json] becomes a new, unsaved project. An example
  /// in the analytic mode is calculated at once (closed-form formulas, fast), so its results
  /// are there; one whose content is on another page ([ExampleProject.page], e.g. the
  /// optimizer) switches that page on and shows it. Longer runs are never started here.
  Future<void> openExample(ExampleProject example, String json) async {
    if (!await confirmDiscard()) return;
    try {
      // The example files are English; in German the project takes the card's title.
      _ctl.openExample(
        json,
        name: isGerman ? example.title(currentL10n) : null,
      );
      _hideStart();
    } catch (e, st) {
      ErrorReporter.instance.reportFfi(e, st, 'example ${example.id}');
      _snack(
        currentL10n.projectExampleNotOpened(
          example.title(currentL10n),
          localizedError(e),
        ),
      );
      return;
    }
    final s = ref.read(projectProvider);
    if (s.simulation.mode == SimulationModeDto.analytic && s.canCalculate) {
      _ctl.calculate();
    }
    final nav = ref.read(navigationRequestProvider.notifier);
    if (example.page == AppTab.project) {
      // With tabs the results have just come to the front; the project's tab is next to them.
      if (widget.child == null) nav.show(AppTab.project);
    } else {
      nav.open(example.page);
    }
  }

  /// Loads the bundled [example] and opens it ([openExample]); other pages call it through
  /// [ProjectActions.openExample].
  Future<void> openBundledExample(ExampleProject example) async {
    final String json;
    try {
      json = await ref.read(exampleLoaderProvider)(example);
    } catch (e, st) {
      ErrorReporter.instance.reportFfi(e, st, 'example ${example.id}');
      _snack(
        currentL10n.projectExampleNotOpened(
          example.title(currentL10n),
          localizedError(e),
        ),
      );
      return;
    }
    await openExample(example, json);
  }

  /// "Calculate" (button and Ctrl+Enter): shows the results instead of the start page.
  void calculate() {
    if (!ref.read(projectProvider).canCalculate) return;
    _hideStart();
    _ctl.calculate();
  }

  /// The button: with tabs the typing is over, so that the results may take the form's place.
  void _calculateByButton() {
    if (widget.child == null) return calculate();
    FocusManager.instance.primaryFocus?.unfocus();
    // The focus manager applies the change in a microtask of its own.
    scheduleMicrotask(() {
      if (mounted) calculate();
    });
  }

  /// Edit › Undo (Ctrl+Z): the project state before the last edit. Typing in one field is
  /// one step. The fields are re-created, so the focus goes back to the workspace (its
  /// shortcuts keep working); a linked schematic editor shows the restored circuit.
  void undo() => _history(_ctl.undo);

  /// Edit › Redo (Ctrl+Shift+Z, Ctrl+Y).
  void redo() => _history(_ctl.redo);

  void _history(void Function() step) {
    step();
    ref.read(schematicProjectLinkProvider).syncProjectToEditor();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  /// Items of the Edit menu.
  List<Widget> _editItems(ProjectState s) => [
    MenuItemButton(
      key: const Key('menu.undo'),
      shortcut: _undoKey,
      onPressed: s.canUndo ? undo : null,
      child: Text(currentL10n.projectMenuUndo),
    ),
    MenuItemButton(
      key: const Key('menu.redo'),
      shortcut: _redoKey,
      onPressed: s.canRedo ? redo : null,
      child: Text(currentL10n.projectMenuRedo),
    ),
  ];

  /// File › Open (or a recent file when [path] is given). `true` if the project is open,
  /// `false` if the file could not be read (the user was told), `null` if the user cancelled.
  Future<bool?> open([String? path]) async {
    if (!await confirmDiscard()) return null;
    final fromRecent = path != null;
    path ??= await _fs.pickOpenPath();
    if (path == null) return null;
    // Automatic sync: pull first, so the newest state of a workspace project opens.
    await ref.read(syncProvider.notifier).beforeOpen(path);
    String? text;
    try {
      text = await _fs.read(path);
      _ctl.open(text, path);
      _hideStart();
      await ref.read(recentFilesProvider.notifier).add(path);
      return true;
    } catch (e, st) {
      ErrorReporter.instance.reportFfi(e, st, 'open $path');
      // A file of a newer Jouleon stays in the recent list: it opens after an update.
      if (text != null && projectJsonIsNewerVersion(json: text)) {
        _snack(newerVersionMessage(path));
        return false;
      }
      if (fromRecent) await ref.read(recentFilesProvider.notifier).remove(path);
      _snack(
        currentL10n.projectOpenFailed(displayPath(path), localizedError(e)),
      );
      return false;
    }
  }

  /// File › Workspace projects: the projects of the Git workspace (also on Android, where
  /// the file picker cannot reach the app's workspace folder).
  Future<void> _openFromWorkspace() async {
    final root = ref.read(activeWorkspaceRootProvider);
    if (root == null) return;
    final dir = Directory('$root${Platform.pathSeparator}projects');
    final files = <String>[
      if (await dir.exists())
        await for (final e in dir.list())
          if (e is File && e.path.endsWith('.$projectExtension')) e.path,
    ]..sort();
    if (!mounted) return;
    final path = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        key: const Key('dialog.workspaceProjects'),
        title: Text(context.l10n.workspaceProjectsMenu),
        children: [
          if (files.isEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(context.l10n.workspaceProjectsEmpty),
            ),
          for (final f in files)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, f),
              child: Text(f.split(Platform.pathSeparator).last),
            ),
        ],
      ),
    );
    if (path != null) await open(path);
  }

  /// File › Save; asks for a path if the project has none. `true` if written.
  Future<bool> save() async {
    // A released version stays as it was released: saving it would overwrite the project's
    // file with the old state. "Edit as copy" first, or "Save as".
    if (ref.read(projectProvider).readOnly) {
      _snack(currentL10n.projectReadOnlySave);
      return false;
    }
    final path = ref.read(projectProvider).path;
    if (path != null) return _writeTo(path);
    // With a Git workspace a new project goes to its `projects/<slug>.jouleon`.
    final root = ref.read(activeWorkspaceRootProvider);
    if (root != null) {
      final name = ref.read(projectProvider).project.name;
      final target = ref.read(vcsServiceProvider).projectPath(root, name, null);
      try {
        await File(target).parent.create(recursive: true);
      } catch (_) {
        // _writeTo reports the failed write.
      }
      return _writeTo(target);
    }
    return saveAs();
  }

  /// File › Save as. `true` if written.
  Future<bool> saveAs() async {
    final name = ref.read(projectProvider).project.name;
    final safe = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    var path = await _fs.pickSavePath(
      suggestedName:
          '${safe.isEmpty ? currentL10n.projectDefaultFileName : safe}.$projectExtension',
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
      // A workspace file: commit (automatic mode) and push a few seconds later.
      unawaited(ref.read(syncProvider.notifier).afterSave(path));
      return true;
    } catch (e, st) {
      ErrorReporter.instance.reportFfi(e, st, 'save to $path');
      _snack(currentL10n.projectSaveFailed(localizedError(e)));
      return false;
    }
  }

  /// Items of the File menu (menu bar on wide screens, overflow menu on narrow ones).
  List<Widget> _fileItems(List<String> recent) => [
    MenuItemButton(
      key: const Key('menu.new'),
      shortcut: _newKey,
      onPressed: newProject,
      child: Text(currentL10n.projectMenuNew),
    ),
    MenuItemButton(
      key: const Key('menu.open'),
      shortcut: _openKey,
      onPressed: open,
      child: Text(currentL10n.projectMenuOpen),
    ),
    SubmenuButton(
      key: const Key('menu.recent'),
      menuChildren: [
        if (recent.isEmpty)
          MenuItemButton(child: Text(currentL10n.projectMenuRecentEmpty)),
        for (final (i, p) in recent.indexed)
          MenuItemButton(
            key: Key('menu.recent.$i'),
            onPressed: () => open(p),
            child: Text(displayPath(p)),
          ),
      ],
      child: Text(currentL10n.projectMenuRecent),
    ),
    if (ref.read(activeWorkspaceRootProvider) != null)
      MenuItemButton(
        key: const Key('menu.workspaceProjects'),
        onPressed: _openFromWorkspace,
        child: Text(currentL10n.workspaceProjectsMenu),
      ),
    MenuItemButton(
      key: const Key('menu.start'),
      onPressed: ref.read(startVisibleProvider.notifier).show,
      child: Text(currentL10n.projectMenuStart),
    ),
    MenuItemButton(
      key: const Key('menu.save'),
      shortcut: _saveKey,
      onPressed: save,
      child: Text(currentL10n.projectMenuSave),
    ),
    MenuItemButton(
      key: const Key('menu.saveAs'),
      shortcut: _saveAsKey,
      onPressed: saveAs,
      child: Text(currentL10n.projectMenuSaveAs),
    ),
  ];

  Widget _fileMenu(List<String> recent, ProjectState s) => MenuBar(
    children: [
      SubmenuButton(
        key: const Key('menu.file'),
        menuChildren: _fileItems(recent),
        child: Text(currentL10n.projectMenuFile),
      ),
      SubmenuButton(
        key: const Key('menu.edit'),
        menuChildren: _editItems(s),
        child: Text(currentL10n.projectMenuEdit),
      ),
    ],
  );

  /// The File menu (with undo and redo) as an app-bar button (narrow screens, no room for a
  /// menu bar).
  Widget _fileMenuButton(List<String> recent, ProjectState s) => MenuAnchor(
    menuChildren: [
      ..._fileItems(recent),
      const Divider(height: 1),
      ..._editItems(s),
    ],
    builder: (context, controller, _) => IconButton(
      key: const Key('menu.file'),
      tooltip: currentL10n.projectMenuFile,
      icon: const Icon(Icons.folder_outlined),
      onPressed: () =>
          controller.isOpen ? controller.close() : controller.open(),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(projectProvider);
    final recent = ref.watch(recentFilesProvider).value ?? const [];
    // A sync (pull, merge, branch switch) moved the workspace: show the file's new state.
    ref.listen(syncProvider.select((s) => s.status?.head), (prev, next) {
      if (prev != null && prev != next) reloadOpenProject(ref);
    });
    final child = widget.child;
    if (child != null) {
      return _shortcuts(
        _WorkspaceScope(workspace: this, child: child),
        editKeys: widget.editKeys,
      );
    }

    final editor = _ProjectInput(this);
    final results = _ProjectOutput(this, startPage: true);

    // Below the desktop width input and results share the screen as tabs: Calculate shows
    // the results, starting a project (new, open, example) shows the input.
    final wide = isExpanded(context);
    final compact = isCompact(context);
    if (!wide) {
      ref.listen(projectProvider.select((s) => s.calculation), (_, _) {
        _tabs.index = 1;
      });
      ref.listen(startVisibleProvider, (_, visible) {
        _tabs.index = visible ? 1 : 0;
      });
    }

    final Widget body;
    if (wide) {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [_fileMenu(recent, s)]),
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
      );
    } else {
      body = TabBarView(
        controller: _tabs,
        children: [
          // Both tabs stay alive: switching back must not run the evaluation again.
          _KeepAlive(child: editor),
          _KeepAlive(
            child: Padding(
              padding: EdgeInsets.all(compact ? 8 : 16),
              child: results,
            ),
          ),
        ],
      );
    }

    return _shortcuts(
      Scaffold(
        appBar: AppBar(
          title: Text(
            context.l10n.projectTitleLine(
              s.dirty ? '• ' : '',
              s.project.name,
              s.readOnlyVersion == null
                  ? s.fileName ?? context.l10n.projectTitleUnsaved
                  : context.l10n.workspaceVersionReadOnly(s.readOnlyVersion!),
            ),
            key: const Key('project.title'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            const SyncStatusChip(),
            if (!wide) _fileMenuButton(recent, s),
            ...widget.appBarActions,
          ],
          bottom: wide
              ? null
              : TabBar(
                  key: const Key('project.tabs'),
                  controller: _tabs,
                  tabs: [
                    Tab(
                      key: const Key('project.tab.input'),
                      text: context.l10n.projectTabInput,
                    ),
                    Tab(
                      key: const Key('project.tab.results'),
                      text: ref.watch(startVisibleProvider)
                          ? context.l10n.projectTabStart
                          : context.l10n.projectTabResults,
                    ),
                  ],
                ),
        ),
        body: body,
      ),
    );
  }

  /// [child] under the file shortcuts and, with [editKeys], those that change or calculate
  /// the project.
  Widget _shortcuts(Widget child, {bool editKeys = true}) => CallbackShortcuts(
    bindings: {
      _newKey: newProject,
      _openKey: open,
      _saveKey: save,
      _saveAsKey: saveAs,
      if (editKeys) ...{
        _undoKey: undo,
        _redoKey: redo,
        _redoKeyY: redo,
        const SingleActivator(LogicalKeyboardKey.enter, control: true):
            calculate,
      },
    },
    child: Listener(
      onPointerUp: (_) => _refocusAfterTap(),
      child: Focus(focusNode: _focus, autofocus: true, child: child),
    ),
  );

  /// The File and Edit menus as one button, for the header of the assistant layout.
  Widget fileMenuButton() => _fileMenuButton(
    ref.read(recentFilesProvider).value ?? const [],
    ref.read(projectProvider),
  );

  /// Takes the keyboard focus back after a click on an empty part of the page.
  ///
  /// A click outside a text field removes the focus from the field and leaves
  /// it on the enclosing scope, above [_focus], so Ctrl+Z, Ctrl+Enter and the
  /// file shortcuts would stop working until the user clicks into a field.
  void _refocusAfterTap() {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // With tabs: a page that takes the focus back itself (the schematic canvas) comes first.
      if (widget.child != null) await null;
      if (!mounted || _focus.hasFocus) return;
      if (ModalRoute.of(context)?.isCurrent == false) return;
      final primary = FocusManager.instance.primaryFocus;
      if (primary == null || primary is FocusScopeNode) _focus.requestFocus();
    });
  }
}

/// Hands the workspace to the views of the assistant layout below it.
class _WorkspaceScope extends InheritedWidget {
  const _WorkspaceScope({required this.workspace, required super.child});

  final ProjectWorkspaceState workspace;

  @override
  bool updateShouldNotify(_WorkspaceScope old) => old.workspace != workspace;
}

/// The project's inputs as a view of its own (tab "Project" of the assistant layout).
class ProjectInputView extends StatelessWidget {
  const ProjectInputView({super.key});

  @override
  Widget build(BuildContext context) =>
      _ProjectInput(ProjectWorkspace.of(context));
}

/// The results of the last "Calculate" as a view of its own (tab "Results" of the assistant
/// layout).
class ProjectResultsView extends StatelessWidget {
  const ProjectResultsView({super.key});

  @override
  Widget build(BuildContext context) =>
      _ProjectOutput(ProjectWorkspace.of(context), startPage: false);
}

/// Input half of the project page: messages, "Calculate" and the form.
class _ProjectInput extends ConsumerWidget {
  const _ProjectInput(this.ws);

  final ProjectWorkspaceState ws;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(projectProvider);
    final theme = Theme.of(context);
    // Validation message and "Calculate" stay visible; only the form scrolls.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (s.readOnly)
                Card(
                  key: const Key('project.readOnly'),
                  color: theme.colorScheme.secondaryContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          context.l10n.projectReadOnlyHint(s.readOnlyVersion!),
                          style: TextStyle(
                            color: theme.colorScheme.onSecondaryContainer,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          alignment: WrapAlignment.end,
                          spacing: 8,
                          children: [
                            if (s.readOnlyOrigin != null)
                              TextButton.icon(
                                key: const Key('project.readOnly.back'),
                                onPressed: () => ws.open(s.readOnlyOrigin),
                                icon: const Icon(Icons.arrow_back),
                                label: Text(context.l10n.projectReadOnlyBack),
                              ),
                            TextButton.icon(
                              key: const Key('project.editCopy'),
                              onPressed: ws._ctl.editCopy,
                              icon: const Icon(Icons.edit_outlined),
                              label: Text(context.l10n.projectReadOnlyEditCopy),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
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
              if (s.validationError == null && s.missingInputs.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    context.l10n.projectMissingInputsHint,
                    key: const Key('project.missingInputs'),
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
              FilledButton.icon(
                key: const Key('project.calculate'),
                onPressed: s.canCalculate ? ws._calculateByButton : null,
                icon: const Icon(Icons.play_arrow),
                // Phones have no keyboard shortcut to mention.
                label: Text(
                  isCompact(context)
                      ? context.l10n.projectCalculateButton
                      : context.l10n.projectCalculateButtonShortcut,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            // A released version takes no input; the form still scrolls (the scroll view
            // above the absorbing subtree gets the drags) and "Calculate" works.
            child: ExcludeFocus(
              excluding: s.readOnly,
              child: AbsorbPointer(
                key: const Key('project.form.lock'),
                absorbing: s.readOnly,
                child: const ProjectForm(),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Results half of the project page; with [startPage] it shows the start page while that is
/// visible.
class _ProjectOutput extends ConsumerWidget {
  const _ProjectOutput(this.ws, {required this.startPage});

  final ProjectWorkspaceState ws;
  final bool startPage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(projectProvider);
    if (startPage && ref.watch(startVisibleProvider)) {
      return StartPanel(onOpenExample: ws.openExample, onNew: ws.newProject);
    }
    if (s.calculated == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            context.l10n.projectResultsEmpty,
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    return KeyedSubtree(
      // A new subtree per "Calculate", so the view evaluates again.
      key: ValueKey(s.calculation),
      child: ws.widget.resultsBuilder(s.calculated!),
    );
  }
}

/// Keeps a tab of the narrow project layout alive while the other tab is shown.
class _KeepAlive extends StatefulWidget {
  const _KeepAlive({required this.child});

  final Widget child;

  @override
  State<_KeepAlive> createState() => _KeepAliveState();
}

class _KeepAliveState extends State<_KeepAlive>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

/// Section heading inside the File › New dialog.
class _DialogHeading extends StatelessWidget {
  const _DialogHeading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 12, 24, 4),
    child: Text(text, style: Theme.of(context).textTheme.labelLarge),
  );
}

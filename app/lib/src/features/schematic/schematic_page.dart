// "Schematic" page: graphical schematic editor on the netlist / MNA model of the Rust core.
//
// Desktop: toolbar, symbol palette, canvas, property panel with the checks from Rust, and the
// simulation panel. Narrower windows (Android, mobile) get the touch layout: a scrolling tool
// row, a strip of symbols, the canvas (tap, drag, pinch) and switchable views for the
// properties and the simulation. The
// document format, pins, checks, SPICE conversion and the simulation are Rust's
// (jouleon-ffi `schematic`); this page edits and presents.
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../error_log.dart';
import '../../layout.dart';
import '../../messages.dart';
import '../../rust/schematic.dart';
import '../../rust/sketch.dart';
import '../../shell/app_view.dart';
import '../../units.dart';
import '../project/project_controller.dart';
import '../sketch/sketch_page.dart';
import '../sketch/sketch_panels.dart' show TemplateMatchCards;
import 'characteristic_section.dart';
import 'schematic_api.dart';
import 'schematic_canvas.dart';
import 'schematic_controller.dart';
import 'schematic_fields.dart';
import 'schematic_model.dart';
import 'schematic_preview.dart';
import 'schematic_project.dart';
import 'schematic_run.dart';
import 'schematic_texts.dart';
import 'template_schematic_view.dart';

/// Asks whether the unsaved drawing of the editor may be lost; `true` if so.
Future<bool> confirmDiscardDrawing(BuildContext context) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      key: const Key('schematic.unsaved'),
      title: Text(c.l10n.schematicUnsavedTitle),
      content: Text(c.l10n.schematicUnsavedMessage),
      actions: [
        TextButton(
          key: const Key('schematic.unsaved.cancel'),
          onPressed: () => Navigator.pop(c, false),
          child: Text(c.l10n.schematicUnsavedCancel),
        ),
        FilledButton(
          key: const Key('schematic.unsaved.discard'),
          onPressed: () => Navigator.pop(c, true),
          child: Text(c.l10n.schematicUnsavedDiscard),
        ),
      ],
    ),
  );
  return ok ?? false;
}

class SchematicPage extends ConsumerStatefulWidget {
  const SchematicPage({super.key});

  @override
  ConsumerState<SchematicPage> createState() => SchematicPageState();
}

class SchematicPageState extends ConsumerState<SchematicPage> {
  final canvasKey = GlobalKey<SchematicCanvasState>();

  SchematicController get _ctl => ref.read(schematicProvider.notifier);
  SchematicApi get _api => ref.read(schematicApiProvider);
  SchematicFileSystem get _fs => ref.read(schematicFileSystemProvider);

  void _error(Object e, StackTrace st, String where) {
    ErrorReporter.instance.reportFfi(e, st, where);
    _ctl.setMessage(localizedError(e));
  }

  Future<bool> _confirmDiscard() async {
    // A linked document lives in the project; replacing it here loses nothing.
    if (ref.read(schematicLinkedProvider)) return true;
    if (!ref.read(schematicProvider).dirty) return true;
    return confirmDiscardDrawing(context);
  }

  Future<void> newDocument() async {
    if (!await _confirmDiscard()) return;
    _ctl.newDocument();
    canvasKey.currentState?.focusSoon();
  }

  Future<void> open() async {
    if (!await _confirmDiscard()) return;
    final path = await _fs.pickOpen(SchematicFileKind.schematic);
    if (path == null) return;
    try {
      final d = _api.fromJson(await _fs.read(path));
      _ctl.load(d, path: path);
      _fitSoon();
      canvasKey.currentState?.focusSoon();
    } catch (e, st) {
      _error(e, st, 'open schematic');
    }
  }

  Future<void> save({bool saveAs = false}) async {
    // Linked: the schematic is part of the project, so "Save" saves the project.
    if (!saveAs && ref.read(schematicLinkedProvider)) {
      final saveProject = ref.read(projectActionsProvider).save;
      if (saveProject != null && await saveProject()) {
        _ctl.setMessage(
          currentL10n.schematicProjectSaved(
            ref.read(projectProvider).fileName ?? '',
          ),
        );
      }
      return;
    }
    final st = ref.read(schematicProvider);
    var path = st.path;
    if (saveAs || path == null) {
      final name = st.doc.title.trim().isEmpty
          ? context.l10n.schematicDefaultFileName
          : st.doc.title.trim();
      path = await _fs.pickSave(
        SchematicFileKind.schematic,
        suggestedName: '$name.${schematicFileExtension()}',
      );
      if (path == null) return;
    }
    try {
      await _fs.write(path, _api.toJson(st.doc));
      _ctl.markSaved(path);
      _ctl.setMessage(currentL10n.schematicSaved(path));
    } catch (e, st) {
      _error(e, st, 'save schematic');
    }
  }

  /// "Use as project": the drawing and the run settings become a new own-circuit
  /// project (after asking about unsaved changes of the open project); the editor stays
  /// linked to it. If the editor already shows the project's circuit, only switches there.
  Future<void> toProject() async {
    final link = ref.read(schematicProjectLinkProvider);
    if (ref.read(schematicLinkedProvider)) {
      ref.read(navigationRequestProvider.notifier).show(AppView.project);
      return;
    }
    final confirm = ref.read(projectActionsProvider).confirmDiscard;
    if (confirm != null && !await confirm()) return;
    link.adoptEditorAsProject();
  }

  Future<void> importSpice() async {
    if (!await _confirmDiscard()) return;
    final path = await _fs.pickOpen(SchematicFileKind.spice);
    if (path == null) return;
    try {
      final d = _api.fromSpice(await _fs.read(path));
      _ctl.load(d, dirty: true);
      _ctl.setMessage(currentL10n.schematicSpiceImported);
      _fitSoon();
      canvasKey.currentState?.focusSoon();
    } catch (e, st) {
      _error(e, st, 'import SPICE');
    }
  }

  /// Opens the import of a photo of a hand-drawn circuit; its schematic replaces the drawing.
  Future<void> importSketch() => openSketchImport(
    context,
    onSchematic: (d) async {
      if (!await _confirmDiscard()) return false;
      _ctl.load(d, dirty: true);
      _fitSoon();
      canvasKey.currentState?.focusSoon();
      return true;
    },
  );

  /// Compares the circuit with the converter templates and offers a project of a match.
  Future<void> recogniseConverter() async {
    final List<TemplateMatchDto> matches;
    try {
      matches = schematicTemplates(schematic: ref.read(schematicProvider).doc);
    } catch (e, st) {
      _error(e, st, 'recognise converter');
      return;
    }
    final match = await showDialog<TemplateMatchDto>(
      context: context,
      builder: (c) => AlertDialog(
        key: const Key('schematic.recognised'),
        content: SizedBox(
          width: 420,
          child: matches.isEmpty
              ? Text(c.l10n.sketchTemplateNone)
              : SingleChildScrollView(
                  child: TemplateMatchCards(
                    matches: matches,
                    onOpen: (m) => Navigator.pop(c, m),
                  ),
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: Text(c.l10n.sketchClose),
          ),
        ],
      ),
    );
    if (match != null && mounted) await openTemplateMatch(ref, match);
  }

  Future<void> exportSpice() async {
    final st = ref.read(schematicProvider);
    final String text;
    try {
      text = _api.toSpice(st.doc);
    } catch (e, s) {
      _error(e, s, 'export SPICE');
      return;
    }
    final name = st.doc.title.trim().isEmpty
        ? context.l10n.schematicDefaultFileName
        : st.doc.title.trim();
    final path = await _fs.pickSave(
      SchematicFileKind.spice,
      suggestedName: '$name.cir',
    );
    if (path == null) return;
    try {
      await _fs.write(path, text);
      _ctl.setMessage(currentL10n.schematicSpiceExported(path));
    } catch (e, s) {
      _error(e, s, 'export SPICE');
    }
  }

  void _fitSoon() => WidgetsBinding.instance.addPostFrameCallback((_) {
    final c = canvasKey.currentState;
    final size = c?.context.size;
    if (c != null && size != null) c.fit(size);
  });

  /// File and run shortcuts of the canvas.
  bool _onKey(KeyEvent e) {
    final hw = HardwareKeyboard.instance;
    final ctrl = hw.isControlPressed || hw.isMetaPressed;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.f5) {
      simulateSchematic(ref);
      return true;
    }
    if (!ctrl) return false;
    if (k == LogicalKeyboardKey.keyN) {
      newDocument();
    } else if (k == LogicalKeyboardKey.keyO) {
      open();
    } else if (k == LogicalKeyboardKey.keyS) {
      save(saveAs: hw.isShiftPressed);
    } else {
      return false;
    }
    return true;
  }

  /// The free editor is shown although the open project is a template project.
  bool _freeEditor = false;

  @override
  Widget build(BuildContext context) {
    // A template project shows its stored schematic read-only (the editor stays reachable).
    final template = ref.watch(templateSchematicProvider);
    if (template != null && !_freeEditor) {
      return TemplateSchematicView(
        schematic: template,
        onOpenFreeEditor: () => setState(() => _freeEditor = true),
      );
    }
    final expanded = isExpanded(context);
    final st = ref.watch(schematicProvider);
    final large = ref.watch(schematicResultsLargeProvider);
    final linked = ref.watch(schematicLinkedProvider);
    // Linked: every edit and every run setting goes straight into the project.
    final link = ref.read(schematicProjectLinkProvider);
    ref.listen(
      schematicProvider.select((s) => s.doc),
      (_, doc) => link.syncEditorToProject(doc: doc),
    );
    ref.listen(
      schematicRunProvider.select((s) => s.settings),
      (_, settings) => link.syncEditorToProject(settings: settings),
    );
    // A finished run enlarges the results (unless the user set the split).
    ref.listen(schematicRunProvider.select((s) => s.phase), (prev, next) {
      if (next == SchematicRunPhase.done && prev != SchematicRunPhase.done) {
        ref.read(schematicResultsLargeProvider.notifier).enlargeAfterRun();
      }
    });
    if (!expanded) {
      return _refocusOnTap(_touchLayout(context, st, linked, template != null));
    }
    return _refocusOnTap(
      Scaffold(
        body: Column(
          children: [
            _toolbar(context, st, linked),
            const Divider(height: 1),
            if (linked) _linkedBanner(context),
            if (template != null) _templateBanner(context),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Wide enough for the symbol picture, the longest word of a symbol name
                  // ("Spannungsgesteuerte") and the shortcut key.
                  SizedBox(width: 272, child: _palette(st)),
                  const VerticalDivider(width: 1),
                  Expanded(
                    child: Column(
                      children: [
                        Expanded(
                          flex: large ? 1 : 3,
                          child: SchematicCanvas(
                            key: canvasKey,
                            onKey: _onKey,
                            onContextMenu: _showContextMenu,
                          ),
                        ),
                        const Divider(height: 1),
                        Expanded(
                          flex: large ? 4 : 2,
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.all(12),
                            child: const SchematicRunPanel(),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const VerticalDivider(width: 1),
                  SizedBox(
                    width: 300,
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(12),
                      child: SchematicProperties(onSelectSymbol: (_) {}),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            _status(context, st),
          ],
        ),
      ),
    );
  }

  /// A click on an empty area of the editor (outside a text field) drops the focus of a
  /// property field and leaves it on the enclosing scope: give it back to the canvas, so
  /// the part keys and Ctrl+Z keep working (as the project page does, #345, #347).
  Widget _refocusOnTap(Widget child) => Listener(
    onPointerUp: (_) => canvasKey.currentState?.focusSoon(onlyIfLost: true),
    child: child,
  );

  /// Which part of the touch layout fills the screen below the tool row.
  _TouchView _view = _TouchView.plan;

  /// Narrow windows (Android): tool row, symbol strip and canvas, or the properties, or the
  /// simulation, switched with the bar at the bottom.
  Widget _touchLayout(
    BuildContext context,
    SchematicState st,
    bool linked,
    bool templateProject,
  ) {
    final body = switch (_view) {
      _TouchView.plan => Column(
        children: [
          SizedBox(height: 48, child: _palette(st, horizontal: true)),
          const Divider(height: 1),
          Expanded(
            child: SchematicCanvas(
              key: canvasKey,
              onKey: _onKey,
              onContextMenu: _showContextMenu,
            ),
          ),
        ],
      ),
      _TouchView.properties => SingleChildScrollView(
        key: const Key('schematic.touch.properties'),
        padding: const EdgeInsets.all(12),
        child: SchematicProperties(
          onSelectSymbol: (_) => setState(() => _view = _TouchView.plan),
        ),
      ),
      _TouchView.run => const SingleChildScrollView(
        key: Key('schematic.touch.run'),
        padding: EdgeInsets.all(12),
        child: SchematicRunPanel(),
      ),
    };
    return Scaffold(
      body: Column(
        children: [
          _toolbar(context, st, linked, touch: true),
          const Divider(height: 1),
          if (linked) _linkedBanner(context),
          if (templateProject) _templateBanner(context),
          Expanded(child: body),
          const Divider(height: 1),
          _status(context, st),
          SegmentedButton<_TouchView>(
            key: const Key('schematic.touch.view'),
            showSelectedIcon: false,
            segments: [
              ButtonSegment(
                value: _TouchView.plan,
                icon: const Icon(Icons.schema_outlined),
                label: Text(context.l10n.schematicTouchPlan),
              ),
              ButtonSegment(
                value: _TouchView.properties,
                icon: const Icon(Icons.tune),
                label: Text(context.l10n.schematicTouchProperties),
              ),
              ButtonSegment(
                value: _TouchView.run,
                icon: const Icon(Icons.play_arrow),
                label: Text(context.l10n.schematicTouchSimulation),
              ),
            ],
            selected: {_view},
            onSelectionChanged: (v) => setState(() => _view = v.single),
          ),
          const SizedBox(height: 4),
        ],
      ),
    );
  }

  /// Shown in the free editor while a template project is open: back to its stored schematic.
  Widget _templateBanner(BuildContext context) {
    final l10n = context.l10n;
    return Container(
      key: const Key('schematic.templateBanner'),
      width: double.infinity,
      color: Theme.of(context).colorScheme.secondaryContainer,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          key: const Key('schematic.template.back'),
          onPressed: () => setState(() => _freeEditor = false),
          icon: const Icon(Icons.arrow_back),
          label: Text(l10n.schematicTemplateBackButton),
        ),
      ),
    );
  }

  Widget _linkedBanner(BuildContext context) {
    final name = ref.watch(projectProvider.select((s) => s.project.name));
    final dirty = ref.watch(projectProvider.select((s) => s.dirty));
    return Container(
      key: const Key('schematic.linked'),
      width: double.infinity,
      color: Theme.of(context).colorScheme.secondaryContainer,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Wrap(
        spacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            context.l10n.schematicLinkedBanner(
              name,
              dirty ? context.l10n.schematicLinkedUnsaved : '',
            ),
          ),
          TextButton.icon(
            key: const Key('schematic.goProject'),
            onPressed: () => ref
                .read(navigationRequestProvider.notifier)
                .show(AppView.project),
            icon: const Icon(Icons.arrow_back),
            label: Text(context.l10n.schematicGoProjectButton),
          ),
        ],
      ),
    );
  }

  /// Items of the File menu: documents, SPICE and the project.
  List<Widget> _fileItems(BuildContext context, bool linked) {
    final l10n = context.l10n;
    MenuItemButton item(
      String key,
      IconData icon,
      String label,
      VoidCallback on, {
      SingleActivator? shortcut,
    }) => MenuItemButton(
      key: Key('schematic.$key'),
      leadingIcon: Icon(icon),
      shortcut: shortcut,
      onPressed: on,
      child: Text(label),
    );
    return [
      item(
        'new',
        Icons.note_add_outlined,
        l10n.schematicMenuNew,
        newDocument,
        shortcut: const SingleActivator(LogicalKeyboardKey.keyN, control: true),
      ),
      item(
        'open',
        Icons.folder_open,
        l10n.schematicMenuOpen,
        open,
        shortcut: const SingleActivator(LogicalKeyboardKey.keyO, control: true),
      ),
      item(
        'save',
        Icons.save_outlined,
        linked ? l10n.schematicMenuSaveProject : l10n.schematicMenuSave,
        () => save(),
        shortcut: const SingleActivator(LogicalKeyboardKey.keyS, control: true),
      ),
      item(
        'saveAs',
        Icons.save_as_outlined,
        linked ? l10n.schematicMenuSaveAsFile : l10n.schematicMenuSaveAs,
        () => save(saveAs: true),
        shortcut: const SingleActivator(
          LogicalKeyboardKey.keyS,
          control: true,
          shift: true,
        ),
      ),
      const Divider(height: 1),
      item(
        'importSpice',
        Icons.input,
        l10n.schematicToolbarImportSpice,
        importSpice,
      ),
      item(
        'importSketch',
        Icons.draw_outlined,
        l10n.schematicToolbarImportSketch,
        importSketch,
      ),
      item(
        'exportSpice',
        Icons.output,
        l10n.schematicToolbarExportSpice,
        exportSpice,
      ),
      const Divider(height: 1),
      item(
        'recognise',
        Icons.troubleshoot_outlined,
        l10n.schematicMenuRecognise,
        recogniseConverter,
      ),
      if (!linked) ...[
        const Divider(height: 1),
        item(
          'toProject',
          Icons.drive_file_move_outline,
          l10n.schematicToolbarToProject,
          toProject,
        ),
      ],
    ];
  }

  /// The selection actions of the toolbar and the context menu: label, icon, action (`null`
  /// while it cannot act) and widget key suffix.
  List<({String key, IconData icon, String label, VoidCallback? on})>
  _selectionActions(BuildContext context, SchematicState st) {
    final l10n = context.l10n;
    final sel = !st.selection.isEmpty;
    final placing = st.tool == SchematicTool.place;
    return [
      (
        key: 'rotate',
        icon: Icons.rotate_right,
        label: l10n.schematicToolbarRotate,
        on: sel || placing ? _ctl.rotate : null,
      ),
      (
        key: 'mirror',
        icon: Icons.flip,
        label: l10n.schematicToolbarMirror,
        on: sel || placing ? _ctl.mirror : null,
      ),
      (
        key: 'delete',
        icon: Icons.delete_outline,
        label: l10n.schematicToolbarDelete,
        on: sel ? _ctl.deleteSelection : null,
      ),
      (
        key: 'cut',
        icon: Icons.content_cut,
        label: l10n.schematicToolbarCut,
        on: sel ? _ctl.cut : null,
      ),
      (
        key: 'copy',
        icon: Icons.copy,
        label: l10n.schematicToolbarCopy,
        on: sel ? _ctl.copy : null,
      ),
      // Nothing to paste before something was copied.
      (
        key: 'paste',
        icon: Icons.paste,
        label: l10n.schematicToolbarPaste,
        on: st.canPaste ? _ctl.paste : null,
      ),
    ];
  }

  /// Right click or long press on the canvas: the selection actions at [at] (global).
  Future<void> _showContextMenu(Offset at) async {
    final st = ref.read(schematicProvider);
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final local = overlay.globalToLocal(at);
    final actions = [
      ..._selectionActions(context, st),
      (
        key: 'selectAll',
        icon: Icons.select_all,
        label: context.l10n.schematicToolbarSelectAll,
        on: st.doc.symbols.isEmpty && st.doc.wires.isEmpty
            ? null
            : _ctl.selectAll,
      ),
    ];
    final chosen = await showMenu<VoidCallback>(
      context: context,
      position: RelativeRect.fromRect(
        local & Size.zero,
        Offset.zero & overlay.size,
      ),
      items: [
        for (final a in actions)
          PopupMenuItem<VoidCallback>(
            key: Key('schematic.context.${a.key}'),
            value: a.on,
            enabled: a.on != null,
            height: 36,
            child: Row(
              children: [
                Icon(a.icon, size: 18),
                const SizedBox(width: 12),
                Flexible(child: Text(a.label, overflow: TextOverflow.ellipsis)),
              ],
            ),
          ),
      ],
    );
    chosen?.call();
    canvasKey.currentState?.focusNode.requestFocus();
  }

  Widget _toolbar(
    BuildContext context,
    SchematicState st,
    bool linked, {
    bool touch = false,
  }) {
    final l10n = context.l10n;
    Widget b(
      String key,
      IconData icon,
      String tip,
      VoidCallback? on, {
      bool active = false,
    }) => IconButton(
      key: Key('schematic.$key'),
      tooltip: tip,
      isSelected: active,
      onPressed: on,
      icon: Icon(icon),
    );
    // The drawing tools carry their name: a selected tool is a filled button.
    Widget tool(
      String key,
      IconData icon,
      String label,
      String tip,
      SchematicTool t,
    ) {
      final active = st.tool == t;
      final child = Tooltip(
        message: tip,
        child: active
            ? FilledButton.tonalIcon(
                key: Key('schematic.tool.$key'),
                onPressed: () => _ctl.setTool(t),
                icon: Icon(icon, size: 18),
                label: Text(label),
              )
            : TextButton.icon(
                key: Key('schematic.tool.$key'),
                onPressed: () => _ctl.setTool(t),
                icon: Icon(icon, size: 18),
                label: Text(label),
              ),
      );
      return Padding(padding: const EdgeInsets.only(right: 4), child: child);
    }

    final file = MenuAnchor(
      menuChildren: _fileItems(context, linked),
      builder: (context, controller, _) => TextButton.icon(
        key: const Key('schematic.file'),
        onPressed: () =>
            controller.isOpen ? controller.close() : controller.open(),
        icon: const Icon(Icons.folder_outlined, size: 18),
        label: Text(l10n.schematicMenuFile),
      ),
    );
    const divider = SizedBox(height: 24, child: VerticalDivider());
    final edit = <Widget>[
      tool(
        'select',
        Icons.near_me_outlined,
        l10n.schematicToolSelect,
        l10n.schematicToolbarSelect,
        SchematicTool.select,
      ),
      tool(
        'wire',
        Icons.polyline,
        l10n.schematicToolWire,
        l10n.schematicToolbarWire,
        SchematicTool.wire,
      ),
      tool(
        'junction',
        Icons.commit,
        l10n.schematicToolJunction,
        l10n.schematicToolbarJunction,
        SchematicTool.junction,
      ),
      // Touch has no keyboard: Enter/Esc and Ctrl+A as buttons.
      if (touch) ...[
        divider,
        b(
          'finishWire',
          Icons.check,
          l10n.schematicToolbarFinishWire,
          st.tool == SchematicTool.wire ? _ctl.finishWire : null,
        ),
        b('escape', Icons.close, l10n.schematicToolbarEscape, _ctl.escape),
        b(
          'selectAll',
          Icons.select_all,
          l10n.schematicToolbarSelectAll,
          _ctl.selectAll,
        ),
      ],
      divider,
      for (final a in _selectionActions(context, st))
        b(a.key, a.icon, a.label, a.on),
      divider,
      b(
        'undo',
        Icons.undo,
        l10n.schematicToolbarUndo,
        st.canUndo ? _ctl.undo : null,
      ),
      b(
        'redo',
        Icons.redo,
        l10n.schematicToolbarRedo,
        st.canRedo ? _ctl.redo : null,
      ),
      if (!touch)
        b(
          'run.large',
          ref.watch(schematicResultsLargeProvider)
              ? Icons.close_fullscreen
              : Icons.open_in_full,
          ref.watch(schematicResultsLargeProvider)
              ? l10n.schematicToolbarShrinkResults
              : l10n.schematicToolbarEnlargeResults,
          ref.read(schematicResultsLargeProvider.notifier).toggle,
          active: ref.watch(schematicResultsLargeProvider),
        ),
      b('fit', Icons.fit_screen, l10n.schematicToolbarFit, () {
        final c = canvasKey.currentState;
        final size = c?.context.size;
        if (c != null && size != null) c.fit(size);
      }),
    ];
    // Touch: tools and editing first (in reach), the File menu at the end.
    final buttons = touch ? [...edit, divider, file] : [file, divider, ...edit];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: touch
          ? SingleChildScrollView(
              key: const Key('schematic.toolbar'),
              scrollDirection: Axis.horizontal,
              child: Row(children: buttons),
            )
          : Wrap(
              key: const Key('schematic.toolbar'),
              crossAxisAlignment: WrapCrossAlignment.center,
              children: buttons,
            ),
    );
  }

  Widget _palette(SchematicState st, {bool horizontal = false}) {
    final kinds = _api.kinds;
    if (horizontal) {
      return ListView(
        key: const Key('schematic.palette'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        children: [
          for (final k in kinds)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(
                key: Key('schematic.palette.${kindKey(k)}'),
                avatar: SchematicSymbolIcon(kind: k, size: 20),
                label: Text(kindName(k)),
                selected: st.tool == SchematicTool.place && st.placeKind == k,
                onSelected: (_) => _ctl.startPlace(k),
              ),
            ),
        ],
      );
    }
    final theme = Theme.of(context);
    return ListView(
      key: const Key('schematic.palette'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      children: [
        for (final k in kinds)
          ListTile(
            key: Key('schematic.palette.${kindKey(k)}'),
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 12),
            horizontalTitleGap: 8,
            minLeadingWidth: 32,
            selected: st.tool == SchematicTool.place && st.placeKind == k,
            // The symbol as it is drawn, and the key that places it.
            leading: SchematicSymbolIcon(kind: k),
            title: Text(kindName(k)),
            subtitle: switch (kindSymbol(k)) {
              null => null,
              final s => Text(s),
            },
            trailing: switch (placeShortcutLabel(k)) {
              null => null,
              final key => Container(
                key: Key('schematic.palette.${kindKey(k)}.shortcut'),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  border: Border.all(color: theme.colorScheme.outlineVariant),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  key,
                  style: theme.textTheme.labelSmall,
                  semanticsLabel: context.l10n.schematicPaletteShortcut(key),
                ),
              ),
            },
            onTap: () {
              _ctl.startPlace(k);
              canvasKey.currentState?.focusNode.requestFocus();
            },
          ),
      ],
    );
  }

  /// Status text while a net is highlighted: its number of wires and pins.
  String? _netStatus(BuildContext context, SchematicState st) {
    final nets = st.nets, h = st.highlightNet;
    if (nets == null || h == null) return null;
    final wires = nets.wires.where((n) => n == h).length;
    final pins = nets.symbolPins.fold<int>(
      0,
      (a, s) => a + s.pins.where((n) => n == h).length,
    );
    return context.l10n.schematicStatusNet(wires, pins);
  }

  Widget _status(BuildContext context, SchematicState st) {
    // While drawing, missing connections are counted apart (neutral), not as errors.
    final shown = st.shownDiagnostics;
    final errors = shown
        .where((d) => d.severity == SchematicSeverity.error)
        .length;
    final warnings = shown.length - errors;
    final open = st.quietCount;
    final cur = st.cursor;
    final tool = switch (st.tool) {
      SchematicTool.select => context.l10n.schematicStatusSelect,
      SchematicTool.place => context.l10n.schematicStatusPlace(
        kindName(st.placeKind!),
      ),
      SchematicTool.wire => context.l10n.schematicStatusWire,
      SchematicTool.junction => context.l10n.schematicStatusJunction,
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              st.message ?? _netStatus(context, st) ?? tool,
              key: const Key('schematic.status'),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (open > 0)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Text(
                context.l10n.schematicStatusOpen(open),
                key: const Key('schematic.status.open'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          Flexible(
            child: Text(
              context.l10n.schematicStatusCounts(
                ref.watch(schematicLinkedProvider)
                    ? context.l10n.schematicStatusInProject
                    : (st.path ?? context.l10n.schematicStatusNoFile),
                !ref.watch(schematicLinkedProvider) && st.dirty ? ' *' : '',
                errors,
                warnings,
                cur == null ? '' : ' · (${cur.x}, ${cur.y})',
              ),
              key: const Key('schematic.status.counts'),
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}

/// Title, properties of the selected symbol and the list of checks.
class SchematicProperties extends ConsumerWidget {
  const SchematicProperties({super.key, required this.onSelectSymbol});

  final void Function(int symbol) onSelectSymbol;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final st = ref.watch(schematicProvider);
    final ctl = ref.read(schematicProvider.notifier);
    final i = st.selection.single;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CommitTextField(
          key: const Key('schematic.title'),
          label: context.l10n.schematicTitleLabel,
          value: st.doc.title,
          onCommit: ctl.setTitle,
        ),
        const SizedBox(height: 16),
        if (i != null && i < st.doc.symbols.length)
          KeyedSubtree(
            key: ValueKey('props.$i'),
            child: _SymbolProperties(index: i, symbol: st.doc.symbols[i]),
          )
        else
          Text(
            st.selection.isEmpty
                ? context.l10n.schematicSelectHint
                : context.l10n.schematicSelectedMany,
            style: theme.textTheme.bodySmall,
          ),
        const SizedBox(height: 16),
        Text(
          context.l10n.schematicChecksTitle,
          style: theme.textTheme.titleSmall,
        ),
        const SizedBox(height: 4),
        if (st.shownDiagnostics.isEmpty && st.quietCount == 0)
          Text(
            context.l10n.schematicChecksOk,
            key: const Key('schematic.diagnostics.ok'),
          ),
        // While drawing, missing connections are one neutral line; "Simulate" lists them.
        if (st.quietCount > 0)
          Text(
            context.l10n.schematicChecksOpen(st.quietCount),
            key: const Key('schematic.diagnostics.open'),
            style: theme.textTheme.bodySmall,
          ),
        for (final (k, d) in st.shownDiagnostics.indexed)
          ListTile(
            key: Key('schematic.diagnostic.$k'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              d.severity == SchematicSeverity.error
                  ? Icons.error_outline
                  : Icons.warning_amber,
              color: d.severity == SchematicSeverity.error
                  ? theme.colorScheme.error
                  : Colors.orange.shade700,
            ),
            title: Text(localizedDiagnostic(d.message)),
            onTap: d.symbol == null
                ? (d.wire == null
                      ? null
                      : () => ctl.select(Selection(wires: {d.wire!})))
                : () => ctl.select(Selection(symbols: {d.symbol!})),
          ),
      ],
    );
  }
}

class _SymbolProperties extends ConsumerWidget {
  const _SymbolProperties({required this.index, required this.symbol});

  final int index;
  final SchematicSymbolDto symbol;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ctl = ref.read(schematicProvider.notifier);
    final api = ref.read(schematicApiProvider);
    final s = symbol;
    void update(SchematicSymbolDto n) => ctl.updateSymbol(index, n);
    final defs = api.paramDefs(s.kind, s.waveform);
    final theme = Theme.of(context);
    final pins = api.pinOffsets(s.kind).map((p) => p.name).join(', ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(kindName(s.kind), style: theme.textTheme.titleSmall),
        if (kindSymbol(s.kind) case final symbol?)
          Text(symbol, style: theme.textTheme.bodySmall),
        Text(
          context.l10n.schematicSymbolPosition(
            '${s.x}',
            '${s.y}',
            '${s.rotation}',
            s.mirror ? context.l10n.schematicSymbolMirrored : '',
            pins.isEmpty ? '' : context.l10n.schematicSymbolPins(pins),
          ),
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        if (s.kind == SchematicSymbolKind.netLabel)
          CommitTextField(
            key: const Key('schematic.prop.net'),
            label: context.l10n.schematicNetLabel,
            value: s.net,
            onCommit: (v) => update(s.copyWith(net: v)),
          )
        else if (s.kind != SchematicSymbolKind.ground)
          CommitTextField(
            key: const Key('schematic.prop.name'),
            label: context.l10n.schematicNameLabel,
            value: s.name,
            onCommit: (v) => update(s.copyWith(name: v)),
          ),
        if (s.waveform != null) ...[
          const SizedBox(height: 8),
          DropdownButtonFormField<SourceWaveformKind>(
            key: const Key('schematic.prop.waveform'),
            isExpanded: true,
            initialValue: s.waveform,
            decoration: InputDecoration(
              labelText: context.l10n.schematicWaveformLabel,
              isDense: true,
            ),
            items: [
              for (final w in SourceWaveformKind.values)
                DropdownMenuItem(value: w, child: Text(waveformName(w))),
            ],
            onChanged: (w) {
              if (w != null) ctl.setWaveform(index, w);
            },
          ),
        ],
        for (final d in defs)
          if ((d.enabledBy == null || (s.param(d.enabledBy!) ?? 0) != 0) &&
              !(s.device != null && followedKeys.contains(d.key))) ...[
            if (parasiticKeys.contains(d.key) &&
                d == defs.firstWhere((x) => parasiticKeys.contains(x.key)))
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Text(
                  context.l10n.schematicParasiticsHint,
                  key: const Key('schematic.prop.parasitics'),
                  style: theme.textTheme.bodySmall,
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: d.flag
                  ? CheckboxListTile(
                      key: Key('schematic.prop.${d.key}'),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(paramLabel(d.key, kind: s.kind)),
                      value: (s.param(d.key) ?? 0) != 0,
                      onChanged: (v) =>
                          update(s.withParam(d.key, v == true ? 1 : 0)),
                    )
                  : s.kind == SchematicSymbolKind.thyristor && d.unit == 'rad'
                  // Firing angles are given in degrees.
                  ? SiField(
                      key: Key('schematic.prop.${d.key}'),
                      label: paramLabel(d.key, kind: s.kind),
                      unit: '°',
                      value: switch (s.param(d.key)) {
                        null => null,
                        final x => toDegrees(x),
                      },
                      onCommit: (v) {
                        if (v == null) return;
                        update(s.withParam(d.key, v * math.pi / 180));
                      },
                    )
                  : SiField(
                      key: Key('schematic.prop.${d.key}'),
                      label: paramLabel(d.key),
                      unit: d.unit,
                      value: s.param(d.key),
                      onCommit: (v) {
                        if (v != null) update(s.withParam(d.key, v));
                      },
                    ),
            ),
          ],
        if (s.kind == SchematicSymbolKind.cmChoke)
          _ChokeMaterial(symbol: s, onChanged: update),
        if (s.kind == SchematicSymbolKind.inductor ||
            s.kind == SchematicSymbolKind.capacitor)
          CharacteristicSection(symbol: s, onChanged: update),
        if (s.kind == SchematicSymbolKind.deviceHeat)
          _HeatDevice(symbol: s, onChanged: update),
        if (s.kind == SchematicSymbolKind.thyristor)
          _FiringSource(symbol: s, onChanged: update),
        if (s.waveform == SourceWaveformKind.pwl) ...[
          const SizedBox(height: 8),
          // Text that is not a list of pairs is marked and not applied.
          CommitTextField(
            key: const Key('schematic.prop.pwl'),
            label: context.l10n.schematicPwlLabel,
            value: formatSiPairs([
              for (var k = 0; k < s.pwlT.length; k++) (s.pwlT[k], s.pwlV[k]),
            ]),
            validator: (v) =>
                parseSiPairs(v) == null ? context.l10n.schematicPwlError : null,
            onCommit: (v) {
              final pairs = parseSiPairs(v);
              if (pairs == null) return;
              update(
                s.withPwl(
                  [for (final p in pairs) p.$1],
                  [for (final p in pairs) p.$2],
                ),
              );
            },
          ),
        ],
        for (final d in ref.watch(schematicProvider).diagnosticsAt(index))
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              localizedDiagnostic(d.message),
              style: TextStyle(
                color: d.severity == SchematicSeverity.error
                    ? theme.colorScheme.error
                    : Colors.orange.shade700,
              ),
            ),
          ),
      ],
    );
  }
}

/// Whose losses heat the thermal net: the semiconductors of the drawing and, for an IGBT with an
/// antiparallel diode, that diode, which has a junction of its own.
class _HeatDevice extends ConsumerWidget {
  const _HeatDevice({required this.symbol, required this.onChanged});

  final SchematicSymbolDto symbol;
  final ValueChanged<SchematicSymbolDto> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final doc = ref.watch(schematicProvider.select((s) => s.doc));
    final names = <String>{
      for (final s in doc.symbols)
        ...switch (s.kind) {
          SchematicSymbolKind.diode ||
          SchematicSymbolKind.mosfet ||
          SchematicSymbolKind.thyristor => [s.name],
          SchematicSymbolKind.igbt => [
            s.name,
            if ((s.param('diode') ?? 0) != 0) '${s.name}.diode',
          ],
          _ => const <String>[],
        },
    };
    final device = symbol.device ?? '';
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DropdownButtonFormField<String>(
            key: ValueKey(('schematic.prop.device', device)),
            isExpanded: true,
            initialValue: device.isEmpty ? null : device,
            decoration: InputDecoration(
              isDense: true,
              labelText: l.schematicHeatDevice,
            ),
            items: [
              // A name that the drawing no longer has stays visible.
              for (final n in {...names, if (device.isNotEmpty) device})
                DropdownMenuItem(value: n, child: Text(n)),
            ],
            onChanged: (n) {
              if (n != null) onChanged(symbol.copyWith(device: () => n));
            },
          ),
          const SizedBox(height: 4),
          Text(
            l.schematicHeatDeviceHint,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

/// [rad] in degrees, without the rounding error of the conversion.
double toDegrees(double rad) =>
    double.parse((rad * 180 / math.pi).toStringAsPrecision(12));

/// The thyristor whose line frequency, firing angle and pulse width this one takes, so that one angle
/// sets a whole bridge; its own natural firing instant stays.
class _FiringSource extends ConsumerWidget {
  const _FiringSource({required this.symbol, required this.onChanged});

  final SchematicSymbolDto symbol;
  final ValueChanged<SchematicSymbolDto> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final doc = ref.watch(schematicProvider.select((s) => s.doc));
    final follows = symbol.device ?? '';
    final names = {
      for (final s in doc.symbols)
        if (s.kind == SchematicSymbolKind.thyristor &&
            s.name != symbol.name &&
            s.device == null)
          s.name,
      // A name that the drawing no longer has stays visible.
      if (follows.isNotEmpty) follows,
    };
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DropdownButtonFormField<String>(
            key: ValueKey(('schematic.prop.follows', follows)),
            isExpanded: true,
            initialValue: follows,
            decoration: InputDecoration(
              isDense: true,
              labelText: l.schematicFiringFrom,
            ),
            items: [
              DropdownMenuItem(value: '', child: Text(l.schematicFiringOwn)),
              for (final n in names) DropdownMenuItem(value: n, child: Text(n)),
            ],
            onChanged: (n) {
              if (n == null) return;
              onChanged(symbol.copyWith(device: () => n.isEmpty ? null : n));
            },
          ),
          const SizedBox(height: 4),
          Text(
            l.schematicFiringHint,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

/// Permeability of the core of a common-mode choke: constant, that of a built-in material, or the
/// curve that came with the circuit.
class _ChokeMaterial extends StatelessWidget {
  const _ChokeMaterial({required this.symbol, required this.onChanged});

  final SchematicSymbolDto symbol;
  final ValueChanged<SchematicSymbolDto> onChanged;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final curve = symbol.permeability;
    final materials = _chokeMaterials;
    final known = materials
        .where((m) => listEquals(m.permeability, curve))
        .firstOrNull;
    final value = curve.isEmpty ? '' : known?.id ?? 'own';
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DropdownButtonFormField<String>(
            key: ValueKey(('schematic.prop.material', value)),
            isExpanded: true,
            initialValue: value,
            decoration: InputDecoration(labelText: l.schematicChokeMaterial),
            items: [
              DropdownMenuItem(
                value: '',
                child: Text(
                  l.schematicChokeConstant,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (value == 'own')
                DropdownMenuItem(
                  value: 'own',
                  child: Text(
                    l.schematicChokeOwnCurve(curve.length),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              for (final m in materials)
                DropdownMenuItem(
                  value: m.id,
                  child: Text(m.id, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (id) {
              final m = materials.where((m) => m.id == id).firstOrNull;
              if (m == null && id != '') return;
              final next = symbol.copyWith(
                permeability: m?.permeability ?? const [],
              );
              onChanged(
                m == null ? next : next.withParam('core_b_sat', m.bSat),
              );
            },
          ),
          const SizedBox(height: 4),
          Text(
            l.schematicChokeMaterialHint,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

final List<ChokeMaterialDto> _chokeMaterials = chokeMaterials();

/// Text field that commits on Enter or when it loses focus.
class CommitTextField extends StatefulWidget {
  const CommitTextField({
    super.key,
    required this.label,
    required this.value,
    required this.onCommit,
    this.validator,
  });

  final String label;
  final String value;
  final void Function(String value) onCommit;

  /// Checks the text while typing; returns the error shown under the field, or `null`. Text
  /// with an error is not committed.
  final String? Function(String text)? validator;

  @override
  State<CommitTextField> createState() => _CommitTextFieldState();
}

class _CommitTextFieldState extends State<CommitTextField> {
  late final _text = TextEditingController(text: widget.value);
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _commit();
    });
  }

  @override
  void didUpdateWidget(CommitTextField old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value && !_focus.hasFocus) {
      _text.text = widget.value;
      _error = null;
    }
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  String? _error;

  void _commit() {
    if (_error != null) return;
    if (_text.text != widget.value) widget.onCommit(_text.text);
  }

  void _changed(String text) {
    final check = widget.validator;
    if (check == null) return;
    final error = check(text);
    if (error != _error) setState(() => _error = error);
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _text,
    focusNode: _focus,
    decoration: InputDecoration(
      labelText: widget.label,
      isDense: true,
      errorText: _error,
      errorMaxLines: 3,
    ),
    onChanged: _changed,
    onSubmitted: (_) => _commit(),
  );
}

enum _TouchView { plan, properties, run }

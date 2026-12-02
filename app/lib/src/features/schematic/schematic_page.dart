// "Schaltplan" page: graphical schematic editor on the netlist / MNA model of the Rust core.
//
// Desktop: toolbar, symbol palette, canvas, property panel with the checks from Rust, and the
// simulation panel. Narrower windows (Android, mobile) get the touch layout: a scrolling tool
// row, a strip of symbols, the canvas (tap, drag, pinch) and switchable views for the
// properties and the simulation. The
// document format, pins, checks, SPICE conversion and the simulation are Rust's
// (jouleon-ffi `schematic`); this page edits and presents.
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../error_log.dart';
import '../../layout.dart';
import '../../messages.dart';
import '../../rust/schematic.dart';
import '../../units.dart';
import '../project/project_controller.dart';
import 'schematic_api.dart';
import 'schematic_canvas.dart';
import 'schematic_controller.dart';
import 'schematic_fields.dart';
import 'schematic_model.dart';
import 'schematic_project.dart';
import 'schematic_run.dart';
import 'schematic_texts.dart';
import 'template_schematic_view.dart';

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
    _ctl.setMessage(germanError(e));
  }

  Future<bool> _confirmDiscard() async {
    // A linked document lives in the project; replacing it here loses nothing.
    if (ref.read(schematicLinkedProvider)) return true;
    if (!ref.read(schematicProvider).dirty) return true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        key: const Key('schematic.unsaved'),
        title: const Text('Ungespeicherte Änderungen'),
        content: const Text('Die Änderungen am Schaltplan gehen verloren.'),
        actions: [
          TextButton(
            key: const Key('schematic.unsaved.cancel'),
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            key: const Key('schematic.unsaved.discard'),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Verwerfen'),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  Future<void> newDocument() async {
    if (!await _confirmDiscard()) return;
    _ctl.newDocument();
  }

  Future<void> open() async {
    if (!await _confirmDiscard()) return;
    final path = await _fs.pickOpen(SchematicFileKind.schematic);
    if (path == null) return;
    try {
      final d = _api.fromJson(await _fs.read(path));
      _ctl.load(d, path: path);
      _fitSoon();
    } catch (e, st) {
      _error(e, st, 'Schaltplan öffnen');
    }
  }

  Future<void> save({bool saveAs = false}) async {
    // Linked: the schematic is part of the project, so "Speichern" saves the project.
    if (!saveAs && ref.read(schematicLinkedProvider)) {
      final saveProject = ref.read(projectActionsProvider).save;
      if (saveProject != null && await saveProject()) {
        _ctl.setMessage(
          'Projekt gespeichert: ${ref.read(projectProvider).fileName ?? ''}',
        );
      }
      return;
    }
    final st = ref.read(schematicProvider);
    var path = st.path;
    if (saveAs || path == null) {
      final name = st.doc.title.trim().isEmpty
          ? 'schaltplan'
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
      _ctl.setMessage('Gespeichert: $path');
    } catch (e, st) {
      _error(e, st, 'Schaltplan speichern');
    }
  }

  /// "Als Projekt übernehmen": the drawing and the run settings become a new own-circuit
  /// project (after asking about unsaved changes of the open project); the editor stays
  /// linked to it. If the editor already shows the project's circuit, only switches there.
  Future<void> toProject() async {
    final link = ref.read(schematicProjectLinkProvider);
    if (ref.read(schematicLinkedProvider)) {
      ref.read(navigationRequestProvider.notifier).go(AppScreen.project);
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
      _ctl.setMessage('SPICE-Netzliste importiert und automatisch platziert.');
      _fitSoon();
    } catch (e, st) {
      _error(e, st, 'SPICE importieren');
    }
  }

  Future<void> exportSpice() async {
    final st = ref.read(schematicProvider);
    final String text;
    try {
      text = _api.toSpice(st.doc);
    } catch (e, s) {
      _error(e, s, 'SPICE exportieren');
      return;
    }
    final name = st.doc.title.trim().isEmpty
        ? 'schaltplan'
        : st.doc.title.trim();
    final path = await _fs.pickSave(
      SchematicFileKind.spice,
      suggestedName: '$name.cir',
    );
    if (path == null) return;
    try {
      await _fs.write(path, text);
      _ctl.setMessage('SPICE-Netzliste exportiert: $path');
    } catch (e, s) {
      _error(e, s, 'SPICE exportieren');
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
      ref.read(schematicRunProvider.notifier).start();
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
    if (!expanded) return _touchLayout(context, st, linked, template != null);
    return Scaffold(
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
                SizedBox(width: 150, child: _palette(st)),
                const VerticalDivider(width: 1),
                Expanded(
                  child: Column(
                    children: [
                      Expanded(
                        flex: large ? 1 : 3,
                        child: SchematicCanvas(key: canvasKey, onKey: _onKey),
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
    );
  }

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
            child: SchematicCanvas(key: canvasKey, onKey: _onKey),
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
            segments: const [
              ButtonSegment(
                value: _TouchView.plan,
                icon: Icon(Icons.schema_outlined),
                label: Text('Plan'),
              ),
              ButtonSegment(
                value: _TouchView.properties,
                icon: Icon(Icons.tune),
                label: Text('Eigenschaften'),
              ),
              ButtonSegment(
                value: _TouchView.run,
                icon: Icon(Icons.play_arrow),
                label: Text('Simulation'),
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
            'Schaltplan des Projekts „$name“${dirty ? ' (ungespeichert)' : ''}: '
            'Änderungen und Simulationseinstellungen gehen direkt ins Projekt; '
            'Strg+S speichert das Projekt.',
          ),
          TextButton.icon(
            key: const Key('schematic.goProject'),
            onPressed: () => ref
                .read(navigationRequestProvider.notifier)
                .go(AppScreen.project),
            icon: const Icon(Icons.arrow_back),
            label: const Text('Zum Projekt'),
          ),
        ],
      ),
    );
  }

  Widget _toolbar(
    BuildContext context,
    SchematicState st,
    bool linked, {
    bool touch = false,
  }) {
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
    final sel = !st.selection.isEmpty;
    final files = <Widget>[
      b('new', Icons.note_add_outlined, 'Neu (Strg+N)', newDocument),
      b('open', Icons.folder_open, 'Öffnen… (Strg+O)', open),
      b(
        'save',
        Icons.save_outlined,
        linked ? 'Projekt speichern (Strg+S)' : 'Speichern (Strg+S)',
        () => save(),
      ),
      b(
        'saveAs',
        Icons.save_as_outlined,
        linked
            ? 'Schaltplan als Datei speichern… (Strg+Umschalt+S)'
            : 'Speichern unter… (Strg+Umschalt+S)',
        () => save(saveAs: true),
      ),
      b(
        'importSpice',
        Icons.file_download_outlined,
        'SPICE-Netzliste importieren…',
        importSpice,
      ),
      b(
        'exportSpice',
        Icons.file_upload_outlined,
        'SPICE-Netzliste exportieren…',
        exportSpice,
      ),
      if (!linked)
        b(
          'toProject',
          Icons.drive_file_move_outline,
          'Als Projekt übernehmen (neues Projekt „Eigene Schaltung“)',
          toProject,
        ),
    ];
    final edit = <Widget>[
      b(
        'tool.select',
        Icons.near_me_outlined,
        'Auswählen (S)',
        () => _ctl.setTool(SchematicTool.select),
        active: st.tool == SchematicTool.select,
      ),
      b(
        'tool.wire',
        Icons.timeline,
        'Leitung zeichnen (W)',
        () => _ctl.setTool(SchematicTool.wire),
        active: st.tool == SchematicTool.wire,
      ),
      b(
        'tool.junction',
        Icons.circle,
        'Verbindungspunkt (J)',
        () => _ctl.setTool(SchematicTool.junction),
        active: st.tool == SchematicTool.junction,
      ),
      // Touch has no keyboard: Enter/Esc and Ctrl+A as buttons.
      if (touch) ...[
        const SizedBox(height: 24, child: VerticalDivider()),
        b(
          'finishWire',
          Icons.check,
          'Leitung beenden',
          st.tool == SchematicTool.wire ? _ctl.finishWire : null,
        ),
        b('escape', Icons.close, 'Abbrechen (Esc)', _ctl.escape),
        b('selectAll', Icons.select_all, 'Alles auswählen', _ctl.selectAll),
      ],
      const SizedBox(height: 24, child: VerticalDivider()),
      b(
        'rotate',
        Icons.rotate_right,
        'Drehen (R)',
        sel || st.tool == SchematicTool.place ? _ctl.rotate : null,
      ),
      b(
        'mirror',
        Icons.flip,
        'Spiegeln (M)',
        sel || st.tool == SchematicTool.place ? _ctl.mirror : null,
      ),
      b(
        'delete',
        Icons.delete_outline,
        'Löschen (Entf)',
        sel ? _ctl.deleteSelection : null,
      ),
      b('copy', Icons.copy, 'Kopieren (Strg+C)', sel ? _ctl.copy : null),
      b('paste', Icons.paste, 'Einfügen (Strg+V)', _ctl.paste),
      const SizedBox(height: 24, child: VerticalDivider()),
      b(
        'undo',
        Icons.undo,
        'Rückgängig (Strg+Z)',
        st.canUndo ? _ctl.undo : null,
      ),
      b(
        'redo',
        Icons.redo,
        'Wiederholen (Strg+Y)',
        st.canRedo ? _ctl.redo : null,
      ),
      if (!touch)
        b(
          'run.large',
          ref.watch(schematicResultsLargeProvider)
              ? Icons.close_fullscreen
              : Icons.open_in_full,
          ref.watch(schematicResultsLargeProvider)
              ? 'Ergebnisse verkleinern'
              : 'Ergebnisse vergrößern',
          ref.read(schematicResultsLargeProvider.notifier).toggle,
          active: ref.watch(schematicResultsLargeProvider),
        ),
      b('fit', Icons.fit_screen, 'Einpassen (F)', () {
        final c = canvasKey.currentState;
        final size = c?.context.size;
        if (c != null && size != null) c.fit(size);
      }),
    ];
    // Touch: tools and editing first (in reach), the file actions at the end.
    const divider = SizedBox(height: 24, child: VerticalDivider());
    final buttons = touch
        ? [...edit, divider, ...files]
        : [...files, divider, ...edit];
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
                label: Text(kindName(k)),
                selected: st.tool == SchematicTool.place && st.placeKind == k,
                onSelected: (_) => _ctl.startPlace(k),
              ),
            ),
        ],
      );
    }
    return ListView(
      key: const Key('schematic.palette'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      children: [
        for (final k in kinds)
          ListTile(
            key: Key('schematic.palette.${kindKey(k)}'),
            dense: true,
            selected: st.tool == SchematicTool.place && st.placeKind == k,
            title: Text(kindName(k)),
            onTap: () {
              _ctl.startPlace(k);
              canvasKey.currentState?.focusNode.requestFocus();
            },
          ),
      ],
    );
  }

  Widget _status(BuildContext context, SchematicState st) {
    final errors = st.diagnostics
        .where((d) => d.severity == SchematicSeverity.error)
        .length;
    final warnings = st.diagnostics.length - errors;
    final cur = st.cursor;
    final tool = switch (st.tool) {
      SchematicTool.select => 'Auswählen',
      SchematicTool.place =>
        'Platzieren: ${kindName(st.placeKind!)} (R drehen, M spiegeln, Esc beendet)',
      SchematicTool.wire => 'Leitung: klicken/tippen setzt Ecken, Doppelklick, Doppeltippen, Enter oder Esc beendet',
      SchematicTool.junction => 'Verbindungspunkt setzen',
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              st.message ?? tool,
              key: const Key('schematic.status'),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Flexible(
            child: Text(
              '${ref.watch(schematicLinkedProvider) ? 'im Projekt' : (st.path ?? 'ohne Datei')}'
              '${!ref.watch(schematicLinkedProvider) && st.dirty ? ' *' : ''} · '
              '$errors Fehler, $warnings Hinweise'
              '${cur == null ? '' : ' · (${cur.x}, ${cur.y})'}',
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
          label: 'Titel',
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
                ? 'Ein Symbol auswählen, um seine Werte zu bearbeiten.'
                : 'Mehrere Objekte ausgewählt.',
            style: theme.textTheme.bodySmall,
          ),
        const SizedBox(height: 16),
        Text('Prüfung', style: theme.textTheme.titleSmall),
        const SizedBox(height: 4),
        if (st.diagnostics.isEmpty)
          const Text('Keine Fehler.', key: Key('schematic.diagnostics.ok'))
        else
          for (final (k, d) in st.diagnostics.indexed)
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
              title: Text(germanDiagnostic(d.message)),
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
        Text(
          'Position (${s.x}, ${s.y}) · ${s.rotation}°${s.mirror ? ' · gespiegelt' : ''}'
          '${pins.isEmpty ? '' : ' · Pins: $pins'}',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        if (s.kind == SchematicSymbolKind.netLabel)
          CommitTextField(
            key: const Key('schematic.prop.net'),
            label: 'Netzname',
            value: s.net,
            onCommit: (v) => update(s.copyWith(net: v)),
          )
        else if (s.kind != SchematicSymbolKind.ground)
          CommitTextField(
            key: const Key('schematic.prop.name'),
            label: 'Name',
            value: s.name,
            onCommit: (v) => update(s.copyWith(name: v)),
          ),
        if (s.waveform != null) ...[
          const SizedBox(height: 8),
          DropdownButtonFormField<SourceWaveformKind>(
            key: const Key('schematic.prop.waveform'),
            isExpanded: true,
            initialValue: s.waveform,
            decoration: const InputDecoration(
              labelText: 'Zeitverlauf',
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
          if (d.enabledBy == null || (s.param(d.enabledBy!) ?? 0) != 0)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: d.flag
                  ? CheckboxListTile(
                      key: Key('schematic.prop.${d.key}'),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(paramLabel(d.key)),
                      value: (s.param(d.key) ?? 0) != 0,
                      onChanged: (v) =>
                          update(s.withParam(d.key, v == true ? 1 : 0)),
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
        if (s.waveform == SourceWaveformKind.pwl) ...[
          const SizedBox(height: 8),
          CommitTextField(
            key: const Key('schematic.prop.pwl'),
            label: 'Punkte t, Wert; … (SI-Präfixe erlaubt)',
            value: [
              for (var k = 0; k < s.pwlT.length; k++)
                '${formatSiInput(s.pwlT[k])}, ${formatSiInput(s.pwlV[k])}',
            ].join('; '),
            onCommit: (v) {
              final t = <double>[], y = <double>[];
              for (final pair in v.split(';')) {
                if (pair.trim().isEmpty) continue;
                final parts = pair.split(',');
                if (parts.length != 2) return;
                final a = parseSi(parts[0]), b = parseSi(parts[1]);
                if (a == null || b == null) return;
                t.add(a);
                y.add(b);
              }
              update(s.withPwl(t, y));
            },
          ),
        ],
        for (final d in ref.watch(schematicProvider).diagnosticsAt(index))
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              germanDiagnostic(d.message),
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

/// Text field that commits on Enter or when it loses focus.
class CommitTextField extends StatefulWidget {
  const CommitTextField({
    super.key,
    required this.label,
    required this.value,
    required this.onCommit,
  });

  final String label;
  final String value;
  final void Function(String value) onCommit;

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
    }
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _commit() {
    if (_text.text != widget.value) widget.onCommit(_text.text);
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _text,
    focusNode: _focus,
    decoration: InputDecoration(labelText: widget.label, isDense: true),
    onSubmitted: (_) => _commit(),
  );
}

enum _TouchView { plan, properties, run }

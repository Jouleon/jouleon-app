// Plot screen: the waveforms of a simulation run (project, schematic editor, 2D field
// transient or the demo signal) with computed signals, two measurement cursors with deltas and
// window statistics, notes, and CSV / PNG export.
//
// Every number comes from Rust: decimation, cursor values, Δ, mean, RMS and the computed
// signals (`jouleon_core::circuit::signal_expr`). Dart only arranges and formats them.
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../messages.dart';
import '../../rust/api.dart';
import '../../units.dart';
import '../../widgets/line_plot.dart';
import '../../../l10n/l10n.dart';
import 'plot_controller.dart';
import 'plot_data_source.dart';
import 'plot_export.dart';

/// One line of the plot: a signal of the source or a computed signal.
class _Line {
  _Line({
    required this.key,
    required this.label,
    required this.unit,
    required this.color,
    required this.decimate,
    required this.readout,
    required this.samplesIn,
  });

  /// Selection key (signal name or `expr:<id>`).
  final String key;
  final String label;

  /// Unit symbol from Rust (`""` dimensionless, `?` unknown).
  final String unit;
  final Color color;
  final PlotDecimator decimate;
  final SignalReadout Function(double? a, double? b, double x0, double x1)
  readout;
  final DecimatedSeries Function(double x0, double x1) samplesIn;
}

/// A computed signal of the current source, or why it could not be computed.
class _Computed {
  _Computed(this.signal, this.error);

  final ComputedSignal? signal;
  final String? error;
}

/// Unit shown on an axis or next to a value: the unknown unit `?` is shown without unit.
String _axisUnit(String unit) => unit == '?' ? '' : unit;

String _fmt(double? v, String unit) =>
    v == null ? '–' : formatSiAny(v, _axisUnit(unit));

class PlotPage extends ConsumerStatefulWidget {
  const PlotPage({super.key});

  @override
  ConsumerState<PlotPage> createState() => _PlotPageState();
}

class _PlotPageState extends ConsumerState<PlotPage> {
  final _exportKey = GlobalKey();
  final _exprCtl = TextEditingController();
  final _exprNameCtl = TextEditingController();
  late final _notesCtl = TextEditingController(
    text: ref.read(plotControllerProvider).notesText,
  );
  String? _exprError;

  /// Shared visible x range of all panes; `null` shows everything.
  (double, double)? _view;

  /// Source the cache and the view belong to.
  PlotDataSource? _data;
  final Map<String, _Computed> _computed = {};

  @override
  void dispose() {
    _freeComputed();
    _exprCtl.dispose();
    _exprNameCtl.dispose();
    _notesCtl.dispose();
    super.dispose();
  }

  void _freeComputed() {
    for (final c in _computed.values) {
      c.signal?.waveform.dispose();
    }
    _computed.clear();
  }

  /// Called on every build: a new source (new run) drops the computed signals and the view.
  void _useSource(PlotDataSource? data) {
    if (identical(data, _data)) return;
    _freeComputed();
    _data = data;
    _view = null;
  }

  _Computed _compute(PlotDataSource data, String expr) =>
      _computed.putIfAbsent(expr, () {
        try {
          return _Computed(data.computeSignal(expr), null);
        } catch (e) {
          return _Computed(null, localizedError(e));
        }
      });

  List<_Line> _lines(PlotDataSource data, PlotSettings s) {
    final lines = <_Line>[];
    var k = 0;
    Color color() => plotPalette[k++ % plotPalette.length];
    for (final (i, sig) in data.signals.indexed) {
      lines.add(
        _Line(
          key: sig.name,
          label: sig.name,
          unit: sig.unit,
          color: color(),
          decimate: (x0, x1, w) {
            final d = data.decimate(i, x0, x1, w);
            return (x: d.x, y: d.y, yMin: d.yMin, yMax: d.yMax);
          },
          readout: (a, b, x0, x1) => data.readout(i, a, b, x0, x1),
          samplesIn: (x0, x1) => data.samplesIn(i, x0, x1),
        ),
      );
    }
    for (final e in s.expressions) {
      final c = _compute(data, e.expr);
      final w = c.signal?.waveform;
      final col = color();
      if (w == null) continue;
      lines.add(
        _Line(
          key: e.key,
          label: e.label,
          unit: c.signal!.unit,
          color: col,
          decimate: (x0, x1, width) {
            final d = w.decimate(xMin: x0, xMax: x1, width: width);
            return (x: d.x, y: d.y, yMin: d.yMin, yMax: d.yMax);
          },
          readout: (a, b, x0, x1) =>
              w.readout(xA: a, xB: b, xMin: x0, xMax: x1),
          samplesIn: (x0, x1) => w.samplesIn(xMin: x0, xMax: x1),
        ),
      );
    }
    return lines;
  }

  List<String> _selection(PlotSettings s, PlotDataSource data) {
    if (s.selected case final sel?) return sel;
    final d = defaultPlotSignal(data.signals);
    return [?d, for (final e in s.expressions) e.key];
  }

  void _addExpression(PlotDataSource data, List<String> current) {
    final expr = _exprCtl.text.trim();
    if (expr.isEmpty) return;
    final c = _compute(data, expr);
    if (c.error != null) {
      _computed.remove(expr);
      setState(() => _exprError = c.error);
      return;
    }
    ref
        .read(plotControllerProvider.notifier)
        .addExpression(expr, _exprNameCtl.text, current);
    _exprCtl.clear();
    _exprNameCtl.clear();
    setState(() => _exprError = null);
  }

  Future<void> _noteDialog({
    required String title,
    String initial = '',
    required void Function(String text) onSave,
  }) async {
    final text = await showDialog<String>(
      context: context,
      builder: (_) => _NoteDialog(title: title, initial: initial),
    );
    if (text != null && text.trim().isNotEmpty) onSave(text.trim());
  }

  // ------------------------------------------------------------------------------------------
  // Export
  // ------------------------------------------------------------------------------------------

  String get _baseName => 'jouleon-plot';

  void _snack(String text) =>
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(text)));

  Future<void> _exportCsv(
    PlotDataSource data,
    List<_Line> shown,
    PlotSettings s,
  ) async {
    final l = context.l10n;
    final api = ref.read(plotExportApiProvider);
    final (x0, x1) = _view ?? (data.xStart, data.xEnd);
    try {
      final csv = buildPlotCsv(
        [
          for (final line in shown)
            (
              header: _axisUnit(line.unit).isEmpty
                  ? line.label
                  : '${line.label} (${line.unit})',
              samples: line.samplesIn(x0, x1),
            ),
        ],
        comments: [
          'Jouleon plot export',
          for (final e in s.expressions) '${e.label} = ${e.expr}',
          if (s.cursorA != null)
            'cursor A: t = ${formatCsvNumber(s.cursorA!)} s',
          if (s.cursorB != null)
            'cursor B: t = ${formatCsvNumber(s.cursorB!)} s',
          for (final n in s.notes)
            'note at t = ${formatCsvNumber(n.x)} s, '
                '${formatCsvNumber(n.y)} ${n.unit}: ${n.text}',
          if (s.notesText.trim().isNotEmpty) s.notesText.trim(),
        ],
      );
      final path = await api.pickSavePath(
        '$_baseName.csv',
        label: 'CSV',
        extension: 'csv',
        mimeType: 'text/csv',
      );
      if (path == null) return;
      await api.write(path, utf8.encode(csv), mimeType: 'text/csv');
      _snack(l.plotExportSaved(path));
    } catch (e) {
      _snack(l.plotExportFailed(localizedError(e)));
    }
  }

  Future<void> _exportPng() async {
    final l = context.l10n;
    final api = ref.read(plotExportApiProvider);
    try {
      final boundary =
          _exportKey.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (bytes == null) return;
      final path = await api.pickSavePath(
        '$_baseName.png',
        label: 'PNG',
        extension: 'png',
        mimeType: 'image/png',
      );
      if (path == null) return;
      await api.write(path, bytes.buffer.asUint8List(), mimeType: 'image/png');
      _snack(l.plotExportSaved(path));
    } catch (e) {
      _snack(l.plotExportFailed(localizedError(e)));
    }
  }

  // ------------------------------------------------------------------------------------------
  // Build
  // ------------------------------------------------------------------------------------------

  String _sourceLabel(PlotSourceKind k) {
    final l = context.l10n;
    return switch (k) {
      PlotSourceKind.project => l.plotSourceProject,
      PlotSourceKind.schematic => l.plotSourceSchematic,
      PlotSourceKind.field => l.plotSourceField,
      PlotSourceKind.demo => l.plotSourceDemo,
    };
  }

  String _statusText(PlotSourceStatus st) {
    final l = context.l10n;
    return switch (st.phase) {
      PlotSourcePhase.ready => l.plotStatusReady(st.data!.sampleCount),
      PlotSourcePhase.running => l.plotStatusRunning,
      PlotSourcePhase.analytic => l.plotStatusAnalytic,
      PlotSourcePhase.failed => l.plotStatusFailed(st.error ?? ''),
      PlotSourcePhase.none => l.plotStatusNone,
    };
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final s = ref.watch(plotControllerProvider);
    final ctl = ref.read(plotControllerProvider.notifier);
    final status = ref.watch(plotSourceStatusProvider(s.source));
    final data = status.data;
    _useSource(data);

    final lines = data == null ? <_Line>[] : _lines(data, s);
    final selection = data == null ? <String>[] : _selection(s, data);
    final shown = [
      for (final key in selection) ...lines.where((line) => line.key == key),
    ];

    final side = SizedBox(
      width: 300,
      child: ListView(
        key: const Key('plot.side'),
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 16),
        children: [
          DropdownButtonFormField<PlotSourceKind>(
            key: const Key('plot.source'),
            isExpanded: true,
            initialValue: s.source,
            decoration: InputDecoration(labelText: l.plotSourceLabel),
            items: [
              for (final k in PlotSourceKind.values)
                DropdownMenuItem(value: k, child: Text(_sourceLabel(k))),
            ],
            onChanged: (k) {
              if (k != null) ctl.setSource(k);
            },
          ),
          const SizedBox(height: 6),
          Text(
            _statusText(status),
            key: const Key('plot.status'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: status.phase == PlotSourcePhase.failed
                  ? theme.colorScheme.error
                  : null,
            ),
          ),
          if (data != null) ...[
            const SizedBox(height: 12),
            Text(l.plotSignalsHeading, style: theme.textTheme.titleSmall),
            for (final line in lines.where((x) => !x.key.startsWith('expr:')))
              _signalTile(line, selection, ctl),
            const SizedBox(height: 12),
            Text(l.plotComputedHeading, style: theme.textTheme.titleSmall),
            for (final e in s.expressions)
              _expressionTile(
                e,
                lines.where((x) => x.key == e.key).firstOrNull,
                selection,
                ctl,
                data,
              ),
            TextField(
              key: const Key('plot.expr'),
              controller: _exprCtl,
              decoration: InputDecoration(
                labelText: l.plotExprLabel,
                hintText: 'V(out) - V(out_n)',
                errorText: _exprError,
                errorMaxLines: 4,
              ),
              onSubmitted: (_) => _addExpression(data, selection),
            ),
            TextField(
              key: const Key('plot.exprName'),
              controller: _exprNameCtl,
              decoration: InputDecoration(labelText: l.plotExprNameLabel),
              onSubmitted: (_) => _addExpression(data, selection),
            ),
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.tonalIcon(
                key: const Key('plot.exprAdd'),
                onPressed: () => _addExpression(data, selection),
                icon: const Icon(Icons.add),
                label: Text(l.plotExprAdd),
              ),
            ),
            const SizedBox(height: 4),
            Text(l.plotExprHelp, style: theme.textTheme.bodySmall),
          ],
          const SizedBox(height: 16),
          Text(l.plotNotesHeading, style: theme.textTheme.titleSmall),
          TextField(
            key: const Key('plot.notesText'),
            controller: _notesCtl,
            minLines: 2,
            maxLines: 8,
            decoration: InputDecoration(hintText: l.plotNotesHint),
            onChanged: ctl.setNotesText,
          ),
          for (final n in s.notes)
            ListTile(
              key: Key('plot.note.${n.id}'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.push_pin_outlined, size: 18),
              title: Text(n.text),
              subtitle: Text('${formatSi(n.x, 's')} · ${_fmt(n.y, n.unit)}'),
              onTap: () => _noteDialog(
                title: l.plotNoteEditTitle,
                initial: n.text,
                onSave: (t) => ctl.editNote(n.id, t),
              ),
              trailing: IconButton(
                key: Key('plot.noteDelete.${n.id}'),
                tooltip: l.plotDelete,
                icon: const Icon(Icons.delete_outline, size: 18),
                onPressed: () => ctl.removeNote(n.id),
              ),
            ),
        ],
      ),
    );

    final main = data == null
        ? Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                l.plotNoDataHint,
                key: const Key('plot.noData'),
                textAlign: TextAlign.center,
              ),
            ),
          )
        : _main(data, s, ctl, shown);

    return Scaffold(
      appBar: AppBar(title: Text(l.plotTitle)),
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          side,
          const VerticalDivider(width: 1),
          Expanded(child: main),
        ],
      ),
    );
  }

  Widget _signalTile(_Line line, List<String> selection, PlotController ctl) =>
      CheckboxListTile(
        key: Key('plot.signal.${line.key}'),
        dense: true,
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        value: selection.contains(line.key),
        onChanged: (_) => ctl.toggle(line.key, selection),
        title: Row(
          children: [
            Container(width: 12, height: 3, color: line.color),
            const SizedBox(width: 6),
            Expanded(child: Text(line.label)),
            Text(line.unit, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      );

  Widget _expressionTile(
    PlotExpression e,
    _Line? line,
    List<String> selection,
    PlotController ctl,
    PlotDataSource data,
  ) {
    final err = _compute(data, e.expr).error;
    return CheckboxListTile(
      key: Key('plot.signal.${e.key}'),
      dense: true,
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      value: line != null && selection.contains(e.key),
      onChanged: line == null ? null : (_) => ctl.toggle(e.key, selection),
      title: Row(
        children: [
          Container(width: 12, height: 3, color: line?.color ?? Colors.grey),
          const SizedBox(width: 6),
          Expanded(child: Text(e.label)),
          if (line != null)
            Text(line.unit, style: Theme.of(context).textTheme.bodySmall),
          IconButton(
            key: Key('plot.exprDelete.${e.id}'),
            tooltip: context.l10n.plotDelete,
            visualDensity: VisualDensity.compact,
            iconSize: 18,
            icon: const Icon(Icons.close),
            onPressed: () => ctl.removeExpression(e.id),
          ),
        ],
      ),
      subtitle: Text(
        err ?? (e.label == e.expr ? '' : e.expr),
        style: err == null
            ? null
            : TextStyle(color: Theme.of(context).colorScheme.error),
      ),
    );
  }

  Widget _main(
    PlotDataSource data,
    PlotSettings s,
    PlotController ctl,
    List<_Line> shown,
  ) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final view = _view ?? (data.xStart, data.xEnd);
    // One pane per unit, in order of first appearance.
    final units = <String>[];
    for (final line in shown) {
      if (!units.contains(line.unit)) units.add(line.unit);
    }

    final toolbar = Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SegmentedButton<PlotTool>(
          key: const Key('plot.tool'),
          segments: [
            ButtonSegment(
              value: PlotTool.cursor,
              icon: const Icon(Icons.straighten),
              label: Text(l.plotToolCursor),
            ),
            ButtonSegment(
              value: PlotTool.note,
              icon: const Icon(Icons.push_pin_outlined),
              label: Text(l.plotToolNote),
            ),
          ],
          selected: {s.tool},
          onSelectionChanged: (v) => ctl.setTool(v.first),
        ),
        IconButton(
          key: const Key('plot.zoomCursors'),
          tooltip: l.plotZoomCursors,
          icon: const Icon(Icons.fit_screen_outlined),
          onPressed:
              s.cursorA != null && s.cursorB != null && s.cursorA != s.cursorB
              ? () => setState(() {
                  final a = s.cursorA!, b = s.cursorB!;
                  _view = a < b ? (a, b) : (b, a);
                })
              : null,
        ),
        IconButton(
          key: const Key('plot.clearCursors'),
          tooltip: l.plotClearCursors,
          icon: const Icon(Icons.clear_all),
          onPressed: s.cursorA != null || s.cursorB != null
              ? ctl.clearCursors
              : null,
        ),
        IconButton(
          key: const Key('plot.resetView'),
          tooltip: l.plotResetView,
          icon: const Icon(Icons.zoom_out_map),
          onPressed: () => setState(() => _view = (data.xStart, data.xEnd)),
        ),
        PopupMenuButton<String>(
          key: const Key('plot.export'),
          tooltip: l.plotExport,
          icon: const Icon(Icons.download_outlined),
          enabled: shown.isNotEmpty,
          onSelected: (v) =>
              v == 'csv' ? _exportCsv(data, shown, s) : _exportPng(),
          itemBuilder: (_) => [
            PopupMenuItem(
              key: const Key('plot.export.csv'),
              value: 'csv',
              child: Text(l.plotExportCsv),
            ),
            PopupMenuItem(
              key: const Key('plot.export.png'),
              value: 'png',
              child: Text(l.plotExportPng),
            ),
          ],
        ),
        Text(
          s.tool == PlotTool.cursor ? l.plotHintCursor : l.plotHintNote,
          style: theme.textTheme.bodySmall,
        ),
      ],
    );

    Widget pane(String unit) {
      final paneLines = shown.where((x) => x.unit == unit).toList();
      return LinePlot(
        key: Key('plot.pane.$unit'),
        series: [
          for (final line in paneLines)
            PlotSeries(
              label: line.label,
              decimate: line.decimate,
              color: line.color,
            ),
        ],
        xStart: data.xStart,
        xEnd: data.xEnd,
        xUnit: 's',
        yUnit: _axisUnit(unit),
        yFormat: (v) => _fmt(v, unit),
        sampleCount: data.sampleCount,
        autofocus: unit == units.first,
        view: _view,
        onViewChanged: (v) => setState(() => _view = v),
        cursorA: s.cursorA,
        cursorB: s.cursorB,
        onCursorMoved: (c, x) => ctl.setCursor(c == PlotCursor.a, x),
        onTap: (x, y, {required secondary}) {
          if (s.tool == PlotTool.note) {
            _noteDialog(
              title: l.plotNoteAddTitle,
              onSave: (t) => ctl.addNote(x, y, unit, t),
            );
          } else {
            ctl.setCursor(!secondary, x);
          }
        },
        marks: [
          for (final n in s.notes)
            if (n.unit == unit) PlotMark(x: n.x, y: n.y, text: n.text),
        ],
      );
    }

    final plots = units.isEmpty
        ? Center(child: Text(l.plotNothingSelected))
        : Column(
            children: [
              for (final u in units)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: pane(u),
                  ),
                ),
            ],
          );

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          toolbar,
          const SizedBox(height: 8),
          Expanded(
            child: RepaintBoundary(
              key: _exportKey,
              child: ColoredBox(color: theme.colorScheme.surface, child: plots),
            ),
          ),
          if (shown.isNotEmpty) _readout(shown, s, view),
        ],
      ),
    );
  }

  Widget _readout(List<_Line> shown, PlotSettings s, (double, double) view) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final a = s.cursorA, b = s.cursorB;
    final span = a != null && b != null ? plotCursorSpan(xA: a, xB: b) : null;
    final overCursors = a != null && b != null && a != b;
    final head = theme.textTheme.labelSmall?.copyWith(
      fontWeight: FontWeight.bold,
    );
    final cellStyle = theme.textTheme.bodySmall;
    Widget cell(String text, {TextStyle? style, Key? key}) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      child: Text(text, key: key, style: style ?? cellStyle),
    );
    final cursors = [
      'A: ${a == null ? '–' : formatSi(a, 's')}',
      'B: ${b == null ? '–' : formatSi(b, 's')}',
      if (span != null) 'Δt: ${formatSi(span.dx, 's')}',
      if (span?.invDx case final f?) '1/Δt: ${formatSi(f, 'Hz')}',
    ].join('   ');
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(cursors, key: const Key('plot.cursorSpan'), style: head),
          const SizedBox(height: 2),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 180),
            child: SingleChildScrollView(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Table(
                  key: const Key('plot.readout'),
                  defaultColumnWidth: const IntrinsicColumnWidth(),
                  children: [
                    TableRow(
                      children: [
                        cell(l.plotColSignal, style: head),
                        cell('A', style: head),
                        cell('B', style: head),
                        cell('Δ (B − A)', style: head),
                        cell('Δ/Δt', style: head),
                        cell(
                          overCursors ? l.plotColMeanAB : l.plotColMeanView,
                          style: head,
                        ),
                        cell(l.plotColRms, style: head),
                        cell(l.plotColMin, style: head),
                        cell(l.plotColMax, style: head),
                        cell(l.plotColPeakToPeak, style: head),
                      ],
                    ),
                    for (final line in shown)
                      _readoutRow(line, a, b, view, cell),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  TableRow _readoutRow(
    _Line line,
    double? a,
    double? b,
    (double, double) view,
    Widget Function(String, {TextStyle? style, Key? key}) cell,
  ) {
    final u = line.unit;
    final slopeUnit = _axisUnit(u).isEmpty
        ? '1/s'
        : u.endsWith('/s')
        ? '${u.substring(0, u.length - 2)}/s²'
        : '$u/s';
    SignalReadout? r;
    try {
      r = line.readout(a, b, view.$1, view.$2);
    } catch (_) {
      r = null;
    }
    final st = r?.stats;
    return TableRow(
      key: ValueKey('plot.readout.${line.key}'),
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(width: 6),
            Container(width: 10, height: 10, color: line.color),
            cell(line.label),
          ],
        ),
        cell(_fmt(r?.yA, u)),
        cell(_fmt(r?.yB, u)),
        cell(_fmt(r?.dy, u), key: Key('plot.readout.${line.key}.dy')),
        cell(r?.slope == null ? '–' : formatSiAny(r!.slope!, slopeUnit)),
        cell(_fmt(st?.mean, u), key: Key('plot.readout.${line.key}.mean')),
        cell(_fmt(st?.rms, u)),
        cell(_fmt(st?.min, u)),
        cell(_fmt(st?.max, u)),
        cell(_fmt(st?.peakToPeak, u)),
      ],
    );
  }
}

/// Text input of a note; returns the text, or null if cancelled.
class _NoteDialog extends StatefulWidget {
  const _NoteDialog({required this.title, required this.initial});

  final String title, initial;

  @override
  State<_NoteDialog> createState() => _NoteDialogState();
}

class _NoteDialogState extends State<_NoteDialog> {
  late final _ctl = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      key: const Key('plot.noteText'),
      controller: _ctl,
      autofocus: true,
      maxLines: 3,
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.l10n.plotCancel),
      ),
      FilledButton(
        key: const Key('plot.noteSave'),
        onPressed: () => Navigator.pop(context, _ctl.text),
        child: Text(context.l10n.plotNoteSave),
      ),
    ],
  );
}

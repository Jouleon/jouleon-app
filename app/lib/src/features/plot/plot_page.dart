// Plot screen: the waveforms of a simulation run (project, schematic editor, 2D field
// transient or the demo signal) with computed signals, two measurement cursors with deltas and
// window statistics, notes, and CSV / PNG export.
//
// Every number comes from Rust: decimation, cursor values, Δ, mean, RMS and the computed
// signals (`jouleon_core::circuit::signal_expr`). Dart only arranges and formats them.
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../encyclopedia/encyclopedia.dart';
import '../encyclopedia/book_button.dart';
import '../../developer_pages.dart';
import '../../layout.dart';
import '../../messages.dart';
import '../../rust/api.dart';
import '../../rust/spectrum.dart';
import '../../units.dart';
import '../../widgets/line_plot.dart';
import '../../../l10n/l10n.dart';
import '../../rust/optimizer.dart' show ProjectSweepDto;
import '../project/project_controller.dart' show projectProvider;
import '../results/results_format.dart' show resultDeviceLabel;
import '../schematic/schematic_api.dart' show schematicApiProvider;
import '../schematic/schematic_run.dart' show schematicRunProvider;
import '../sweep/sweep_model.dart';
import '../sweep/sweep_view.dart';
import '../switching/pick_edge.dart';
import 'plot_controller.dart';
import 'plot_data_source.dart';
import 'plot_export.dart';
import 'plot_format.dart';
import 'plot_power.dart';
import 'plot_spectrum.dart';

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
    required this.waveform,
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

  /// All samples in Rust, for the spectrum and the power.
  final _Computed Function() waveform;
}

/// A computed signal of the current source, or why it could not be computed.
class _Computed {
  _Computed(this.signal, this.error);

  final ComputedSignal? signal;
  final String? error;
}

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

  /// Bumped on local state changes, so the plot menu sheet (phones) rebuilds too.
  final _sheetTick = ValueNotifier<int>(0);

  /// Shared visible x range of all panes; `null` shows everything.
  (double, double)? _view;

  /// Source the cache and the view belong to.
  PlotDataSource? _data;
  final Map<String, _Computed> _computed = {};

  /// Results of the spectrum and the power of the current source, by their inputs.
  final Map<Object, Object> _analyses = {};

  /// The page is in front (not a tab behind another one).
  bool _visible = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Shown (again) after a run: the newest source with data, once the statuses are watched.
    // The tab of the page stays built while another one is in front.
    final visible = Visibility.of(context);
    if (visible && !_visible) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _autoSelect(opened: true),
      );
    }
    _visible = visible;
  }

  /// The sources the source list offers; the demo signal only in developer builds (or when
  /// it is shown).
  List<PlotSourceKind> _listedSources(PlotSourceKind current) => [
    for (final k in PlotSourceKind.values)
      if (k != PlotSourceKind.demo ||
          ref.watch(developerPagesProvider) ||
          current == k)
        k,
  ];

  /// Picks the source to show. On opening the page after new runs ([opened]): the most
  /// recently calculated source with data. Otherwise only when the shown source has nothing
  /// to show: the most recent one that has. A source chosen by hand stays while it has data
  /// and nothing new was calculated.
  void _autoSelect({required bool opened}) {
    if (!mounted) return;
    final ctl = ref.read(plotControllerProvider.notifier);
    final recency = ref.read(plotSourceRecencyProvider);
    final fresh = ctl.markRunsSeen(recency.version);
    final current = ref.read(plotControllerProvider).source;
    bool has(PlotSourceKind k) =>
        k != PlotSourceKind.demo &&
        plotSourceHasData(ref.read(plotSourceStatusProvider(k)));
    if (has(current) && !(opened && fresh)) return;
    final best = recency.order.where(has).firstOrNull;
    if (best != null) ctl.setSource(best);
  }

  @override
  void dispose() {
    _freeComputed();
    _exprCtl.dispose();
    _exprNameCtl.dispose();
    _notesCtl.dispose();
    _sheetTick.dispose();
    super.dispose();
  }

  void _freeComputed() {
    for (final c in _computed.values) {
      c.signal?.waveform.dispose();
    }
    _computed.clear();
    _analyses.clear();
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
    final palette = plotColorsOf(Theme.of(context));
    Color color() => palette[k++ % palette.length];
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
          waveform: () => _compute(data, sig.name),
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
          waveform: () => c,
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
      _sheetTick.value++;
      return;
    }
    ref
        .read(plotControllerProvider.notifier)
        .addExpression(expr, _exprNameCtl.text, current);
    _exprCtl.clear();
    _exprNameCtl.clear();
    setState(() => _exprError = null);
    _sheetTick.value++;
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
  // Spectrum and power
  // ------------------------------------------------------------------------------------------

  /// The evaluated range in s: between the cursors, else the visible one.
  (double, double) _range(PlotDataSource data, PlotSettings s) {
    final a = s.cursorA, b = s.cursorB;
    if (a == null || b == null || a == b) {
      return _view ?? (data.xStart, data.xEnd);
    }
    return a < b ? (a, b) : (b, a);
  }

  /// Fundamental frequency in Hz: the entered one, else that of the calculated circuit.
  double? _fundamental(PlotSettings s) {
    if (s.fundamental case final f?) return f.f1;
    final schematic = switch (s.source) {
      // The drawing of the run, not the one that is being edited.
      PlotSourceKind.schematic => ref.watch(
        schematicRunProvider.select((x) => x.runDoc),
      ),
      PlotSourceKind.project => ref.watch(
        projectProvider.select(
          (x) => x.calculated?.project.study.circuit?.schematic,
        ),
      ),
      _ => null,
    };
    if (schematic == null) return null;
    return _analysis(('fundamental', schematic), () {
      try {
        return (plotFundamental(schematic: schematic),);
      } catch (_) {
        return const (null,);
      }
    }).$1;
  }

  /// The result of [compute] for the inputs [key], kept until another run is shown.
  T _analysis<T extends Object>(Object key, T Function() compute) {
    if (_analyses[key] case final T known) return known;
    if (_analyses.length > 200) _analyses.clear();
    return _analyses[key] = compute();
  }

  List<SignalSpectrum> _spectra(
    PlotDataSource data,
    PlotSettings s,
    List<_Line> shown,
  ) {
    final (x0, x1) = _range(data, s);
    final f1 = _fundamental(s);
    return [
      for (final line in shown)
        () {
          final r = _analysis<(SpectrumDto?, String?)>(
            (line.key, x0, x1, f1, s.orders),
            () {
              final w = line.waveform();
              if (w.signal == null) return (null, w.error);
              try {
                final r = plotSpectrum(
                  signal: w.signal!.waveform,
                  xMin: x0,
                  xMax: x1,
                  f1: f1,
                  orders: s.orders,
                );
                return (r, null);
              } catch (e) {
                return (null, localizedError(e));
              }
            },
          );
          return (
            label: line.label,
            unit: line.unit,
            color: line.color,
            spectrum: r.$1,
            error: r.$2,
          );
        }(),
    ];
  }

  /// Power of the chosen phases; without result and error while a signal is missing.
  (PowerResultDto?, String?) _power(
    PlotDataSource data,
    PlotSettings s,
    List<_Line> lines,
  ) {
    final (x0, x1) = _range(data, s);
    final f1 = _fundamental(s);
    final p = s.power;
    _Line? line(String? key) => lines.where((x) => x.key == key).firstOrNull;
    final phases = [
      for (final x in p.phases)
        if ((line(x.v), line(x.i)) case (final v?, final i?)) (v, i, x.reverse),
    ];
    if (phases.length < p.phases.length) return (null, null);
    final key = (
      [for (final (v, i, r) in phases) '${v.key}\n${i.key}\n$r'].join('\n'),
      (x0, x1, f1, p.limit, p.rSce),
    );
    return _analysis(key, () {
      final signals = PowerSignals();
      try {
        for (final (v, i, reverse) in phases) {
          final (wv, wi) = (v.waveform(), i.waveform());
          if (wv.signal == null || wi.signal == null) {
            return (null, wv.error ?? wi.error);
          }
          signals.add(
            v: wv.signal!.waveform,
            i: wi.signal!.waveform,
            reverse: reverse,
          );
        }
        final r = signals.analyse(
          xMin: x0,
          xMax: x1,
          f1: f1,
          limit: p.limit,
          rSce: p.rSce,
        );
        return (r, null);
      } catch (e) {
        return (null, localizedError(e));
      } finally {
        signals.dispose();
      }
    });
  }

  // ------------------------------------------------------------------------------------------
  // Export
  // ------------------------------------------------------------------------------------------

  String get _baseName => switch (ref.read(plotControllerProvider).mode) {
    PlotMode.time => 'jouleon-plot',
    PlotMode.spectrum => 'jouleon-spectrum',
    PlotMode.power => 'jouleon-power',
  };

  void _snack(String text) =>
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(text)));

  /// Saves [bytes] through the save dialog, or with [share] through the share sheet.
  Future<void> _deliver(
    String name,
    Uint8List bytes, {
    required String label,
    required String extension,
    required String mimeType,
    required bool share,
  }) async {
    final l = context.l10n;
    final api = ref.read(plotExportApiProvider);
    if (share) {
      await api.share(name, bytes, mimeType: mimeType, title: l.plotShare);
      return;
    }
    final path = await api.pickSavePath(
      name,
      label: label,
      extension: extension,
      mimeType: mimeType,
    );
    if (path == null) return;
    await api.write(path, bytes, mimeType: mimeType);
    _snack(l.plotExportSaved(path));
  }

  /// The CSV text of the spectrum or the power; `null` in the view of the curves.
  String? _analysisCsv(
    PlotDataSource data,
    List<_Line> shown,
    PlotSettings s,
  ) => switch (s.mode) {
    PlotMode.time => null,
    PlotMode.spectrum => spectrumCsv(_spectra(data, s, shown)),
    PlotMode.power => powerCsv(
      _power(data, s, _lines(data, s)).$1!,
      limit: harmonicLimitsBuiltin()
          .where((x) => x.id == s.power.limit)
          .firstOrNull
          ?.name,
    ),
  };

  Future<void> _exportCsv(
    PlotDataSource data,
    List<_Line> shown,
    PlotSettings s, {
    bool share = false,
  }) async {
    final l = context.l10n;
    final (x0, x1) = _view ?? (data.xStart, data.xEnd);
    try {
      final csv =
          _analysisCsv(data, shown, s) ??
          buildPlotCsv(
            [
              for (final line in shown)
                (
                  header: plotAxisUnit(line.unit).isEmpty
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
      await _deliver(
        '$_baseName.csv',
        utf8.encode(csv),
        label: 'CSV',
        extension: 'csv',
        mimeType: 'text/csv',
        share: share,
      );
    } catch (e) {
      _snack(l.plotExportFailed(localizedError(e)));
    }
  }

  Future<void> _exportPng({bool share = false}) async {
    final l = context.l10n;
    try {
      final boundary =
          _exportKey.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (bytes == null) return;
      await _deliver(
        '$_baseName.png',
        bytes.buffer.asUint8List(),
        label: 'PNG',
        extension: 'png',
        mimeType: 'image/png',
        share: share,
      );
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
      PlotSourceKind.sweep => l.plotSourceSweep,
    };
  }

  /// Entry of the source list: a source without anything to show is greyed and marked
  /// "(no data)".
  Widget _sourceItem(PlotSourceKind k) {
    final label = _sourceLabel(k);
    if (k == PlotSourceKind.demo) return Text(label);
    final phase = ref.watch(plotSourceStatusProvider(k)).phase;
    final empty = switch (phase) {
      PlotSourcePhase.none ||
      PlotSourcePhase.analytic ||
      PlotSourcePhase.failed => true,
      _ => false,
    };
    if (!empty) return Text(label, key: Key('plot.source.${k.name}'));
    return Text(
      context.l10n.plotSourceNoData(label),
      key: Key('plot.source.${k.name}.noData'),
      style: TextStyle(color: Theme.of(context).disabledColor),
    );
  }

  String _statusText(PlotSourceStatus st) {
    final l = context.l10n;
    return switch (st.phase) {
      PlotSourcePhase.ready => l.plotStatusReady(st.data!.sampleCount),
      PlotSourcePhase.running => l.plotStatusRunning,
      PlotSourcePhase.analytic => l.plotStatusAnalytic,
      PlotSourcePhase.failed => l.plotStatusFailed(
        withoutCalculationFailed(st.error ?? ''),
      ),
      PlotSourcePhase.none => l.plotStatusNone,
      PlotSourcePhase.sweep => l.plotStatusSweep(st.sweep!.out.points.length),
    };
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final s = ref.watch(plotControllerProvider);
    final ctl = ref.read(plotControllerProvider.notifier);
    final status = ref.watch(plotSourceStatusProvider(s.source));
    final data = status.data;
    _useSource(data);
    // A source whose signals appear while the page is shown (e.g. a switching-mode run that
    // finishes) counts as the newest run; a new run is picked when the shown source is empty.
    for (final k in _listedSources(s.source)) {
      if (k == PlotSourceKind.demo) continue;
      ref.listen(plotSourceStatusProvider(k), (prev, next) {
        if (!plotSourceHasData(prev) && plotSourceHasData(next)) {
          ref.read(plotSourceRecencyProvider.notifier).touch(k);
        }
      });
    }
    ref.listen(plotSourceRecencyProvider, (_, _) => _autoSelect(opened: false));

    final lines = data == null ? <_Line>[] : _lines(data, s);
    final selection = data == null ? <String>[] : _selection(s, data);
    final shown = [
      for (final key in selection) ...lines.where((line) => line.key == key),
    ];

    final narrow = windowSizeOf(context) != WindowSize.expanded;
    final side = SizedBox(
      width: 300,
      child: ListView(
        key: const Key('plot.side'),
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 16),
        children: _sideChildren(s, ctl, status, data, lines, selection),
      ),
    );

    final main = status.sweep != null
        ? _sweepView(status.sweep!)
        : data == null
        ? Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                // Narrow layout: the source status sits in the menu sheet, so say it here.
                narrow ? _statusText(status) : l.plotNoDataHint,
                key: const Key('plot.noData'),
                textAlign: TextAlign.center,
              ),
            ),
          )
        : _main(data, s, ctl, lines, shown, narrow: narrow);

    return Scaffold(
      // On phones the app shell's bar carries the title, in a pane its tab does.
      appBar: isCompact(context) || isInPane(context)
          ? null
          : AppBar(title: Text(l.plotTitle)),
      body: narrow
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (data == null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: _menuButton(),
                    ),
                  ),
                Expanded(child: main),
              ],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                side,
                const VerticalDivider(width: 1),
                Expanded(child: main),
              ],
            ),
    );
  }

  /// The last sweep (line plot, heatmap and curve family; [SweepResultView]). The output
  /// choice is the project's when the sweep is the project's current one.
  Widget _sweepView(ProjectSweepResult r) {
    final st = ref.watch(projectProvider);
    final current = st.project.sweep;
    final own = current != null && sameAxes(r.sweep, current);
    List<SweepTargetOption> targets;
    try {
      targets = sweepTargetsFor(st.file, ref.read(schematicApiProvider));
    } catch (_) {
      targets = const [];
    }
    final out = r.out;
    return ListView(
      key: const Key('plot.sweep'),
      padding: const EdgeInsets.all(16),
      children: [
        SweepResultView(
          out: out,
          targets: [
            for (final (k, a) in r.sweep.axes.indexed)
              targets.where((t) => t.matches(a)).firstOrNull ??
                  SweepTargetOption(
                    label: k < out.axisNames.length ? out.axisNames[k] : '',
                    unit: k < out.axisUnits.length ? out.axisUnits[k] : '',
                  ),
          ],
          selected: own ? current.outputs : r.sweep.outputs,
          onSelect: own
              ? (keys) => ref
                    .read(projectProvider.notifier)
                    .setSweep(
                      ProjectSweepDto(axes: current.axes, outputs: keys),
                    )
              : null,
          plotHeight: 360,
          deviceLabel: (id) => resultDeviceLabel(st.project, id),
        ),
      ],
    );
  }

  /// Opens the plot menu (source, signals, expressions, notes) on narrow screens.
  Widget _menuButton() => FilledButton.tonalIcon(
    key: const Key('plot.menu'),
    onPressed: _openMenu,
    icon: const Icon(Icons.tune),
    label: Text(context.l10n.plotMenu),
  );

  void _openMenu() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        minChildSize: 0.3,
        maxChildSize: 0.95,
        builder: (_, scroll) => Consumer(
          builder: (context, ref, _) => ListenableBuilder(
            listenable: _sheetTick,
            builder: (context, _) {
              final s = ref.watch(plotControllerProvider);
              final ctl = ref.read(plotControllerProvider.notifier);
              final status = ref.watch(plotSourceStatusProvider(s.source));
              final data = status.data;
              _useSource(data);
              final lines = data == null ? <_Line>[] : _lines(data, s);
              final selection = data == null ? <String>[] : _selection(s, data);
              return ListView(
                key: const Key('plot.sheet'),
                controller: scroll,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                children: _sideChildren(s, ctl, status, data, lines, selection),
              );
            },
          ),
        ),
      ),
    );
  }

  /// Source picker, signal list, computed signals and notes (side panel or menu sheet).
  List<Widget> _sideChildren(
    PlotSettings s,
    PlotController ctl,
    PlotSourceStatus status,
    PlotDataSource? data,
    List<_Line> lines,
    List<String> selection,
  ) {
    final l = context.l10n;
    final theme = Theme.of(context);
    return [
      // Re-created when the source changes from outside (picked after a run).
      KeyedSubtree(
        key: ValueKey(s.source),
        child: DropdownButtonFormField<PlotSourceKind>(
          key: const Key('plot.source'),
          isExpanded: true,
          initialValue: s.source,
          decoration: InputDecoration(labelText: l.plotSourceLabel),
          items: [
            for (final k in _listedSources(s.source))
              DropdownMenuItem(value: k, child: _sourceItem(k)),
          ],
          onChanged: (k) {
            if (k != null) ctl.setSource(k);
          },
        ),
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
          subtitle: Text('${formatSi(n.x, 's')} · ${plotValue(n.y, n.unit)}'),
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
    ];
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
    List<_Line> lines,
    List<_Line> shown, {
    required bool narrow,
  }) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final view = _view ?? (data.xStart, data.xEnd);
    final api = ref.read(plotExportApiProvider);
    final edges = edgesOf(data);
    // The tool is kept while another source is shown.
    final tool = s.tool == PlotTool.edge && edges == null
        ? PlotTool.cursorA
        : s.tool;
    // One pane per unit, in order of first appearance.
    final units = <String>[];
    for (final line in shown) {
      if (!units.contains(line.unit)) units.add(line.unit);
    }

    Widget export({required bool enabled}) => PopupMenuButton<String>(
      key: const Key('plot.export'),
      tooltip: l.plotExport,
      icon: const Icon(Icons.download_outlined),
      enabled: enabled,
      onSelected: (v) => switch (v) {
        'csv' => _exportCsv(data, shown, s),
        'csv-share' => _exportCsv(data, shown, s, share: true),
        'png-share' => _exportPng(share: true),
        _ => _exportPng(),
      },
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
        if (api.canShare) ...[
          PopupMenuItem(
            key: const Key('plot.share.csv'),
            value: 'csv-share',
            child: Text(l.plotShareCsv),
          ),
          PopupMenuItem(
            key: const Key('plot.share.png'),
            value: 'png-share',
            child: Text(l.plotSharePng),
          ),
        ],
      ],
    );
    final modes = SegmentedButton<PlotMode>(
      key: const Key('plot.mode'),
      showSelectedIcon: false,
      segments: [
        ButtonSegment(value: PlotMode.time, label: Text(l.plotModeTime)),
        ButtonSegment(
          value: PlotMode.spectrum,
          label: Text(l.plotModeSpectrum),
        ),
        ButtonSegment(value: PlotMode.power, label: Text(l.plotModePower)),
      ],
      selected: {s.mode},
      onSelectionChanged: (v) => ctl.setMode(v.first),
    );
    final mode = s.mode == PlotMode.time
        ? modes
        : WithBook(Article.spectrumPower, child: modes);
    if (s.mode != PlotMode.time) {
      return _analysisView(data, s, ctl, lines, shown, [
        if (narrow) _menuButton(),
        mode,
      ], export);
    }

    final toolbar = Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (narrow) _menuButton(),
        mode,
        SegmentedButton<PlotTool>(
          key: const Key('plot.tool'),
          showSelectedIcon: false,
          segments: [
            ButtonSegment(
              value: PlotTool.cursorA,
              icon: const Icon(Icons.straighten),
              label: Text(l.plotToolCursorA),
              tooltip: l.plotToolCursorATooltip,
            ),
            ButtonSegment(
              value: PlotTool.cursorB,
              icon: const Icon(Icons.straighten),
              label: Text(l.plotToolCursorB),
              tooltip: l.plotToolCursorBTooltip,
            ),
            ButtonSegment(
              value: PlotTool.note,
              icon: const Icon(Icons.push_pin_outlined),
              label: Text(l.plotToolNote),
            ),
          ],
          emptySelectionAllowed: true,
          selected: {if (tool != PlotTool.edge) tool},
          // A second click on the chosen tool keeps it.
          onSelectionChanged: (v) {
            if (v.isNotEmpty) ctl.setTool(v.first);
          },
        ),
        if (edges != null)
          PickEdgeChip(
            selected: tool == PlotTool.edge,
            onSelected: (on) =>
                ctl.setTool(on ? PlotTool.edge : PlotTool.cursorA),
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
        export(enabled: shown.isNotEmpty),
        Text(switch (tool) {
          PlotTool.note => l.plotHintNote,
          PlotTool.edge => l.plotHintEdge,
          _ when narrow => l.plotHintTouch,
          _ => l.plotHintCursor,
        }, style: theme.textTheme.bodySmall),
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
        yUnit: plotAxisUnit(unit),
        yFormat: (v) => plotValue(v, unit),
        sampleCount: data.sampleCount,
        showStatus: !narrow,
        autofocus: unit == units.first,
        view: _view,
        onViewChanged: (v) => setState(() => _view = v),
        cursorA: s.cursorA,
        cursorB: s.cursorB,
        onCursorMoved: (c, x) => ctl.setCursor(c == PlotCursor.a, x),
        onTap: (x, y, {required secondary}) {
          switch (tool) {
            case PlotTool.edge:
              lookAtEdge(context, ref, edges!, x);
            case PlotTool.note:
              _noteDialog(
                title: l.plotNoteAddTitle,
                onSave: (t) => ctl.addNote(x, y, unit, t),
              );
            case PlotTool.cursorB:
              ctl.setCursor(false, x);
            case PlotTool.cursorA:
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
          if (shown.isNotEmpty) _readout(shown, s, view, narrow: narrow),
        ],
      ),
    );
  }

  /// The view of the spectrum or the power with its toolbar: [first], the inputs and [export].
  Widget _analysisView(
    PlotDataSource data,
    PlotSettings s,
    PlotController ctl,
    List<_Line> lines,
    List<_Line> shown,
    List<Widget> first,
    Widget Function({required bool enabled}) export,
  ) {
    final l = context.l10n;
    final spectrum = s.mode == PlotMode.spectrum;
    final spectra = spectrum
        ? _spectra(data, s, shown)
        : const <SignalSpectrum>[];
    final (power, powerError) = spectrum
        ? (null, null)
        : _power(data, s, lines);
    final toolbar = Wrap(
      spacing: 12,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ...first,
        SizedBox(
          width: 170,
          child: PlotNumberField(
            key: const Key('plot.fundamental'),
            label: l.plotFundamental,
            value: _fundamental(s),
            unit: 'Hz',
            onChanged: ctl.setFundamental,
          ),
        ),
        if (spectrum) ...[
          SizedBox(
            width: 110,
            child: PlotNumberField(
              key: const Key('plot.orders'),
              label: l.plotOrders,
              value: s.orders.toDouble(),
              max: maxSpectrumOrders,
              mandatory: true,
              onChanged: (v) => ctl.setOrders(v!.round()),
            ),
          ),
          SegmentedButton<bool>(
            key: const Key('plot.decibel'),
            showSelectedIcon: false,
            segments: [
              ButtonSegment(value: false, label: Text(l.field2dScaleLinear)),
              const ButtonSegment(value: true, label: Text('dB')),
            ],
            selected: {s.decibel},
            onSelectionChanged: (v) => ctl.setDecibel(v.first),
          ),
        ],
        export(
          enabled: spectrum
              ? spectra.any((x) => x.spectrum != null)
              : power != null,
        ),
        Text(l.plotAnalysisRange, style: Theme.of(context).textTheme.bodySmall),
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
            child: !spectrum
                ? PowerView(
                    settings: s.power,
                    signals: [
                      for (final x in lines)
                        (key: x.key, label: x.label, unit: x.unit),
                    ],
                    limits: harmonicLimitsBuiltin(),
                    onChanged: ctl.setPower,
                    exportKey: _exportKey,
                    result: power,
                    error: powerError,
                  )
                : shown.isEmpty
                ? Center(child: Text(l.plotNothingSelected))
                : SpectrumView(
                    spectra: spectra,
                    decibel: s.decibel,
                    exportKey: _exportKey,
                  ),
          ),
        ],
      ),
    );
  }

  Widget _readout(
    List<_Line> shown,
    PlotSettings s,
    (double, double) view, {
    required bool narrow,
  }) {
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
            constraints: BoxConstraints(maxHeight: narrow ? 140 : 180),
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
    final slopeUnit = plotAxisUnit(u).isEmpty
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
        cell(plotValue(r?.yA, u)),
        cell(plotValue(r?.yB, u)),
        cell(plotValue(r?.dy, u), key: Key('plot.readout.${line.key}.dy')),
        cell(r?.slope == null ? '–' : formatSiAny(r!.slope!, slopeUnit)),
        cell(plotValue(st?.mean, u), key: Key('plot.readout.${line.key}.mean')),
        cell(plotValue(st?.rms, u)),
        cell(plotValue(st?.min, u)),
        cell(plotValue(st?.max, u)),
        cell(plotValue(st?.peakToPeak, u)),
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

import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../rust/api.dart';
import '../../units.dart';
import '../../widgets/line_plot.dart';
import 'results_format.dart';
import 'results_providers.dart';
import '../../messages.dart';
import '../../../l10n/l10n.dart';

/// Largest point count `project_sweep` accepts.
const maxSweepPoints = 10000;

/// Sweep of one operating-point parameter: pick parameter, range and points, then plot total
/// loss, per-device loss and T_j over it. Every number comes from `project_sweep` in Rust;
/// a point that failed there is a gap in the curves.
class SweepPanel extends ConsumerStatefulWidget {
  const SweepPanel({super.key, required this.project});

  final ProjectDto project;

  @override
  ConsumerState<SweepPanel> createState() => _SweepPanelState();
}

class _SweepPanelState extends ConsumerState<SweepPanel> {
  late SweepParamInfo _param;
  final _from = TextEditingController();
  final _to = TextEditingController();
  final _n = TextEditingController(text: '41');
  String? _inputError;
  SweepRequest? _request;

  List<SweepParamInfo> get _params =>
      sweepParamsFor(widget.project.study.topology);

  @override
  void initState() {
    super.initState();
    _selectParam(_params.first);
  }

  @override
  void didUpdateWidget(SweepPanel old) {
    super.didUpdateWidget(old);
    if (old.project.study.topology != widget.project.study.topology) {
      _request = null;
      _selectParam(_params.first);
    }
  }

  @override
  void dispose() {
    _from.dispose();
    _to.dispose();
    _n.dispose();
    super.dispose();
  }

  void _selectParam(SweepParamInfo p) {
    _param = p;
    final (lo, hi) = defaultSweepRange(widget.project, p.param);
    _from.text = _plain(lo);
    _to.text = _plain(hi);
  }

  // Editable text of a value in the SI base unit (no prefix, so it parses back unchanged).
  static String _plain(double v) {
    final s = v.toStringAsPrecision(6);
    return s.contains('e') || !s.contains('.')
        ? s
        : s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  }

  void _run() {
    final from = parseSi(_from.text), to = parseSi(_to.text);
    final n = int.tryParse(_n.text.trim());
    String? err;
    if (from == null || to == null) {
      err = context.l10n.resultsSweepRangeError;
    } else if (from >= to) {
      err = context.l10n.resultsSweepOrderError;
    } else if (n == null || n < 2 || n > maxSweepPoints) {
      err = context.l10n.resultsSweepPointsError(maxSweepPoints);
    }
    setState(() {
      _inputError = err;
      if (err == null) {
        // Validated above: from < to, so the plot's x ascends.
        _request = (
          project: widget.project,
          param: _param.param,
          from: from!,
          to: to!,
          n: n!,
        );
      }
    });
    if (_request case final r? when err == null) {
      ref.read(lastSweepRequestProvider.notifier).set(r);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final unit = _param.unit;
    final request = _request;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            DropdownMenu<SweepParamInfo>(
              key: const Key('sweep.param'),
              label: Text(context.l10n.resultsSweepParameterLabel),
              width: 280,
              initialSelection: _param,
              dropdownMenuEntries: [
                for (final p in _params)
                  DropdownMenuEntry(
                    value: p,
                    label: p.unit.isEmpty ? p.label : '${p.label} [${p.unit}]',
                  ),
              ],
              onSelected: (p) {
                if (p != null) setState(() => _selectParam(p));
              },
            ),
            _field('sweep.from', context.l10n.resultsSweepFrom, _from, unit),
            _field('sweep.to', context.l10n.resultsSweepTo, _to, unit),
            _field('sweep.n', context.l10n.resultsSweepPoints, _n, ''),
            FilledButton.icon(
              key: const Key('sweep.run'),
              onPressed: _run,
              icon: const Icon(Icons.show_chart),
              label: Text(context.l10n.resultsSweepRunButton),
            ),
          ],
        ),
        if (_inputError != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _inputError!,
              key: const Key('sweep.inputError'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        const SizedBox(height: 16),
        if (request != null)
          ref
              .watch(sweepProvider(request))
              .when(
                loading: () => const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                ),
                error: (e, _) => Text(
                  context.l10n.resultsSweepFailed(localizedError(e)),
                  key: const Key('sweep.error'),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
                data: (points) => SweepPlots(
                  points: points,
                  param: sweepParamsFor(request.project.study.topology)
                      .firstWhere((p) => p.param == request.param),
                ),
              ),
      ],
    );
  }

  Widget _field(String key, String label, TextEditingController c, String u) =>
      SizedBox(
        width: 130,
        child: TextField(
          key: Key(key),
          controller: c,
          decoration: InputDecoration(
            labelText: label,
            suffixText: u.isEmpty ? null : u,
            isDense: true,
            border: const OutlineInputBorder(),
          ),
          onSubmitted: (_) => _run(),
        ),
      );
}

/// Plots of a finished sweep: losses (total and per device) in W and T_j per device in °C
/// over the swept parameter. Failed points (balance null) are NaN, i.e. gaps.
class SweepPlots extends StatelessWidget {
  const SweepPlots({super.key, required this.points, required this.param});

  final List<SweepPoint> points;
  final SweepParamInfo param;

  /// Height of each plot in logical px.
  static const double plotHeight = 300;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final failed = points.where((p) => p.balance == null).toList();
    final ok = points.where((p) => p.balance != null).toList();
    if (points.length < 2 || ok.isEmpty) {
      return Text(
        failed.isEmpty
            ? context.l10n.resultsSweepTooFewPoints
            : context.l10n.resultsSweepNoPoint(
                localizedError(failed.first.error!),
              ),
        key: const Key('sweep.error'),
        style: TextStyle(color: theme.colorScheme.error),
      );
    }
    final x = Float64List.fromList([for (final p in points) p.value]);
    Float64List ys(double? Function(LossBalance b) f) => Float64List.fromList([
      for (final p in points)
        (p.balance == null ? null : f(p.balance!)) ?? double.nan,
    ]);
    PlotSeries series(String label, Float64List y, [Color? color]) =>
        PlotSeries(
          label: label,
          color: color,
          decimate: (lo, hi, _) => samplesInRange(x, y, lo, hi),
        );
    double? byId(LossBalance b, String id, double Function(DeviceLoss) f) {
      for (final d in b.devices) {
        if (d.id == id) return f(d);
      }
      return null;
    }

    final devices = ok.first.balance!.devices;
    final lossSeries = [
      series(
        context.l10n.resultsSweepSeriesTotal,
        ys((b) => b.totalW),
        theme.colorScheme.onSurface,
      ),
      for (var i = 0; i < devices.length; i++)
        series(
          roleLabel(devices[i].role),
          ys((b) => byId(b, devices[i].id, (d) => d.totalW)),
          plotPalette[i % plotPalette.length],
        ),
    ];
    final tjSeries = [
      for (var i = 0; i < devices.length; i++)
        series(
          roleLabel(devices[i].role),
          ys((b) => byId(b, devices[i].id, (d) => d.tJ)),
          plotPalette[i % plotPalette.length],
        ),
    ];
    final xLabel = param.unit.isEmpty
        ? param.label
        : '${param.label} [${param.unit}]';
    Widget plot(
      String key,
      String title,
      List<PlotSeries> s,
      PlotFormatter fy,
    ) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.textTheme.titleSmall),
        SizedBox(
          height: plotHeight,
          child: LinePlot(
            key: Key(key),
            series: s,
            xStart: x.first,
            xEnd: x.last,
            xFormat: param.format,
            yFormat: fy,
            showStatus: false,
            autofocus: false,
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 72, top: 2),
          child: Text(xLabel, style: theme.textTheme.labelMedium),
        ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (failed.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              context.l10n.resultsSweepPointsFailed(
                failed.length,
                points.length,
                param.format(failed.first.value),
                localizedError(failed.first.error!),
              ),
              key: const Key('sweep.failed'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        plot(
          'sweep.lossPlot',
          context.l10n.resultsSweepLossPlotTitle,
          lossSeries,
          (v) => formatSi(v, 'W'),
        ),
        const SizedBox(height: 16),
        plot(
          'sweep.tjPlot',
          context.l10n.resultsSweepTjPlotTitle,
          tjSeries,
          formatCelsius,
        ),
      ],
    );
  }
}

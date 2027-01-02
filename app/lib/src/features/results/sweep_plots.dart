// Plots of a finished one-parameter `project_sweep` with its full loss balance (the PDF
// report's sweep and its golden test). The interactive sweep is `features/sweep/` (#286).
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../rust/api.dart';
import '../../units.dart';
import '../../widgets/line_plot.dart';
import 'results_format.dart';
import '../../messages.dart';
import '../../../l10n/l10n.dart';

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
    final palette = plotColorsOf(theme);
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
          palette[i % palette.length],
        ),
    ];
    final tjSeries = [
      for (var i = 0; i < devices.length; i++)
        series(
          roleLabel(devices[i].role),
          ys((b) => byId(b, devices[i].id, (d) => d.tJ)),
          palette[i % palette.length],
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

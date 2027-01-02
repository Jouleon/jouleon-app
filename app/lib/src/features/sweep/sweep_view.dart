// Result of the unified sweep (#286): output selector, then a line plot per unit for one axis,
// a heatmap plus a curve family for two axes, and a slice selector for the third axis. Used
// inline by the sweep panel and as the "Sweep" source of the plot tab.
//
// Presentation only: every value comes from `project_sweep_grid_controlled` (Rust).
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../rust/optimizer.dart';
import '../../widgets/heatmap.dart';
import '../../widgets/line_plot.dart';
import '../../messages.dart';
import '../../../l10n/l10n.dart';
import 'sweep_model.dart';

/// Shows [out]; [selected] are the output keys to plot (empty: [defaultOutputs]),
/// [onSelect] changes them (`null`: fixed selection).
class SweepResultView extends StatefulWidget {
  const SweepResultView({
    super.key,
    required this.out,
    required this.targets,
    this.selected = const [],
    this.onSelect,
    this.plotHeight = 280,
    this.deviceLabel,
  });

  final ProjectSweepOutput out;

  /// Axis targets of the sweep, in axis order (labels and number formats).
  final List<SweepTargetOption> targets;
  final List<String> selected;
  final ValueChanged<List<String>>? onSelect;
  final double plotHeight;

  /// Readable name of a device id of the per-device outputs (`loss:<id>`, `t_j:<id>`);
  /// `null`: the id.
  final String Function(String id)? deviceLabel;

  String outputLabel(String key) => sweepOutputLabel(key, device: deviceLabel);

  @override
  State<SweepResultView> createState() => _SweepResultViewState();
}

class _SweepResultViewState extends State<SweepResultView> {
  int _slice = 0;

  ProjectSweepOutput get out => widget.out;

  List<String> get _selected {
    final keys = {for (final o in out.outputs) o.key};
    final s = widget.selected.where(keys.contains).toList();
    return s.isEmpty ? defaultOutputs(out) : s;
  }

  SweepTargetOption _target(int k) => k < widget.targets.length
      ? widget.targets[k]
      : SweepTargetOption(label: out.axisNames[k], unit: out.axisUnits[k]);

  int _output(String key) => out.outputs.indexWhere((o) => o.key == key);

  double _value(ProjectSweepPointDto p, int k) =>
      k < 0 || k >= p.values.length ? double.nan : (p.values[k] ?? double.nan);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = context.l10n;
    final n = out.points.length;
    final failed = out.failed.toInt();
    final firstError = out.points
        .where((p) => p.error != null)
        .map((p) => p.error!)
        .firstOrNull;
    final selected = _selected;
    return Column(
      key: const Key('sweep.result'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          failed > 0
              ? l.sweepSummaryFailed(
                  n,
                  failed,
                  localizedError(firstError ?? ''),
                )
              : l.sweepSummary(n),
          key: const Key('sweep.summary'),
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final o in out.outputs)
              FilterChip(
                key: Key('sweep.output.${o.key}'),
                label: Text(widget.outputLabel(o.key)),
                selected: selected.contains(o.key),
                onSelected: widget.onSelect == null
                    ? null
                    : (on) {
                        final next = [...selected];
                        if (on) {
                          next.add(o.key);
                        } else if (next.length > 1) {
                          next.remove(o.key);
                        }
                        widget.onSelect!(next);
                      },
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (out.axisValues.length == 1)
          ..._lines(context, selected)
        else
          ..._grid(context, selected),
      ],
    );
  }

  /// One axis: one line plot per unit of the selected outputs, over the ascending axis.
  List<Widget> _lines(BuildContext context, List<String> selected) {
    final theme = Theme.of(context);
    final t = _target(0);
    final order = [for (var i = 0; i < out.points.length; i++) i]
      ..sort((a, b) => out.points[a].x[0].compareTo(out.points[b].x[0]));
    final x = Float64List.fromList([for (final i in order) out.points[i].x[0]]);
    if (x.length < 2 || !(x.first < x.last)) {
      return [
        Text(context.l10n.sweepTooFewPoints, key: const Key('sweep.tooFew')),
      ];
    }
    final palette = plotColorsOf(theme);
    final byUnit = <String, List<String>>{};
    for (final k in selected) {
      final unit = out.outputs[_output(k)].unit;
      byUnit.putIfAbsent(unit, () => []).add(k);
    }
    var color = 0;
    return [
      for (final MapEntry(key: unit, value: keys) in byUnit.entries) ...[
        SizedBox(
          height: widget.plotHeight,
          child: LinePlot(
            key: Key('sweep.plot.$unit'),
            series: [
              for (final key in keys)
                () {
                  final y = Float64List.fromList([
                    for (final i in order) _value(out.points[i], _output(key)),
                  ]);
                  return PlotSeries(
                    label: widget.outputLabel(key),
                    color: palette[color++ % palette.length],
                    decimate: (lo, hi, _) => samplesInRange(x, y, lo, hi),
                  );
                }(),
            ],
            xStart: x.first,
            xEnd: x.last,
            xFormat: t.format,
            yFormat: (v) => formatSweepValue(v, unit),
            showStatus: false,
            autofocus: false,
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 72, top: 2, bottom: 12),
          child: Text(t.axisLabel, style: theme.textTheme.labelMedium),
        ),
      ],
    ];
  }

  /// Two or three axes: heatmap of the first selected output over axes 0 × 1 (at the chosen
  /// value of axis 2) and its curve family over axis 0, one curve per value of axis 1.
  List<Widget> _grid(BuildContext context, List<String> selected) {
    final theme = Theme.of(context);
    final palette = plotColorsOf(theme);
    final axes = out.axisValues;
    if (axes.length < 2) return const [];
    final nx = axes[0].length, ny = axes[1].length;
    final nz = axes.length > 2 ? axes[2].length : 1;
    final slice = _slice.clamp(0, nz - 1);
    final key = selected.isEmpty ? null : selected.first;
    if (key == null) return const [];
    final k = _output(key);
    final unit = out.outputs[k].unit;
    final values = Float64List(nx * ny);
    final ok = List<bool>.filled(nx * ny, true);
    for (var i = 0; i < nx; i++) {
      for (var j = 0; j < ny; j++) {
        final p = out.points[(i * ny + j) * nz + slice];
        values[i * ny + j] = _value(p, k);
        ok[i * ny + j] = p.error == null;
      }
    }
    final tx = _target(0), ty = _target(1);
    final order = [for (var i = 0; i < nx; i++) i]
      ..sort((a, b) => axes[0][a].compareTo(axes[0][b]));
    final x = Float64List.fromList([for (final i in order) axes[0][i]]);
    // Curve family: at most 12 curves (every m-th value of axis 1).
    final step = (ny / 12).ceil().clamp(1, ny);
    return [
      if (nz > 1)
        Row(
          children: [
            Text('${_target(2).label}: ${_target(2).format(axes[2][slice])}'),
            Expanded(
              child: Slider(
                key: const Key('sweep.slice'),
                value: slice.toDouble(),
                min: 0,
                max: (nz - 1).toDouble(),
                divisions: nz - 1,
                onChanged: (v) => setState(() => _slice = v.round()),
              ),
            ),
          ],
        ),
      Text(widget.outputLabel(key), style: theme.textTheme.titleSmall),
      SizedBox(
        height: widget.plotHeight + 80,
        child: Heatmap(
          key: const Key('sweep.heatmap'),
          xValues: axes[0],
          yValues: axes[1],
          values: values,
          feasible: ok,
          xLabel: tx.axisLabel,
          yLabel: ty.axisLabel,
          xFormat: tx.format,
          yFormat: ty.format,
          valueFormat: (v) => formatSweepValue(v, unit),
        ),
      ),
      const SizedBox(height: 12),
      if (x.length >= 2 && x.first < x.last) ...[
        SizedBox(
          height: widget.plotHeight,
          child: LinePlot(
            key: const Key('sweep.family'),
            series: [
              for (var j = 0; j < ny; j += step)
                () {
                  final y = Float64List.fromList([
                    for (final i in order) values[i * ny + j],
                  ]);
                  return PlotSeries(
                    label: '${ty.label} = ${ty.format(axes[1][j])}',
                    color: palette[(j ~/ step) % palette.length],
                    decimate: (lo, hi, _) => samplesInRange(x, y, lo, hi),
                  );
                }(),
            ],
            xStart: x.first,
            xEnd: x.last,
            xFormat: tx.format,
            yFormat: (v) => formatSweepValue(v, unit),
            showStatus: false,
            autofocus: false,
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 72, top: 2),
          child: Text(tx.axisLabel, style: theme.textTheme.labelMedium),
        ),
      ],
    ];
  }
}

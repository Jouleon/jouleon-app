// Surrogate-assisted optimisation on the optimizer page (v2.13.0): the switch with model and
// rounds, the progress (phase, round, kernel runs) and the result: the best kernel point, a
// table of the kernel-checked points with the surrogate's estimate ± σ next to the kernel
// value, and a plot of the estimate with its band ± 2σ against the kernel value per checked
// point.
//
// Every number shown as a result is a kernel run (one project calculation in Rust,
// `project_surrogate_optimize_controlled`); the surrogate's values are labelled as estimates
// and never applied, exported or reported. Dart only formats and maps values to pixels.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../encyclopedia/encyclopedia.dart';
import '../encyclopedia/book_button.dart';
import '../../rust/optimizer.dart';
import '../../rust/params.dart';
import '../../units.dart';
import '../studies/study_widgets.dart';
import 'optimizer_page.dart' show objectiveLabel, formatObjective;
import 'surrogate_run.dart';
import '../../../l10n/l10n.dart';

/// Display text of the uncertainty [s] of an objective value (efficiency: percentage points
/// of η; temperature: K).
String formatObjectiveSpread(OptimizerObjectiveDto o, double s) => switch (o) {
  OptimizerObjectiveDto.totalLoss => formatSi(s, 'W', digits: 3),
  OptimizerObjectiveDto.efficiency => '${formatFixedDecimals(100 * s, 3)} %',
  OptimizerObjectiveDto.maxJunctionTemperature =>
    '${formatFixedDecimals(s, 2)} K',
};

/// Plot value of an objective value [v] (efficiency: η in % instead of −η) and its axis text.
({
  double Function(double) value,
  double Function(double) spread,
  String Function(double) tick,
})
objectiveAxis(OptimizerObjectiveDto o) => switch (o) {
  OptimizerObjectiveDto.totalLoss => (
    value: (v) => v,
    spread: (s) => s,
    tick: (v) => formatSi(v, 'W', digits: 3),
  ),
  OptimizerObjectiveDto.efficiency => (
    value: (v) => -100 * v,
    spread: (s) => 100 * s,
    tick: (v) => '${formatFixedDecimals(v, 2)} %',
  ),
  OptimizerObjectiveDto.maxJunctionTemperature => (
    value: (v) => v,
    spread: (s) => s,
    tick: formatCelsius,
  ),
};

/// Name of a surrogate model in the interface.
String surrogateModelLabel(SurrogateModelDto m) => switch (m) {
  SurrogateModelDto.rbf => currentL10n.optimizerSurrogateModelRbf,
  SurrogateModelDto.mlp => currentL10n.optimizerSurrogateModelMlp,
};

/// Name of the reason why the kernel evaluated a point.
String surrogateRoleLabel(SurrogateRoleDto r) => switch (r) {
  SurrogateRoleDto.initial => currentL10n.optimizerSurrogateRoleInitial,
  SurrogateRoleDto.best => currentL10n.optimizerSurrogateRoleBest,
  SurrogateRoleDto.uncertain => currentL10n.optimizerSurrogateRoleUncertain,
  SurrogateRoleDto.pareto => currentL10n.optimizerSurrogateRolePareto,
};

String _phaseLabel(SurrogatePhaseDto p) => switch (p) {
  SurrogatePhaseDto.sampling => currentL10n.optimizerSurrogatePhaseSampling,
  SurrogatePhaseDto.fitting => currentL10n.optimizerSurrogatePhaseFitting,
  SurrogatePhaseDto.searching => currentL10n.optimizerSurrogatePhaseSearching,
  SurrogatePhaseDto.checking => currentL10n.optimizerSurrogatePhaseChecking,
};

/// Indices into [SurrogateOutputDto.points] of the table rows: the points checked in the
/// rounds and the best point; with [showInitial] also the start sample. Call order.
List<int> surrogateTableRows(
  SurrogateOutputDto r, {
  required bool showInitial,
}) => [
  for (var i = 0; i < r.points.length; i++)
    if (showInitial ||
        r.points[i].role != SurrogateRoleDto.initial ||
        i == r.bestIndex)
      i,
];

/// One checked point of the plot: its number in call order (1-based, as in the table), its
/// round, the kernel value (`null` when the run failed) and the surrogate's estimate (mean and
/// σ), all in the plot's unit.
class SurrogatePlotPoint {
  const SurrogatePlotPoint({
    required this.number,
    required this.round,
    required this.kernel,
    required this.mean,
    required this.std,
    required this.best,
  });

  final int number;
  final int round;
  final double? kernel;
  final double mean;
  final double std;
  final bool best;
}

/// The plot points of [r]: every kernel-checked point with an estimate (the start sample has
/// none), in call order, mapped to the plot unit of [o].
List<SurrogatePlotPoint> surrogatePlotPoints(
  SurrogateOutputDto r,
  OptimizerObjectiveDto o,
) {
  final axis = objectiveAxis(o);
  return [
    for (var i = 0; i < r.points.length; i++)
      if (r.points[i].estimate case final e?)
        SurrogatePlotPoint(
          number: i + 1,
          round: r.points[i].round,
          kernel: r.points[i].kernel.objective == null
              ? null
              : axis.value(r.points[i].kernel.objective!),
          mean: axis.value(e.objective),
          std: axis.spread(e.objectiveStd),
          best: i == r.bestIndex,
        ),
  ];
}

/// Switch "Surrogate-assisted (fast)" with model and rounds.
class SurrogateOptionsPanel extends ConsumerWidget {
  const SurrogateOptionsPanel({super.key, required this.enabled});

  /// `false` while a run is in progress.
  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(surrogateSettingsProvider);
    final ctl = ref.read(surrogateSettingsProvider.notifier);
    final theme = Theme.of(context);
    final maxRounds = surrogateMaxRounds();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          key: const Key('optimizer.surrogate.switch'),
          contentPadding: EdgeInsets.zero,
          title: Text(context.l10n.optimizerSurrogateSwitch),
          subtitle: Text(
            context.l10n.optimizerSurrogateSwitchHint(surrogateMaxParameters()),
            style: theme.textTheme.bodySmall,
          ),
          value: s.enabled,
          onChanged: enabled ? ctl.setEnabled : null,
        ),
        if (s.enabled) ...[
          const SizedBox(height: 4),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              DropdownMenu<SurrogateModelDto>(
                key: const Key('optimizer.surrogate.model'),
                label: Text(context.l10n.optimizerSurrogateModelLabel),
                width: 240,
                enabled: enabled,
                initialSelection: s.options.model,
                dropdownMenuEntries: [
                  for (final m in SurrogateModelDto.values)
                    DropdownMenuEntry(value: m, label: surrogateModelLabel(m)),
                ],
                onSelected: (m) {
                  if (m != null) ctl.setModel(m);
                },
              ),
              SiField(
                key: const Key('optimizer.surrogate.maxRounds'),
                label: context.l10n.optimizerSurrogateMaxRoundsLabel(maxRounds),
                value: s.options.maxRounds.toDouble(),
                unit: '',
                prefix: false,
                width: 190,
                onChanged: (v) {
                  if (v != null &&
                      v >= 1 &&
                      v <= maxRounds &&
                      v == v.roundToDouble()) {
                    ctl.setMaxRounds(v.toInt());
                  }
                },
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            context.l10n.optimizerSurrogateHint,
            key: const Key('optimizer.surrogate.hint'),
            style: theme.textTheme.bodySmall,
          ),
        ],
      ],
    );
  }
}

/// Progress bar of a running surrogate optimisation, polled every 200 ms from the Rust
/// [SurrogateControl]: kernel runs against their upper bound, phase and round; with the
/// cancel button.
class SurrogateStatusBar extends StatefulWidget {
  const SurrogateStatusBar({
    super.key,
    required this.progress,
    required this.onCancel,
  });

  final SurrogateProgressDto? Function() progress;
  final VoidCallback onCancel;

  @override
  State<SurrogateStatusBar> createState() => _SurrogateStatusBarState();
}

class _SurrogateStatusBarState extends State<SurrogateStatusBar> {
  Timer? _timer;
  SurrogateProgressDto? _p;

  @override
  void initState() {
    super.initState();
    _p = widget.progress();
    _timer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      final p = widget.progress();
      if (p != _p) setState(() => _p = p);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = _p;
    final started = p != null && p.kernelRunsMax > 0;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LinearProgressIndicator(
                key: const Key('optimizer.surrogate.busy'),
                value: started && p.kernelRuns > 0
                    ? p.fraction.clamp(0.0, 1.0)
                    : null,
              ),
              if (started)
                Text(
                  p.round == 0
                      ? context.l10n.optimizerSurrogateProgressSampling(
                          p.kernelRuns,
                          p.kernelRunsMax,
                        )
                      : context.l10n.optimizerSurrogateProgressRound(
                          p.round,
                          p.maxRounds,
                          _phaseLabel(p.phase),
                          p.kernelRuns,
                          p.kernelRunsMax,
                        ),
                  key: const Key('optimizer.surrogate.progressText'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        OutlinedButton.icon(
          key: const Key('run.cancel'),
          onPressed: widget.onCancel,
          icon: const Icon(Icons.stop),
          label: Text(context.l10n.studiesRunCancelButton),
        ),
      ],
    );
  }
}

/// Result of a surrogate run: the best kernel point with "apply", the plot and the table of
/// the kernel-checked points.
class SurrogateResultCard extends StatefulWidget {
  const SurrogateResultCard({
    super.key,
    required this.result,
    required this.settings,
    required this.infos,
    required this.onApply,
  });

  final SurrogateOutputDto result;
  final OptimizerSettingsDto settings;
  final Map<ProjectParameterDto, ParameterInfo> infos;

  /// Applies the proposed project file of the best kernel point (after confirmation).
  final void Function(SurrogateOutputDto) onApply;

  @override
  State<SurrogateResultCard> createState() => _SurrogateResultCardState();
}

class _SurrogateResultCardState extends State<SurrogateResultCard> {
  bool _showInitial = false;

  String _param(int k, double v) {
    final p = widget.settings.parameters[k].parameter;
    final info = widget.infos[p];
    return info == null ? '$v' : formatParameter(info, v);
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.result;
    final s = widget.settings;
    final l = context.l10n;
    final theme = Theme.of(context);
    final nParams = math.min(r.x.length, s.parameters.length);
    final objective = objectiveLabel(s.objective).$1;
    final initial = r.points
        .where((p) => p.role == SurrogateRoleDto.initial)
        .length;
    return Card(
      key: const Key('optimizer.surrogate.result'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            WithBook(
              Article.surrogate,
              child: Text(
                l.optimizerSurrogateBestHeading,
                style: theme.textTheme.titleSmall,
              ),
            ),
            for (var k = 0; k < nParams; k++)
              Text(
                '${parameterLabel(s.parameters[k].parameter)}: '
                '${_param(k, r.x[k])}',
                key: Key('optimizer.surrogate.best.$k'),
              ),
            Text(
              l.optimizerSurrogateKernelValue(
                objective,
                formatObjective(s.objective, r.objective),
              ),
              key: const Key('optimizer.surrogate.bestObjective'),
            ),
            Text(
              l.optimizerSurrogateStatus(
                r.feasible ? l.optimizerFeasible : l.optimizerInfeasible,
                r.converged
                    ? l.optimizerConverged
                    : l.optimizerSurrogateNotConverged,
                surrogateModelLabel(r.model),
                r.kernelRuns,
                r.failedRuns,
                r.rounds,
                r.maxRounds,
              ),
              key: const Key('optimizer.surrogate.status'),
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            FilledButton.tonalIcon(
              key: const Key('optimizer.surrogate.apply'),
              onPressed: () => widget.onApply(r),
              icon: const Icon(Icons.check),
              label: Text(l.optimizerApplyButton),
            ),
            const SizedBox(height: 4),
            Text(
              l.optimizerSurrogateKernelNote,
              style: theme.textTheme.bodySmall,
            ),
            const Divider(height: 24),
            Text(
              l.optimizerSurrogatePlotTitle,
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            SurrogateEstimatePlot(
              key: const Key('optimizer.surrogate.plot'),
              points: surrogatePlotPoints(r, s.objective),
              tick: objectiveAxis(s.objective).tick,
            ),
            const SizedBox(height: 4),
            Text(
              l.optimizerSurrogatePlotNote,
              style: theme.textTheme.bodySmall,
            ),
            const Divider(height: 24),
            Wrap(
              spacing: 12,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  l.optimizerSurrogateTableTitle,
                  style: theme.textTheme.titleSmall,
                ),
                FilterChip(
                  key: const Key('optimizer.surrogate.showInitial'),
                  label: Text(l.optimizerSurrogateShowInitial(initial)),
                  selected: _showInitial,
                  onSelected: (v) => setState(() => _showInitial = v),
                ),
              ],
            ),
            const SizedBox(height: 4),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: _table(context, r, s, nParams, objective),
            ),
          ],
        ),
      ),
    );
  }

  Widget _table(
    BuildContext context,
    SurrogateOutputDto r,
    OptimizerSettingsDto s,
    int nParams,
    String objective,
  ) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final bold = const TextStyle(fontWeight: FontWeight.bold);
    return DataTable(
      key: const Key('optimizer.surrogate.table'),
      columnSpacing: 20,
      columns: [
        DataColumn(
          label: Text(l.optimizerSurrogateColumnNumber),
          numeric: true,
        ),
        DataColumn(label: Text(l.optimizerSurrogateColumnRound), numeric: true),
        DataColumn(label: Text(l.optimizerSurrogateColumnRole)),
        for (var k = 0; k < nParams; k++)
          DataColumn(label: Text(parameterLabel(s.parameters[k].parameter))),
        DataColumn(label: Text(l.optimizerSurrogateColumnKernel(objective))),
        DataColumn(label: Text(l.optimizerSurrogateColumnEstimate)),
      ],
      rows: [
        for (final i in surrogateTableRows(r, showInitial: _showInitial))
          _row(
            context,
            r,
            s,
            nParams,
            i,
            i == r.bestIndex ? bold : null,
            theme,
            l,
          ),
      ],
    );
  }

  DataRow _row(
    BuildContext context,
    SurrogateOutputDto r,
    OptimizerSettingsDto s,
    int nParams,
    int i,
    TextStyle? style,
    ThemeData theme,
    AppLocalizations l,
  ) {
    final p = r.points[i];
    final best = i == r.bestIndex;
    final kernel = p.kernel.objective;
    final kernelText = kernel == null
        ? l.optimizerNotComputable
        : p.kernel.feasible
        ? formatObjective(s.objective, kernel)
        : l.optimizerSurrogateInfeasibleValue(
            formatObjective(s.objective, kernel),
          );
    final e = p.estimate;
    return DataRow(
      selected: best,
      cells: [
        DataCell(
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (best)
                Tooltip(
                  message: l.optimizerSurrogateBestTooltip,
                  child: Icon(
                    Icons.star,
                    key: const Key('optimizer.surrogate.bestMark'),
                    size: 16,
                    color: theme.colorScheme.primary,
                  ),
                ),
              Text(
                '${i + 1}',
                key: Key('optimizer.surrogate.row.$i'),
                style: style,
              ),
            ],
          ),
        ),
        DataCell(Text('${p.round}', style: style)),
        DataCell(Text(surrogateRoleLabel(p.role), style: style)),
        for (var k = 0; k < nParams && k < p.kernel.x.length; k++)
          DataCell(Text(_param(k, p.kernel.x[k]), style: style)),
        DataCell(
          kernel == null && p.kernel.error != null
              ? Tooltip(
                  message: p.kernel.error!,
                  child: Text(kernelText, style: style),
                )
              : Text(kernelText, style: style),
        ),
        DataCell(
          Text(
            e == null
                ? '–'
                : l.optimizerSurrogateEstimateValue(
                    formatObjective(s.objective, e.objective),
                    formatObjectiveSpread(s.objective, e.objectiveStd),
                  ),
            key: Key('optimizer.surrogate.estimate.$i'),
            style:
                style?.copyWith(fontStyle: FontStyle.italic) ??
                const TextStyle(fontStyle: FontStyle.italic),
          ),
        ),
      ],
    );
  }
}

/// Estimate against kernel value per checked point: for each point (x: call order, rounds
/// separated by dashed lines) the surrogate's band mean ± 2σ (shaded bar), its mean (open
/// circle) and the kernel value (filled dot); the best kernel point is ringed.
class SurrogateEstimatePlot extends StatelessWidget {
  const SurrogateEstimatePlot({
    super.key,
    required this.points,
    required this.tick,
    this.height = 220,
  });

  final List<SurrogatePlotPoint> points;

  /// Axis text of a value in the plot's unit.
  final String Function(double) tick;
  final double height;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = SurrogatePlotColors(
      band: theme.colorScheme.primary.withValues(alpha: 0.22),
      estimate: theme.colorScheme.primary,
      kernel: theme.colorScheme.tertiary,
      best: theme.colorScheme.error,
      grid: theme.colorScheme.outlineVariant,
    );
    final text = theme.textTheme.labelSmall!.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final l = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: height,
          child: CustomPaint(
            size: Size.infinite,
            painter: SurrogatePlotPainter(
              points: points,
              tick: tick,
              roundLabel: l.optimizerSurrogatePlotRound,
              colors: colors,
              text: text,
            ),
          ),
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 16,
          runSpacing: 4,
          children: [
            _LegendItem(_Mark.kernel, l.optimizerSurrogateLegendKernel, colors),
            _LegendItem(
              _Mark.estimate,
              l.optimizerSurrogateLegendEstimate,
              colors,
            ),
            _LegendItem(_Mark.band, l.optimizerSurrogateLegendBand, colors),
            _LegendItem(_Mark.best, l.optimizerSurrogateLegendBest, colors),
          ],
        ),
      ],
    );
  }
}

/// Colours of [SurrogatePlotPainter].
class SurrogatePlotColors {
  const SurrogatePlotColors({
    required this.band,
    required this.estimate,
    required this.kernel,
    required this.best,
    required this.grid,
  });

  final Color band, estimate, kernel, best, grid;
}

enum _Mark { kernel, estimate, band, best }

void _paintMark(Canvas c, _Mark m, Offset at, SurrogatePlotColors colors) {
  switch (m) {
    case _Mark.kernel:
      c.drawCircle(at, 3.2, Paint()..color = colors.kernel);
    case _Mark.estimate:
      c.drawCircle(
        at,
        3.5,
        Paint()
          ..color = colors.estimate
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4,
      );
    case _Mark.band:
      c.drawRect(
        Rect.fromCenter(center: at, width: 7, height: 14),
        Paint()..color = colors.band,
      );
    case _Mark.best:
      c.drawCircle(
        at,
        6.5,
        Paint()
          ..color = colors.best
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6,
      );
  }
}

class _LegendItem extends StatelessWidget {
  const _LegendItem(this.mark, this.label, this.colors);

  final _Mark mark;
  final String label;
  final SurrogatePlotColors colors;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      CustomPaint(
        size: const Size(16, 16),
        painter: _LegendPainter(mark, colors),
      ),
      const SizedBox(width: 4),
      Text(label, style: Theme.of(context).textTheme.bodySmall),
    ],
  );
}

class _LegendPainter extends CustomPainter {
  _LegendPainter(this.mark, this.colors);

  final _Mark mark;
  final SurrogatePlotColors colors;

  @override
  void paint(Canvas canvas, Size size) =>
      _paintMark(canvas, mark, size.center(Offset.zero), colors);

  @override
  bool shouldRepaint(_LegendPainter old) => old.mark != mark;
}

/// Painter of [SurrogateEstimatePlot]; public for tests of the value range.
class SurrogatePlotPainter extends CustomPainter {
  SurrogatePlotPainter({
    required this.points,
    required this.tick,
    required this.roundLabel,
    required this.colors,
    required this.text,
  });

  final List<SurrogatePlotPoint> points;
  final String Function(double) tick;
  final String Function(int round) roundLabel;
  final SurrogatePlotColors colors;
  final TextStyle text;

  static const double left = 72, bottom = 6, top = 16, right = 8;

  /// y range of the plot: kernel values and estimate means with 8 % margin. The bands may
  /// reach beyond it and are clipped, so one very uncertain point does not flatten the rest.
  (double, double) yRange() {
    final v = [
      for (final p in points) ...[p.mean, ?p.kernel],
    ].where((x) => x.isFinite).toList();
    if (v.isEmpty) return (0, 1);
    var lo = v.reduce(math.min), hi = v.reduce(math.max);
    if (!(hi > lo)) {
      final d = lo == 0 ? 1.0 : lo.abs() * 0.05;
      lo -= d;
      hi += d;
    }
    final pad = 0.08 * (hi - lo);
    return (lo - pad, hi + pad);
  }

  void _label(Canvas c, String s, Offset at, {bool alignRight = false}) {
    final tp = TextPainter(
      text: TextSpan(text: s, style: text),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(c, alignRight ? at - Offset(tp.width, tp.height / 2) : at);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final plot = Rect.fromLTRB(left, top, w - right, h - bottom);
    if (plot.width <= 0 || plot.height <= 0) return;
    final (lo, hi) = yRange();
    double yOf(double v) => plot.top + (1 - (v - lo) / (hi - lo)) * plot.height;
    final gridPaint = Paint()
      ..color = colors.grid
      ..strokeWidth = 1;
    for (var i = 0; i <= 4; i++) {
      final v = lo + (hi - lo) * i / 4;
      final y = yOf(v);
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), gridPaint);
      _label(canvas, tick(v), Offset(plot.left - 4, y), alignRight: true);
    }
    if (points.isEmpty) return;
    final dx = plot.width / points.length;
    double xOf(int i) => plot.left + (i + 0.5) * dx;
    // Round separators and labels.
    for (var i = 0; i < points.length; i++) {
      if (i == 0 || points[i].round != points[i - 1].round) {
        final x = plot.left + i * dx;
        if (i > 0) {
          for (var y = plot.top; y < plot.bottom; y += 6) {
            canvas.drawLine(
              Offset(x, y),
              Offset(x, math.min(y + 3, plot.bottom)),
              gridPaint,
            );
          }
        }
        var n = 1;
        while (i + n < points.length &&
            points[i + n].round == points[i].round) {
          n++;
        }
        if (n * dx >= 48) {
          _label(canvas, roundLabel(points[i].round), Offset(x + 3, 0));
        }
      }
    }
    canvas.save();
    canvas.clipRect(plot);
    final barWidth = math.max(2.0, math.min(10.0, 0.6 * dx));
    for (var i = 0; i < points.length; i++) {
      final p = points[i];
      final x = xOf(i);
      if (p.mean.isFinite && p.std.isFinite) {
        canvas.drawRect(
          Rect.fromLTRB(
            x - barWidth / 2,
            yOf(p.mean + 2 * p.std),
            x + barWidth / 2,
            yOf(p.mean - 2 * p.std),
          ),
          Paint()..color = colors.band,
        );
        _paintMark(canvas, _Mark.estimate, Offset(x, yOf(p.mean)), colors);
      }
      if (p.kernel case final k? when k.isFinite) {
        _paintMark(canvas, _Mark.kernel, Offset(x, yOf(k)), colors);
        if (p.best) _paintMark(canvas, _Mark.best, Offset(x, yOf(k)), colors);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(SurrogatePlotPainter old) =>
      old.points != points || old.colors != colors || old.text != text;
}

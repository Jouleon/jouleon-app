// context.l10n.optimizerTitle page (V20-APP-02): the optimizer settings of the open project (1 to 3
// parameters with bounds, objective, constraints), a grid sweep over them (line plot for one
// parameter, heatmap for two, heatmap slices for three) and the optimizer run. "Besten Punkt
// übernehmen" shows the project diff and applies it only after the user confirms.
//
// No physics here: every point and the search are Rust (`optimizer_sweep_controlled`,
// `optimizer_run_controlled`); the diff is `project_file_diff`.
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../device_limits.dart';
import '../../platform.dart';
import '../../rust/api.dart';
import '../../rust/optimizer.dart';
import '../../rust/params.dart';
import '../../units.dart';
import '../../widgets/colormap.dart';
import '../../widgets/line_plot.dart';
import '../project/project_controller.dart';
import '../project/project_edit.dart';
import '../studies/study_run.dart';
import '../studies/study_widgets.dart';
import '../../../l10n/l10n.dart';

export '../../device_limits.dart' show maxGridPoints;

/// Bridge calls of the page; tests may override them.
class OptimizerApi {
  const OptimizerApi();

  Future<GridSweepOutput> sweep(
    ProjectFileDto f,
    OptimizerSettingsDto s,
    int points,
    SpacingDto spacing,
    FieldControl c,
  ) => optimizerSweepControlled(
    file: f,
    settings: s,
    points: points,
    spacing: spacing,
    control: c,
  );

  Future<OptimizationOutput> optimize(
    ProjectFileDto f,
    OptimizerSettingsDto s,
    FieldControl c,
  ) => optimizerRunControlled(file: f, settings: s, control: c);
}

final optimizerApiProvider = Provider<OptimizerApi>(
  (ref) => const OptimizerApi(),
);

/// Settings and grid of the last sweep with its result.
typedef SweepRun = ({OptimizerSettingsDto settings, GridSweepOutput out});

final gridSweepRunProvider =
    NotifierProvider<GridSweepController, StudyRun<SweepRun>>(
      GridSweepController.new,
    );

class GridSweepController extends Notifier<StudyRun<SweepRun>> {
  @override
  StudyRun<SweepRun> build() => const StudyRun();

  Future<void> run(int points, SpacingDto spacing) {
    final st = ref.read(projectProvider);
    final s = st.project.optimizer!;
    final api = ref.read(optimizerApiProvider);
    return runStudy<SweepRun>(
      call: (c) async =>
          (settings: s, out: await api.sweep(st.file, s, points, spacing, c)),
      emit: (v) => state = v,
      isCurrent: (c) => identical(state.control, c),
      previous: state.result,
    );
  }

  void cancel() => state.control?.cancel();
}

final optimizationRunProvider =
    NotifierProvider<OptimizationController, StudyRun<OptimizationOutput>>(
      OptimizationController.new,
    );

class OptimizationController extends Notifier<StudyRun<OptimizationOutput>> {
  @override
  StudyRun<OptimizationOutput> build() => const StudyRun();

  Future<void> run() {
    final st = ref.read(projectProvider);
    final api = ref.read(optimizerApiProvider);
    return runStudy<OptimizationOutput>(
      call: (c) => api.optimize(st.file, st.project.optimizer!, c),
      emit: (v) => state = v,
      isCurrent: (c) => identical(state.control, c),
    );
  }

  void cancel() => state.control?.cancel();

  /// Forgets the result (after it was applied).
  void clear() => state = const StudyRun();
}

OptimizerSettingsDto _settings(
  OptimizerSettingsDto s, {
  List<OptimizerParameterDto>? parameters,
  OptimizerObjectiveDto? objective,
  double? Function()? tJMax,
  double? Function()? bPeakMax,
  OptimizerMethodDto? Function()? method,
  int? Function()? maxEvaluations,
  double? Function()? penaltyWeight,
}) => OptimizerSettingsDto(
  parameters: parameters ?? s.parameters,
  objective: objective ?? s.objective,
  tJMax: tJMax != null ? tJMax() : s.tJMax,
  bPeakMax: bPeakMax != null ? bPeakMax() : s.bPeakMax,
  method: method != null ? method() : s.method,
  xTol: s.xTol,
  maxEvaluations: maxEvaluations != null ? maxEvaluations() : s.maxEvaluations,
  penaltyWeight: penaltyWeight != null ? penaltyWeight() : s.penaltyWeight,
);

/// German label and unit of an objective.
(String, String) objectiveLabel(OptimizerObjectiveDto o) => switch (o) {
  OptimizerObjectiveDto.totalLoss => (
    currentL10n.optimizerObjectiveTotalLoss,
    'W',
  ),
  OptimizerObjectiveDto.efficiency => (
    currentL10n.optimizerObjectiveEfficiency,
    '',
  ),
  OptimizerObjectiveDto.maxJunctionTemperature => (
    currentL10n.optimizerObjectiveMaxTj,
    '°C',
  ),
};

/// Display text of an objective value (efficiency: the objective is −η).
String formatObjective(OptimizerObjectiveDto o, double v) => switch (o) {
  OptimizerObjectiveDto.totalLoss => formatSi(v, 'W'),
  OptimizerObjectiveDto.efficiency => currentL10n.optimizerEfficiencyValue(
    formatFixedDecimals(-100 * v, 3),
  ),
  OptimizerObjectiveDto.maxJunctionTemperature => formatCelsius(v),
};

class OptimizerPage extends ConsumerStatefulWidget {
  const OptimizerPage({super.key});

  @override
  ConsumerState<OptimizerPage> createState() => _OptimizerPageState();
}

class _OptimizerPageState extends ConsumerState<OptimizerPage> {
  double _points = 11;
  SpacingDto _spacing = SpacingDto.linear;

  void _set(OptimizerSettingsDto? s) {
    final p = ref.read(projectProvider).project;
    ref.read(projectProvider.notifier).update(p.copyWith(optimizer: () => s));
  }

  double _fSw(ProjectDto p) =>
      p.study.buck?.fSw ?? p.study.halfBridge?.fSw ?? p.study.b6?.fSw ?? 1e5;

  Future<void> _applyBest(OptimizationOutput r) async {
    final st = ref.read(projectProvider);
    final changes = projectFileDiff(old: st.file, new_: r.best);
    final ok = await confirmProjectChanges(
      context,
      title: context.l10n.optimizerApplyConfirmTitle,
      changes: changes,
    );
    if (!ok) return;
    ref.read(projectProvider.notifier).update(r.best.project);
    ref.read(optimizationRunProvider.notifier).clear();
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(projectProvider);
    final project = st.project;
    final s = project.optimizer;
    final theme = Theme.of(context);
    final children = <Widget>[
      Text(context.l10n.optimizerTitle, style: theme.textTheme.titleLarge),
      const SizedBox(height: 8),
    ];
    if (s == null) {
      children.add(
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.icon(
            key: const Key('optimizer.create'),
            onPressed: () => _set(optimizerSettingsNew(fSw: _fSw(project))),
            icon: const Icon(Icons.add),
            label: Text(context.l10n.optimizerCreateButton),
          ),
        ),
      );
    } else {
      final infos = {
        for (final i in projectParameters(file: st.file)) i.parameter: i,
      };
      children.addAll([
        _settingsEditor(s, infos, theme),
        const SizedBox(height: 16),
        if (!st.canCalculate && st.validationError != null)
          ErrorText(
            context.l10n.optimizerIncompleteProject(st.validationError!),
          ),
        _GridSection(
          infos: infos,
          points: _points,
          spacing: _spacing,
          canRun: st.canCalculate && s.parameters.length <= 3,
          parameters: s.parameters.length,
          onPoints: (v) => _points = v,
          onSpacing: (v) => setState(() => _spacing = v),
        ),
        const Divider(height: 32),
        _OptimizeSection(
          infos: infos,
          canRun: st.canCalculate,
          onApply: _applyBest,
        ),
      ]);
    }
    return ListView(
      key: const Key('optimizer.page'),
      padding: const EdgeInsets.all(16),
      children: children,
    );
  }

  Widget _settingsEditor(
    OptimizerSettingsDto s,
    Map<ProjectParameterDto, ParameterInfo> infos,
    ThemeData theme,
  ) {
    final used = s.parameters.map((p) => p.parameter).toSet();
    final free = [
      for (final i in infos.values)
        if (i.available && !used.contains(i.parameter)) i,
    ];
    void setParam(int k, OptimizerParameterDto p) =>
        _set(_settings(s, parameters: [...s.parameters]..[k] = p));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.l10n.optimizerParametersHeading,
          style: theme.textTheme.titleMedium,
        ),
        for (var k = 0; k < s.parameters.length; k++)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: _paramRow(k, s, infos, free, setParam),
          ),
        if (free.isNotEmpty && s.parameters.length < 4)
          TextButton.icon(
            key: const Key('optimizer.addParam'),
            onPressed: () {
              final i = free.first;
              _set(
                _settings(
                  s,
                  parameters: [
                    ...s.parameters,
                    OptimizerParameterDto(
                      parameter: i.parameter,
                      lower: i.isInteger ? 1 : 0,
                      upper: i.isInteger ? 50 : 1,
                    ),
                  ],
                ),
              );
            },
            icon: const Icon(Icons.add),
            label: Text(context.l10n.optimizerAddParameterButton),
          ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            DropdownMenu<OptimizerObjectiveDto>(
              key: const Key('optimizer.objective'),
              label: Text(context.l10n.optimizerObjectiveLabel),
              width: 260,
              initialSelection: s.objective,
              dropdownMenuEntries: [
                for (final o in OptimizerObjectiveDto.values)
                  DropdownMenuEntry(value: o, label: objectiveLabel(o).$1),
              ],
              onSelected: (o) {
                if (o != null) _set(_settings(s, objective: o));
              },
            ),
            SiField(
              key: const Key('optimizer.tjMax'),
              label: context.l10n.optimizerTjMaxLabel,
              value: s.tJMax,
              unit: '°C',
              prefix: false,
              optional: true,
              width: 170,
              onChanged: (v) => _set(_settings(s, tJMax: () => v)),
            ),
            SiField(
              key: const Key('optimizer.bPeakMax'),
              label: context.l10n.optimizerBPeakMaxLabel,
              value: s.bPeakMax,
              unit: 'T',
              optional: true,
              width: 170,
              onChanged: (v) => _set(_settings(s, bPeakMax: () => v)),
            ),
            SiField(
              key: const Key('optimizer.maxEvaluations'),
              label: context.l10n.optimizerMaxEvaluationsLabel,
              value: s.maxEvaluations?.toDouble(),
              unit: '',
              prefix: false,
              optional: true,
              width: 170,
              onChanged: (v) {
                if (v == null || (v >= 1 && v == v.roundToDouble())) {
                  _set(_settings(s, maxEvaluations: () => v?.toInt()));
                }
              },
            ),
            SiField(
              key: const Key('optimizer.penalty'),
              label: context.l10n.optimizerPenaltyLabel,
              value: s.penaltyWeight,
              unit: '',
              prefix: false,
              optional: true,
              width: 230,
              onChanged: (v) => _set(_settings(s, penaltyWeight: () => v)),
            ),
            DropdownMenu<OptimizerMethodDto>(
              key: const Key('optimizer.method'),
              label: Text(context.l10n.optimizerMethodLabel),
              width: 200,
              initialSelection: s.method ?? OptimizerMethodDto.brent,
              dropdownMenuEntries: [
                DropdownMenuEntry(
                  value: OptimizerMethodDto.brent,
                  label: 'Brent',
                ),
                DropdownMenuEntry(
                  value: OptimizerMethodDto.goldenSection,
                  label: context.l10n.optimizerMethodGolden,
                ),
              ],
              onSelected: (m) => _set(_settings(s, method: () => m)),
            ),
            TextButton.icon(
              key: const Key('optimizer.remove'),
              onPressed: () => _set(null),
              icon: const Icon(Icons.delete_outline),
              label: Text(context.l10n.optimizerRemoveButton),
            ),
          ],
        ),
      ],
    );
  }

  Widget _paramRow(
    int k,
    OptimizerSettingsDto s,
    Map<ProjectParameterDto, ParameterInfo> infos,
    List<ParameterInfo> free,
    void Function(int, OptimizerParameterDto) setParam,
  ) {
    final p = s.parameters[k];
    final info = infos[p.parameter];
    final unit = info == null ? '' : parameterUnit(info);
    final prefix = info != null && !info.isInteger && unitTakesPrefix(unit);
    OptimizerParameterDto with_({
      ProjectParameterDto? parameter,
      double? lower,
      double? upper,
      double? Function()? initial,
    }) => OptimizerParameterDto(
      parameter: parameter ?? p.parameter,
      lower: lower ?? p.lower,
      upper: upper ?? p.upper,
      initial: initial != null ? initial() : p.initial,
    );
    return Wrap(
      spacing: 12,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        DropdownMenu<ProjectParameterDto>(
          key: Key('optimizer.param.$k'),
          width: 280,
          initialSelection: p.parameter,
          dropdownMenuEntries: [
            for (final i in [if (info != null) info, ...free])
              DropdownMenuEntry(
                value: i.parameter,
                label:
                    '${parameterLabel(i.parameter)}'
                    '${parameterUnit(i).isEmpty ? '' : ' [${parameterUnit(i)}]'}',
              ),
          ],
          onSelected: (v) {
            if (v != null && v != p.parameter) {
              setParam(k, with_(parameter: v, initial: () => null));
            }
          },
        ),
        SiField(
          key: Key('optimizer.lower.$k'),
          label: context.l10n.optimizerFromLabel,
          value: p.lower,
          unit: unit,
          prefix: prefix,
          width: 130,
          onChanged: (v) => v == null ? null : setParam(k, with_(lower: v)),
        ),
        SiField(
          key: Key('optimizer.upper.$k'),
          label: context.l10n.optimizerToLabel,
          value: p.upper,
          unit: unit,
          prefix: prefix,
          width: 130,
          onChanged: (v) => v == null ? null : setParam(k, with_(upper: v)),
        ),
        SiField(
          key: Key('optimizer.initial.$k'),
          label: context.l10n.optimizerStartLabel,
          value: p.initial,
          unit: unit,
          prefix: prefix,
          optional: true,
          width: 150,
          onChanged: (v) => setParam(k, with_(initial: () => v)),
        ),
        if (s.parameters.length > 1)
          IconButton(
            key: Key('optimizer.removeParam.$k'),
            tooltip: context.l10n.optimizerRemoveParameterTooltip,
            onPressed: () =>
                _set(_settings(s, parameters: [...s.parameters]..removeAt(k))),
            icon: const Icon(Icons.close),
          ),
      ],
    );
  }
}

class _GridSection extends ConsumerWidget {
  const _GridSection({
    required this.infos,
    required this.points,
    required this.spacing,
    required this.canRun,
    required this.parameters,
    required this.onPoints,
    required this.onSpacing,
  });

  final Map<ProjectParameterDto, ParameterInfo> infos;
  final double points;
  final SpacingDto spacing;
  final bool canRun;

  /// Number of swept parameters (1 to 3); sets the per-axis limit on phones.
  final int parameters;
  final ValueChanged<double> onPoints;
  final ValueChanged<SpacingDto> onSpacing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final run = ref.watch(gridSweepRunProvider);
    final ctl = ref.read(gridSweepRunProvider.notifier);
    final theme = Theme.of(context);
    var pts = points;
    // On phones and tablets the total grid is limited by the device (device_limits.dart).
    final perAxis = maxGridPointsFor(parameters);
    final budget = gridPointBudget();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.l10n.optimizerGridHeading,
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SiField(
              key: const Key('optimizer.gridPoints'),
              label: context.l10n.optimizerGridPointsLabel,
              value: points,
              unit: '',
              prefix: false,
              width: 140,
              onChanged: (v) {
                if (v != null) {
                  pts = v;
                  onPoints(v);
                }
              },
            ),
            SegmentedButton<SpacingDto>(
              key: const Key('optimizer.spacing'),
              segments: [
                ButtonSegment(
                  value: SpacingDto.linear,
                  label: Text(context.l10n.optimizerSpacingLinear),
                ),
                ButtonSegment(
                  value: SpacingDto.log,
                  label: Text(context.l10n.optimizerSpacingLog),
                ),
              ],
              selected: {spacing},
              onSelectionChanged: (s) => onSpacing(s.first),
            ),
            FilledButton.icon(
              key: const Key('optimizer.sweep'),
              onPressed: canRun && !run.running
                  ? () {
                      final n = pts.round().clamp(2, perAxis);
                      ctl.run(n, spacing);
                    }
                  : null,
              icon: const Icon(Icons.grid_view),
              label: Text(context.l10n.optimizerGridButton),
            ),
          ],
        ),
        if (budget != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              context.l10n.optimizerGridMobileLimit(perAxis, budget),
              key: const Key('optimizer.gridLimit'),
              style: theme.textTheme.bodySmall,
            ),
          ),
        if (run.running)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: RunStatusBar(progress: run.progress, onCancel: ctl.cancel),
          ),
        if (run.error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: ErrorText(
              context.l10n.optimizerGridFailed(run.error!),
              key: const Key('optimizer.sweepError'),
            ),
          ),
        if (run.result case final r?)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: SweepView(run: r, infos: infos),
          ),
      ],
    );
  }
}

/// Result of a grid sweep: a line plot (one parameter) or a heatmap (two; with a slice
/// selector for the third).
class SweepView extends StatefulWidget {
  const SweepView({super.key, required this.run, required this.infos});

  final SweepRun run;
  final Map<ProjectParameterDto, ParameterInfo> infos;

  @override
  State<SweepView> createState() => _SweepViewState();
}

class _SweepViewState extends State<SweepView> {
  int _slice = 0;

  @override
  Widget build(BuildContext context) {
    final r = widget.run.out;
    final s = widget.run.settings;
    final theme = Theme.of(context);
    final (objLabel, _) = objectiveLabel(s.objective);
    String fmt(double v) => formatObjective(s.objective, v);
    final axes = r.axisValues;
    final n = r.points.length;
    final failed = r.failed.toInt();
    final header = Text(
      failed > 0
          ? context.l10n.optimizerSweepSummaryFailed(n, failed, objLabel)
          : context.l10n.optimizerSweepSummary(n, objLabel),
      key: const Key('optimizer.sweepSummary'),
      style: theme.textTheme.bodySmall,
    );
    ParameterInfo? info(int k) => widget.infos[s.parameters[k].parameter];
    String axisLabel(int k) {
      final i = info(k);
      final u = i == null ? '' : parameterUnit(i);
      return '${parameterLabel(s.parameters[k].parameter)}${u.isEmpty ? '' : ' [$u]'}';
    }

    String axisFmt(int k, double v) {
      final i = info(k);
      return i == null ? '$v' : formatParameter(i, v);
    }

    if (axes.length == 1) {
      final x = axes[0];
      final y = Float64List.fromList([
        for (final p in r.points) p.objective ?? double.nan,
      ]);
      if (x.length < 2 || x.last <= x.first) return header;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          header,
          SizedBox(
            height: 280,
            child: LinePlot(
              key: const Key('optimizer.sweepPlot'),
              series: [
                PlotSeries(
                  label: objLabel,
                  decimate: (lo, hi, _) => samplesInRange(x, y, lo, hi),
                ),
              ],
              xStart: x.first,
              xEnd: x.last,
              xFormat: (v) => axisFmt(0, v),
              yFormat: fmt,
              showStatus: false,
              autofocus: false,
            ),
          ),
          Text(axisLabel(0), style: theme.textTheme.labelMedium),
        ],
      );
    }
    // Two or three axes: heatmap of the first two at one value of the third.
    final nx = axes[0].length, ny = axes[1].length;
    final nz = axes.length > 2 ? axes[2].length : 1;
    final slice = _slice.clamp(0, nz - 1);
    final values = Float64List(nx * ny);
    final feasible = List<bool>.filled(nx * ny, true);
    for (var i = 0; i < nx; i++) {
      for (var j = 0; j < ny; j++) {
        final p = r.points[(i * ny + j) * nz + slice];
        values[i * ny + j] = p.objective ?? double.nan;
        feasible[i * ny + j] = p.feasible;
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        header,
        if (nz > 1)
          Row(
            children: [
              Text('${axisLabel(2)}: ${axisFmt(2, axes[2][slice])}'),
              Expanded(
                child: Slider(
                  key: const Key('optimizer.slice'),
                  value: slice.toDouble(),
                  min: 0,
                  max: (nz - 1).toDouble(),
                  divisions: nz - 1,
                  onChanged: (v) => setState(() => _slice = v.round()),
                ),
              ),
            ],
          ),
        SizedBox(
          height: 360,
          child: Heatmap(
            key: const Key('optimizer.heatmap'),
            xValues: axes[0],
            yValues: axes[1],
            values: values,
            feasible: feasible,
            xLabel: axisLabel(0),
            yLabel: axisLabel(1),
            xFormat: (v) => axisFmt(0, v),
            yFormat: (v) => axisFmt(1, v),
            valueFormat: fmt,
          ),
        ),
      ],
    );
  }
}

/// Heatmap of `values[i·ny + j]` over the grid `xValues[i]` × `yValues[j]` (viridis; NaN =
/// not computed, grey; infeasible cells hatched). Hover shows the cell's value.
class Heatmap extends StatefulWidget {
  const Heatmap({
    super.key,
    required this.xValues,
    required this.yValues,
    required this.values,
    required this.feasible,
    required this.xLabel,
    required this.yLabel,
    required this.xFormat,
    required this.yFormat,
    required this.valueFormat,
  });

  final Float64List xValues, yValues, values;
  final List<bool> feasible;
  final String xLabel, yLabel;
  final String Function(double) xFormat, yFormat, valueFormat;

  @override
  State<Heatmap> createState() => _HeatmapState();
}

class _HeatmapState extends State<Heatmap> {
  (int, int)? _hover;

  static const _pad = EdgeInsets.fromLTRB(80, 8, 90, 40);

  @override
  Widget build(BuildContext context) {
    final w = widget;
    var lo = double.infinity, hi = double.negativeInfinity;
    for (final v in w.values) {
      if (v.isFinite) {
        if (v < lo) lo = v;
        if (v > hi) hi = v;
      }
    }
    final norm = lo.isFinite ? ColorNormalizer(lo, hi) : null;
    final theme = Theme.of(context);
    final h = _hover;
    String? tip;
    if (h != null) {
      final v = w.values[h.$1 * w.yValues.length + h.$2];
      final x = w.xFormat(w.xValues[h.$1]);
      final y = w.yFormat(w.yValues[h.$2]);
      final value = v.isFinite
          ? w.valueFormat(v)
          : context.l10n.optimizerNotComputable;
      tip = w.feasible[h.$1 * w.yValues.length + h.$2]
          ? context.l10n.optimizerCellTip(x, y, value)
          : context.l10n.optimizerCellTipInfeasible(x, y, value);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, c) {
              // Cell under [p] (local position), or `null` outside the plot area.
              (int, int)? cellAt(Offset p) {
                final inner = _pad.deflateRect(Offset.zero & c.biggest);
                if (!inner.contains(p)) return null;
                final i = ((p.dx - inner.left) / inner.width * w.xValues.length)
                    .floor()
                    .clamp(0, w.xValues.length - 1);
                final j =
                    ((inner.bottom - p.dy) / inner.height * w.yValues.length)
                        .floor()
                        .clamp(0, w.yValues.length - 1);
                return (i, j);
              }

              final map = MouseRegion(
                onHover: (e) {
                  final cell = cellAt(e.localPosition);
                  if (_hover != cell) setState(() => _hover = cell);
                },
                onExit: (_) => setState(() => _hover = null),
                // Touch: a tap shows the cell's value (there is no hover).
                child: GestureDetector(
                  key: const Key('optimizer.heatmap.touch'),
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (e) =>
                      setState(() => _hover = cellAt(e.localPosition)),
                  child: CustomPaint(
                    size: c.biggest,
                    painter: _HeatmapPainter(
                      widget: w,
                      norm: norm,
                      padding: _pad,
                      labelStyle:
                          theme.textTheme.labelSmall ?? const TextStyle(),
                      lineColor: theme.colorScheme.onSurface,
                      lo: lo,
                      hi: hi,
                    ),
                  ),
                ),
              );
              // Phones and tablets: pinch to zoom, drag to pan, like the plot.
              if (isDesktopPlatform) return map;
              return InteractiveViewer(
                key: const Key('optimizer.heatmap.zoom'),
                maxScale: 8,
                child: map,
              );
            },
          ),
        ),
        Text(
          tip ?? context.l10n.optimizerHeatmapHint,
          key: const Key('optimizer.heatmapTip'),
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }
}

class _HeatmapPainter extends CustomPainter {
  _HeatmapPainter({
    required this.widget,
    required this.norm,
    required this.padding,
    required this.labelStyle,
    required this.lineColor,
    required this.lo,
    required this.hi,
  });

  final Heatmap widget;
  final ColorNormalizer? norm;
  final EdgeInsets padding;
  final TextStyle labelStyle;
  final Color lineColor;
  final double lo, hi;

  void _text(
    Canvas c,
    String s,
    Offset at, {
    bool right = false,
    bool center = false,
  }) {
    final tp = TextPainter(
      text: TextSpan(text: s, style: labelStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    var o = at;
    if (right) o = o.translate(-tp.width, -tp.height / 2);
    if (center) o = o.translate(-tp.width / 2, 0);
    tp.paint(c, o);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = widget;
    final inner = padding.deflateRect(Offset.zero & size);
    if (inner.width <= 0 || inner.height <= 0) return;
    final nx = w.xValues.length, ny = w.yValues.length;
    final cw = inner.width / nx, ch = inner.height / ny;
    final paint = Paint();
    final hatch = Paint()
      ..color = lineColor.withValues(alpha: 0.6)
      ..strokeWidth = 1;
    for (var i = 0; i < nx; i++) {
      for (var j = 0; j < ny; j++) {
        final v = w.values[i * ny + j];
        final r = Rect.fromLTWH(
          inner.left + i * cw,
          inner.bottom - (j + 1) * ch,
          cw + 0.5,
          ch + 0.5,
        );
        paint.color = v.isFinite && norm != null
            ? Color(colormapArgb(norm![v]))
            : const Color(0xFF9E9E9E);
        canvas.drawRect(r, paint);
        if (!w.feasible[i * ny + j] && v.isFinite) {
          canvas.drawLine(r.bottomLeft, r.topRight, hatch);
        }
      }
    }
    // Axis ticks: first, middle, last value.
    for (final i in {0, nx ~/ 2, nx - 1}) {
      _text(
        canvas,
        w.xFormat(w.xValues[i]),
        Offset(inner.left + (i + 0.5) * cw, inner.bottom + 4),
        center: true,
      );
    }
    for (final j in {0, ny ~/ 2, ny - 1}) {
      _text(
        canvas,
        w.yFormat(w.yValues[j]),
        Offset(inner.left - 4, inner.bottom - (j + 0.5) * ch),
        right: true,
      );
    }
    _text(
      canvas,
      w.xLabel,
      Offset(inner.center.dx, inner.bottom + 20),
      center: true,
    );
    _text(canvas, w.yLabel, Offset(4, inner.top));
    // Colour bar.
    final bar = Rect.fromLTWH(inner.right + 12, inner.top, 14, inner.height);
    for (var k = 0; k < 64; k++) {
      paint.color = Color(colormapArgb(k / 63));
      canvas.drawRect(
        Rect.fromLTWH(
          bar.left,
          bar.bottom - (k + 1) * bar.height / 64,
          bar.width,
          bar.height / 64 + 0.5,
        ),
        paint,
      );
    }
    if (lo.isFinite) {
      _text(canvas, w.valueFormat(hi), Offset(bar.right + 4, bar.top));
      _text(canvas, w.valueFormat(lo), Offset(bar.right + 4, bar.bottom - 12));
    }
  }

  @override
  bool shouldRepaint(_HeatmapPainter old) =>
      old.widget != widget || old.lineColor != lineColor;
}

class _OptimizeSection extends ConsumerWidget {
  const _OptimizeSection({
    required this.infos,
    required this.canRun,
    required this.onApply,
  });

  final Map<ProjectParameterDto, ParameterInfo> infos;
  final bool canRun;
  final void Function(OptimizationOutput) onApply;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final run = ref.watch(optimizationRunProvider);
    final ctl = ref.read(optimizationRunProvider.notifier);
    final s = ref.watch(projectProvider.select((p) => p.project.optimizer));
    final theme = Theme.of(context);
    final r = run.result;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.l10n.optimizerOptimizeHeading,
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        FilledButton.icon(
          key: const Key('optimizer.run'),
          onPressed: canRun && !run.running ? ctl.run : null,
          icon: const Icon(Icons.auto_graph),
          label: Text(context.l10n.optimizerOptimizeButton),
        ),
        if (run.running)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: RunStatusBar(progress: run.progress, onCancel: ctl.cancel),
          ),
        if (run.error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: ErrorText(
              context.l10n.optimizerOptimizeFailed(run.error!),
              key: const Key('optimizer.error'),
            ),
          ),
        if (r != null && s != null) ...[
          const SizedBox(height: 12),
          Card(
            key: const Key('optimizer.result'),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.l10n.optimizerBestHeading,
                    style: theme.textTheme.titleSmall,
                  ),
                  for (
                    var k = 0;
                    k < r.x.length && k < s.parameters.length;
                    k++
                  )
                    Text(
                      '${parameterLabel(s.parameters[k].parameter)}: '
                      '${infos[s.parameters[k].parameter] == null ? r.x[k] : formatParameter(infos[s.parameters[k].parameter]!, r.x[k])}',
                      key: Key('optimizer.best.$k'),
                    ),
                  Text(
                    '${objectiveLabel(s.objective).$1}: ${formatObjective(s.objective, r.objective)}',
                    key: const Key('optimizer.bestObjective'),
                  ),
                  Text(
                    context.l10n.optimizerResultStatus(
                      r.feasible
                          ? context.l10n.optimizerFeasible
                          : context.l10n.optimizerInfeasible,
                      r.converged
                          ? context.l10n.optimizerConverged
                          : context.l10n.optimizerNotConverged,
                      '${r.evaluations}',
                      '${r.failed}',
                    ),
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  FilledButton.tonalIcon(
                    key: const Key('optimizer.apply'),
                    onPressed: () => onApply(r),
                    icon: const Icon(Icons.check),
                    label: Text(context.l10n.optimizerApplyButton),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

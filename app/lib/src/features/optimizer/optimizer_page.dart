// context.l10n.optimizerTitle page (V20-APP-02): the optimizer settings of the open project (1 to 4
// parameters with bounds, objective, constraints; up to 6 with the surrogate), the project's
// sweep (the shared sweep panel of #286, with the objective and constraints as outputs) and
// the optimizer run: the kernel optimizer or, with "Surrogate-assisted (fast)" (v2.13.0),
// the surrogate-assisted optimisation (surrogate_view.dart). "Apply best point" shows
// the project diff and applies it only after the user confirms; it applies kernel results
// only.
//
// No physics here: every point and the search are Rust (`project_sweep_grid_controlled`,
// `optimizer_run_controlled`, `project_surrogate_optimize_controlled`); the diff is
// `project_file_diff`.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../encyclopedia/encyclopedia.dart';
import '../encyclopedia/book_button.dart';
import '../../rust/api.dart';
import '../../rust/optimizer.dart';
import '../../rust/params.dart';
import '../../units.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/outline_page.dart';
import '../project/project_controller.dart';
import '../project/project_edit.dart';
import '../studies/study_run.dart';
import '../studies/study_widgets.dart';
import '../sweep/sweep_model.dart';
import '../start/start_actions.dart';
import '../sweep/sweep_panel.dart';
import 'surrogate_run.dart';
import 'surrogate_view.dart';
import '../../../l10n/l10n.dart';

export '../../device_limits.dart' show maxGridPoints;

/// Bridge calls of the page; tests may override them.
class OptimizerApi {
  const OptimizerApi();

  Future<OptimizationOutput> optimize(
    ProjectFileDto f,
    OptimizerSettingsDto s,
    FieldControl c,
  ) => optimizerRunControlled(file: f, settings: s, control: c);
}

final optimizerApiProvider = Provider<OptimizerApi>(
  (ref) => const OptimizerApi(),
);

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
  void _set(OptimizerSettingsDto? s) {
    final p = ref.read(projectProvider).project;
    ref.read(projectProvider.notifier).update(p.copyWith(optimizer: () => s));
  }

  double _fSw(ProjectDto p) =>
      p.study.buck?.fSw ?? p.study.halfBridge?.fSw ?? p.study.b6?.fSw ?? 1e5;

  /// Shows the diff to [best] (the project file of a kernel point) and applies it after the
  /// user confirmed; then [clear] forgets the run.
  Future<void> _applyProject(ProjectFileDto best, void Function() clear) async {
    final st = ref.read(projectProvider);
    final changes = projectFileDiff(old: st.file, new_: best);
    final ok = await confirmProjectChanges(
      context,
      title: context.l10n.optimizerApplyConfirmTitle,
      changes: changes,
    );
    if (!ok) return;
    ref.read(projectProvider.notifier).update(best.project);
    clear();
  }

  Future<void> _applyBest(OptimizationOutput r) =>
      _applyProject(r.best, ref.read(optimizationRunProvider.notifier).clear);

  /// The surrogate's proposal: the project file of its best kernel point (never an estimate).
  Future<void> _applySurrogateBest(SurrogateOutputDto r) =>
      _applyProject(r.best, ref.read(surrogateRunProvider.notifier).clear);

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(projectProvider);
    final project = st.project;
    final s = project.optimizer;
    final theme = Theme.of(context);
    final children = <Widget>[
      WithBook(
        Article.optimizer,
        child: OutlineHeading(context.l10n.optimizerTitle),
      ),
      const SizedBox(height: 8),
    ];
    if (s == null) {
      children.add(
        EmptyState(
          key: const Key('optimizer.empty'),
          text: context.l10n.optimizerEmptyText,
          actions: [
            FilledButton.icon(
              key: const Key('optimizer.create'),
              onPressed: () => _set(optimizerSettingsNew(fSw: _fSw(project))),
              icon: const Icon(Icons.add),
              label: Text(context.l10n.optimizerCreateButton),
            ),
            OpenExampleButton(
              key: const Key('optimizer.openExample'),
              exampleId: 'buck-optimizer',
            ),
          ],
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
          )
        else if (st.missingInputs.isNotEmpty)
          ErrorText(
            context.l10n.optimizerIncompleteProject(
              context.l10n.projectMissingInputsHint,
            ),
          ),
        OutlineHeading(context.l10n.optimizerGridHeading, level: 2),
        const SizedBox(height: 8),
        const SweepPanel(kind: SweepPanelKind.optimizer),
        const Divider(height: 32),
        _OptimizeSection(
          infos: infos,
          canRun: st.canCalculate,
          onApply: _applyBest,
          onApplySurrogate: _applySurrogateBest,
        ),
      ]);
    }
    return OutlinePage(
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
    final maxParameters =
        ref.watch(surrogateSettingsProvider.select((v) => v.enabled))
        ? surrogateMaxParameters()
        : kernelOptimizerMaxParameters;
    final free = [
      for (final i in infos.values)
        if (i.available && !used.contains(i.parameter)) i,
    ];
    void setParam(int k, OptimizerParameterDto p) =>
        _set(_settings(s, parameters: [...s.parameters]..[k] = p));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        OutlineHeading(context.l10n.optimizerParametersHeading, level: 2),
        for (var k = 0; k < s.parameters.length; k++)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: _paramRow(k, s, infos, free, setParam),
          ),
        if (free.isNotEmpty && s.parameters.length < maxParameters)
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

class _OptimizeSection extends ConsumerWidget {
  const _OptimizeSection({
    required this.infos,
    required this.canRun,
    required this.onApply,
    required this.onApplySurrogate,
  });

  final Map<ProjectParameterDto, ParameterInfo> infos;
  final bool canRun;
  final void Function(OptimizationOutput) onApply;
  final void Function(SurrogateOutputDto) onApplySurrogate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final run = ref.watch(optimizationRunProvider);
    final ctl = ref.read(optimizationRunProvider.notifier);
    final surrogate = ref.watch(surrogateSettingsProvider).enabled;
    final sRun = ref.watch(surrogateRunProvider);
    final sCtl = ref.read(surrogateRunProvider.notifier);
    final s = ref.watch(projectProvider.select((p) => p.project.optimizer));
    final theme = Theme.of(context);
    final r = run.result;
    final running = run.running || sRun.running;
    final nParams = s?.parameters.length ?? 0;
    final maxParams = surrogate
        ? surrogateMaxParameters()
        : kernelOptimizerMaxParameters;
    final tooMany = nParams > maxParams;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        WithBook(
          Article.optimizer,
          child: OutlineHeading(
            context.l10n.optimizerOptimizeHeading,
            level: 2,
          ),
        ),
        const SizedBox(height: 8),
        SurrogateOptionsPanel(enabled: !running),
        const SizedBox(height: 8),
        if (tooMany)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: ErrorText(
              surrogate
                  ? context.l10n.optimizerSurrogateTooManyParameters(maxParams)
                  : context.l10n.optimizerTooManyParameters(maxParams),
              key: const Key('optimizer.tooManyParameters'),
            ),
          ),
        FilledButton.icon(
          key: const Key('optimizer.run'),
          onPressed: canRun && !running && !tooMany
              ? (surrogate ? sCtl.run : ctl.run)
              : null,
          icon: const Icon(Icons.auto_graph),
          label: Text(context.l10n.optimizerOptimizeButton),
        ),
        if (surrogate) ...[
          if (sRun.running)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: SurrogateStatusBar(
                progress: sRun.progress,
                onCancel: sCtl.cancel,
              ),
            ),
          if (sRun.error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: ErrorText(
                context.l10n.optimizerOptimizeFailed(sRun.error!),
                key: const Key('optimizer.surrogate.error'),
              ),
            ),
          if (sRun.result != null && s != null) ...[
            const SizedBox(height: 12),
            SurrogateResultCard(
              result: sRun.result!,
              settings: s,
              infos: infos,
              onApply: onApplySurrogate,
            ),
          ],
        ],
        if (!surrogate && run.running)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: RunStatusBar(progress: run.progress, onCancel: ctl.cancel),
          ),
        if (!surrogate && run.error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: ErrorText(
              context.l10n.optimizerOptimizeFailed(run.error!),
              key: const Key('optimizer.error'),
            ),
          ),
        if (!surrogate && r != null && s != null) ...[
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

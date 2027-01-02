import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../encyclopedia/encyclopedia.dart';
import '../encyclopedia/book_button.dart';
import '../encyclopedia/calculation_articles.dart';
import '../../rust/api.dart';
import '../../units.dart';
import '../../widgets/outline_page.dart';
import '../../widgets/stacked_bar_chart.dart';
import '../report/report_export.dart';
import '../sweep/sweep_model.dart';
import '../../widgets/line_plot.dart' show plotColorsOf;
import '../sweep/sweep_panel.dart';
import 'junction_temperature.dart';
import 'recovery.dart';
import 'results_format.dart';
import '../project/project_edit.dart' show simulationModeLabel;
import '../project/template_registry.dart' show deviceKindLabel;
import 'results_providers.dart';
import 'simulation_run.dart';
import 'waveform_panel.dart';
import '../../messages.dart';
import '../../../l10n/l10n.dart';

/// Colours of the loss components: conduction, switching, reverse recovery.
List<Color> lossComponentColors(ThemeData theme) {
  final palette = plotColorsOf(theme);
  return [palette[0], palette[1], palette[3]];
}

/// Results of a project: loss balance at the operating point (totals, stacked bars, table per
/// device) and a parameter sweep. In the switching / shooting modes the balance comes from a
/// background run with cancel, plus solver statistics, an analytic comparison column and the
/// one-period waveforms. Every number comes from Rust (`project_evaluate`, `project_run`,
/// `project_waveforms`, `project_sweep`); Dart only formats and computes the display share
/// `part / total`.
///
/// Needs a `ProviderScope` above it.
class ResultsView extends ConsumerWidget {
  const ResultsView({super.key, required this.project, this.simulation});

  final ProjectDto project;

  /// Simulation section of the file; `null` or analytic mode: closed-form evaluation.
  final SimulationDto? simulation;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sim = simulation;
    final Widget balanceSection;
    // No report without a balance.
    final bool reportable;
    if (sim == null || sim.mode == SimulationModeDto.analytic) {
      final request = balanceRequest(project, sim);
      balanceSection = _AnalyticBalance(
        request: request,
        topology: project.study.topology,
      );
      reportable = ref.watch(
        lossBalanceProvider(request).select((b) => !b.hasError),
      );
    } else {
      final file = ProjectFileDto(project: project, simulation: sim);
      balanceSection = ModeResults(file: file);
      reportable = ref.watch(
        simulationRunProvider(file).select((s) => s.phase == RunPhase.done),
      );
    }
    return OutlinePage(
      padding: const EdgeInsets.all(16),
      children: [
        // Title and export button side by side; the button wraps below on phones.
        Align(
          alignment: Alignment.topLeft,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 4,
            children: [
              OutlineHeading(context.l10n.resultsLossBalanceTitle),
              if (reportable)
                ReportExportButton(project: project, simulation: sim),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Align(alignment: Alignment.topLeft, child: balanceSection),
        const SizedBox(height: 32),
        OutlineHeading(
          sim == null || sim.mode == SimulationModeDto.analytic
              ? context.l10n.resultsSweepTitle
              : context.l10n.resultsSweepTitleAnalytic,
        ),
        const SizedBox(height: 12),
        const Align(
          alignment: Alignment.topLeft,
          child: SweepPanel(kind: SweepPanelKind.project),
        ),
      ],
    );
  }
}

class _AnalyticBalance extends ConsumerWidget {
  const _AnalyticBalance({required this.request, required this.topology});

  final BalanceRequest request;
  final Topology topology;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final balance = ref.watch(lossBalanceProvider(request));
    return balance.when(
      loading: () => const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (e, _) => Text(
        context.l10n.resultsCalculationFailed(
          withoutCalculationFailed(localizedError(e)),
        ),
        key: const Key('results.error'),
        style: TextStyle(color: theme.colorScheme.error),
      ),
      data: (b) => LossBalanceView(
        balance: b,
        articles: balanceArticles(topology, SimulationModeDto.analytic, b),
      ),
    );
  }
}

/// Balance of a switching / shooting run: progress with cancel, the balance with an analytic
/// comparison column, the solver statistics (collapsed "Calculation details") and the
/// waveforms.
class ModeResults extends ConsumerWidget {
  const ModeResults({super.key, required this.file});

  final ProjectFileDto file;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final provider = simulationRunProvider(file);
    final s = ref.watch(provider);
    final ctl = ref.read(provider.notifier);
    final mode = simulationModeLabel(file.simulation.mode);
    Widget busy(String text) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const LinearProgressIndicator(key: Key('run.progress')),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(text),
                    RunProgressText(progress: () => ctl.progress),
                  ],
                ),
              ),
              OutlinedButton.icon(
                key: const Key('run.cancel'),
                onPressed: ctl.cancel,
                icon: const Icon(Icons.stop),
                label: Text(context.l10n.resultsRunCancelButton),
              ),
            ],
          ),
        ],
      ),
    );
    final again = TextButton.icon(
      key: const Key('run.restart'),
      onPressed: ctl.restart,
      icon: const Icon(Icons.refresh),
      label: Text(context.l10n.resultsRunRestartButton),
    );
    switch (s.phase) {
      case RunPhase.running:
        return busy(context.l10n.resultsRunRunning(mode));
      case RunPhase.cancelled:
        return Row(
          children: [
            Text(
              context.l10n.resultsRunCancelled,
              key: const Key('run.cancelled'),
            ),
            const SizedBox(width: 12),
            again,
          ],
        );
      case RunPhase.failed:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              context.l10n.resultsCalculationFailed(
                withoutCalculationFailed(s.error ?? ''),
              ),
              key: const Key('results.error'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
            again,
          ],
        );
      case RunPhase.done:
        break;
    }
    final run = s.run!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Losses and efficiency first; the solver statistics are a collapsed section below.
        LossBalanceView(
          balance: run.balance,
          articles: balanceArticles(
            file.project.study.topology,
            file.simulation.mode,
            run.balance,
          ),
          comparison: s.analytic,
          comparisonLabel: context.l10n.resultsComparisonAnalytic,
        ),
        if (s.analyticError != null)
          Text(
            context.l10n.resultsAnalyticUnavailable(s.analyticError!),
            key: const Key('results.analyticError'),
            style: theme.textTheme.bodySmall,
          ),
        const SizedBox(height: 12),
        ExpansionTile(
          key: const Key('run.details'),
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(bottom: 8),
          expandedAlignment: Alignment.centerLeft,
          shape: const Border(),
          collapsedShape: const Border(),
          title: WithBook(
            Article.solverAccuracy,
            child: OutlineHeading(
              context.l10n.resultsRunDetailsTitle,
              level: 2,
            ),
          ),
          subtitle: Text(
            context.l10n.resultsRunDetailsSubtitle,
            style: theme.textTheme.bodySmall,
          ),
          children: [RunStatsView(run: run)],
        ),
        const SizedBox(height: 24),
        WithBook(
          Article.steadyState,
          child: OutlineHeading(context.l10n.resultsWaveformsTitle, level: 2),
        ),
        const SizedBox(height: 8),
        if (s.waveforms != null)
          WaveformPanel(source: s.waveforms!)
        else
          Text(
            context.l10n.resultsWaveformsMissing,
            key: const Key('waveform.error'),
          ),
      ],
    );
  }
}

/// Progress line of a running simulation, polled from the run every 250 ms (simulated time,
/// period, Newton iteration as reported by the core's observer).
class RunProgressText extends StatefulWidget {
  const RunProgressText({super.key, required this.progress});

  /// Reads the latest progress; `null` if none is known.
  final RunProgress? Function() progress;

  @override
  State<RunProgressText> createState() => _RunProgressTextState();
}

class _RunProgressTextState extends State<RunProgressText> {
  Timer? _timer;
  RunProgress? _p;

  @override
  void initState() {
    super.initState();
    _p = widget.progress();
    _timer = Timer.periodic(const Duration(milliseconds: 250), (_) {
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
    if (p == null || p.steps == BigInt.zero) return const SizedBox.shrink();
    return Text(
      context.l10n.resultsRunProgress(
        formatSi(p.tSimulated, 's'),
        p.period.toString(),
        p.shootingIteration.toString(),
      ),
      key: const Key('run.progressText'),
      style: Theme.of(context).textTheme.bodySmall,
    );
  }
}

/// Mode, solver statistics and computation time (measured by the Rust core) of a run.
class RunStatsView extends StatelessWidget {
  const RunStatsView({super.key, required this.run});

  final SimulationRun run;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = run.periodic;
    Widget item(String key, String label, String value) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: theme.textTheme.labelMedium),
        Text(value, key: Key(key), style: theme.textTheme.titleMedium),
      ],
    );
    return Wrap(
      spacing: 32,
      runSpacing: 8,
      children: [
        item(
          'run.mode',
          context.l10n.resultsStatsMode,
          simulationModeLabel(run.mode),
        ),
        if (p != null) ...[
          item(
            'run.period',
            context.l10n.resultsStatsPeriod,
            formatSi(p.period, 's'),
          ),
          item(
            'run.iterations',
            context.l10n.resultsStatsIterations,
            '${p.newtonIterations} / ${p.periodIntegrations} / '
                '${p.thermalIterations}',
          ),
          item(
            'run.residual',
            context.l10n.resultsStatsResidual,
            formatScientific(p.residual),
          ),
          item(
            'run.energyResidual',
            context.l10n.resultsStatsEnergyResidual,
            formatSi(p.energyResidual, 'W'),
          ),
        ],
        if (run.computeTimeS != null)
          item(
            'run.computeTime',
            context.l10n.resultsStatsComputeTime,
            formatSi(run.computeTimeS!, 's', digits: 3),
          ),
      ],
    );
  }
}

/// Totals, stacked bar chart and device table of one [LossBalance].
class LossBalanceView extends StatelessWidget {
  const LossBalanceView({
    super.key,
    required this.balance,
    required this.articles,
    this.comparison,
    this.comparisonLabel = '',
  });

  final LossBalance balance;

  /// Articles of the steps that led to [balance], shown below its totals.
  final List<Article> articles;

  /// Balance of another mode of the same project (e.g. the analytic one); if given, its
  /// device totals are shown in an extra column headed [comparisonLabel].
  final LossBalance? comparison;
  final String comparisonLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final b = balance;
    final cmp = comparison;
    double? cmpTotal(String id) {
      for (final d in cmp?.devices ?? const <DeviceLoss>[]) {
        if (d.id == id) return d.totalW;
      }
      return null;
    }

    final eff = b.efficiency;
    Widget total(String key, String label, String value) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: theme.textTheme.labelMedium),
        Text(value, key: Key(key), style: theme.textTheme.headlineSmall),
      ],
    );
    String w(double v) => formatSi(v, 'W');
    // One prefix per column of the table, chosen from the column's largest value, so the
    // rows compare at a glance ("0.4998 W" under "7.526 W", not "499.8 mW").
    final devices = b.devices;
    final conductionScale = siScaleFor(devices.map((d) => d.conductionW));
    final switchingScale = siScaleFor(devices.map((d) => d.switchingW));
    final recoveryScale = siScaleFor(devices.map((d) => d.reverseRecoveryW));
    final totalScale = siScaleFor([
      ...devices.map((d) => d.totalW),
      ?b.clampW,
      b.totalW,
    ]);
    final cmpScale = siScaleFor([
      for (final d in devices) ?cmpTotal(d.id),
      ?cmp?.clampW,
      ?cmp?.totalW,
    ]);
    String wIn(double v, SiScale scale) => formatSiScaled(v, 'W', scale);
    final head = theme.textTheme.labelLarge;
    DataCell num(String text, [String? key]) => DataCell(
      Align(
        alignment: Alignment.centerRight,
        child: Text(text, key: key == null ? null : Key(key)),
      ),
    );
    DataColumn col(String label) =>
        DataColumn(label: Text(label, style: head), numeric: true);
    final warnings = localizedBalanceWarnings(b.warnings, b.inductor?.warnings);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (warnings.isNotEmpty) ...[
          BalanceWarnings(warnings: warnings),
          const SizedBox(height: 12),
        ],
        Wrap(
          spacing: 40,
          runSpacing: 12,
          children: [
            total('results.totalW', context.l10n.resultsTotalLoss, w(b.totalW)),
            if (b.tSink != null)
              total(
                'results.tSink',
                context.l10n.resultsHeatSinkTemperature,
                formatCelsius(b.tSink!),
              ),
            total(
              'results.efficiency',
              context.l10n.resultsEfficiency,
              eff == null ? '–' : formatPercent(eff),
            ),
          ],
        ),
        const SizedBox(height: 8),
        CalculationSteps(articles),
        if (b.inductor != null) ...[
          const SizedBox(height: 20),
          InductorLossView(
            loss: b.inductor!,
            total: b.totalW,
            comparison: cmp?.inductor,
            comparisonLabel: comparisonLabel,
          ),
        ],
        if (b.capacitor case final c?) ...[
          const SizedBox(height: 20),
          CapacitorView(result: c, total: b.totalW),
        ],
        const SizedBox(height: 20),
        LossBalanceBars(key: const Key('results.bars'), balance: b),
        const SizedBox(height: 20),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            key: const Key('results.table'),
            headingRowHeight: 40,
            dataRowMinHeight: 32,
            dataRowMaxHeight: 40,
            columns: [
              DataColumn(
                label: Text(context.l10n.resultsTablePart, style: head),
              ),
              col(context.l10n.resultsTableConduction),
              col(context.l10n.resultsTableSwitching),
              col(context.l10n.resultsTableRecovery),
              col(context.l10n.resultsTableTotal),
              if (cmp != null) col(comparisonLabel),
              col('T_j'),
              col(context.l10n.resultsTableShare),
            ],
            rows: [
              for (final d in b.devices)
                DataRow(
                  key: ValueKey('results.row.${d.id}'),
                  cells: [
                    DataCell(
                      Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(roleLabel(d.role)),
                          // Device class and library part; the placement id is
                          // internal and stays out of the table (#346).
                          Text(
                            '${deviceKindLabel(d.kind)} · ${d.libraryId}',
                            key: Key('results.part.${d.id}'),
                            style: theme.textTheme.labelSmall,
                          ),
                        ],
                      ),
                    ),
                    num(wIn(d.conductionW, conductionScale)),
                    num(wIn(d.switchingW, switchingScale)),
                    num(
                      recoveryText(
                        d.recovery,
                        () => wIn(d.reverseRecoveryW, recoveryScale),
                      ),
                      'results.recovery.${d.id}',
                    ),
                    num(wIn(d.totalW, totalScale)),
                    if (cmp != null)
                      num(switch (cmpTotal(d.id)) {
                        null => '–',
                        final v => wIn(v, cmpScale),
                      }, 'results.compare.${d.id}'),
                    DataCell(
                      Align(
                        alignment: Alignment.centerRight,
                        child: JunctionTemperatureText(
                          key: Key('results.tj.${d.id}'),
                          tJ: d.tJ,
                          tJMax: d.tJMax,
                        ),
                      ),
                    ),
                    num(formatPercent(displayShare(d.totalW, b.totalW))),
                  ],
                ),
              // The clamp of a flyback or push-pull is a loss of its own, not a device: its row makes
              // the rows add up to the total.
              if (b.clampW != null)
                DataRow(
                  key: const ValueKey('results.row.clamp'),
                  cells: [
                    DataCell(Text(context.l10n.resultsTableClamp)),
                    const DataCell(SizedBox()),
                    const DataCell(SizedBox()),
                    const DataCell(SizedBox()),
                    num(wIn(b.clampW!, totalScale), 'results.clamp.total'),
                    if (cmp != null)
                      num(
                        cmp.clampW == null ? '–' : wIn(cmp.clampW!, cmpScale),
                        'results.compare.clamp',
                      ),
                    const DataCell(SizedBox()),
                    num(formatPercent(displayShare(b.clampW!, b.totalW))),
                  ],
                ),
              DataRow(
                cells: [
                  DataCell(Text(context.l10n.resultsTableSum, style: head)),
                  const DataCell(SizedBox()),
                  const DataCell(SizedBox()),
                  const DataCell(SizedBox()),
                  num(wIn(b.totalW, totalScale), 'results.table.total'),
                  if (cmp != null)
                    num(wIn(cmp.totalW, cmpScale), 'results.compare.total'),
                  const DataCell(SizedBox()),
                  const DataCell(SizedBox()),
                ],
              ),
            ],
          ),
        ),
        if (needsRecoveryNote(devices.map((d) => d.recovery))) ...[
          const SizedBox(height: 8),
          Text(
            context.l10n.resultsRecoveryNote,
            key: const Key('results.recoveryNote'),
            style: theme.textTheme.bodySmall,
          ),
        ],
      ],
    );
  }
}

/// Stacked bar per device: conduction, switching and reverse-recovery loss, total at the end.
class LossBalanceBars extends StatelessWidget {
  const LossBalanceBars({super.key, required this.balance});

  final LossBalance balance;

  @override
  Widget build(BuildContext context) => StackedBarChart(
    bars: [
      for (final d in balance.devices)
        (
          label: roleLabel(d.role),
          segments: [d.conductionW, d.switchingW, d.reverseRecoveryW],
          total: d.totalW,
        ),
    ],
    segmentLabels: [
      context.l10n.resultsTableConduction,
      context.l10n.resultsTableSwitching,
      context.l10n.resultsBarsReverseRecovery,
    ],
    colors: lossComponentColors(Theme.of(context)),
    format: (v) => formatSi(v, 'W'),
  );
}

/// Core and winding losses and the winding temperature of the inductor.
class InductorLossView extends StatelessWidget {
  const InductorLossView({
    super.key,
    required this.loss,
    required this.total,
    this.comparison,
    this.comparisonLabel = '',
  });

  final InductorLoss loss;

  /// Total loss of the balance in W (for the share).
  final double total;

  /// Inductor result of another mode (e.g. analytic), shown next to the total.
  final InductorLoss? comparison;
  final String comparisonLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    String w(double v) => formatSi(v, 'W');
    Widget item(String key, String label, String value) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: theme.textTheme.labelMedium),
        Text(value, key: Key(key), style: theme.textTheme.titleMedium),
      ],
    );
    final cmp = comparison;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        WithBook(
          Article.inductorLosses,
          child: OutlineHeading(context.l10n.resultsInductorTitle, level: 2),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 32,
          runSpacing: 8,
          children: [
            item(
              'results.inductor.core',
              context.l10n.resultsInductorCore,
              w(loss.coreW),
            ),
            item(
              'results.inductor.winding',
              context.l10n.resultsInductorWinding,
              w(loss.windingW),
            ),
            item(
              'results.inductor.total',
              context.l10n.resultsInductorTotal,
              w(loss.totalW),
            ),
            if (cmp != null)
              item('results.inductor.compare', comparisonLabel, w(cmp.totalW)),
            item(
              'results.inductor.tWinding',
              context.l10n.resultsInductorWindingTemperature,
              formatCelsius(loss.tWinding),
            ),
            item(
              'results.inductor.share',
              context.l10n.resultsTableShare,
              formatPercent(displayShare(loss.totalW, total)),
            ),
          ],
        ),
        if (loss.windingExtrapolated)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              context.l10n.resultsInductorExtrapolated(
                w(loss.windingExtrapolatedW),
              ),
              key: const Key('results.inductor.extrapolated'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
      ],
    );
  }
}

/// Output capacitor of a balance: RMS current, ESR loss with its share of [total] (only with
/// an ESR in the project) and the output voltage ripple (where the capacitance is known).
class CapacitorView extends StatelessWidget {
  const CapacitorView({super.key, required this.result, required this.total});

  final CapacitorLoss result;

  /// Total loss of the balance in W (for the share).
  final double total;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = context.l10n;
    Widget item(String key, String label, String value) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: theme.textTheme.labelMedium),
        Text(value, key: Key(key), style: theme.textTheme.titleMedium),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        WithBook(
          Article.outputCapacitor,
          child: OutlineHeading(l.resultsCapacitorTitle, level: 2),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 32,
          runSpacing: 8,
          children: [
            item(
              'results.capacitor.iRms',
              l.resultsCapacitorCurrent,
              formatSi(result.iRms, 'A'),
            ),
            if (result.esrW > 0) ...[
              item(
                'results.capacitor.esr',
                l.resultsCapacitorEsrLoss,
                formatSi(result.esrW, 'W'),
              ),
              item(
                'results.capacitor.share',
                l.resultsTableShare,
                formatPercent(displayShare(result.esrW, total)),
              ),
            ],
            if (result.vRipple case final v?)
              item(
                'results.capacitor.ripple',
                l.resultsCapacitorRipple,
                formatSi(v, 'V'),
              ),
          ],
        ),
      ],
    );
  }
}

/// Model-validity warnings of a balance (localized), shown above its numbers: the values are
/// computed anyway, but outside the model's range.
class BalanceWarnings extends StatelessWidget {
  const BalanceWarnings({super.key, required this.warnings});

  final List<String> warnings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      key: const Key('results.warnings'),
      color: theme.colorScheme.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.warning_amber,
                  color: theme.colorScheme.onTertiaryContainer,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    context.l10n.resultsWarningsTitle,
                    style: theme.textTheme.titleSmall,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            for (final (i, w) in warnings.indexed)
              Text('• $w', key: Key('results.warning.$i')),
          ],
        ),
      ),
    );
  }
}

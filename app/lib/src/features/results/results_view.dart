import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../rust/api.dart';
import '../../units.dart';
import '../../widgets/stacked_bar_chart.dart';
import '../report/report_export.dart';
import 'results_format.dart';
import '../project/project_edit.dart' show simulationModeLabel;
import 'results_providers.dart';
import 'simulation_run.dart';
import 'sweep_panel.dart';
import 'waveform_panel.dart';

/// Colours of the loss components: conduction, switching, reverse recovery.
const lossComponentColors = [
  Color(0xFF0072B2),
  Color(0xFFE69F00),
  Color(0xFFCC79A7),
];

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
    final theme = Theme.of(context);
    final sim = simulation;
    final Widget balanceSection;
    if (sim == null || sim.mode == SimulationModeDto.analytic) {
      balanceSection = _AnalyticBalance(project: project);
    } else {
      balanceSection = ModeResults(
        file: ProjectFileDto(project: project, simulation: sim),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('Verlustbilanz', style: theme.textTheme.titleLarge),
              ),
              ReportExportButton(project: project),
            ],
          ),
          const SizedBox(height: 12),
          balanceSection,
          const SizedBox(height: 32),
          Text(
            sim == null || sim.mode == SimulationModeDto.analytic
                ? 'Parameter-Sweep'
                : 'Parameter-Sweep (analytisch)',
            style: theme.textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          SweepPanel(project: project),
        ],
      ),
    );
  }
}

class _AnalyticBalance extends ConsumerWidget {
  const _AnalyticBalance({required this.project});

  final ProjectDto project;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final balance = ref.watch(lossBalanceProvider(project));
    return balance.when(
      loading: () => const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (e, _) => Text(
        'Berechnung fehlgeschlagen: $e',
        key: const Key('results.error'),
        style: TextStyle(color: theme.colorScheme.error),
      ),
      data: (b) => LossBalanceView(balance: b),
    );
  }
}

/// Balance of a switching / shooting run: progress with cancel, solver statistics, the
/// balance with an analytic comparison column, and the waveforms.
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
              Expanded(child: Text(text)),
              OutlinedButton.icon(
                key: const Key('run.cancel'),
                onPressed: ctl.cancel,
                icon: const Icon(Icons.stop),
                label: const Text('Abbrechen'),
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
      label: const Text('Erneut berechnen'),
    );
    switch (s.phase) {
      case RunPhase.running:
        return busy('Modus „$mode“ wird in Rust berechnet …');
      case RunPhase.cancelled:
        return Row(
          children: [
            const Text('Berechnung abgebrochen.', key: Key('run.cancelled')),
            const SizedBox(width: 12),
            again,
          ],
        );
      case RunPhase.failed:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Berechnung fehlgeschlagen: ${s.error}',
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
        RunStatsView(run: run),
        const SizedBox(height: 16),
        LossBalanceView(
          balance: run.balance,
          comparison: s.analytic,
          comparisonLabel: 'Analytisch',
        ),
        if (s.analyticError != null)
          Text(
            'Analytischer Vergleich nicht verfügbar: ${s.analyticError}',
            key: const Key('results.analyticError'),
            style: theme.textTheme.bodySmall,
          ),
        const SizedBox(height: 24),
        Text('Kurvenformen (eine Periode)', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        if (s.waveformsLoading)
          busy('Kurvenformen werden berechnet …')
        else if (s.waveforms != null)
          WaveformPanel(source: s.waveforms!)
        else
          Text(
            'Keine Kurvenformen: ${s.waveformError}',
            key: const Key('waveform.error'),
          ),
      ],
    );
  }
}

/// Mode and solver statistics of a run.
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
        item('run.mode', 'Modus', simulationModeLabel(run.mode)),
        if (p != null) ...[
          item('run.period', 'Periode T', formatSi(p.period, 's')),
          item(
            'run.iterations',
            'Iterationen (Newton / Perioden / thermisch)',
            '${p.newtonIterations} / ${p.periodIntegrations} / '
                '${p.thermalIterations}',
          ),
          item('run.residual', 'Residuum', formatScientific(p.residual)),
          item(
            'run.energyResidual',
            'Energie-Residuum',
            formatSi(p.energyResidual, 'W'),
          ),
        ],
      ],
    );
  }
}

/// Totals, stacked bar chart and device table of one [LossBalance].
class LossBalanceView extends StatelessWidget {
  const LossBalanceView({
    super.key,
    required this.balance,
    this.comparison,
    this.comparisonLabel = '',
  });

  final LossBalance balance;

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
    final head = theme.textTheme.labelLarge;
    DataCell num(String text, [String? key]) => DataCell(
      Align(
        alignment: Alignment.centerRight,
        child: Text(text, key: key == null ? null : Key(key)),
      ),
    );
    DataColumn col(String label) =>
        DataColumn(label: Text(label, style: head), numeric: true);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 40,
          runSpacing: 12,
          children: [
            total('results.totalW', 'Gesamtverluste', w(b.totalW)),
            if (b.tSink != null)
              total(
                'results.tSink',
                'Kühlkörper T_sink',
                formatCelsius(b.tSink!),
              ),
            total(
              'results.efficiency',
              'Wirkungsgrad',
              eff == null ? '–' : formatPercent(eff),
            ),
          ],
        ),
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
              DataColumn(label: Text('Bauteil', style: head)),
              col('Leitend'),
              col('Schalten'),
              col('Recovery'),
              col('Gesamt'),
              if (cmp != null) col(comparisonLabel),
              col('T_j'),
              col('Anteil'),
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
                          Text(
                            '${d.id} · ${d.libraryId}',
                            style: theme.textTheme.labelSmall,
                          ),
                        ],
                      ),
                    ),
                    num(w(d.conductionW)),
                    num(w(d.switchingW)),
                    num(w(d.reverseRecoveryW)),
                    num(w(d.totalW)),
                    if (cmp != null)
                      num(switch (cmpTotal(d.id)) {
                        null => '–',
                        final v => w(v),
                      }, 'results.compare.${d.id}'),
                    num(formatCelsius(d.tJ)),
                    num(formatPercent(displayShare(d.totalW, b.totalW))),
                  ],
                ),
              DataRow(
                cells: [
                  DataCell(Text('Summe', style: head)),
                  const DataCell(SizedBox()),
                  const DataCell(SizedBox()),
                  const DataCell(SizedBox()),
                  num(w(b.totalW), 'results.table.total'),
                  if (cmp != null) num(w(cmp.totalW), 'results.compare.total'),
                  const DataCell(SizedBox()),
                  const DataCell(SizedBox()),
                ],
              ),
            ],
          ),
        ),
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
    segmentLabels: const ['Leitend', 'Schalten', 'Reverse Recovery'],
    colors: lossComponentColors,
    format: (v) => formatSi(v, 'W'),
  );
}

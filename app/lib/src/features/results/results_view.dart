import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../rust/api.dart';
import '../../units.dart';
import '../../widgets/stacked_bar_chart.dart';
import '../report/report_export.dart';
import 'results_format.dart';
import 'results_providers.dart';
import 'sweep_panel.dart';

/// Colours of the loss components: conduction, switching, reverse recovery.
const lossComponentColors = [
  Color(0xFF0072B2),
  Color(0xFFE69F00),
  Color(0xFFCC79A7),
];

/// Results of a project: loss balance at the operating point (totals, stacked bars, table per
/// device) and a parameter sweep. Every number comes from Rust (`project_evaluate`,
/// `project_sweep`); Dart only formats and computes the display share `part / total`.
///
/// Needs a `ProviderScope` above it.
class ResultsView extends ConsumerWidget {
  const ResultsView({super.key, required this.project});

  final ProjectDto project;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final balance = ref.watch(lossBalanceProvider(project));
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
          balance.when(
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
          ),
          const SizedBox(height: 32),
          Text('Parameter-Sweep', style: theme.textTheme.titleLarge),
          const SizedBox(height: 12),
          SweepPanel(project: project),
        ],
      ),
    );
  }
}

/// Totals, stacked bar chart and device table of one [LossBalance].
class LossBalanceView extends StatelessWidget {
  const LossBalanceView({super.key, required this.balance});

  final LossBalance balance;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final b = balance;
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

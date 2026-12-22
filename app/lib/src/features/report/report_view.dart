// The report as a view (tab "Report" of the assistant layout, jouleon/jouleon#381): its tables on
// the screen, and the button that saves the PDF. All numbers come from the last calculation.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../messages.dart';
import '../../rust/api.dart';
import '../project/project_controller.dart';
import '../results/results_providers.dart';
import '../schematic/schematic_run.dart';
import 'report_export.dart';
import 'report_pdf.dart';

class ReportView extends ConsumerStatefulWidget {
  const ReportView({super.key});

  @override
  ConsumerState<ReportView> createState() => _ReportViewState();
}

class _ReportViewState extends ConsumerState<ReportView> {
  ProjectDto? _project;
  int? _calculation;
  Future<List<ReportSection>>? _sections;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final (file, calculation) = ref.watch(
      projectProvider.select((s) => (s.calculated, s.calculation)),
    );
    final project = file?.project;
    final circuit = project?.study.topology == Topology.circuit;
    final ready =
        project != null &&
        (!circuit ||
            ref.watch(
              projectCircuitRunProvider.select(
                (s) => s.phase == SchematicRunPhase.done,
              ),
            ));
    if (!ready) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            l.shellReportEmpty,
            key: const Key('report.empty'),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    // Keeps the balance of the report while the view is there.
    if (!circuit) ref.watch(lossBalanceProvider(project));
    if (_project != project || _calculation != calculation) {
      _project = project;
      _calculation = calculation;
      _sections = circuit
          ? Future.sync(
              () =>
                  circuitReportSections(collectCircuitReportData(ref, project)),
            )
          : collectReportData(ref, project).then(reportSections);
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              Text(project.name, style: theme.textTheme.titleLarge),
              circuit
                  ? ReportExportButton.circuit(project: project)
                  : ReportExportButton(project: project),
            ],
          ),
          const SizedBox(height: 4),
          Text(l.shellReportHint, style: theme.textTheme.bodySmall),
          FutureBuilder(
            future: _sections,
            builder: (context, s) => switch (s) {
              AsyncSnapshot(:final error?) => Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Text(
                  localizedError(error),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
              AsyncSnapshot(:final data?) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [for (final x in data) ..._section(theme, x)],
              ),
              _ => const Padding(
                padding: EdgeInsets.only(top: 16),
                child: LinearProgressIndicator(),
              ),
            },
          ),
        ],
      ),
    );
  }

  List<Widget> _section(ThemeData theme, ReportSection s) => [
    const SizedBox(height: 20),
    Text(s.heading, style: theme.textTheme.titleMedium),
    const SizedBox(height: 4),
    Table(
      border: TableBorder(
        horizontalInside: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      children: [
        for (final (i, row) in [s.header, ...s.rows].indexed)
          TableRow(
            children: [
              for (final cell in row)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 6,
                  ),
                  child: Text(
                    cell,
                    style: i == 0
                        ? theme.textTheme.labelMedium
                        : theme.textTheme.bodySmall,
                  ),
                ),
            ],
          ),
      ],
    ),
  ];
}

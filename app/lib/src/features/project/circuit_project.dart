// Own-circuit projects (topology `circuit`, project format v9): the project form's circuit
// section and the results pane.
//
// The project holds a schematic and its analysis settings. The circuit is edited in the
// schematic editor ("Edit in the schematic editor" links the editor to the project); this
// page shows a summary, the analysis settings and runs the circuit on "Calculate". The run,
// the checks and every number are Rust's (`schematic_validate`, `schematic_simulate`).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../rust/api.dart';
import '../../rust/schematic.dart';
import '../../units.dart';
import '../../widgets/outline_page.dart';
import '../report/report_export.dart';
import '../results/results_view.dart' show RunProgressText;
import '../schematic/circuit_controller.dart';
import '../schematic/controller_panel.dart';
import '../schematic/heating_time_hint.dart';
import '../schematic/schematic_api.dart';
import '../schematic/schematic_fields.dart';
import '../schematic/schematic_project.dart';
import '../schematic/schematic_run.dart';
import '../schematic/schematic_texts.dart';
import 'circuit_parts.dart';
import 'passive_losses.dart';
import 'project_controller.dart';
import '../../../l10n/l10n.dart';

/// Circuit section of the project form: the schematic's summary and checks, the button to
/// edit it in the editor and the analysis settings.
class CircuitStudyForm extends ConsumerWidget {
  const CircuitStudyForm({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(projectProvider.select((s) => s.project.study.circuit));
    if (c == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final api = ref.read(schematicApiProvider);
    final linked = ref.watch(schematicLinkedProvider);
    List<SchematicDiagnosticDto> diags;
    try {
      diags = api.validate(c.schematic);
    } catch (_) {
      diags = const [];
    }
    final errors = diags
        .where((d) => d.severity == SchematicSeverity.error)
        .length;
    final elements = c.schematic.symbols
        .where(
          (s) => !const {
            SchematicSymbolKind.ground,
            SchematicSymbolKind.netLabel,
            SchematicSymbolKind.probe,
          }.contains(s.kind),
        )
        .length;
    final a = c.analysis;
    void set(SchematicSimDto n) =>
        ref.read(schematicProjectLinkProvider).setAnalysis(n);

    SchematicSimDto copy({
      SchematicAnalysis? analysis,
      double? tStop,
      double? hMax,
      double? Function()? period,
      bool? dcStart,
    }) => a.copyWith(
      analysis: analysis,
      tStop: tStop,
      hMax: hMax,
      period: period,
      dcStart: dcStart,
    );

    final transient = a.analysis == SchematicAnalysis.transient;
    return Column(
      key: const Key('project.circuit'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          c.schematic.symbols.isEmpty
              ? context.l10n.projectCircuitEmpty
              : context.l10n.projectCircuitSummary(
                  c.schematic.title.trim().isEmpty
                      ? context.l10n.projectCircuitTitleUntitled
                      : context.l10n.projectCircuitTitleNamed(
                          c.schematic.title,
                        ),
                  elements,
                  c.schematic.wires.length,
                  errors,
                  diags.length > errors ? diags.length - errors : 0,
                ),
          key: const Key('project.circuit.summary'),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.tonalIcon(
            key: const Key('project.circuit.edit'),
            onPressed: () =>
                ref.read(schematicProjectLinkProvider).editProjectCircuit(),
            icon: const Icon(Icons.schema_outlined),
            label: Text(
              linked
                  ? context.l10n.projectCircuitEditLinked
                  : context.l10n.projectCircuitEditButton,
            ),
          ),
        ),
        const SizedBox(height: 16),
        OutlineHeading(context.l10n.projectCircuitSimulationTitle, level: 2),
        const SizedBox(height: 8),
        DropdownButton<SchematicAnalysis>(
          key: const Key('project.circuit.analysis'),
          isExpanded: true,
          value: a.analysis,
          onChanged: (v) => set(copy(analysis: v)),
          items: [
            for (final v in SchematicAnalysis.values)
              DropdownMenuItem(
                value: v,
                child: Text(analysisName(v), overflow: TextOverflow.ellipsis),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (transient)
              SizedBox(
                width: 140,
                child: SiField(
                  key: const Key('project.circuit.tStop'),
                  label: context.l10n.projectCircuitStopTime,
                  unit: 's',
                  value: a.tStop,
                  onCommit: (v) {
                    if (v != null) set(copy(tStop: v));
                  },
                ),
              ),
            SizedBox(
              width: 140,
              child: SiField(
                key: const Key('project.circuit.hMax'),
                label: context.l10n.projectCircuitMaxStep,
                unit: 's',
                value: a.hMax,
                onCommit: (v) {
                  if (v != null) set(copy(hMax: v));
                },
              ),
            ),
            SizedBox(
              width: 170,
              child: SiField(
                key: const Key('project.circuit.period'),
                label: transient
                    ? context.l10n.projectCircuitAveragingPeriod
                    : context.l10n.projectCircuitPeriod,
                unit: 's',
                value: a.period,
                optional: true,
                hint: _autoPeriodHint(context, api, c.schematic),
                onCommit: (v) => set(copy(period: () => v)),
              ),
            ),
            if (transient)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Checkbox(
                    key: const Key('project.circuit.dcStart'),
                    value: a.dcStart,
                    onChanged: (v) => set(copy(dcStart: v ?? false)),
                  ),
                  Flexible(child: Text(context.l10n.projectCircuitDcStart)),
                ],
              ),
          ],
        ),
        HeatingTimeHint(
          schematic: c.schematic,
          settings: a,
          onEndTime: (t) => set(copy(tStop: t)),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: ControllerSection(
            schematic: c.schematic,
            settings: a,
            onChanged: set,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          context.l10n.projectCircuitCalculateHint,
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }

  static String? _autoPeriodHint(
    BuildContext context,
    SchematicApi api,
    SchematicDto doc,
  ) {
    try {
      final p = api.defaultPeriod(doc);
      return p == null
          ? context.l10n.projectCircuitPeriodNone
          : context.l10n.projectCircuitPeriodAuto(formatSi(p, 's'));
    } catch (_) {
      return null;
    }
  }
}

/// Results of an own-circuit project: the run of the calculated project's schematic with its
/// analysis settings (started by the conversation, cancellable), waveforms and element powers.
class CircuitProjectResults extends ConsumerStatefulWidget {
  const CircuitProjectResults({super.key, required this.file});

  final ProjectFileDto file;

  @override
  ConsumerState<CircuitProjectResults> createState() =>
      _CircuitProjectResultsState();
}

class _CircuitProjectResultsState extends ConsumerState<CircuitProjectResults> {
  void _run() {
    if (!mounted) return;
    final c = widget.file.project.study.circuit;
    if (c == null) return;
    final ctl = ref.read(projectCircuitRunProvider.notifier);
    ctl.cancel();
    ctl.startProject(widget.file);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final st = ref.watch(projectCircuitRunProvider);
    final ctl = ref.read(projectCircuitRunProvider.notifier);
    return SingleChildScrollView(
      key: const Key('circuitResults'),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.l10n.projectCircuitResultsTitle,
            style: theme.textTheme.titleLarge,
          ),
          const SizedBox(height: 4),
          Text(
            context.l10n.projectCircuitResultsSubtitle(
              widget.file.project.name,
              analysisName(st.analysis),
            ),
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          switch (st.phase) {
            SchematicRunPhase.running => Row(
              children: [
                const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 12),
                Expanded(child: RunProgressText(progress: () => ctl.progress)),
                OutlinedButton.icon(
                  key: const Key('circuitResults.cancel'),
                  onPressed: ctl.cancel,
                  icon: const Icon(Icons.stop),
                  label: Text(context.l10n.projectCircuitCancelButton),
                ),
              ],
            ),
            SchematicRunPhase.cancelled => _again(
              context.l10n.projectCircuitCancelled,
            ),
            SchematicRunPhase.failed => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  st.error ?? '',
                  key: const Key('circuitResults.error'),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  key: const Key('circuitResults.edit'),
                  onPressed: () => ref
                      .read(schematicProjectLinkProvider)
                      .editProjectCircuit(),
                  icon: const Icon(Icons.schema_outlined),
                  label: Text(context.l10n.projectCircuitEditButton),
                ),
              ],
            ),
            SchematicRunPhase.done
                when st.result != null && st.waveforms != null =>
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (st.project case final x? when x.devices.isNotEmpty)
                    CircuitDevicesTable(
                      devices: x.devices,
                      tAmbient: x.tAmbient,
                      tSink: x.tSink,
                      iterations: x.thermalIterations,
                      warnings: x.warnings,
                      thermalNodes: x.thermalNodes,
                    )
                  else if (st.project case final x?
                      when x.thermalNodes.isNotEmpty)
                    ThermalNodesText(nodes: x.thermalNodes, alone: true),
                  if (st.project case final x? when x.passives.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    PassiveLossTable(losses: x.passives),
                    if (x.pPassivesOutsideW > 0)
                      Text(
                        context.l10n.passiveOutside(
                          formatSi(x.pPassivesOutsideW, 'W', digits: 3),
                        ),
                        key: const Key('passives.losses.outside'),
                        style: theme.textTheme.bodySmall,
                      ),
                    const SizedBox(height: 12),
                  ],
                  SchematicRunResults(
                    result: st.result!,
                    source: st.waveforms!,
                  ),
                  const SizedBox(height: 12),
                  ReportExportButton.circuit(project: widget.file.project),
                ],
              ),
            _ => const SizedBox.shrink(),
          },
        ],
      ),
    );
  }

  Widget _again(String text) => Row(
    children: [
      Text(text),
      const SizedBox(width: 12),
      TextButton(
        key: const Key('circuitResults.again'),
        onPressed: _run,
        child: Text(context.l10n.projectCircuitAgainButton),
      ),
    ],
  );
}

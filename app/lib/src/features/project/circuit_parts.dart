// Own-circuit projects with library parts and thermal setup (project format v10): the form
// sections (parts per semiconductor symbol, junction temperature mode), the sweep targets of
// a circuit (used by the shared sweep panel, #286) and the device-loss table.
//
// Every number comes from Rust (`project_circuit_simulate`, the project sweep).

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../encyclopedia/encyclopedia.dart';
import '../encyclopedia/book_button.dart';
import '../../messages.dart';
import '../../rust/api.dart';
import '../../rust/schematic.dart';
import '../../units.dart';
import '../../widgets/horizontal_scroll.dart';
import '../schematic/circuit_controller.dart' show SimEdit;
import '../schematic/schematic_api.dart';
import '../schematic/schematic_fields.dart';
import '../schematic/schematic_project.dart';
import '../schematic/schematic_texts.dart';
import '../results/junction_temperature.dart';
import '../results/recovery.dart';
import '../results/results_view.dart' show BalanceWarnings;
import 'project_controller.dart';
import '../../../l10n/l10n.dart';

/// Device class of the library parts a symbol of [kind] may use; `null` for other kinds.
DeviceKind? symbolDeviceKind(SchematicSymbolKind kind) => switch (kind) {
  SchematicSymbolKind.mosfet => DeviceKind.mosfet,
  SchematicSymbolKind.igbt => DeviceKind.igbt,
  SchematicSymbolKind.diode => DeviceKind.diode,
  SchematicSymbolKind.thyristor => DeviceKind.thyristor,
  _ => null,
};

/// Library record kind of a placement of [kind]: a diode uses an IGBT record's diode.
DeviceKind _libraryKind(DeviceKind kind) =>
    kind == DeviceKind.diode ? DeviceKind.igbt : kind;

/// "Parts" section of an own circuit: per diode, MOSFET, IGBT and thyristor symbol either the ideal
/// element of the schematic or a library part.
class CircuitPartsForm extends ConsumerWidget {
  const CircuitPartsForm({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(projectProvider.select((s) => s.project.study.circuit));
    final parts = ref.watch(projectProvider.select((s) => s.project.parts));
    final library = ref.watch(partChoicesProvider);
    final ctl = ref.read(projectProvider.notifier);
    if (c == null) return const SizedBox.shrink();
    final small = Theme.of(context).textTheme.bodySmall;
    final rows = <Widget>[];
    for (final (i, s) in c.schematic.symbols.indexed) {
      final kind = symbolDeviceKind(s.kind);
      if (kind == null) continue;
      final options = library
          .where((x) => x.kind == _libraryKind(kind))
          .toList();
      final libId = parts
          .where((p) => p.id == s.part_)
          .map((p) => p.libraryId)
          .firstOrNull;
      const ideal = '';
      final value = s.part_.isEmpty ? ideal : (libId ?? ideal);
      rows.add(
        DropdownButtonFormField<String>(
          key: Key('circuit.part.$i'),
          initialValue: value,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: context.l10n.projectPartsSymbolLabel(
              s.name.isEmpty
                  ? context.l10n.projectPartsSymbolFallback(i + 1)
                  : s.name,
              kindName(s.kind),
            ),
          ),
          items: [
            DropdownMenuItem(
              value: ideal,
              child: Text(
                context.l10n.projectPartsIdeal,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (value.isNotEmpty && !options.any((o) => o.id == value))
              DropdownMenuItem(
                value: value,
                child: Text(
                  context.l10n.projectPartNotInLibrary(value),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            for (final o in options)
              DropdownMenuItem(
                value: o.id,
                child: Text(
                  '${o.id} · ${o.technology}',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (v) {
            final pick = options.where((o) => o.id == v).firstOrNull;
            try {
              ctl.setCircuitSymbolPart(i, pick);
            } catch (e) {
              ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                SnackBar(
                  content: Text(
                    context.l10n.projectNotApplied(localizedError(e)),
                  ),
                ),
              );
            }
          },
        ),
      );
    }
    if (rows.isEmpty) {
      return Text(
        context.l10n.projectPartsNone,
        key: const Key('circuit.parts.none'),
        style: small,
      );
    }
    return Column(
      key: const Key('circuit.parts'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...rows,
        const SizedBox(height: 4),
        Text(context.l10n.projectPartsHint, style: small),
      ],
    );
  }
}

/// Junction temperature mode of an own circuit: coupled through the thermal setup, or fixed.
class CircuitJunctionForm extends ConsumerWidget {
  const CircuitJunctionForm({super.key});

  /// Fixed T_j offered when switching to the fixed mode, in °C.
  static const double defaultTj = 100;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tJ = ref.watch(
      projectProvider.select(
        (s) => s.project.study.circuit?.junctionTemperature,
      ),
    );
    final ctl = ref.read(projectProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<bool>(
          key: const Key('circuit.tj.mode'),
          segments: [
            ButtonSegment(
              value: false,
              label: Text(context.l10n.projectJunctionCoupled),
              icon: const Icon(Icons.thermostat_auto_outlined),
            ),
            ButtonSegment(
              value: true,
              label: Text(context.l10n.projectJunctionFixed),
              icon: const Icon(Icons.thermostat_outlined),
            ),
          ],
          selected: {tJ != null},
          onSelectionChanged: (sel) => ctl.setCircuitJunctionTemperature(
            sel.single ? (tJ ?? defaultTj) : null,
          ),
        ),
        const SizedBox(height: 8),
        if (tJ != null)
          Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              width: 170,
              child: SiField(
                key: const Key('circuit.tj.value'),
                label: context.l10n.projectJunctionFixedLabel,
                unit: '°C',
                value: tJ,
                onCommit: (v) {
                  if (v != null) ctl.setCircuitJunctionTemperature(v);
                },
              ),
            ),
          )
        else ...[
          Text(
            context.l10n.projectJunctionCoupledHint,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const JunctionOverTimeForm(),
        ],
      ],
    );
  }
}

/// Junction temperatures over time in a transient: on or off, the start and the update interval. With
/// [alone], for a drawn thermal network without semiconductor, only the start: its temperatures over time
/// are always calculated.
class JunctionOverTimeForm extends ConsumerWidget {
  const JunctionOverTimeForm({super.key, this.alone = false});

  final bool alone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final a = ref.watch(
      projectProvider.select((s) => s.project.study.circuit?.analysis),
    );
    if (a == null) return const SizedBox.shrink();
    final l = context.l10n;
    final small = Theme.of(context).textTheme.bodySmall;
    if (a.analysis != SchematicAnalysis.transient) {
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(
          l.projectOverTimeTransientOnly,
          key: const Key('circuit.overTime.transientOnly'),
          style: small,
        ),
      );
    }
    final t =
        a.junctionOverTime ??
        (alone
            ? const JunctionOverTimeDto(start: JunctionStartKind.ambient)
            : null);
    void set(JunctionOverTimeDto? next) => ref
        .read(schematicProjectLinkProvider)
        .setAnalysis(a.copyWith(junctionOverTime: () => next));
    void edit({
      JunctionStartKind? start,
      double? Function()? tStart,
      double? Function()? interval,
      double? Function()? cSink,
    }) {
      if (t == null) return;
      set(
        JunctionOverTimeDto(
          start: start ?? t.start,
          tStart: tStart != null ? tStart() : t.tStart,
          updateInterval: interval != null ? interval() : t.updateInterval,
          cSink: cSink != null ? cSink() : t.cSink,
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (alone)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              l.projectOverTimeAlone,
              key: const Key('circuit.overTime.alone'),
              style: small,
            ),
          )
        else
          CheckboxListTile(
            key: const Key('circuit.overTime'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(l.projectOverTimeTitle),
            subtitle: Text(l.projectOverTimeHint),
            value: t != null,
            onChanged: (v) => set(
              v == true
                  ? const JunctionOverTimeDto(start: JunctionStartKind.ambient)
                  : null,
            ),
          ),
        if (t != null)
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 240,
                child: DropdownButtonFormField<JunctionStartKind>(
                  key: const Key('circuit.overTime.start'),
                  isExpanded: true,
                  initialValue: t.start,
                  decoration: InputDecoration(
                    isDense: true,
                    labelText: l.projectOverTimeStart,
                  ),
                  items: [
                    for (final k in JunctionStartKind.values)
                      DropdownMenuItem(
                        value: k,
                        child: Text(switch (k) {
                          JunctionStartKind.ambient =>
                            l.projectOverTimeStartAmbient,
                          JunctionStartKind.steadyState =>
                            l.projectOverTimeStartSteady,
                          JunctionStartKind.temperature =>
                            l.projectOverTimeStartTemperature,
                        }, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (k) => edit(
                    start: k,
                    tStart: () => k == JunctionStartKind.temperature
                        ? t.tStart ?? CircuitJunctionForm.defaultTj
                        : null,
                  ),
                ),
              ),
              if (t.start == JunctionStartKind.temperature)
                SizedBox(
                  width: 170,
                  child: SiField(
                    key: const Key('circuit.overTime.tStart'),
                    label: l.projectOverTimeStartTemperature,
                    unit: '°C',
                    value: t.tStart,
                    onCommit: (v) {
                      if (v != null) edit(tStart: () => v);
                    },
                  ),
                ),
              if (!alone) ...[
                SizedBox(
                  width: 220,
                  child: SiField(
                    key: const Key('circuit.overTime.interval'),
                    label: l.projectOverTimeInterval,
                    unit: 's',
                    value: t.updateInterval,
                    hint: l.projectOverTimeIntervalAuto,
                    optional: true,
                    onCommit: (v) => edit(interval: () => v),
                  ),
                ),
                SizedBox(
                  width: 220,
                  child: SiField(
                    key: const Key('circuit.overTime.cSink'),
                    label: l.projectOverTimeCSink,
                    unit: 'J/K',
                    value: t.cSink,
                    optional: true,
                    onCommit: (v) => edit(cSink: () => v),
                  ),
                ),
              ],
            ],
          ),
      ],
    );
  }
}

/// A sweep target: symbol name (empty for the project) and parameter key.
typedef SweepTarget = ({String symbol, String parameter});

/// Sweepable targets of [c] with their SI unit: project-level temperatures first, then the
/// symbol parameters from Rust (`schematic_sweep_parameters`).
List<(SweepTarget, String)> circuitSweepTargets(
  SchematicApi api,
  CircuitStudyDto c,
) {
  final out = <(SweepTarget, String)>[
    ((symbol: '', parameter: 't_ambient'), '°C'),
    ((symbol: '', parameter: 't_j'), '°C'),
  ];
  for (final s in c.schematic.symbols) {
    if (s.name.isEmpty) continue;
    try {
      for (final (key, unit) in api.sweepParameters(s)) {
        out.add(((symbol: s.name, parameter: key), unit));
      }
    } catch (_) {
      continue;
    }
  }
  return out;
}

/// Display name of a sweep target.
String sweepTargetLabel(SweepTarget t) => switch (t) {
  (symbol: '', parameter: 't_ambient') => currentL10n.projectSweepTargetAmbient,
  (symbol: '', parameter: 't_j') => currentL10n.projectSweepTargetJunction,
  _ => '${t.symbol}.${t.parameter}',
};

/// [count] values from [start] to [stop], evenly spaced (one value: [start]).
List<double> linearValues(double start, double stop, int count) {
  if (count <= 1) return [start];
  return [
    for (var k = 0; k < count; k++) start + (stop - start) * k / (count - 1),
  ];
}

/// Temperatures of the thermal network drawn in the schematic: the steady state, or the mean of the
/// averaging window.
class ThermalNodesText extends StatelessWidget {
  const ThermalNodesText({super.key, required this.nodes, this.alone = false});

  final List<ThermalNodeDto> nodes;

  /// Without semiconductor: the temperatures are the steady state, whatever the end time of the run.
  final bool alone;

  @override
  Widget build(BuildContext context) {
    final list = [for (final n in nodes) '${n.name} ${formatCelsius(n.t)}']
        .join(' · ');
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(
        alone
            ? context.l10n.projectThermalNodesAlone(list)
            : context.l10n.projectThermalNodes(list),
        key: const Key('circuit.thermalNodes'),
        style: Theme.of(context).textTheme.bodySmall,
      ),
    );
  }
}

/// Loss and junction temperature table of the devices of an own-circuit run.
class CircuitDevicesTable extends StatelessWidget {
  const CircuitDevicesTable({
    super.key,
    required this.devices,
    this.tAmbient,
    this.tSink,
    this.iterations = 0,
    this.warnings = const [],
    this.thermalNodes = const [],
  });

  /// Temperatures of the thermal network drawn in the schematic.
  final List<ThermalNodeDto> thermalNodes;

  final List<CircuitDeviceDto> devices;

  /// Model validity warnings of the run (Rust's English text, localized here), e.g. a
  /// junction temperature above T_j,max.
  final List<String> warnings;
  final double? tAmbient;
  final double? tSink;
  final int iterations;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    double total(CircuitDeviceDto d) =>
        d.conductionW + d.switchingW + d.reverseRecoveryW;
    final sum = devices.fold<double>(0, (a, d) => a + total(d));
    // One prefix per loss column, chosen from the column's largest value.
    final onScale = siScaleFor(devices.map((d) => d.conductionW));
    final swScale = siScaleFor(devices.map((d) => d.switchingW));
    final rrScale = siScaleFor(devices.map((d) => d.reverseRecoveryW));
    final totalScale = siScaleFor(devices.map(total));
    final overTime = devices.any((d) => d.tJPeak != null);
    return Column(
      key: const Key('circuit.devices'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (warnings.isNotEmpty) ...[
          BalanceWarnings(
            warnings: [for (final w in warnings) localizedWarning(w)],
          ),
          const SizedBox(height: 8),
        ],
        Text(
          context.l10n.projectDevicesTitle,
          style: theme.textTheme.titleSmall,
        ),
        CalculationSteps([
          Article.lossesFromWaveforms,
          overTime ? Article.temperatureCourse : Article.junctionTemperature,
          if (thermalNodes.isNotEmpty) Article.thermalNetwork,
        ]),
        Text(
          [
            context.l10n.projectDevicesSum(formatSi(sum, 'W')),
            if (tAmbient != null) 'T_amb ${formatCelsius(tAmbient!)}',
            if (tSink != null)
              context.l10n.projectDevicesSink(formatCelsius(tSink!)),
            if (iterations > 0)
              context.l10n.projectDevicesIterations(iterations),
          ].join(' · '),
          key: const Key('circuit.devices.summary'),
          style: theme.textTheme.bodySmall,
        ),
        HorizontalScroll(
          child: DataTable(
            key: const Key('circuit.devices.table'),
            // Tight spacing: all seven columns fit the results pane of a desktop window.
            columnSpacing: 16,
            horizontalMargin: 8,
            columns: [
              DataColumn(label: Text(context.l10n.projectDevicesColumnPart)),
              DataColumn(label: Text(context.l10n.projectDevicesColumnLibrary)),
              DataColumn(
                label: Text(context.l10n.projectDevicesColumnOnState),
                numeric: true,
              ),
              DataColumn(
                label: Text(context.l10n.projectDevicesColumnSwitching),
                numeric: true,
              ),
              DataColumn(
                label: Text(context.l10n.projectDevicesColumnRecovery),
                numeric: true,
              ),
              DataColumn(
                label: Text(context.l10n.projectDevicesColumnSum),
                numeric: true,
              ),
              DataColumn(
                label: Text(
                  overTime ? context.l10n.projectDevicesColumnTjMean : 'T_j',
                ),
                numeric: true,
              ),
              if (overTime)
                DataColumn(
                  label: Text(context.l10n.projectDevicesColumnTjPeak),
                  numeric: true,
                ),
            ],
            rows: [
              for (final d in devices)
                DataRow(
                  cells: [
                    DataCell(Text(d.name)),
                    // Long library ids are cut with an ellipsis (full id on hover), so
                    // that the loss and T_j columns stay in view.
                    DataCell(
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 200),
                        child: Tooltip(
                          message: d.libraryId,
                          child: Text(
                            d.libraryId,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ),
                    DataCell(Text(formatSiScaled(d.conductionW, 'W', onScale))),
                    DataCell(Text(formatSiScaled(d.switchingW, 'W', swScale))),
                    DataCell(
                      // Two lines, so that the columns behind it stay in view.
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 90),
                        child: Text(
                          recoveryText(
                            d.recovery,
                            () => formatSiScaled(
                              d.reverseRecoveryW,
                              'W',
                              rrScale,
                            ),
                          ),
                          key: Key('circuit.devices.${d.name}.recovery'),
                          textAlign: TextAlign.end,
                        ),
                      ),
                    ),
                    DataCell(
                      Text(
                        formatSiScaled(total(d), 'W', totalScale),
                        key: Key('circuit.devices.${d.name}.total'),
                      ),
                    ),
                    DataCell(
                      JunctionTemperatureText(
                        tJ: d.tJ,
                        tJMax: d.tJMax,
                        textKey: Key('circuit.devices.${d.name}.tj'),
                      ),
                    ),
                    if (overTime)
                      DataCell(switch (d.tJPeak) {
                        null => const Text('–'),
                        final t => JunctionTemperatureText(
                          tJ: t,
                          tJMax: d.tJMax,
                          textKey: Key('circuit.devices.${d.name}.tjPeak'),
                        ),
                      }),
                  ],
                ),
            ],
          ),
        ),
        if (thermalNodes.isNotEmpty) ThermalNodesText(nodes: thermalNodes),
        if (needsRecoveryNote(devices.map((d) => d.recovery)))
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              context.l10n.resultsRecoveryNote,
              key: const Key('circuit.recoveryNote'),
              style: theme.textTheme.bodySmall,
            ),
          ),
      ],
    );
  }
}

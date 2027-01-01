// The view "EMC": disturbance voltage of the circuit in the schematic editor at the artificial
// network, against limits and a measured curve. Every level comes from Rust; no physics here.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../encyclopedia/encyclopedia.dart';
import '../encyclopedia/book_button.dart';
import '../../../l10n/l10n.dart';
import '../../layout.dart';
import '../../messages.dart';
import '../../rust/detail.dart';
import '../../rust/emc.dart';
import '../../rust/schematic.dart';
import '../../shell/app_view.dart';
import '../../units.dart';
import '../../widgets/empty_state.dart';
import '../project/passive_losses.dart';
import '../results/results_view.dart' show RunProgressText;
import '../schematic/schematic_api.dart';
import '../schematic/schematic_controller.dart';
import '../schematic/schematic_fields.dart';
import '../schematic/schematic_model.dart';
import '../schematic/schematic_run.dart';
import '../switching/detailed_devices.dart';
import 'emc_controller.dart';
import 'emc_filter.dart';
import 'emc_radiated.dart';
import 'emc_trade_off.dart';
import 'emission_chart.dart';

class EmcPage extends ConsumerWidget {
  const EmcPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final doc = ref.watch(schematicProvider.select((s) => s.doc));
    final settings = ref.watch(emcSettingsProvider);
    final s = ref.watch(emcProvider);
    final ctl = ref.read(emcProvider.notifier);
    final network = doc.symbols
        .where((x) => x.kind == SchematicSymbolKind.lisn)
        .firstOrNull;
    final limits = ref.watch(emcLimitsProvider);
    final now = watchEmcInputs(ref);
    final small = Theme.of(context).textTheme.bodySmall;
    return Scaffold(
      appBar: isCompact(context) || isInPane(context)
          ? null
          : AppBar(title: Text(l.navEmc)),
      body: ListView(
        key: const Key('emc.page'),
        padding: const EdgeInsets.all(16),
        children: [
          WithBook(Article.conductedEmission, child: Text(l.emcIntro)),
          const SizedBox(height: 12),
          if (doc.symbols.isEmpty)
            EmptyState(
              key: const Key('emc.noCircuit'),
              text: l.emcNoCircuit,
              actions: [
                FilledButton.tonalIcon(
                  key: const Key('emc.openSchematic'),
                  onPressed: () =>
                      ViewHost.maybeOf(context)?.open(AppView.schematic),
                  icon: const Icon(Icons.schema_outlined),
                  label: Text(l.navSchematic),
                ),
              ],
            )
          else ...[
            if (network == null)
              _InsertNetwork(doc: doc)
            else
              Text(
                l.emcNetwork(
                  network.name,
                  formatSi(network.param('l') ?? 0, 'H', digits: 3),
                ),
                key: const Key('emc.network'),
              ),
            const SizedBox(height: 16),
            const _Limits(),
            const SizedBox(height: 16),
            _Edges(settings: settings, doc: doc),
            const SizedBox(height: 8),
            ExpansionTile(
              key: const Key('emc.passives'),
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: 8),
              shape: const Border(),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              title: Text(l.passiveTitle),
              children: [
                CircuitPassivesForm(
                  schematic: doc,
                  passivesJson: ref.watch(
                    schematicRunProvider.select((r) => r.passivesJson),
                  ),
                  onChanged: ctl.setPassives,
                ),
              ],
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (s.running)
                  OutlinedButton.icon(
                    key: const Key('emc.cancel'),
                    onPressed: ctl.cancel,
                    icon: const Icon(Icons.stop),
                    label: Text(l.switchingCancel),
                  )
                else
                  FilledButton.icon(
                    key: const Key('emc.start'),
                    onPressed: network == null
                        ? null
                        : () {
                            // The field being typed in hands over its value when it loses the
                            // focus, which the focus manager applies in a microtask.
                            FocusManager.instance.primaryFocus?.unfocus();
                            Future.microtask(ctl.start);
                          },
                    icon: const Icon(Icons.play_arrow),
                    label: Text(l.switchingStart),
                  ),
                OutlinedButton.icon(
                  key: const Key('emc.measurement.load'),
                  onPressed: () =>
                      ctl.loadMeasurement(() => _askFrequencyUnit(context)),
                  icon: const Icon(Icons.upload_file_outlined),
                  label: Text(l.emcMeasurementLoad),
                ),
                TextButton.icon(
                  key: const Key('emc.spice'),
                  onPressed: network == null
                      ? null
                      : () => _exportSpice(context, ref, doc),
                  icon: const Icon(Icons.output),
                  label: Text(l.emcSpice),
                ),
              ],
            ),
          ],
          if (s.running) ...[
            const SizedBox(height: 12),
            const LinearProgressIndicator(),
            const SizedBox(height: 4),
            if (s.task == EmcTask.tradeOff)
              const _TradeOffProgress()
            else
              RunProgressText(progress: () => ctl.progress),
          ],
          if (s.error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                s.error!,
                key: const Key('emc.error'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (s.result != null || s.measurement != null) ...[
            const SizedBox(height: 16),
            if (s.result != null && s.inputs != now)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  l.switchingOutdated,
                  key: const Key('emc.outdated'),
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.tertiary,
                  ),
                ),
              ),
            if (s.result?.quasiPeak != null) ...[
              SegmentedButton<EmissionDetector>(
                key: const Key('emc.detector'),
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                    value: EmissionDetector.peak,
                    label: Text(l.emcDetectorPeak),
                  ),
                  ButtonSegment(
                    value: EmissionDetector.quasiPeak,
                    label: Text(l.emcDetectorQuasiPeak),
                  ),
                  ButtonSegment(
                    value: EmissionDetector.average,
                    label: Text(l.emcDetectorAverage),
                  ),
                ],
                selected: {s.detector},
                onSelectionChanged: (v) => ctl.setDetector(v.first),
              ),
              const SizedBox(height: 4),
              Text(
                l.emcReceiverHint,
                key: const Key('emc.receiver'),
                style: small,
              ),
              const SizedBox(height: 8),
            ],
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                if (s.result != null)
                  for (final t in EmissionTrace.values)
                    FilterChip(
                      key: Key('emc.trace.${t.name}'),
                      label: Text(traceName(l, t)),
                      selected: s.traces.contains(t),
                      onSelected: (on) => ctl.setTraces(
                        on ? {...s.traces, t} : ({...s.traces}..remove(t)),
                      ),
                    ),
                if (s.before != null)
                  InputChip(
                    key: const Key('emc.before'),
                    label: Text(l.emcBefore),
                    deleteButtonTooltipMessage: l.emcBeforeRemove,
                    onDeleted: ctl.removeBefore,
                  ),
                if (s.measurement != null)
                  InputChip(
                    key: const Key('emc.measurement'),
                    label: Text(s.measurementName),
                    deleteButtonTooltipMessage: l.emcMeasurementRemove,
                    onDeleted: ctl.removeMeasurement,
                  ),
              ],
            ),
            SizedBox(
              height: 420,
              child: s.traces.isEmpty && s.measurement == null && limits.isEmpty
                  ? Center(child: Text(l.emcNoTrace))
                  : EmissionChart(
                      result: s.result,
                      before: s.before,
                      traces: s.traces,
                      detector: s.detector,
                      limits: limits,
                      measured: s.measurement?.curves ?? const [],
                    ),
            ),
            if (s.measurement case final m? when m.skipped > 0)
              Text(l.emcMeasurementSkipped(m.skipped), style: small),
            if (s.result case final r?) _Result(result: r),
          ],
          if (network != null) ...[
            const SizedBox(height: 24),
            WithBook(
              Article.emcFilter,
              child: Text(
                l.emcFilterTitle,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            const SizedBox(height: 12),
            EmcFilterAssistant(inputs: now),
            const SizedBox(height: 24),
            EmcFilterResponse(inputs: now),
            const SizedBox(height: 24),
            EmcTradeOff(inputs: now),
          ],
          const SizedBox(height: 24),
          const EmcRadiated(askFrequencyUnit: _askFrequencyUnit),
        ],
      ),
    );
  }
}

/// Finished calculations of the comparison.
class _TradeOffProgress extends ConsumerWidget {
  const _TradeOffProgress();

  @override
  Widget build(BuildContext context, WidgetRef ref) => StreamBuilder<void>(
    stream: Stream.periodic(const Duration(milliseconds: 250)),
    builder: (context, _) => switch (ref.read(emcProvider.notifier).points) {
      (final finished, final total) when total > 0 => Text(
        context.l10n.emcTradeOffProgress(finished, total),
      ),
      _ => const SizedBox.shrink(),
    },
  );
}

/// Asks for the unit of the frequencies of a file: its factor to Hz, `null` if cancelled.
Future<double?> _askFrequencyUnit(BuildContext context) => !context.mounted
    ? Future.value()
    : showDialog<double>(
        context: context,
        builder: (context) => SimpleDialog(
          title: Text(context.l10n.emcFrequencyUnit),
          children: [
            for (final (unit, factor) in const [
              ('Hz', 1.0),
              ('kHz', 1e3),
              ('MHz', 1e6),
            ])
              SimpleDialogOption(
                key: Key('emc.unit.$unit'),
                onPressed: () => Navigator.of(context).pop(factor),
                child: Text(unit),
              ),
          ],
        ),
      );

Future<void> _exportSpice(
  BuildContext context,
  WidgetRef ref,
  SchematicDto doc,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final fs = ref.read(schematicFileSystemProvider);
  final l = context.l10n;
  String message;
  try {
    final text = emissionSpice(schematic: doc);
    final title = doc.title.trim();
    final path = await fs.pickSave(
      SchematicFileKind.spice,
      suggestedName:
          '${title.isEmpty ? l.schematicDefaultFileName : title}-emc.cir',
    );
    if (path == null) return;
    await fs.write(path, text);
    message = l.schematicSpiceExported(path);
  } catch (e) {
    message = localizedError(e);
  }
  messenger.showSnackBar(SnackBar(content: Text(message)));
}

/// Offers to put an artificial network between the supply and the converter.
class _InsertNetwork extends ConsumerStatefulWidget {
  const _InsertNetwork({required this.doc});

  final SchematicDto doc;

  @override
  ConsumerState<_InsertNetwork> createState() => _InsertNetworkState();
}

class _InsertNetworkState extends ConsumerState<_InsertNetwork> {
  double _l = 50e-6;
  String? _source;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    // A DC supply first, as in Rust.
    final sources = [
      for (final waveform in const [
        SourceWaveformKind.dc,
        SourceWaveformKind.sine,
      ])
        for (final s in widget.doc.symbols)
          if (s.kind == SchematicSymbolKind.voltageSource &&
              (s.waveform ?? SourceWaveformKind.dc) == waveform)
            s.name,
    ];
    final source = sources.contains(_source) ? _source : sources.firstOrNull;
    return Column(
      key: const Key('emc.insert'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l.emcNoNetwork),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SegmentedButton<double>(
              key: const Key('emc.insert.l'),
              showSelectedIcon: false,
              segments: [
                ButtonSegment(value: 50e-6, label: Text(l.emcNetworkMains)),
                ButtonSegment(value: 5e-6, label: Text(l.emcNetworkVehicle)),
              ],
              selected: {_l},
              onSelectionChanged: (v) => setState(() => _l = v.first),
            ),
            if (sources.length > 1)
              DropdownButton<String>(
                key: const Key('emc.insert.source'),
                value: source,
                onChanged: (v) => setState(() => _source = v),
                items: [
                  for (final s in sources)
                    DropdownMenuItem(
                      value: s,
                      child: Text(l.emcNetworkSource(s)),
                    ),
                ],
              ),
            FilledButton.tonalIcon(
              key: const Key('emc.insert.do'),
              onPressed: () =>
                  ref.read(emcProvider.notifier).insertNetwork(source, _l),
              icon: const Icon(Icons.add),
              label: Text(l.emcNetworkInsert),
            ),
          ],
        ),
      ],
    );
  }
}

/// Which limits to compare with.
class _Limits extends ConsumerWidget {
  const _Limits();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final theme = Theme.of(context).textTheme;
    final s = ref.watch(emcSettingsProvider);
    final ctl = ref.read(emcProvider.notifier);
    final shown = ref.watch(emcLimitsProvider);
    final builtin = ref.watch(emcBuiltinLimitsProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l.emcLimitsTitle, style: theme.titleSmall),
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final x in builtin)
              FilterChip(
                key: Key('emc.limit.${x.id}'),
                label: Text(limitName(x.id, x.name)),
                selected: s.limits.contains(x.id),
                onSelected: (on) => ctl.setSettings(
                  s.with_(
                    limits: [
                      for (final id in s.limits)
                        if (id != x.id) id,
                      if (on) x.id,
                    ],
                  ),
                ),
              ),
            // Of a project from a newer version: the calculation refuses it.
            for (final id in s.limits)
              if (!builtin.any((x) => x.id == id))
                InputChip(
                  key: Key('emc.limit.$id'),
                  label: Text(l.emcLimitUnknown(id)),
                  selected: true,
                  deleteButtonTooltipMessage: l.emcLimitRemove,
                  onDeleted: () => ctl.setSettings(
                    s.with_(
                      limits: [
                        for (final other in s.limits)
                          if (other != id) other,
                      ],
                    ),
                  ),
                ),
            for (final x in s.ownLimits)
              InputChip(
                key: Key('emc.limit.${x.id}'),
                label: Text(x.name),
                selected: true,
                deleteButtonTooltipMessage: l.emcLimitRemove,
                onDeleted: () => ctl.setSettings(
                  s.with_(
                    ownLimits: [
                      for (final o in s.ownLimits)
                        if (o.id != x.id) o,
                    ],
                  ),
                ),
              ),
            TextButton.icon(
              key: const Key('emc.limit.own'),
              onPressed: () => ctl.loadLimit(() => _askFrequencyUnit(context)),
              icon: const Icon(Icons.add),
              label: Text(l.emcLimitOwn),
            ),
          ],
        ),
        for (final x in shown)
          if (x.source.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                l.emcLimitSource(limitName(x.id, x.name), x.source),
                style: theme.bodySmall,
              ),
            ),
        if (shown.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(l.emcLimitCheck, style: theme.bodySmall),
          ),
      ],
    );
  }
}

/// Ideal switches or real edges with their MOSFET and IGBT, gate drive and stray inductance.
class _Edges extends ConsumerWidget {
  const _Edges({required this.settings, required this.doc});

  final EmcSettingsDto settings;
  final SchematicDto doc;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final theme = Theme.of(context).textTheme;
    final ctl = ref.read(emcProvider.notifier);
    final e = settings.edges;
    final hasMosfet = doc.symbols.any(
      (x) => x.kind == SchematicSymbolKind.mosfet,
    );
    final hasIgbt = doc.symbols.any((x) => x.kind == SchematicSymbolKind.igbt);
    Widget field(
      String key,
      String label,
      String unit,
      double value,
      EmcEdgesDto Function(double v) change,
    ) => SizedBox(
      width: 190,
      child: SiField(
        key: Key('emc.$key'),
        label: label,
        unit: unit,
        value: value,
        onCommit: (v) =>
            ctl.setSettings(settings.with_(edges: () => change(v!))),
      ),
    );
    GateDriveDto drive({double? on, double? off, double? rOn, double? rOff}) =>
        GateDriveDto(
          vOn: on ?? e!.drive.vOn,
          vOff: off ?? e!.drive.vOff,
          rGOn: rOn ?? e!.drive.rGOn,
          rGOff: rOff ?? e!.drive.rGOff,
          tEdge: e!.drive.tEdge,
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l.emcEdgesTitle, style: theme.titleSmall),
        const SizedBox(height: 4),
        SegmentedButton<bool>(
          key: const Key('emc.edges'),
          showSelectedIcon: false,
          segments: [
            ButtonSegment(value: false, label: Text(l.emcEdgesIdeal)),
            ButtonSegment(value: true, label: Text(l.emcEdgesReal)),
          ],
          selected: {e != null},
          onSelectionChanged: (v) => ctl.setRealEdges(v.first),
        ),
        const SizedBox(height: 4),
        Text(
          e == null ? l.emcEdgesIdealHint : l.emcEdgesRealHint,
          style: theme.bodySmall,
        ),
        if (e != null) ...[
          ExpansionTile(
            key: const Key('emc.edges.values'),
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(bottom: 8),
            shape: const Border(),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            title: Text(
              [
                // Neither in the drawing: show what is stored.
                if (e.device case final d? when hasMosfet || !hasIgbt)
                  detailedDeviceLabel(l, d),
                if (e.igbt case final x? when hasIgbt || !hasMosfet) x.id,
              ].join(', '),
            ),
            subtitle: Text(
              l.emcEdgesSummary(
                formatSi(e.drive.rGOn, 'Ω', digits: 3),
                formatSi(e.drive.rGOff, 'Ω', digits: 3),
                formatSi(e.lStray, 'H', digits: 3),
              ),
            ),
            children: [
              if (hasMosfet || e.device != null)
                _Device(
                  edges: e,
                  onChanged: (d) => ctl.setSettings(
                    settings.with_(edges: () => e.with_(device: d)),
                  ),
                ),
              if (hasIgbt || e.igbt != null)
                _Igbt(
                  edges: e,
                  onChanged: (x) => ctl.setSettings(
                    settings.with_(edges: () => e.with_(igbt: x)),
                  ),
                ),
              if (e.ownDevices.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(l.emcOwnDevices, style: theme.bodySmall),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final name in e.ownDevices)
                      InputChip(
                        key: Key('emc.ownDevice.$name'),
                        label: Text(name),
                        deleteButtonTooltipMessage: l.emcOwnDeviceRemove,
                        onDeleted: () => ctl.setSettings(
                          settings.with_(
                            edges: () => e.with_(
                              ownDevices: [
                                for (final n in e.ownDevices)
                                  if (n != name) n,
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
              if (e.ownIgbts.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(l.emcOwnIgbts, style: theme.bodySmall),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final name in e.ownIgbts)
                      InputChip(
                        key: Key('emc.ownIgbt.$name'),
                        label: Text(name),
                        deleteButtonTooltipMessage: l.emcOwnDeviceRemove,
                        onDeleted: () => ctl.setSettings(
                          settings.with_(
                            edges: () => e.with_(
                              ownIgbts: [
                                for (final n in e.ownIgbts)
                                  if (n != name) n,
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  field(
                    'vOn',
                    l.switchingGateOn,
                    'V',
                    e.drive.vOn,
                    (v) => e.with_(drive: drive(on: v)),
                  ),
                  field(
                    'vOff',
                    l.switchingGateOff,
                    'V',
                    e.drive.vOff,
                    (v) => e.with_(drive: drive(off: v)),
                  ),
                  field(
                    'rGOn',
                    l.switchingGateResistorOn,
                    'Ω',
                    e.drive.rGOn,
                    (v) => e.with_(drive: drive(rOn: v)),
                  ),
                  field(
                    'rGOff',
                    l.switchingGateResistorOff,
                    'Ω',
                    e.drive.rGOff,
                    (v) => e.with_(drive: drive(rOff: v)),
                  ),
                  field(
                    'tJ',
                    l.switchingJunction,
                    '°C',
                    e.tJ,
                    (v) => e.with_(tJ: v),
                  ),
                  SizedBox(
                    width: 190,
                    child: SiField(
                      key: const Key('emc.rTh'),
                      label: l.emcRTh,
                      unit: 'K/W',
                      value: e.rTh,
                      optional: true,
                      hint: l.emcRThHint,
                      onCommit: (v) => ctl.setSettings(
                        settings.with_(edges: () => e.with_(rTh: () => v)),
                      ),
                    ),
                  ),
                  field(
                    'lStray',
                    l.switchingStrayPerDevice,
                    'H',
                    e.lStray,
                    (v) => e.with_(lStray: v),
                  ),
                  field(
                    'tDead',
                    l.switchingDeadTime,
                    's',
                    e.tDead,
                    (v) => e.with_(tDead: v),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(l.switchingStrayHintEdge, style: theme.bodySmall),
              Text(l.emcRThText, style: theme.bodySmall),
            ],
          ),
        ],
        const SizedBox(height: 12),
        SizedBox(
          width: 190,
          child: SiField(
            key: const Key('emc.settlePeriods'),
            label: l.emcSettlePeriods,
            unit: '',
            value: settings.settlePeriods.toDouble(),
            onCommit: (v) => ctl.setSettings(
              settings.with_(settlePeriods: v!.round().clamp(0, 1 << 31)),
            ),
          ),
        ),
      ],
    );
  }
}

class _Device extends ConsumerWidget {
  const _Device({required this.edges, required this.onChanged});

  final EmcEdgesDto edges;
  final ValueChanged<DetailedDeviceDto> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final d = edges.device;
    // The circuit keeps its own copy of the device, which may be on no list of this computer.
    final all = [
      ?d,
      for (final x in ref.watch(detailedDeviceChoicesProvider))
        if (x.id != d?.id) x,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 320,
          child: DropdownButtonFormField<String>(
            key: ValueKey(('emc.device', d?.id)),
            isExpanded: true,
            initialValue: d?.id,
            decoration: InputDecoration(labelText: l.switchingDevice),
            items: [
              for (final x in all)
                DropdownMenuItem(
                  value: x.id,
                  child: Text(
                    detailedDeviceLabel(l, x),
                    key: Key('emc.device.choice.${x.id}'),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (id) => onChanged(all.firstWhere((x) => x.id == id)),
          ),
        ),
        const SizedBox(height: 4),
        Text(l.emcDeviceHint, style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }
}

class _Igbt extends ConsumerWidget {
  const _Igbt({required this.edges, required this.onChanged});

  final EmcEdgesDto edges;
  final ValueChanged<EmcIgbtDto> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = edges.igbt;
    final all = [
      ?d,
      for (final x in ref.watch(emcIgbtsProvider))
        if (x.id != d?.id) x,
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 320,
            child: DropdownButtonFormField<String>(
              key: ValueKey(('emc.igbt', d?.id)),
              isExpanded: true,
              initialValue: d?.id,
              decoration: InputDecoration(labelText: context.l10n.emcIgbt),
              items: [
                for (final x in all)
                  DropdownMenuItem(
                    value: x.id,
                    child: Text(x.id, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (id) => onChanged(all.firstWhere((x) => x.id == id)),
            ),
          ),
          if (d != null && d.description.isNotEmpty)
            Text(d.description, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }
}

/// Margins to the limits and what the calculation does not know.
class _Result extends StatelessWidget {
  const _Result({required this.result});

  final EmissionResultDto result;

  /// Lines of the table per limit.
  static const _rows = 3;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final above = TextStyle(
      color: theme.colorScheme.error,
      fontWeight: FontWeight.bold,
    );
    return Column(
      key: const Key('emc.result'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        Text(l.emcCalculatedOnly, key: const Key('emc.calculatedOnly')),
        if (result.margins.isNotEmpty) ...[
          const SizedBox(height: 16),
          WithBook(
            Article.conductedEmission,
            child: Text(l.emcMarginsTitle, style: theme.textTheme.titleSmall),
          ),
          for (final m in result.margins) ...[
            const SizedBox(height: 8),
            Text(
              m.average
                  ? l.emcLimitAverage(limitName(m.limit, m.name))
                  : l.emcLimitQuasiPeak(limitName(m.limit, m.name)),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                key: Key(
                  'emc.margins.${m.limit}.${m.average ? 'average' : 'quasiPeak'}',
                ),
                headingRowHeight: 36,
                dataRowMinHeight: 32,
                dataRowMaxHeight: 32,
                columnSpacing: 32,
                horizontalMargin: 0,
                columns: [
                  DataColumn(label: Text(l.emcColFrequency), numeric: true),
                  DataColumn(label: Text(l.emcColTrace)),
                  DataColumn(label: Text(l.emcColLevel), numeric: true),
                  DataColumn(label: Text(l.emcColLimitLevel), numeric: true),
                  DataColumn(label: Text(l.emcColMargin), numeric: true),
                ],
                rows: [
                  for (final w in m.worst.take(_rows))
                    DataRow(
                      cells: [
                        DataCell(Text(formatSi(w.f, 'Hz'))),
                        DataCell(Text(traceName(l, w.trace))),
                        DataCell(Text(formatLevel(w.level))),
                        DataCell(Text(formatLevel(w.limit))),
                        DataCell(
                          Text(
                            '${formatFixedDecimals(w.margin, 1)} dB',
                            style: w.margin < 0 ? above : null,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 4),
          Text(l.emcMarginsHint, style: theme.textTheme.bodySmall),
        ],
        if (result.devices.isNotEmpty || result.passives.isNotEmpty)
          _Losses(result: result),
        const SizedBox(height: 16),
        Text(l.emcNotesTitle, style: theme.textTheme.titleSmall),
        // Two limits may both give a note of one kind.
        for (final n in result.notes)
          Padding(
            key: Key(['emc.note', n.kind, ...n.parts].join('.')),
            padding: const EdgeInsets.only(top: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('• '),
                Expanded(child: Text(emissionNoteText(l, n))),
              ],
            ),
          ),
        const SizedBox(height: 4),
        Text('• ${l.emcNoteAlways}'),
        if (result.computeTimeS case final t?)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              l.emcComputeTime(formatSi(t, 's', digits: 2)),
              style: theme.textTheme.bodySmall,
            ),
          ),
      ],
    );
  }
}

/// Losses of the devices with real edges and of the passive parts, in the same calculation.
class _Losses extends StatelessWidget {
  const _Losses({required this.result});

  final EmissionResultDto result;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context).textTheme;
    final r = result;
    return Column(
      key: const Key('emc.losses'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 16),
        WithBook(
          Article.passiveLosses,
          child: Text(l.emcLossTitle, style: theme.titleSmall),
        ),
        for (final d in r.devices)
          Text(
            l.emcLossDevice(
              d.element,
              formatSi(d.pW, 'W', digits: 3),
              formatCelsius(d.tJ),
            ),
            key: Key('emc.losses.${d.element}'),
          ),
        if (r.passives.isNotEmpty) ...[
          const SizedBox(height: 8),
          PassiveLossTable(losses: r.passives),
        ],
        // Ideal switches have no losses: a sum would look like that of the converter.
        if (r.devices.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(l.emcLossSum(formatSi(r.lossW, 'W', digits: 3))),
          if ((r.lossShare, r.inputW) case (final share?, final p?))
            Text(
              l.emcLossShare(
                '${formatFixedDecimals(100 * share, 1)} %',
                formatSi(p, 'W', digits: 3),
              ),
              style: theme.bodySmall,
            ),
        ],
      ],
    );
  }
}

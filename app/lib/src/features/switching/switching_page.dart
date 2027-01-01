// The view "Switching edge": a closer look at one edge of a simulation with ideal switches, or a
// double-pulse test, both with real MOSFETs (channel, capacitances, body diode, gate resistance,
// stray inductance). Every number comes from Rust; no physics here.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../encyclopedia/encyclopedia.dart';
import '../encyclopedia/book_button.dart';
import '../../../l10n/l10n.dart';
import '../../layout.dart';
import '../../messages.dart';
import '../../rust/detail.dart';
import '../../units.dart';
import '../../widgets/line_plot.dart';
import '../plot/plot_controller.dart';
import '../schematic/schematic_fields.dart';
import 'detailed_devices.dart';
import 'device_editor.dart';
import 'switching_controller.dart';

class SwitchingPage extends ConsumerWidget {
  const SwitchingPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final s = ref.watch(switchingProvider);
    final ctl = ref.read(switchingProvider.notifier);
    final chosen = ref.watch(chosenEdgeProvider);
    final device = ctl.device(ref.watch(detailedDeviceChoicesProvider));
    final edgeMode = s.mode == SwitchingMode.edge;
    final now = s.inputs(device, chosen);
    return Scaffold(
      appBar: isCompact(context) || isInPane(context)
          ? null
          : AppBar(title: Text(l.navSwitching)),
      body: ListView(
        key: const Key('switching.page'),
        padding: const EdgeInsets.all(16),
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: SegmentedButton<SwitchingMode>(
              key: const Key('switching.mode'),
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                  value: SwitchingMode.edge,
                  label: Text(l.switchingModeEdge),
                ),
                ButtonSegment(
                  value: SwitchingMode.doublePulse,
                  label: Text(l.switchingModePulse),
                ),
              ],
              selected: {s.mode},
              onSelectionChanged: s.running
                  ? null
                  : (m) =>
                        ctl.set(s.copyWith(mode: m.first, error: () => null)),
            ),
          ),
          const SizedBox(height: 8),
          Text(edgeMode ? l.switchingEdgeIntro : l.switchingPulseIntro),
          const SizedBox(height: 12),
          if (edgeMode) _EdgeRow(chosen: chosen),
          const _DeviceRow(),
          const SizedBox(height: 12),
          _Settings(s: s, onChanged: ctl.set),
          const SizedBox(height: 12),
          Row(
            children: [
              if (s.running)
                OutlinedButton.icon(
                  key: const Key('switching.cancel'),
                  onPressed: ctl.cancel,
                  icon: const Icon(Icons.stop),
                  label: Text(l.switchingCancel),
                )
              else
                FilledButton.icon(
                  key: const Key('switching.start'),
                  onPressed: device == null || (edgeMode && chosen == null)
                      ? null
                      : () {
                          // The field being typed in hands over its value when it loses the
                          // focus, which the focus manager applies in a microtask.
                          FocusManager.instance.primaryFocus?.unfocus();
                          Future.microtask(() => ctl.start(chosen));
                        },
                  icon: const Icon(Icons.play_arrow),
                  label: Text(l.switchingStart),
                ),
            ],
          ),
          if (s.running)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: LinearProgressIndicator(),
            ),
          if (s.error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                s.error!,
                key: const Key('switching.error'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (edgeMode && s.edgeResult != null) ...[
            if (s.edgeResult!.inputs != now) const _Outdated(),
            _EdgeResult(edge: s.edgeResult!.edge, detail: s.edgeResult!.detail),
          ],
          if (!edgeMode && s.pulseResult != null) ...[
            if (s.pulseResult!.inputs != now) const _Outdated(),
            _PulseResult(test: s.pulseResult!.test),
          ],
        ],
      ),
    );
  }
}

String _edgeText(AppLocalizations l, SwitchEdgeDto e) {
  final t = formatSi(e.t, 's', digits: 6);
  final i = formatSi(e.current, 'A');
  return e.turnedOn
      ? l.switchingEdgeOn(e.element, t, i)
      : l.switchingEdgeOff(e.element, t, i);
}

/// The chosen edge with "previous" and "next".
class _EdgeRow extends ConsumerWidget {
  const _EdgeRow({required this.chosen});

  final ChosenEdge? chosen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final c = chosen;
    if (c == null) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Text(l.switchingNoEdge, key: const Key('switching.noEdge')),
      );
    }
    final previous = SwitchingController.neighbour(c, -1);
    final next = SwitchingController.neighbour(c, 1);
    VoidCallback? look(ChosenEdge? e) =>
        e == null ? null : () => ref.read(switchingProvider.notifier).look(e);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          IconButton(
            key: const Key('switching.previous'),
            tooltip: l.switchingPrevious,
            icon: const Icon(Icons.chevron_left),
            onPressed: look(previous),
          ),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _edgeText(l, c.edge),
                  key: const Key('switching.edge'),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                Text(
                  c.kind == PlotSourceKind.schematic
                      ? l.plotSourceSchematic
                      : l.plotSourceProject,
                  key: const Key('switching.run'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          IconButton(
            key: const Key('switching.next'),
            tooltip: l.switchingNext,
            icon: const Icon(Icons.chevron_right),
            onPressed: look(next),
          ),
        ],
      ),
    );
  }
}

/// Choice of the MOSFET, with "new", "edit" and "delete" for the devices of the user.
class _DeviceRow extends ConsumerWidget {
  const _DeviceRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final all = ref.watch(detailedDeviceChoicesProvider);
    final own = ref.watch(detailedDevicesProvider);
    final s = ref.watch(switchingProvider);
    final ctl = ref.read(switchingProvider.notifier);
    final device = ctl.device(all);
    if (device == null) return const SizedBox.shrink();
    final mine = own.value?.any((d) => d.id == device.id) ?? false;

    Future<void> edit({required bool isNew}) async {
      final id = await editDetailedDevice(
        context,
        initial: isNew ? all.first : device,
        replaces: isNew ? null : device.id,
      );
      if (id != null && context.mounted) {
        ctl.set(ref.read(switchingProvider).copyWith(deviceId: id));
      }
    }

    Future<void> delete() async {
      final yes = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l.switchingDeviceDeleteTitle(device.id)),
          content: Text(l.switchingDeviceDeleteText),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(l.switchingCancel),
            ),
            FilledButton(
              key: const Key('switching.device.deleteConfirm'),
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(l.switchingDeviceDelete),
            ),
          ],
        ),
      );
      if (yes != true) return;
      try {
        await ref.read(detailedDevicesProvider.notifier).remove(device.id);
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(localizedError(e))));
        }
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: 320,
              child: DropdownButtonFormField<String>(
                // Follows a choice from outside (a device that was just added).
                key: ValueKey(('switching.device', device.id, all.length)),
                isExpanded: true,
                initialValue: device.id,
                decoration: InputDecoration(labelText: l.switchingDevice),
                items: [
                  for (final d in all)
                    DropdownMenuItem(
                      value: d.id,
                      child: Text(
                        detailedDeviceLabel(l, d),
                        key: Key('switching.device.choice.${d.id}'),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (id) => ctl.set(s.copyWith(deviceId: id)),
              ),
            ),
            TextButton.icon(
              key: const Key('switching.device.new'),
              onPressed: own.hasError ? null : () => edit(isNew: true),
              icon: const Icon(Icons.add),
              label: Text(l.switchingDeviceNew),
            ),
            if (mine) ...[
              IconButton(
                key: const Key('switching.device.edit'),
                tooltip: l.switchingDeviceEdit(device.id),
                onPressed: () => edit(isNew: false),
                icon: const Icon(Icons.edit_outlined),
              ),
              IconButton(
                key: const Key('switching.device.delete'),
                tooltip: l.switchingDeviceDelete,
                onPressed: delete,
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ],
        ),
        const SizedBox(height: 4),
        Text(
          switch (device.source) {
            null => l.switchingDeviceIsExample,
            final d => l.switchingDeviceFrom(
              d.manufacturer,
              d.title,
              d.revision,
              d.page,
            ),
          },
          key: const Key('switching.device.source'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        // The description of a built-in real part says where its values do not fit.
        if (device.source != null && !mine)
          Text(
            localizedWarning(device.description),
            key: const Key('switching.device.limits'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        if (own.hasError)
          Text(
            l.switchingDeviceUnreadable(localizedError(own.error!)),
            key: const Key('switching.device.unreadable'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    );
  }
}

/// Gate drive, stray inductance and the values of the mode.
class _Settings extends StatelessWidget {
  const _Settings({required this.s, required this.onChanged});

  final SwitchingState s;
  final ValueChanged<SwitchingState> onChanged;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final d = s.drive;
    Widget field(
      String key,
      String label,
      String unit,
      double value,
      SwitchingState Function(double v) change,
    ) => SizedBox(
      width: 190,
      child: SiField(
        key: Key('switching.$key'),
        label: label,
        unit: unit,
        value: value,
        onCommit: (v) => onChanged(change(v!)),
      ),
    );
    GateDriveDto drive({double? on, double? off, double? rOn, double? rOff}) =>
        GateDriveDto(
          vOn: on ?? d.vOn,
          vOff: off ?? d.vOff,
          rGOn: rOn ?? d.rGOn,
          rGOff: rOff ?? d.rGOff,
          tEdge: d.tEdge,
        );
    final edge = s.mode == SwitchingMode.edge;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            if (!edge) ...[
              field(
                'vBus',
                l.switchingBusVoltage,
                'V',
                s.vBus,
                (v) => s.copyWith(vBus: v),
              ),
              field(
                'iLoad',
                l.switchingLoadCurrent,
                'A',
                s.iLoad,
                (v) => s.copyWith(iLoad: v),
              ),
            ],
            field(
              'vOn',
              l.switchingGateOn,
              'V',
              d.vOn,
              (v) => s.copyWith(drive: drive(on: v)),
            ),
            field(
              'vOff',
              l.switchingGateOff,
              'V',
              d.vOff,
              (v) => s.copyWith(drive: drive(off: v)),
            ),
            field(
              'rGOn',
              l.switchingGateResistorOn,
              'Ω',
              d.rGOn,
              (v) => s.copyWith(drive: drive(rOn: v)),
            ),
            field(
              'rGOff',
              l.switchingGateResistorOff,
              'Ω',
              d.rGOff,
              (v) => s.copyWith(drive: drive(rOff: v)),
            ),
            field(
              'tJ',
              l.switchingJunction,
              '°C',
              s.tJ,
              (v) => s.copyWith(tJ: v),
            ),
            if (edge) ...[
              field(
                'lStray',
                l.switchingStrayPerDevice,
                'H',
                s.lStray,
                (v) => s.copyWith(lStray: v),
              ),
              field(
                'tDead',
                l.switchingDeadTime,
                's',
                s.tDead,
                (v) => s.copyWith(tDead: v),
              ),
              field(
                'tBefore',
                l.switchingBefore,
                's',
                s.tBefore,
                (v) => s.copyWith(tBefore: v),
              ),
              field(
                'tAfter',
                l.switchingAfter,
                's',
                s.tAfter,
                (v) => s.copyWith(tAfter: v),
              ),
            ] else ...[
              field(
                'lLoop',
                l.switchingLoop,
                'H',
                s.lLoop,
                (v) => s.copyWith(lLoop: v),
              ),
              field(
                'rLoop',
                l.switchingLoopResistance,
                'Ω',
                s.rLoop,
                (v) => s.copyWith(rLoop: v),
              ),
            ],
          ],
        ),
        const SizedBox(height: 4),
        Text(
          edge ? l.switchingStrayHintEdge : l.switchingStrayHintPulse,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

class _Outdated extends StatelessWidget {
  const _Outdated();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Row(
      children: [
        Icon(
          Icons.info_outline,
          size: 18,
          color: Theme.of(context).colorScheme.tertiary,
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            context.l10n.switchingOutdated,
            key: const Key('switching.outdated'),
          ),
        ),
      ],
    ),
  );
}

/// V_DS, I_D and V_GS of every device below each other with one common time range.
class EdgePlots extends StatefulWidget {
  const EdgePlots({super.key, required this.curves, this.names = const {}});

  final EdgeWaveforms curves;

  /// Names to show instead of those of the devices in [curves].
  final Map<String, String> names;

  @override
  State<EdgePlots> createState() => _EdgePlotsState();
}

class _EdgePlotsState extends State<EdgePlots> {
  (double, double)? _view;

  /// `V_DS(M1)` with the name to show.
  String _label(String signal, String quantity) {
    final device = signal.substring(quantity.length + 1, signal.length - 1);
    return '$quantity(${widget.names[device] ?? device})';
  }

  @override
  void didUpdateWidget(EdgePlots old) {
    super.didUpdateWidget(old);
    if (!identical(old.curves, widget.curves)) _view = null;
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.curves;
    final signals = w.signals;
    return Column(
      children: [
        for (final quantity in const ['V_DS', 'I_D', 'V_GS'])
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: SizedBox(
              height: 240,
              child: LinePlot(
                key: Key('switching.plot.$quantity'),
                series: [
                  for (final (i, sig) in signals.indexed)
                    if (sig.name.startsWith('$quantity('))
                      PlotSeries(
                        label: _label(sig.name, quantity),
                        decimate: (x0, x1, width) {
                          final d = w.decimate(
                            index: i,
                            xMin: x0,
                            xMax: x1,
                            width: width,
                          );
                          return (x: d.x, y: d.y, yMin: d.yMin, yMax: d.yMax);
                        },
                      ),
                ],
                xStart: w.xStart,
                xEnd: w.xEnd,
                xUnit: 's',
                yUnit: quantity == 'I_D' ? 'A' : 'V',
                sampleCount: w.sampleCount,
                showStatus: false,
                autofocus: false,
                view: _view,
                onViewChanged: (v) => setState(() => _view = v),
              ),
            ),
          ),
      ],
    );
  }
}

Widget _table(Key key, List<String> head, List<List<String>> rows) =>
    SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        key: key,
        columns: [
          for (final (i, h) in head.indexed)
            DataColumn(label: Text(h), numeric: i > 0),
        ],
        rows: [
          for (final r in rows)
            DataRow(cells: [for (final c in r) DataCell(Text(c))]),
        ],
      ),
    );

Widget _note(AppLocalizations l, String text) => Padding(
  padding: const EdgeInsets.only(top: 4),
  child: Text(l.switchingNote(localizedWarning(text))),
);

class _EdgeResult extends StatelessWidget {
  const _EdgeResult({required this.edge, required this.detail});

  final SwitchEdgeDto edge;
  final EdgeDetailDto detail;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    String v(double? x, String unit) => x == null ? '–' : formatSi(x, unit);
    return Column(
      key: const Key('switching.edgeResult'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 16),
        WithBook(
          Article.switchingEdges,
          child: Text(
            _edgeText(l, edge),
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        for (final n in detail.notes) _note(l, n),
        EdgePlots(curves: detail.waveforms),
        const SizedBox(height: 12),
        _table(
          const Key('switching.devices'),
          [
            l.switchingColDevice,
            l.switchingColHeat,
            l.switchingColVoltagePeak,
            l.switchingColRating,
            l.switchingColCurrentPeak,
            l.switchingColGatePeak,
          ],
          [
            for (final d in detail.devices)
              [
                d.element,
                v(d.heat, 'J'),
                v(d.vDsPeak, 'V'),
                v(d.vDsMax, 'V'),
                v(d.iDPeak, 'A'),
                v(d.vGsPeak, 'V'),
              ],
          ],
        ),
        Text(l.switchingHeatHint, style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }
}

class _PulseResult extends StatefulWidget {
  const _PulseResult({required this.test});

  final DoublePulseDto test;

  @override
  State<_PulseResult> createState() => _PulseResultState();
}

class _PulseResultState extends State<_PulseResult> {
  bool _off = false;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final t = widget.test;
    List<String> row(String name, PulseFiguresDto f) => [
      name,
      formatSi(f.energy, 'J'),
      formatSi(f.loopLoss, 'J'),
      formatSi(f.vDsPeak, 'V'),
      formatSi(f.iDPeak, 'A'),
      formatSi(f.dvDt, 'V/s'),
      formatSi(f.diDt, 'A/s'),
    ];
    return Column(
      key: const Key('switching.pulseResult'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 16),
        const CalculationSteps([Article.switchingEdges]),
        _table(
          const Key('switching.energies'),
          [
            l.switchingColEdge,
            l.switchingColEnergy,
            l.switchingColRinging,
            l.switchingColVoltagePeak,
            l.switchingColCurrentPeak,
            'dv/dt',
            'di/dt',
          ],
          [
            row(l.switchingTurnOn, t.figuresOn),
            row(l.switchingTurnOff, t.figuresOff),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          l.switchingRecovery(formatSi(t.eRec, 'J')),
          key: const Key('switching.eRec'),
        ),
        Text(
          l.switchingOtherPeak(formatSi(t.otherVDsPeak, 'V')),
          key: const Key('switching.otherPeak'),
        ),
        Text(
          l.switchingPeriodLoss(formatSi(t.loss, 'J')),
          key: const Key('switching.loss'),
        ),
        for (final n in t.notes) _note(l, n),
        const SizedBox(height: 12),
        SegmentedButton<bool>(
          key: const Key('switching.pulseEdge'),
          showSelectedIcon: false,
          segments: [
            ButtonSegment(value: false, label: Text(l.switchingTurnOn)),
            ButtonSegment(value: true, label: Text(l.switchingTurnOff)),
          ],
          selected: {_off},
          onSelectionChanged: (v) => setState(() => _off = v.first),
        ),
        EdgePlots(
          curves: _off ? t.turnOff : t.turnOn,
          names: {'dut': l.switchingTested, 'freewheel': l.switchingOther},
        ),
      ],
    );
  }
}

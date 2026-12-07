// Own-circuit projects with library parts, thermal setup and parameter sweep (project format
// v10): the form sections (parts per semiconductor symbol, junction temperature mode, sweep
// settings), the device-loss table and the sweep run with its results.
//
// Every number comes from Rust (`project_circuit_simulate`, `project_circuit_sweep`); Dart
// only lays out the sweep values (start, stop, count) that the user asks for.
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../error_log.dart';
import '../../messages.dart';
import '../../platform_android.dart';
import '../../rust/api.dart';
import '../../rust/schematic.dart';
import '../../units.dart';
import '../../widgets/line_plot.dart';
import '../schematic/schematic_api.dart';
import '../schematic/schematic_fields.dart';
import '../schematic/schematic_texts.dart';
import '../results/junction_temperature.dart';
import '../results/results_view.dart' show BalanceWarnings;
import 'project_controller.dart';
import '../../../l10n/l10n.dart';

/// Device class of the library parts a symbol of [kind] may use; `null` for other kinds.
DeviceKind? symbolDeviceKind(SchematicSymbolKind kind) => switch (kind) {
  SchematicSymbolKind.mosfet => DeviceKind.mosfet,
  SchematicSymbolKind.igbt => DeviceKind.igbt,
  SchematicSymbolKind.diode => DeviceKind.diode,
  _ => null,
};

/// Library record kind of a placement of [kind]: a diode uses an IGBT record's diode.
DeviceKind _libraryKind(DeviceKind kind) =>
    kind == DeviceKind.diode ? DeviceKind.igbt : kind;

/// "Bauteile" section of an own circuit: per diode, MOSFET and IGBT symbol either the ideal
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
        else
          Text(
            context.l10n.projectJunctionCoupledHint,
            style: Theme.of(context).textTheme.bodySmall,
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
    List<String> keys;
    try {
      keys = schematicSweepParameters(symbol: s);
    } catch (_) {
      continue;
    }
    final defs = api.paramDefs(s.kind, s.waveform);
    for (final k in keys) {
      final unit = defs.where((d) => d.key == k).firstOrNull?.unit ?? '';
      out.add(((symbol: s.name, parameter: k), unit));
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

/// "Parameter-Sweep" section: target, start, stop and number of points.
class CircuitSweepForm extends ConsumerWidget {
  const CircuitSweepForm({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(projectProvider.select((s) => s.project.study.circuit));
    if (c == null) return const SizedBox.shrink();
    final ctl = ref.read(projectProvider.notifier);
    final api = ref.read(schematicApiProvider);
    final sweep = c.sweep;
    final targets = circuitSweepTargets(api, c);
    if (sweep == null) {
      return Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton.icon(
          key: const Key('circuit.sweep.add'),
          icon: const Icon(Icons.stacked_line_chart),
          label: Text(context.l10n.projectSweepAddButton),
          onPressed: () => ctl.setCircuitSweep(
            CircuitSweepDto(
              symbol: '',
              parameter: 't_ambient',
              values: Float64List.fromList(linearValues(25, 85, 7)),
            ),
          ),
        ),
      );
    }
    final target = (symbol: sweep.symbol, parameter: sweep.parameter);
    final unit =
        targets.where((t) => t.$1 == target).map((t) => t.$2).firstOrNull ?? '';
    final v = sweep.values;
    final start = v.isEmpty ? 0.0 : v.first;
    final stop = v.isEmpty ? 0.0 : v.last;
    final n = v.length;
    void set({SweepTarget? t, double? a, double? b, int? count}) {
      final tt = t ?? target;
      ctl.setCircuitSweep(
        CircuitSweepDto(
          symbol: tt.symbol,
          parameter: tt.parameter,
          values: Float64List.fromList(
            linearValues(a ?? start, b ?? stop, count ?? n),
          ),
        ),
      );
    }

    String? problem;
    try {
      problem = projectCircuitSweepCheck(file: ref.read(projectProvider).file);
    } catch (_) {
      problem = null;
    }
    return Column(
      key: const Key('circuit.sweep'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<SweepTarget>(
          key: const Key('circuit.sweep.target'),
          initialValue: targets.any((t) => t.$1 == target) ? target : null,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: context.l10n.projectSweepParameterLabel,
          ),
          items: [
            for (final t in targets)
              DropdownMenuItem(
                value: t.$1,
                child: Text(
                  '${sweepTargetLabel(t.$1)}${t.$2.isEmpty ? '' : ' [${t.$2}]'}',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (t) {
            if (t != null) set(t: t);
          },
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: 140,
              child: SiField(
                key: ValueKey('circuit.sweep.start.$target'),
                label: context.l10n.projectSweepStart,
                unit: unit,
                value: start,
                onCommit: (x) {
                  if (x != null) set(a: x);
                },
              ),
            ),
            SizedBox(
              width: 140,
              child: SiField(
                key: ValueKey('circuit.sweep.stop.$target'),
                label: context.l10n.projectSweepEnd,
                unit: unit,
                value: stop,
                onCommit: (x) {
                  if (x != null) set(b: x);
                },
              ),
            ),
            SizedBox(
              width: 110,
              child: SiField(
                key: const Key('circuit.sweep.count'),
                label: context.l10n.projectSweepPoints,
                unit: '',
                value: n.toDouble(),
                onCommit: (x) {
                  if (x != null) set(count: x.round().clamp(1, 200));
                },
              ),
            ),
            IconButton(
              key: const Key('circuit.sweep.remove'),
              tooltip: context.l10n.projectSweepRemoveTooltip,
              icon: const Icon(Icons.delete_outline),
              onPressed: () => ctl.setCircuitSweep(null),
            ),
          ],
        ),
        if (problem != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              localizedError(problem),
              key: const Key('circuit.sweep.problem'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
      ],
    );
  }
}

/// [count] values from [start] to [stop], evenly spaced (one value: [start]).
List<double> linearValues(double start, double stop, int count) {
  if (count <= 1) return [start];
  return [
    for (var k = 0; k < count; k++) start + (stop - start) * k / (count - 1),
  ];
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
  });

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
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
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
              const DataColumn(label: Text('T_j'), numeric: true),
            ],
            rows: [
              for (final d in devices)
                DataRow(
                  cells: [
                    DataCell(Text(d.name)),
                    DataCell(Text(d.libraryId)),
                    DataCell(Text(formatSi(d.conductionW, 'W'))),
                    DataCell(Text(formatSi(d.switchingW, 'W'))),
                    DataCell(Text(formatSi(d.reverseRecoveryW, 'W'))),
                    DataCell(
                      Text(
                        formatSi(total(d), 'W'),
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
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------------------------
// Sweep run
// ---------------------------------------------------------------------------------------------

enum CircuitSweepPhase { idle, running, done, cancelled, failed }

class CircuitSweepState {
  const CircuitSweepState({
    this.phase = CircuitSweepPhase.idle,
    this.result,
    this.error,
  });

  final CircuitSweepPhase phase;
  final CircuitSweepRunDto? result;
  final String? error;
}

final circuitSweepProvider =
    NotifierProvider<CircuitSweepController, CircuitSweepState>(
      CircuitSweepController.new,
    );

class CircuitSweepController extends Notifier<CircuitSweepState> {
  RunControl? _control;
  int _token = 0;

  @override
  CircuitSweepState build() {
    ref.onDispose(() {
      _token++;
      _control?.cancel();
    });
    return const CircuitSweepState();
  }

  /// Latest progress of the running point.
  RunProgress? get progress =>
      state.phase == CircuitSweepPhase.running ? _control?.progress : null;

  /// Runs the sweep of [file] (`project_circuit_sweep`).
  Future<void> start(ProjectFileDto file) async {
    if (state.phase == CircuitSweepPhase.running) return;
    final token = ++_token;
    final control = RunControl();
    _control = control;
    state = const CircuitSweepState(phase: CircuitSweepPhase.running);
    try {
      final r = await BackgroundRuns.guard(
        projectCircuitSweep(file: file, control: control),
      );
      if (token != _token) return;
      state = CircuitSweepState(phase: CircuitSweepPhase.done, result: r);
    } catch (e, st) {
      if (token != _token) return;
      ErrorReporter.instance.reportFfi(e, st, 'parameter sweep');
      state = CircuitSweepState(
        phase: CircuitSweepPhase.failed,
        error: localizedError(e),
      );
    } finally {
      if (_control == control) _control = null;
      control.dispose();
    }
  }

  void cancel() {
    if (state.phase != CircuitSweepPhase.running) return;
    _token++;
    _control?.cancel();
    state = const CircuitSweepState(phase: CircuitSweepPhase.cancelled);
  }
}

/// Start button, progress and results of the sweep of [file].
class CircuitSweepPanel extends ConsumerWidget {
  const CircuitSweepPanel({super.key, required this.file});

  final ProjectFileDto file;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sweep = file.project.study.circuit?.sweep;
    if (sweep == null) return const SizedBox.shrink();
    final st = ref.watch(circuitSweepProvider);
    final ctl = ref.read(circuitSweepProvider.notifier);
    final theme = Theme.of(context);
    final running = st.phase == CircuitSweepPhase.running;
    final target = (symbol: sweep.symbol, parameter: sweep.parameter);
    return Column(
      key: const Key('circuit.sweepPanel'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 16),
        Text(
          context.l10n.projectSweepPanelTitle,
          style: theme.textTheme.titleMedium,
        ),
        Text(
          context.l10n.projectSweepPanelSummary(
            sweepTargetLabel(target),
            sweep.values.length,
          ),
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            if (running) ...[
              OutlinedButton.icon(
                key: const Key('circuit.sweep.cancel'),
                onPressed: ctl.cancel,
                icon: const Icon(Icons.stop),
                label: Text(context.l10n.projectSweepCancelButton),
              ),
              const SizedBox(width: 12),
              const SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ] else
              FilledButton.tonalIcon(
                key: const Key('circuit.sweep.start'),
                onPressed: () => ctl.start(file),
                icon: const Icon(Icons.play_arrow),
                label: Text(context.l10n.projectSweepRunButton),
              ),
          ],
        ),
        if (st.phase == CircuitSweepPhase.cancelled)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(context.l10n.projectSweepCancelled),
          ),
        if (st.phase == CircuitSweepPhase.failed)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              st.error ?? '',
              key: const Key('circuit.sweep.error'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        if (st.phase == CircuitSweepPhase.done && st.result != null)
          CircuitSweepResults(result: st.result!),
      ],
    );
  }
}

/// Plots (total loss and T_j per device over the parameter) and table of a sweep.
class CircuitSweepResults extends StatelessWidget {
  const CircuitSweepResults({super.key, required this.result});

  final CircuitSweepRunDto result;

  static const double plotHeight = 260;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final points = [...result.points]
      ..sort((a, b) => a.value.compareTo(b.value));
    final failed = points.where((p) => p.error != null).toList();
    final names = <String>{
      for (final p in points)
        for (final d in p.devices) d.name,
    }.toList();
    double total(CircuitDeviceDto d) =>
        d.conductionW + d.switchingW + d.reverseRecoveryW;
    double? dev(
      CircuitSweepPointDto p,
      String n,
      double Function(CircuitDeviceDto) f,
    ) {
      for (final d in p.devices) {
        if (d.name == n) return f(d);
      }
      return null;
    }

    double? lossSum(CircuitSweepPointDto p) => p.error != null
        ? null
        : p.devices.fold<double>(0, (a, d) => a + total(d));
    final x = Float64List.fromList([for (final p in points) p.value]);
    Float64List ys(double? Function(CircuitSweepPointDto) f) =>
        Float64List.fromList([for (final p in points) f(p) ?? double.nan]);
    PlotSeries series(String label, Float64List y, [Color? color]) =>
        PlotSeries(
          label: label,
          color: color,
          decimate: (lo, hi, _) => samplesInRange(x, y, lo, hi),
        );
    final canPlot =
        points.length >= 2 && x.first < x.last && failed.length < points.length;
    Widget plot(String key, String title, List<PlotSeries> s, String unit) =>
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 8),
            Text(title, style: theme.textTheme.titleSmall),
            SizedBox(
              height: plotHeight,
              child: LinePlot(
                key: Key(key),
                series: s,
                xStart: x.first,
                xEnd: x.last,
                yFormat: (v) =>
                    unit == '°C' ? formatCelsius(v) : formatSi(v, unit),
                showStatus: false,
                autofocus: false,
              ),
            ),
          ],
        );
    return Column(
      key: const Key('circuit.sweepResults'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (failed.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              context.l10n.projectSweepPointsFailed(
                failed.length,
                points.length,
                formatSiInput(failed.first.value, prefix: false),
                localizedError(failed.first.error!),
              ),
              key: const Key('circuit.sweep.failed'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        if (canPlot && names.isNotEmpty) ...[
          plot('circuit.sweep.loss', context.l10n.projectSweepPlotLosses, [
            series(
              context.l10n.projectSweepSeriesSum,
              ys(lossSum),
              theme.colorScheme.onSurface,
            ),
            for (final (i, n) in names.indexed)
              series(
                n,
                ys((p) => dev(p, n, total)),
                plotPalette[i % plotPalette.length],
              ),
          ], 'W'),
          plot('circuit.sweep.tj', context.l10n.projectSweepPlotJunction, [
            for (final (i, n) in names.indexed)
              series(
                n,
                ys((p) => dev(p, n, (d) => d.tJ)),
                plotPalette[i % plotPalette.length],
              ),
          ], '°C'),
        ],
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            key: const Key('circuit.sweep.table'),
            columns: [
              DataColumn(label: Text(result.parameter), numeric: true),
              DataColumn(
                label: Text(context.l10n.projectSweepColumnSources),
                numeric: true,
              ),
              DataColumn(
                label: Text(context.l10n.projectSweepColumnParts),
                numeric: true,
              ),
              for (final n in names)
                DataColumn(label: Text('T_j $n'), numeric: true),
            ],
            rows: [
              for (final p in points)
                DataRow(
                  cells: [
                    DataCell(Text(formatSiAny(p.value, ''))),
                    DataCell(
                      Text(p.error != null ? '–' : formatSi(p.pSourcesW, 'W')),
                    ),
                    DataCell(
                      Text(p.error != null ? '–' : formatSi(lossSum(p)!, 'W')),
                    ),
                    for (final n in names)
                      DataCell(
                        Text(switch (dev(p, n, (d) => d.tJ)) {
                          null => '–',
                          final t => formatCelsius(t),
                        }),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }
}

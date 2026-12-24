// State of the view of the switching edge: the chosen edge of a run with ideal switches, the
// settings, and the last calculation with real devices. Every number comes from Rust
// (jouleon-ffi `detail`); no physics here.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../error_log.dart';
import '../../messages.dart';
import '../../rust/api.dart';
import '../../rust/detail.dart';
import '../plot/plot_controller.dart';
import 'detailed_devices.dart';
import 'switching_edge_source.dart';

/// What the view calculates.
enum SwitchingMode {
  /// The window around an edge of the last simulation.
  edge,

  /// The double-pulse test, without a circuit.
  doublePulse,
}

/// An edge and the run it belongs to.
typedef ChosenEdge = ({
  PlotSourceKind kind,
  SwitchingEdgeSource source,
  SwitchEdgeDto edge,
});

/// The run whose edge the view offers first: the shown source of the plot if it has edges, else
/// the last run that has some.
({PlotSourceKind kind, SwitchingEdgeSource source})? _runWithEdges(Ref ref) {
  final shown = ref.watch(plotControllerProvider.select((s) => s.source));
  final recent = ref.watch(plotSourceRecencyProvider.select((s) => s.order));
  for (final kind in {
    shown,
    ...recent,
    PlotSourceKind.schematic,
    PlotSourceKind.project,
  }) {
    if (kind != PlotSourceKind.schematic && kind != PlotSourceKind.project) {
      continue;
    }
    final data = ref.watch(plotSourceStatusProvider(kind)).data;
    if (data is SwitchingEdgeSource) {
      final source = data as SwitchingEdgeSource;
      if (source.edgeAt(0) != null) return (kind: kind, source: source);
    }
  }
  return null;
}

/// The edge the view shows: the one picked in the plot while its run is the current one, else
/// the last edge whose window lies in the run; `null` without a run that has edges.
final chosenEdgeProvider = Provider.autoDispose<ChosenEdge?>((ref) {
  final picked = ref.watch(switchingProvider.select((s) => s.picked));
  if (picked != null &&
      identical(
        ref.watch(plotSourceStatusProvider(picked.kind)).data,
        picked.source,
      )) {
    return picked;
  }
  final run = _runWithEdges(ref);
  if (run == null) return null;
  final s = ref.read(switchingProvider);
  final edge = run.source.edgeNear(run.source.xEnd - s.tAfter - s.tDead);
  return edge == null ? null : (kind: run.kind, source: run.source, edge: edge);
});

/// Settings and the last calculation.
class SwitchingState {
  const SwitchingState({
    this.mode = SwitchingMode.edge,
    this.picked,
    this.deviceId,
    this.drive = const GateDriveDto(
      vOn: 15,
      vOff: -4,
      rGOn: 5,
      rGOff: 5,
      tEdge: 5e-9,
    ),
    this.tJ = 25,
    this.tBefore = 150e-9,
    this.tAfter = 400e-9,
    this.tDead = 0,
    this.lStray = 10e-9,
    this.vBus = 800,
    this.iLoad = 30,
    this.lLoop = 20e-9,
    this.rLoop = 0,
    this.running = false,
    this.error,
    this.edgeResult,
    this.pulseResult,
  });

  final SwitchingMode mode;

  /// The edge picked in the plot; see [chosenEdgeProvider].
  final ChosenEdge? picked;

  /// Chosen device; `null` or a deleted one: the first of the list.
  final String? deviceId;
  final GateDriveDto drive;

  /// Junction temperature in °C.
  final double tJ;

  /// Window before and after the edge in s.
  final double tBefore, tAfter;

  /// Extra delay of every turn-on in s.
  final double tDead;

  /// Stray inductance per MOSFET in H.
  final double lStray;

  /// Double pulse: bus voltage in V, load current in A, inductance in H and resistance in Ω of
  /// the commutation loop.
  final double vBus, iLoad, lLoop, rLoop;

  final bool running;

  /// Why the last calculation failed.
  final String? error;

  /// The last calculations with their inputs ([inputs]); a different input now means that they
  /// are out of date.
  final ({SwitchEdgeDto edge, EdgeDetailDto detail, Object inputs})? edgeResult;
  final ({DoublePulseDto test, Object inputs})? pulseResult;

  /// Everything the calculation of [mode] depends on, to compare; with [edge] also its run.
  Object inputs(DetailedDeviceDto? device, ChosenEdge? edge) => switch (mode) {
    SwitchingMode.edge => (
      edge,
      device,
      drive,
      tJ,
      tBefore,
      tAfter,
      tDead,
      lStray,
    ),
    SwitchingMode.doublePulse => (device, drive, tJ, vBus, iLoad, lLoop, rLoop),
  };

  SwitchingState copyWith({
    SwitchingMode? mode,
    ChosenEdge? picked,
    String? deviceId,
    GateDriveDto? drive,
    double? tJ,
    double? tBefore,
    double? tAfter,
    double? tDead,
    double? lStray,
    double? vBus,
    double? iLoad,
    double? lLoop,
    double? rLoop,
    bool? running,
    String? Function()? error,
    ({SwitchEdgeDto edge, EdgeDetailDto detail, Object inputs})? Function()?
    edgeResult,
    ({DoublePulseDto test, Object inputs})? Function()? pulseResult,
  }) => SwitchingState(
    mode: mode ?? this.mode,
    picked: picked ?? this.picked,
    deviceId: deviceId ?? this.deviceId,
    drive: drive ?? this.drive,
    tJ: tJ ?? this.tJ,
    tBefore: tBefore ?? this.tBefore,
    tAfter: tAfter ?? this.tAfter,
    tDead: tDead ?? this.tDead,
    lStray: lStray ?? this.lStray,
    vBus: vBus ?? this.vBus,
    iLoad: iLoad ?? this.iLoad,
    lLoop: lLoop ?? this.lLoop,
    rLoop: rLoop ?? this.rLoop,
    running: running ?? this.running,
    error: error == null ? this.error : error(),
    edgeResult: edgeResult == null ? this.edgeResult : edgeResult(),
    pulseResult: pulseResult == null ? this.pulseResult : pulseResult(),
  );
}

final switchingProvider = NotifierProvider<SwitchingController, SwitchingState>(
  SwitchingController.new,
);

class SwitchingController extends Notifier<SwitchingState> {
  RunControl? _control;
  int _token = 0;

  @override
  SwitchingState build() {
    ref.onDispose(() {
      _token++;
      _control?.cancel();
      _freeEdge();
      _freePulse();
    });
    return const SwitchingState();
  }

  EdgeWaveforms? _edgeCurves;
  List<EdgeWaveforms> _pulseCurves = const [];

  void _freeEdge() {
    _edgeCurves?.dispose();
    _edgeCurves = null;
  }

  void _freePulse() {
    for (final w in _pulseCurves) {
      w.dispose();
    }
    _pulseCurves = const [];
  }

  /// Changes the settings. A calculation that runs keeps its own.
  void set(SwitchingState s) => state = s;

  /// Looks closer at [edge], which the user picked in a plot or stepped to.
  Future<void> look(ChosenEdge edge) {
    cancel();
    state = state.copyWith(mode: SwitchingMode.edge, picked: edge);
    return start(edge);
  }

  /// The edge after ([step] 1) or before (-1) [from] in its run. Edges at the same instant share
  /// one window and count once.
  static ChosenEdge? neighbour(ChosenEdge from, int step) {
    for (var i = from.edge.index + step; i >= 0; i += step) {
      final next = from.source.edgeAt(i);
      if (next == null) return null;
      if ((next.t - from.edge.t).abs() > 1e-12) {
        return (kind: from.kind, source: from.source, edge: next);
      }
    }
    return null;
  }

  /// The chosen device; `null` while there is none.
  DetailedDeviceDto? device(List<DetailedDeviceDto> all) =>
      all.where((d) => d.id == state.deviceId).firstOrNull ?? all.firstOrNull;

  /// Calculates what [SwitchingState.mode] says: the window around [shown] ([chosenEdgeProvider])
  /// or the double pulse.
  Future<void> start(ChosenEdge? shown) async {
    if (state.running) return;
    final s = state;
    final device = this.device(ref.read(detailedDeviceChoicesProvider));
    if (device == null) return;
    final chosen = s.mode == SwitchingMode.edge ? shown : null;
    if (s.mode == SwitchingMode.edge && chosen == null) return;
    final inputs = s.inputs(device, chosen);
    final token = ++_token;
    final control = _control = RunControl();
    state = s.copyWith(running: true, error: () => null);
    try {
      if (chosen != null) {
        final r = await chosen.source.lookCloser(
          EdgeDetailSettingsDto(
            tEdge: chosen.edge.t,
            tBefore: s.tBefore,
            tAfter: s.tAfter,
            tDead: s.tDead,
            tJ: s.tJ,
            lStray: s.lStray,
            drive: s.drive,
            device: device,
          ),
          control,
        );
        if (token != _token) return r.waveforms.dispose();
        final old = _edgeCurves;
        _edgeCurves = r.waveforms;
        state = state.copyWith(
          running: false,
          edgeResult: () => (edge: chosen.edge, detail: r, inputs: inputs),
        );
        old?.dispose();
      } else {
        final r = await doublePulseRun(
          settings: DoublePulseSettingsDto(
            vBus: s.vBus,
            iLoad: s.iLoad,
            tJ: s.tJ,
            lLoop: s.lLoop,
            rLoop: s.rLoop,
            drive: s.drive,
            device: device,
          ),
        );
        final curves = [r.turnOn, r.turnOff];
        if (token != _token) {
          for (final w in curves) {
            w.dispose();
          }
          return;
        }
        final old = _pulseCurves;
        _pulseCurves = curves;
        state = state.copyWith(
          running: false,
          pulseResult: () => (test: r, inputs: inputs),
        );
        for (final w in old) {
          w.dispose();
        }
      }
    } catch (e, st) {
      if (token != _token) return;
      ErrorReporter.instance.reportFfi(e, st, 'switching edge');
      // Old curves next to an error would look like the result of the new settings.
      final edge = s.mode == SwitchingMode.edge;
      state = state.copyWith(
        running: false,
        error: () => localizedError(e),
        edgeResult: edge ? () => null : null,
        pulseResult: edge ? null : () => null,
      );
      edge ? _freeEdge() : _freePulse();
    } finally {
      if (_control == control) _control = null;
      control.dispose();
    }
  }

  /// Drops the running calculation.
  void cancel() {
    if (!state.running) return;
    _token++;
    _control?.cancel();
    state = state.copyWith(running: false);
  }
}

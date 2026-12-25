import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../error_log.dart';
import '../../rust/api.dart';
import '../../rust/detail.dart';
import '../plot/plot_data_source.dart';
import '../switching/switching_edge_source.dart';

/// Calls into `jouleon-ffi` used by the results screen; tests override [resultsApiProvider].
///
/// No physics here: both functions forward the project to Rust unchanged.
class ResultsApi {
  const ResultsApi();

  /// Loss balance of [project] at its operating point (see `project_evaluate`), with the output
  /// capacitor [esr] (Ω) and [cOut] (F) of its simulation settings.
  Future<LossBalance> evaluate(
    ProjectDto project, {
    double? esr,
    double? cOut,
  }) => projectEvaluate(project: project, esr: esr, cOut: cOut);

  /// Linear sweep of [param] from [from] to [to] (unit of [param], ends inclusive) in [n]
  /// points (see `project_sweep`); [esr] in Ω as for [evaluate].
  Future<List<SweepPoint>> sweep(
    ProjectDto project,
    SweepParam param,
    double from,
    double to,
    int n, {
    double? esr,
  }) => projectSweep(
    project: project,
    param: param,
    from: from,
    to: to,
    n: n,
    esr: esr,
  );

  /// Starts the evaluation of [file] in its own simulation mode with cancel and progress
  /// (see `project_run_controlled`): loss balance and, in the switching / shooting modes, the
  /// waveforms of the same run.
  RunHandle start(ProjectFileDto file) => RustRunHandle.start(file);
}

/// Result of a [RunHandle]: the run and, in the switching / shooting modes, its waveforms.
typedef RunOutput = ({SimulationRun run, WaveformSource? waveforms});

/// A running evaluation. Tests use a fake.
abstract interface class RunHandle {
  /// Completes with the run, or with the Rust error (also after [cancel]).
  Future<RunOutput> get result;

  /// Asks Rust to stop the run at its next time step.
  void cancel();

  /// Latest progress reported by the core's observer; `null` once the run is over.
  RunProgress? get progress;
}

/// [RunHandle] backed by the opaque `RunControl` of jouleon-ffi.
class RustRunHandle implements RunHandle {
  RustRunHandle._(this._control, this.result);

  factory RustRunHandle.start(ProjectFileDto file) {
    final control = RunControl();
    late final RustRunHandle handle;
    final result = projectRunControlled(file: file, control: control)
        .then<RunOutput>((o) {
          final w = o.waveforms;
          return (
            run: o.run,
            waveforms: w == null ? null : RustWaveformSource(w),
          );
        })
        .whenComplete(() => handle._finish());
    handle = RustRunHandle._(control, result);
    return handle;
  }

  final RunControl _control;
  bool _over = false;

  @override
  final Future<RunOutput> result;

  void _finish() {
    _over = true;
    _control.dispose();
  }

  @override
  void cancel() {
    if (!_over) _control.cancel();
  }

  @override
  RunProgress? get progress => _over ? null : _control.progress;
}

/// One period of waveforms held in Rust, as seen by the waveform plot. Tests use a fake.
abstract interface class WaveformSource {
  /// Period T in s; the x range is 0 … T.
  double get period;

  /// Number of time points per signal.
  int get sampleCount;

  /// The signals; their index is the one [decimate] takes.
  List<SignalInfo> get signals;

  /// Samples of signal [index] for `[xMin, xMax]` (s) at [width] pixel columns, decimated
  /// in Rust.
  DecimatedSeries decimate(int index, double xMin, double xMax, int width);

  /// Frees the Rust side.
  void dispose();
}

/// [WaveformSource] backed by the opaque `PeriodicWaveforms` of jouleon-ffi; also the data of
/// the plot screen ([PlotDataSource]).
class RustWaveformSource
    implements WaveformSource, PlotDataSource, SwitchingEdgeSource {
  RustWaveformSource(this._w) : signals = _w.signals;

  final PeriodicWaveforms _w;

  @override
  final List<SignalInfo> signals;

  @override
  double get period => _w.period;

  @override
  int get sampleCount => _w.sampleCount;

  @override
  DecimatedSeries decimate(int index, double xMin, double xMax, int width) =>
      _w.decimate(index: index, xMin: xMin, xMax: xMax, width: width);

  @override
  double get xStart => 0;

  @override
  double get xEnd => _w.period;

  @override
  SignalReadout readout(
    int index,
    double? xA,
    double? xB,
    double xMin,
    double xMax,
  ) => _w.readout(index: index, xA: xA, xB: xB, xMin: xMin, xMax: xMax);

  @override
  DecimatedSeries samplesIn(int index, double xMin, double xMax) =>
      _w.samplesIn(index: index, xMin: xMin, xMax: xMax);

  @override
  ComputedSignal computeSignal(String expr) => _w.computeSignal(expr: expr);

  @override
  SwitchEdgeDto? edgeNear(double t) => switchingEdgeNear(run: _w, t: t);

  @override
  SwitchEdgeDto? edgeAt(int index) => switchingEdgeAt(run: _w, index: index);

  @override
  Future<EdgeDetailDto> lookCloser(
    EdgeDetailSettingsDto settings,
    RunControl control,
  ) => switchingEdgeDetail(run: _w, settings: settings, control: control);

  @override
  void dispose() => _w.dispose();
}

/// The bridge calls of the results screen.
final resultsApiProvider = Provider<ResultsApi>((ref) => const ResultsApi());

/// [f], with a failure also written to the error log (the screen shows its text).
Future<T> _logged<T>(Future<T> f, String where) =>
    f.catchError((Object e, StackTrace st) {
      ErrorReporter.instance.reportFfi(e, st, where);
      throw e;
    });

// Errors are shown to the user right away; a retry would only repeat the same message.
Duration? _noRetry(int _, Object _) => null;

/// Inputs of the closed-form evaluation: the project and, of the simulation settings, the output
/// capacitor (series resistance [esr] in Ω, capacitance [cOut] in F).
typedef BalanceRequest = ({ProjectDto project, double? esr, double? cOut});

/// [BalanceRequest] of [project] with the simulation settings [simulation] of its file.
BalanceRequest balanceRequest(ProjectDto project, SimulationDto? simulation) =>
    (project: project, esr: simulation?.esr, cOut: simulation?.cOut);

/// Loss balance of a project, evaluated in Rust.
final lossBalanceProvider = FutureProvider.autoDispose
    .family<LossBalance, BalanceRequest>(
      (ref, r) => _logged(
        ref
            .watch(resultsApiProvider)
            .evaluate(r.project, esr: r.esr, cOut: r.cOut),
        'loss balance',
      ),
      retry: _noRetry,
    );

/// Input of one sweep run: the swept parameter, its range (unit of [param]) and point count.
typedef SweepRequest = ({
  ProjectDto project,
  SweepParam param,
  double from,
  double to,
  int n,
  double? esr,
});

/// Points of a sweep, calculated in Rust.
final sweepProvider = FutureProvider.autoDispose
    .family<List<SweepPoint>, SweepRequest>(
      (ref, r) => _logged(
        ref
            .watch(resultsApiProvider)
            .sweep(r.project, r.param, r.from, r.to, r.n, esr: r.esr),
        'sweep',
      ),
      retry: _noRetry,
    );

/// Holds the last sweep the user ran, for the PDF report.
class LastSweepRequest extends Notifier<SweepRequest?> {
  @override
  SweepRequest? build() => null;

  /// Records [request] as the last sweep.
  void set(SweepRequest request) => state = request;
}

/// Last sweep run in the results screen (null before the first run).
final lastSweepRequestProvider =
    NotifierProvider<LastSweepRequest, SweepRequest?>(LastSweepRequest.new);

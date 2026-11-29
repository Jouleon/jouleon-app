import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../rust/api.dart';

/// Calls into `jouleon-ffi` used by the results screen; tests override [resultsApiProvider].
///
/// No physics here: both functions forward the project to Rust unchanged.
class ResultsApi {
  const ResultsApi();

  /// Loss balance of [project] at its operating point (see `project_evaluate`).
  Future<LossBalance> evaluate(ProjectDto project) =>
      projectEvaluate(project: project);

  /// Linear sweep of [param] from [from] to [to] (unit of [param], ends inclusive) in [n]
  /// points (see `project_sweep`).
  Future<List<SweepPoint>> sweep(
    ProjectDto project,
    SweepParam param,
    double from,
    double to,
    int n,
  ) => projectSweep(project: project, param: param, from: from, to: to, n: n);

  /// Evaluation of [file] in its own simulation mode (see `project_run`).
  Future<SimulationRun> run(ProjectFileDto file) => projectRun(file: file);

  /// One period of the periodic steady state of [file] (switching / shooting mode, see
  /// `project_waveforms`).
  Future<WaveformSource> waveforms(ProjectFileDto file) async =>
      RustWaveformSource(await projectWaveforms(file: file));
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

/// [WaveformSource] backed by the opaque `PeriodicWaveforms` of jouleon-ffi.
class RustWaveformSource implements WaveformSource {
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
  void dispose() => _w.dispose();
}

/// The bridge calls of the results screen.
final resultsApiProvider = Provider<ResultsApi>((ref) => const ResultsApi());

// Errors are shown to the user right away; a retry would only repeat the same message.
Duration? _noRetry(int _, Object _) => null;

/// Loss balance of a project, evaluated in Rust.
final lossBalanceProvider = FutureProvider.autoDispose
    .family<LossBalance, ProjectDto>(
      (ref, project) => ref.watch(resultsApiProvider).evaluate(project),
      retry: _noRetry,
    );

/// Input of one sweep run: the swept parameter, its range (unit of [param]) and point count.
typedef SweepRequest = ({
  ProjectDto project,
  SweepParam param,
  double from,
  double to,
  int n,
});

/// Points of a sweep, calculated in Rust.
final sweepProvider = FutureProvider.autoDispose
    .family<List<SweepPoint>, SweepRequest>(
      (ref, r) => ref
          .watch(resultsApiProvider)
          .sweep(r.project, r.param, r.from, r.to, r.n),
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

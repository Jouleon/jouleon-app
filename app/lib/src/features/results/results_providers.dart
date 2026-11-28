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

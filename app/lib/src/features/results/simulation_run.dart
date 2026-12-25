// Background run of a project in its simulation mode, with cancel and progress.
//
// The calculation runs in Rust on the bridge's worker pool (`project_run_controlled`): one run
// gives the loss balance and the waveforms of that same run. "Cancel" sets the run's cancel
// flag, which the core's progress observer reads after every accepted time step, so the
// switching / shooting simulation really stops; the UI is free at once and anything that
// still arrives from the cancelled run is dropped (Rust-side waveforms are freed). The
// analytic comparison (`project_evaluate`) runs next to it. No physics here.
import '../../platform_android.dart';
import '../../error_log.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../rust/api.dart';
import 'results_providers.dart';
import '../../messages.dart';

/// Phase of a [SimulationRunState].
enum RunPhase {
  /// Rust is calculating.
  running,

  /// Losses (and, in the switching / shooting modes, waveforms) are there.
  done,

  /// The user cancelled; nothing of this run is shown.
  cancelled,

  /// The calculation failed, see [SimulationRunState.error].
  failed,
}

/// Immutable snapshot of one run.
class SimulationRunState {
  const SimulationRunState({
    required this.phase,
    this.run,
    this.analytic,
    this.analyticError,
    this.error,
    this.waveforms,
  });

  final RunPhase phase;

  /// Result in the file's mode.
  final SimulationRun? run;

  /// Analytic (mode 1) balance of the same project, for the comparison column; `null` while
  /// loading, for an analytic run, or if it failed ([analyticError]).
  final LossBalance? analytic;
  final String? analyticError;

  /// Error text of the run.
  final String? error;

  /// One period of waveforms of the same run (switching / shooting mode).
  final WaveformSource? waveforms;

  SimulationRunState copyWith({LossBalance? analytic, String? analyticError}) =>
      SimulationRunState(
        phase: phase,
        run: run,
        analytic: analytic ?? this.analytic,
        analyticError: analyticError ?? this.analyticError,
        error: error,
        waveforms: waveforms,
      );
}

/// Run of one project file; starts on first watch. Disposed (the run cancelled, its waveforms
/// freed) when the results view goes away.
final simulationRunProvider = NotifierProvider.autoDispose
    .family<SimulationRunController, SimulationRunState, ProjectFileDto>(
      SimulationRunController.new,
    );

class SimulationRunController extends Notifier<SimulationRunState> {
  SimulationRunController(this.file);

  /// The project file this controller calculates.
  final ProjectFileDto file;

  /// Bumped by [cancel], [restart] and on dispose; results of older runs are dropped.
  ///
  /// Riverpod builds this same object again after `ref.invalidate` ("Calculate" on an
  /// unchanged project), so nothing here may stay in a disposed state.
  int _token = 0;

  /// The run in progress, `null` when none is.
  RunHandle? _handle;

  /// Waveforms currently held (freed on restart and dispose).
  WaveformSource? _waveforms;

  void _freeWaveforms() {
    _waveforms?.dispose();
    _waveforms = null;
  }

  ResultsApi get _api => ref.read(resultsApiProvider);

  @override
  SimulationRunState build() {
    ref.onDispose(() {
      _token++;
      _handle?.cancel();
      _handle = null;
      _freeWaveforms();
    });
    final token = _token;
    Future.microtask(() {
      if (_current(token)) _start();
    });
    return const SimulationRunState(phase: RunPhase.running);
  }

  bool _current(int token) => token == _token;

  Future<void> _start() async {
    final token = _token;
    final periodic = file.simulation.mode != SimulationModeDto.analytic;
    if (periodic) {
      // Analytic comparison (fast), next to the run.
      _api
          .evaluate(
            file.project,
            esr: file.simulation.esr,
            cOut: file.simulation.cOut,
          )
          .then(
            (b) {
              if (_current(token)) state = state.copyWith(analytic: b);
            },
            onError: (Object e, StackTrace st) {
              ErrorReporter.instance.reportFfi(e, st, 'analytic calculation');
              if (_current(token)) {
                state = state.copyWith(analyticError: localizedError(e));
              }
            },
          );
    }
    final handle = _api.start(file);
    _handle = handle;
    final RunOutput out;
    try {
      out = await BackgroundRuns.guard(handle.result);
    } catch (e, st) {
      ErrorReporter.instance.reportFfi(e, st, 'calculation');
      if (_current(token)) {
        _handle = null;
        state = SimulationRunState(
          phase: RunPhase.failed,
          error: localizedError(e),
        );
      }
      return;
    }
    if (!_current(token)) {
      out.waveforms?.dispose();
      return;
    }
    _handle = null;
    _waveforms = out.waveforms;
    state = SimulationRunState(
      phase: RunPhase.done,
      run: out.run,
      analytic: state.analytic,
      analyticError: state.analyticError,
      waveforms: out.waveforms,
    );
  }

  /// `true` while the run is being calculated.
  bool get busy => state.phase == RunPhase.running;

  /// Latest progress of the running calculation, `null` if unknown or not running.
  RunProgress? get progress => busy ? _handle?.progress : null;

  /// Stops the current run: Rust stops at its next time step, the result is dropped.
  void cancel() {
    if (!busy) return;
    _token++;
    _handle?.cancel();
    _handle = null;
    state = const SimulationRunState(phase: RunPhase.cancelled);
  }

  /// Starts the run again (after a cancel or an error).
  void restart() {
    _token++;
    _handle?.cancel();
    _handle = null;
    _freeWaveforms();
    state = const SimulationRunState(phase: RunPhase.running);
    _start();
  }
}

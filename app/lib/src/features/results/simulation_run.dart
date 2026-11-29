// Background run of a project in its simulation mode, with cancel.
//
// The calculation runs in Rust on the bridge's worker pool (`project_run`, then the analytic
// comparison `project_evaluate` and the waveforms `project_waveforms`); the UI never blocks.
// The core has no cancellation hook, so "cancel" stops waiting: the result of the cancelled
// run is dropped when it arrives (Rust-side waveforms are freed) and the UI is free again at
// once. No physics here.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../rust/api.dart';
import 'results_providers.dart';

/// Phase of a [SimulationRunState].
enum RunPhase {
  /// Rust is calculating the losses.
  running,

  /// Losses are there (waveforms may still be loading, see [SimulationRunState.waveformsLoading]).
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
    this.waveformsLoading = false,
    this.waveformError,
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

  /// One period of waveforms (switching / shooting mode).
  final WaveformSource? waveforms;
  final bool waveformsLoading;
  final String? waveformError;

  SimulationRunState copyWith({
    RunPhase? phase,
    SimulationRun? run,
    LossBalance? analytic,
    String? analyticError,
    String? error,
    WaveformSource? waveforms,
    bool? waveformsLoading,
    String? waveformError,
  }) => SimulationRunState(
    phase: phase ?? this.phase,
    run: run ?? this.run,
    analytic: analytic ?? this.analytic,
    analyticError: analyticError ?? this.analyticError,
    error: error ?? this.error,
    waveforms: waveforms ?? this.waveforms,
    waveformsLoading: waveformsLoading ?? this.waveformsLoading,
    waveformError: waveformError ?? this.waveformError,
  );
}

/// Run of one project file; starts on first watch. Disposed (and its waveforms freed) when
/// the results view goes away.
final simulationRunProvider = NotifierProvider.autoDispose
    .family<SimulationRunController, SimulationRunState, ProjectFileDto>(
      SimulationRunController.new,
    );

class SimulationRunController extends Notifier<SimulationRunState> {
  SimulationRunController(this.file);

  /// The project file this controller calculates.
  final ProjectFileDto file;

  /// Bumped by [cancel] and [restart]; results of older runs are dropped.
  int _token = 0;
  bool _disposed = false;

  /// Waveforms currently held (freed on cancel, restart and dispose).
  WaveformSource? _waveforms;

  void _freeWaveforms() {
    _waveforms?.dispose();
    _waveforms = null;
  }

  ResultsApi get _api => ref.read(resultsApiProvider);

  @override
  SimulationRunState build() {
    ref.onDispose(() {
      _disposed = true;
      _token++;
      _freeWaveforms();
    });
    Future.microtask(_start);
    return const SimulationRunState(phase: RunPhase.running);
  }

  bool _current(int token) => !_disposed && token == _token;

  Future<void> _start() async {
    final token = _token;
    final SimulationRun run;
    try {
      run = await _api.run(file);
    } catch (e) {
      if (_current(token)) {
        state = SimulationRunState(phase: RunPhase.failed, error: e.toString());
      }
      return;
    }
    if (!_current(token)) return;
    final periodic = run.mode != SimulationModeDto.analytic;
    state = SimulationRunState(
      phase: RunPhase.done,
      run: run,
      waveformsLoading: periodic,
    );
    if (!periodic) return;
    // Analytic comparison (fast) and waveforms, both in the background.
    _api
        .evaluate(file.project)
        .then(
          (b) {
            if (_current(token)) state = state.copyWith(analytic: b);
          },
          onError: (Object e) {
            if (_current(token)) {
              state = state.copyWith(analyticError: e.toString());
            }
          },
        );
    try {
      final w = await _api.waveforms(file);
      if (!_current(token)) {
        w.dispose();
        return;
      }
      _waveforms = w;
      state = state.copyWith(waveforms: w, waveformsLoading: false);
    } catch (e) {
      if (_current(token)) {
        state = state.copyWith(
          waveformsLoading: false,
          waveformError: e.toString(),
        );
      }
    }
  }

  /// `true` while something of this run is still being calculated.
  bool get busy => state.phase == RunPhase.running || state.waveformsLoading;

  /// Stops waiting for the current run. While the losses are calculated the whole run is
  /// dropped; while only the waveforms are, the losses stay and the waveforms are dropped.
  void cancel() {
    if (!busy) return;
    _token++;
    _freeWaveforms();
    state = state.phase == RunPhase.running
        ? const SimulationRunState(phase: RunPhase.cancelled)
        : SimulationRunState(
            phase: RunPhase.done,
            run: state.run,
            analytic: state.analytic,
            analyticError: state.analyticError,
            waveformError: 'Abgebrochen',
          );
  }

  /// Starts the run again (after a cancel or an error).
  void restart() {
    _token++;
    _freeWaveforms();
    state = const SimulationRunState(phase: RunPhase.running);
    _start();
  }
}

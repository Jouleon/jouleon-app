// Surrogate-assisted optimisation on the optimizer page (v2.13.0): the switch with model and
// rounds (session state, not saved in the project file) and the cancellable run of
// `project_surrogate_optimize_controlled`.
//
// No physics here: the loop, every kernel run and every estimate are Rust
// (`jouleon_io::surrogate_optimize`); this file only keeps the state of the run.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../messages.dart';
import '../../platform_android.dart';
import '../../rust/api.dart';
import '../../rust/optimizer.dart';
import '../project/project_controller.dart';
import '../../../l10n/l10n.dart';

/// Largest number of parameters of the kernel optimizer on this page (count); with the
/// surrogate switched on the page allows [surrogateMaxParameters] (6).
const kernelOptimizerMaxParameters = 4;

/// The page's surrogate settings: switched on or off, model and rounds.
class SurrogateSettings {
  const SurrogateSettings({required this.enabled, required this.options});

  /// `true`: "Optimieren" runs the surrogate-assisted optimisation.
  final bool enabled;

  /// Model and largest number of rounds.
  final SurrogateOptionsDto options;

  SurrogateSettings copyWith({bool? enabled, SurrogateOptionsDto? options}) =>
      SurrogateSettings(
        enabled: enabled ?? this.enabled,
        options: options ?? this.options,
      );
}

final surrogateSettingsProvider =
    NotifierProvider<SurrogateSettingsController, SurrogateSettings>(
      SurrogateSettingsController.new,
    );

class SurrogateSettingsController extends Notifier<SurrogateSettings> {
  @override
  SurrogateSettings build() =>
      SurrogateSettings(enabled: false, options: surrogateOptionsDefault());

  void setEnabled(bool on) => state = state.copyWith(enabled: on);

  void setModel(SurrogateModelDto m) => state = state.copyWith(
    options: SurrogateOptionsDto(model: m, maxRounds: state.options.maxRounds),
  );

  void setMaxRounds(int n) => state = state.copyWith(
    options: SurrogateOptionsDto(model: state.options.model, maxRounds: n),
  );
}

/// Bridge call of the surrogate run; tests may override it.
class SurrogateApi {
  const SurrogateApi();

  Future<SurrogateOutputDto> optimize(
    ProjectFileDto f,
    OptimizerSettingsDto s,
    SurrogateOptionsDto o,
    SurrogateControl c,
  ) => projectSurrogateOptimizeControlled(
    file: f,
    optimizer: s,
    options: o,
    control: c,
  );
}

final surrogateApiProvider = Provider<SurrogateApi>(
  (ref) => const SurrogateApi(),
);

/// Snapshot of a surrogate run (as `StudyRun`, with the surrogate's own control).
class SurrogateRun {
  const SurrogateRun({
    this.control,
    this.result,
    this.error,
    this.running = false,
  });

  /// Cancel flag and progress of the running call; `null` when idle.
  final SurrogateControl? control;

  /// Result of the last finished run.
  final SurrogateOutputDto? result;

  /// Localized error text of the last failed run.
  final String? error;

  /// `true` while a run is in progress.
  final bool running;

  /// Progress of the running call, `null` when idle.
  SurrogateProgressDto? progress() => control?.progress;
}

final surrogateRunProvider =
    NotifierProvider<SurrogateRunController, SurrogateRun>(
      SurrogateRunController.new,
    );

class SurrogateRunController extends Notifier<SurrogateRun> {
  @override
  SurrogateRun build() => const SurrogateRun();

  /// Runs the surrogate-assisted optimisation of the open project with its optimizer
  /// settings and the page's surrogate settings. A newer run replaces an older one, whose
  /// late result is dropped.
  Future<void> run() async {
    final st = ref.read(projectProvider);
    final settings = st.project.optimizer;
    if (settings == null) return;
    final options = ref.read(surrogateSettingsProvider).options;
    final api = ref.read(surrogateApiProvider);
    final control = SurrogateControl();
    state = SurrogateRun(control: control, running: true);
    bool current() => identical(state.control, control);
    try {
      // On Android the foreground service keeps the process alive while the app is in the
      // background (RunService.kt).
      final r = await BackgroundRuns.guard(
        api.optimize(st.file, settings, options, control),
      );
      if (current()) state = SurrogateRun(result: r);
    } catch (e) {
      if (!current()) return;
      state = SurrogateRun(
        error: control.isCancelled
            ? currentL10n.studiesRunCancelled
            : localizedError(e),
      );
    }
  }

  void cancel() => state.control?.cancel();

  /// Forgets the result (after it was applied).
  void clear() => state = const SurrogateRun();
}

// State of one heavy, cancellable run of a study page (mission, optimizer, grid sweep): the
// Rust `FieldControl` (cancel flag and progress), the result or the error. The run itself is
// an async Rust call on the bridge's worker pool, so the UI never blocks; on Android it runs
// under the foreground service ([BackgroundRuns]).
import '../../messages.dart';
import '../../platform_android.dart';
import '../../rust/api.dart';
import '../../../l10n/l10n.dart';

/// Snapshot of a run with result type [T].
class StudyRun<T> {
  const StudyRun({this.control, this.result, this.error, this.running = false});

  /// Cancel flag and progress of the running call; `null` when idle.
  final FieldControl? control;

  /// Result of the last finished run.
  final T? result;

  /// Localized error text of the last failed run.
  final String? error;

  /// `true` while a run is in progress.
  final bool running;

  /// Progress of the running call, `null` when idle.
  FieldProgress? progress() => control?.progress;
}

/// Runs [call] with a fresh control: reports the running state through [emit], then the
/// result or the error ("Abgebrochen." after a cancel). A newer run replaces the state of
/// an older one, whose late result is dropped ([isCurrent]).
Future<void> runStudy<T>({
  required Future<T> Function(FieldControl control) call,
  required void Function(StudyRun<T> s) emit,
  required bool Function(FieldControl control) isCurrent,
  T? previous,
}) async {
  final control = FieldControl();
  emit(StudyRun<T>(control: control, running: true, result: previous));
  try {
    // On Android the foreground service keeps the process alive while the app is in the
    // background (RunService.kt).
    final r = await BackgroundRuns.guard(call(control));
    if (isCurrent(control)) emit(StudyRun<T>(result: r));
  } catch (e) {
    if (!isCurrent(control)) return;
    emit(
      StudyRun<T>(
        result: previous,
        error: control.isCancelled
            ? currentL10n.studiesRunCancelled
            : localizedError(e),
      ),
    );
  }
}

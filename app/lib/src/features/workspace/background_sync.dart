// Background sync on Android (Git support G4): while the app is not on screen, WorkManager
// starts SyncWorker.kt from time to time (network needed, best effort of the system). The
// worker runs [backgroundSyncMain] in a Flutter engine of its own, which pulls and pushes the
// active workspace once and ends.
//
// The app and the worker never touch the repository at the same time: the app schedules the
// work when it leaves the screen and, when it comes back, cancels it and waits until a running
// one has ended ([BackgroundSync.stop]) before its own Git calls.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../platform_android.dart';
import '../../rust/api.dart';
import '../../rust/frb_generated.dart';
import 'vcs_service.dart';
import 'workspace_config.dart';

/// Schedules and ends the background work; tests override [backgroundSyncProvider].
class BackgroundSync {
  const BackgroundSync();

  /// Whether this platform has background sync (the Android app).
  bool get available => AndroidPlatform.available;

  /// Asks Android to sync from time to time while the app is not on screen.
  Future<void> start() => AndroidPlatform.startBackgroundSync();

  /// Cancels the background work; completes when a running one has ended.
  Future<void> stop() => AndroidPlatform.stopBackgroundSync();
}

final backgroundSyncProvider = Provider<BackgroundSync>(
  (ref) => const BackgroundSync(),
);

/// How a background sync ended (for tests; the system only learns that it is over).
enum BackgroundSyncResult {
  /// Nothing to do: no workspace, no remote, manual mode or switched off.
  off,

  /// The app came back on screen; it goes on itself.
  stopped,

  /// Uncommitted changes or a true conflict: left untouched, the app asks the user.
  needsUser,

  /// Pulled and pushed.
  done,
}

/// One sync of the active workspace without a user: pull (merged by meaning), then push the
/// waiting commits. It never commits open changes and never decides a conflict; both wait for
/// the app. [stopped] is asked before every step. Throws a [VcsFailure] when a call fails
/// (offline, sign-in expired); the next run tries again.
Future<BackgroundSyncResult> runBackgroundSync({
  required WorkspaceConfigStore configStore,
  required TokenStore tokens,
  required VcsService vcs,
  required Future<bool> Function() stopped,
}) async {
  final config = await configStore.load();
  if (config == null ||
      config.mode != SyncMode.automatic ||
      !config.background) {
    return BackgroundSyncResult.off;
  }
  final root = config.root;
  if (await stopped()) return BackgroundSyncResult.stopped;
  var s = await vcs.status(root);
  if (s.remoteUrl == null) return BackgroundSyncResult.off;
  if (s.changes.isNotEmpty) return BackgroundSyncResult.needsUser;
  final host = remoteHost(s.remoteUrl);
  final creds = host == null ? null : await tokens.read(host);
  if (await stopped()) return BackgroundSyncResult.stopped;
  final o = await vcs.pull(
    root,
    creds,
    config.author,
    const VcsResolutionsDto(values: [], files: []),
  );
  // With conflicts the pull changed nothing; the app shows them at its next sync.
  if (o.kind == VcsPullKindDto.conflicts) return BackgroundSyncResult.needsUser;
  if (await stopped()) return BackgroundSyncResult.stopped;
  s = await vcs.status(root);
  if (s.ahead > 0 || !s.hasUpstream) await vcs.push(root, creds);
  return BackgroundSyncResult.done;
}

/// Entry point of the worker's Flutter engine; SyncWorker.kt names it. No user interface.
@pragma('vm:entry-point')
Future<void> backgroundSyncMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dev.jouleon/background');
  try {
    await AndroidPlatform.init();
    await RustLib.init();
    await runBackgroundSync(
      configStore: const JsonWorkspaceConfigStore(),
      tokens: const SecureTokenStore(),
      vcs: const RustVcsService(),
      stopped: () async => await channel.invokeMethod<bool>('stopped') ?? true,
    );
  } catch (_) {
    // Offline or not signed in: the next run tries again, and the app shows the state when it
    // is opened. Nothing is logged here (the log belongs to the app's own engine).
  } finally {
    await channel.invokeMethod<void>('done');
  }
}

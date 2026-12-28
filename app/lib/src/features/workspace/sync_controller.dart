// Sync of the Git workspace (Git support G4/G5): the active workspace, its status, automatic
// commits on save, pull on start and before a project opens, push shortly after the last save,
// and the conflicts that wait for the user's choices. Every Git call goes through [VcsService]
// (worker threads of the bridge); this controller only decides when to call what.
import 'dart:async';

import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../error_log.dart';
import '../../rust/api.dart';
import '../project/project_controller.dart' show projectProvider;
import 'background_sync.dart';
import 'vcs_service.dart';
import 'workspace_config.dart';

/// What the app bar shows.
enum SyncIndicator {
  /// No workspace: nothing shown.
  none,

  /// A Git call is running.
  syncing,

  /// Everything committed and on the remote (or no remote).
  synced,

  /// Uncommitted changes or commits not pushed yet.
  pending,

  /// The remote could not be reached; commits wait.
  offline,

  /// The remote wants credentials.
  signIn,

  /// A merge waits for the user's choices.
  conflict,

  /// The last call failed for another reason.
  error,
}

/// Where the open conflicts come from: a pull (`null`) or a merge of branch [branch].
class ConflictSource {
  const ConflictSource.pull() : branch = null;
  const ConflictSource.merge(String this.branch);

  final String? branch;
}

class SyncState {
  const SyncState({
    this.config,
    this.status,
    this.busy = false,
    this.offline = false,
    this.authNeeded = false,
    this.conflicts = const [],
    this.conflictSource = const ConflictSource.pull(),
    this.error,
    this.signedIn = false,
    this.loaded = false,
  });

  /// The active workspace, `null` without one (the app works as without Git).
  final WorkspaceConfig? config;

  /// Status after the last call, `null` before the first.
  final VcsStatusDto? status;
  final bool busy;
  final bool offline;
  final bool authNeeded;
  final List<VcsConflictFileDto> conflicts;
  final ConflictSource conflictSource;

  /// Last error text (a [VcsFailure] message), `null` after a successful call.
  final String? error;

  /// `true` if the key store has credentials for the remote's host.
  final bool signedIn;

  /// `true` once the stored configuration was read.
  final bool loaded;

  String? get root => config?.root;
  bool get active => config != null;

  SyncIndicator get indicator {
    if (config == null) return SyncIndicator.none;
    if (conflicts.isNotEmpty) return SyncIndicator.conflict;
    if (busy) return SyncIndicator.syncing;
    if (authNeeded) return SyncIndicator.signIn;
    if (offline) return SyncIndicator.offline;
    if (error != null) return SyncIndicator.error;
    final s = status;
    if (s == null) return SyncIndicator.synced;
    final unpushed = s.remoteUrl != null && (s.ahead > 0 || !s.hasUpstream);
    return s.changes.isNotEmpty || unpushed
        ? SyncIndicator.pending
        : SyncIndicator.synced;
  }

  SyncState copyWith({
    WorkspaceConfig? config,
    bool clearConfig = false,
    VcsStatusDto? status,
    bool clearStatus = false,
    bool? busy,
    bool? offline,
    bool? authNeeded,
    List<VcsConflictFileDto>? conflicts,
    ConflictSource? conflictSource,
    String? error,
    bool clearError = false,
    bool? signedIn,
    bool? loaded,
  }) => SyncState(
    config: clearConfig ? null : config ?? this.config,
    status: clearStatus ? null : status ?? this.status,
    busy: busy ?? this.busy,
    offline: offline ?? this.offline,
    authNeeded: authNeeded ?? this.authNeeded,
    conflicts: conflicts ?? this.conflicts,
    conflictSource: conflictSource ?? this.conflictSource,
    error: clearError ? null : error ?? this.error,
    signedIn: signedIn ?? this.signedIn,
    loaded: loaded ?? this.loaded,
  );
}

/// Delay between the last save and the automatic push.
final syncPushDelayProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 5),
);

final syncProvider = NotifierProvider<SyncController, SyncState>(
  SyncController.new,
);

/// The active workspace folder, `null` without one.
final activeWorkspaceRootProvider = Provider<String?>(
  (ref) => ref.watch(syncProvider.select((s) => s.config?.root)),
);

class SyncController extends Notifier<SyncState> {
  Timer? _pushTimer;

  /// Runs Git calls one after the other, so two syncs never touch the repository at once.
  Future<void> _queue = Future.value();

  VcsService get _vcs => ref.read(vcsServiceProvider);

  @override
  SyncState build() {
    ref.onDispose(() => _pushTimer?.cancel());
    if (ref.read(backgroundSyncProvider).available) {
      final lifecycle = AppLifecycleListener(
        onHide: () => unawaited(appHidden()),
        onShow: () => unawaited(appShown()),
      );
      ref.onDispose(lifecycle.dispose);
    }
    Future.microtask(_load);
    return const SyncState();
  }

  /// The app left the screen: hands the sync over to the background work (Android, automatic
  /// mode). With unsaved edits in the editor it does not: a pull would change the file under
  /// them, and the next save would undo the pulled changes.
  Future<void> appHidden() => _serial(() async {
    final config = state.config;
    if (config == null ||
        config.mode != SyncMode.automatic ||
        !config.background ||
        state.conflicts.isNotEmpty ||
        state.status?.remoteUrl == null ||
        ref.read(projectProvider).dirty) {
      return;
    }
    // Send waiting commits now, while the process is still alive: Android may start the
    // background work much later. A push of this engine must not run beside it.
    _pushTimer?.cancel();
    final s = state.status;
    if (s != null && (s.ahead > 0 || !s.hasUpstream)) {
      await _sync(null);
      if (!ref.mounted || state.conflicts.isNotEmpty) return;
    }
    await _background(ref.read(backgroundSyncProvider).start);
  });

  /// The app is on screen again: ends the background work, then shows what it did.
  Future<void> appShown() async {
    await _takeOver();
    if (!ref.mounted || state.config == null) return;
    await refresh();
    final s = state.status;
    if (state.config?.mode == SyncMode.automatic &&
        s != null &&
        s.changes.isEmpty &&
        s.ahead > 0) {
      _schedulePush();
    }
  }

  /// Ends the background work before this engine's next Git call; shown as "Syncing", because
  /// a running one may still have to end.
  Future<void> _takeOver() => _serial(() async {
    if (state.active) state = state.copyWith(busy: true);
    await _background(ref.read(backgroundSyncProvider).stop);
    if (ref.mounted) state = state.copyWith(busy: false);
  });

  /// Runs a call to the background work; without it the app still syncs on screen.
  Future<void> _background(Future<void> Function() f) async {
    try {
      await f();
    } catch (e, st) {
      ErrorReporter.instance.report(e, st, where: 'background sync');
    }
  }

  Future<void> _load() async {
    final config = await ref.read(workspaceConfigStoreProvider).load();
    if (!ref.mounted) return;
    state = state.copyWith(config: config, loaded: true);
    // Work of an earlier run of the app may still be scheduled or running.
    await _takeOver();
    if (!ref.mounted || config == null) return;
    await refresh();
    // Automatic mode: pull (and push waiting commits) on app start.
    if (config.mode == SyncMode.automatic) await sync();
  }

  Future<T> _serial<T>(Future<T> Function() f) {
    final c = Completer<T>();
    _queue = _queue.then((_) async {
      try {
        c.complete(await f());
      } catch (e, st) {
        c.completeError(e, st);
      }
    });
    return c.future;
  }

  Future<VcsCredentialsDto?> _creds() async {
    final host = remoteHost(state.status?.remoteUrl);
    return host == null ? null : ref.read(tokenStoreProvider).read(host);
  }

  /// Applies a failure to the state; returns it.
  VcsFailure _fail(Object e) {
    final f = e is VcsFailure ? e : VcsFailure.of(e);
    if (ref.mounted) {
      state = state.copyWith(
        busy: false,
        offline: f.offline,
        authNeeded: f.authNeeded,
        error: f.offline || f.authNeeded ? null : f.message,
        clearError: f.offline || f.authNeeded,
      );
    }
    return f;
  }

  Future<void> _setStatus(VcsStatusDto s) async {
    final host = remoteHost(s.remoteUrl);
    final signedIn =
        host != null && await ref.read(tokenStoreProvider).read(host) != null;
    if (!ref.mounted) return;
    state = state.copyWith(status: s, signedIn: signedIn);
  }

  /// Reads the status again.
  Future<void> refresh() async {
    final root = state.root;
    if (root == null) return;
    try {
      await _setStatus(await _vcs.status(root));
    } catch (e) {
      _fail(e);
    }
  }

  // ---------------------------------------------------------------------------------------
  // Setting up

  Future<void> _activate(WorkspaceConfig config, VcsStatusDto status) async {
    await ref.read(workspaceConfigStoreProvider).save(config);
    state = SyncState(config: config, loaded: true);
    await _setStatus(status);
  }

  /// Creates a workspace in [root] and makes it active; [userLibraryJson] (the library the app
  /// used so far) becomes its `library/parts/` in a second commit.
  Future<void> create({
    required String root,
    required String name,
    required WorkspaceConfig settings,
    String? userLibraryJson,
  }) async {
    final config = WorkspaceConfig(
      root: root,
      authorName: settings.authorName,
      authorEmail: settings.authorEmail,
      mode: settings.mode,
      background: settings.background,
    );
    final status = await _vcs.init(root, name, config.author);
    if (userLibraryJson != null && userLibraryJson.trim().isNotEmpty) {
      await _vcs.librarySave(root, userLibraryJson);
      await _vcs.commitAll(root, 'Import the user library', config.author);
    }
    await _activate(config, await _vcs.status(status.root));
  }

  /// Clones [url] into [root] and makes it active. Credentials of the URL's host from the key
  /// store are used.
  Future<void> cloneFrom({
    required String url,
    required String root,
    required WorkspaceConfig settings,
  }) async {
    final host = remoteHost(url);
    final creds = host == null
        ? null
        : await ref.read(tokenStoreProvider).read(host);
    final status = await _vcs.clone(url, root, creds);
    await _activate(
      WorkspaceConfig(
        root: status.root,
        authorName: settings.authorName,
        authorEmail: settings.authorEmail,
        mode: settings.mode,
        background: settings.background,
      ),
      status,
    );
  }

  /// Makes the existing workspace in [root] active.
  Future<void> openExisting(String root, WorkspaceConfig settings) async {
    final status = await _vcs.status(root);
    await _activate(
      WorkspaceConfig(
        root: status.root,
        authorName: settings.authorName,
        authorEmail: settings.authorEmail,
        mode: settings.mode,
        background: settings.background,
      ),
      status,
    );
  }

  /// Connects the workspace to the remote [url] and syncs.
  Future<void> setRemote(String url) async {
    final root = state.root;
    if (root == null) return;
    await _setStatus(await _vcs.setRemote(root, url));
    await sync();
  }

  /// Changes author or sync mode.
  Future<void> updateSettings(WorkspaceConfig config) async {
    await ref.read(workspaceConfigStoreProvider).save(config);
    state = state.copyWith(config: config);
  }

  /// Forgets the workspace (its folder stays); the app works as without Git again.
  Future<void> disconnect() async {
    _pushTimer?.cancel();
    await ref.read(workspaceConfigStoreProvider).save(null);
    state = const SyncState(loaded: true);
  }

  /// Stores [credentials] for [host] in the key store.
  Future<void> signIn(String host, VcsCredentialsDto credentials) async {
    await ref.read(tokenStoreProvider).write(host.toLowerCase(), credentials);
    state = state.copyWith(authNeeded: false);
    await refresh();
  }

  /// Removes the credentials of the remote's host.
  Future<void> signOut() async {
    final host = remoteHost(state.status?.remoteUrl);
    if (host == null) return;
    await ref.read(tokenStoreProvider).delete(host);
    state = state.copyWith(signedIn: false);
  }

  // ---------------------------------------------------------------------------------------
  // Sync

  /// `true` if [path] is a file of the active workspace.
  bool contains(String? path) {
    final root = state.root;
    if (root == null || path == null) return false;
    return _vcs.relativePath(root, path) != null;
  }

  /// Called after the app wrote [path]: in automatic mode a commit with a generated message
  /// and a push after [syncPushDelayProvider]; in manual mode only a status refresh.
  Future<void> afterSave(String path) async {
    final config = state.config;
    if (config == null || !contains(path)) return;
    if (config.mode == SyncMode.manual) {
      await refresh();
      return;
    }
    await _serial(() async {
      try {
        final message = await _vcs.commitMessage(config.root);
        if (message.isNotEmpty) {
          await _vcs.commitAll(config.root, message, config.author);
        }
        await _setStatus(await _vcs.status(config.root));
      } catch (e) {
        _fail(e);
      }
    });
    _schedulePush();
  }

  void _schedulePush() {
    if (state.status?.remoteUrl == null) return;
    _pushTimer?.cancel();
    _pushTimer = Timer(ref.read(syncPushDelayProvider), () {
      if (ref.mounted) sync();
    });
  }

  /// Before a workspace project opens (automatic mode): pull, so the newest state opens.
  Future<void> beforeOpen(String path) async {
    final config = state.config;
    if (config == null ||
        config.mode != SyncMode.automatic ||
        !contains(path)) {
      return;
    }
    await sync();
  }

  /// Commits open changes (with [message], else a generated one), pulls (merge by meaning)
  /// and pushes. Conflicts stop it and wait in [SyncState.conflicts].
  Future<void> sync({String? message}) => _serial(() => _sync(message));

  Future<void> _sync(String? message) async {
    final config = state.config;
    if (config == null || state.conflicts.isNotEmpty) return;
    state = state.copyWith(busy: true, clearError: true);
    try {
      final root = config.root;
      var s = await _vcs.status(root);
      if (s.changes.isNotEmpty) {
        final text = (message == null || message.trim().isEmpty)
            ? await _vcs.commitMessage(root)
            : message.trim();
        await _vcs.commitAll(root, text, config.author);
      }
      s = await _vcs.status(root);
      if (s.remoteUrl != null) {
        await _setStatus(s);
        final creds = await _creds();
        final o = await _vcs.pull(
          root,
          creds,
          config.author,
          const VcsResolutionsDto(values: [], files: []),
        );
        if (o.kind == VcsPullKindDto.conflicts) {
          state = state.copyWith(
            busy: false,
            offline: false,
            authNeeded: false,
            conflicts: o.conflicts,
            conflictSource: const ConflictSource.pull(),
          );
          await _setStatus(await _vcs.status(root));
          return;
        }
        s = await _vcs.status(root);
        if (s.ahead > 0 || !s.hasUpstream) await _push(root, creds);
      }
      await _setStatus(await _vcs.status(root));
      state = state.copyWith(busy: false, offline: false, authNeeded: false);
    } catch (e) {
      _fail(e);
    }
  }

  Future<void> _push(String root, VcsCredentialsDto? creds) async {
    try {
      await _vcs.push(root, creds);
    } on VcsFailure catch (f) {
      if (f.code != 'not_fast_forward') rethrow;
      // Someone pushed in between: pull (merge) once more, then push.
      final o = await _vcs.pull(
        root,
        creds,
        state.config!.author,
        const VcsResolutionsDto(values: [], files: []),
      );
      if (o.kind == VcsPullKindDto.conflicts) {
        state = state.copyWith(
          conflicts: o.conflicts,
          conflictSource: const ConflictSource.pull(),
        );
        return;
      }
      await _vcs.push(root, creds);
    }
  }

  /// Finishes the open merge with the user's [resolutions]. Returns the new conflicts (empty
  /// when merged).
  Future<List<VcsConflictFileDto>> resolve(VcsResolutionsDto resolutions) =>
      _serial(() async {
        final config = state.config;
        if (config == null) return const <VcsConflictFileDto>[];
        state = state.copyWith(busy: true, clearError: true);
        try {
          final source = state.conflictSource;
          final o = source.branch == null
              ? await _vcs.pull(
                  config.root,
                  await _creds(),
                  config.author,
                  resolutions,
                )
              : await _vcs.mergeBranch(
                  config.root,
                  source.branch!,
                  config.author,
                  resolutions,
                );
          state = state.copyWith(
            busy: false,
            conflicts: o.kind == VcsPullKindDto.conflicts
                ? o.conflicts
                : const [],
          );
          await _setStatus(await _vcs.status(config.root));
          if (o.kind != VcsPullKindDto.conflicts &&
              config.mode == SyncMode.automatic) {
            _schedulePush();
          }
          return state.conflicts;
        } catch (e) {
          _fail(e);
          rethrow;
        }
      });

  /// Drops the open conflicts without merging (nothing was changed on disk).
  void cancelConflicts() => state = state.copyWith(conflicts: const []);

  // ---------------------------------------------------------------------------------------
  // Branches

  /// Runs [f] on the workspace with the busy flag and a status refresh afterwards.
  Future<T> run<T>(Future<T> Function(String root, WorkspaceConfig c) f) =>
      _serial(() async {
        final config = state.config;
        if (config == null) throw const VcsFailure('invalid', 'no workspace');
        state = state.copyWith(busy: true, clearError: true);
        try {
          final r = await f(config.root, config);
          await _setStatus(await _vcs.status(config.root));
          state = state.copyWith(busy: false);
          return r;
        } catch (e) {
          _fail(e);
          rethrow;
        }
      });

  Future<void> switchBranch(String name) =>
      run((root, _) => _vcs.switchBranch(root, name));

  Future<void> discardChanges() => run((root, _) => _vcs.discardChanges(root));

  /// Commits the open changes with a generated message (before a branch switch).
  Future<void> commitNow() => run((root, c) async {
    final m = await _vcs.commitMessage(root);
    if (m.isNotEmpty) await _vcs.commitAll(root, m, c.author);
  });

  /// Merges branch [name] into the current one; conflicts wait in [SyncState.conflicts].
  Future<VcsPullOutcomeDto> mergeBranch(String name) => run((root, c) async {
    final o = await _vcs.mergeBranch(
      root,
      name,
      c.author,
      const VcsResolutionsDto(values: [], files: []),
    );
    if (o.kind == VcsPullKindDto.conflicts) {
      state = state.copyWith(
        conflicts: o.conflicts,
        conflictSource: ConflictSource.merge(name),
      );
    }
    return o;
  });

  /// Releases [version] under [prefix] with [notes]; pushes the branch first so the tag's
  /// commit is on the remote too.
  Future<VcsReleaseDto> release(String prefix, String version, String notes) =>
      run((root, c) async {
        final m = await _vcs.commitMessage(root);
        if (m.isNotEmpty) await _vcs.commitAll(root, m, c.author);
        final creds = await _creds();
        final s = await _vcs.status(root);
        if (s.remoteUrl != null && (s.ahead > 0 || !s.hasUpstream)) {
          try {
            await _push(root, creds);
          } on VcsFailure {
            // The tag is created anyway; its push below reports the problem.
          }
        }
        return _vcs.release(root, prefix, version, notes, c.author, creds);
      });

  /// The stored sign-in for the workspace's remote.
  Future<VcsCredentialsDto?> credentials() => _creds();

  /// Allows this device to contact the team library at [url] ([WorkspaceConfig.trustsLibrary]).
  Future<void> trustLibrary(String url) async {
    final config = state.config;
    final source = librarySource(url);
    if (config == null || config.trustedLibraries.contains(source)) return;
    await updateSettings(
      config.copyWith(trustedLibraries: [...config.trustedLibraries, source]),
    );
  }
}

/// A pinned team library of the active workspace and what is known about it.
class TeamLibraryEntry {
  const TeamLibraryEntry(
    this.pin, {
    this.library,
    this.needsApproval = false,
    this.failure,
    this.credentialsHost,
    this.signedIn = false,
  });

  final VcsPinnedLibraryDto pin;

  /// The parts at the pinned tag, `null` if they could not be read.
  final VcsTeamLibraryDto? library;

  /// The user has not allowed this address yet; nothing was contacted.
  final bool needsApproval;

  /// Why [library] is missing.
  final VcsFailure? failure;

  /// Host whose stored sign-in is used, `null` if none fits this address.
  final String? credentialsHost;

  /// `true` if the key store has a sign-in for [credentialsHost].
  final bool signedIn;
}

/// The pinned team libraries of the active workspace with their parts at the pinned tags.
final teamLibrariesProvider = FutureProvider<List<TeamLibraryEntry>>((
  ref,
) async {
  final root = ref.watch(activeWorkspaceRootProvider);
  // Re-read after a sync (a pull may change the pins) and after the user allowed an address.
  ref.watch(syncProvider.select((s) => s.status?.head));
  final ready = ref.watch(syncProvider.select((s) => s.status != null));
  final remote = ref.watch(syncProvider.select((s) => s.status?.remoteUrl));
  ref.watch(syncProvider.select((s) => s.config?.trustedLibraries));
  final config = ref.read(syncProvider).config;
  if (root == null || config == null || !ready) return const [];
  final vcs = ref.read(vcsServiceProvider);
  final tokens = ref.read(tokenStoreProvider);
  final manifest = await vcs.manifest(root);
  final out = <TeamLibraryEntry>[];
  for (final pin in manifest.libraries) {
    // A sync changed the pins or the settings: a new run reads them.
    if (!ref.mounted) return out;
    if (!config.trustsLibrary(pin.url, remote)) {
      out.add(TeamLibraryEntry(pin, needsApproval: true));
      continue;
    }
    final host = libraryCredentialsHost(pin.url, remote);
    final creds = host == null ? null : await tokens.read(host);
    VcsTeamLibraryDto? library;
    VcsFailure? failure;
    try {
      library = await vcs.teamLibrary(root, pin.name, pin.url, creds);
    } catch (e) {
      failure = e is VcsFailure ? e : VcsFailure.of(e);
    }
    out.add(
      TeamLibraryEntry(
        pin,
        library: library,
        failure: failure,
        credentialsHost: host,
        signedIn: creds != null,
      ),
    );
  }
  return out;
});

/// `true` while a team library waits for the user to allow its address; its parts are missing.
final teamLibraryWaitsProvider = Provider<bool>(
  (ref) =>
      ref.watch(teamLibrariesProvider).value?.any((t) => t.needsApproval) ??
      false,
);

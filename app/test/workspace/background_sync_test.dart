// Background sync (Android): what one run does without a user, and when the app hands the
// repository over and takes it back.
import 'dart:async';

import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/workspace/background_sync.dart';
import 'package:jouleon/src/features/workspace/sync_controller.dart';
import 'package:jouleon/src/features/workspace/vcs_service.dart';
import 'package:jouleon/src/features/workspace/workspace_config.dart';
import 'package:jouleon/src/rust/api.dart';

import 'fakes.dart';

const _config = WorkspaceConfig(root: fakeRoot, background: true);

class _FakeBackground implements BackgroundSync {
  _FakeBackground({this.available = false});

  final calls = <String>[];

  /// With `false` there is no lifecycle listener: the test calls the controller.
  @override
  final bool available;

  /// Set while a background run is still busy: [stop] ends with it.
  Completer<void>? running;

  @override
  Future<void> start() async => calls.add('start');

  @override
  Future<void> stop() async {
    calls.add('stop');
    await running?.future;
  }
}

/// The open project without the Rust library: only whether it has unsaved edits.
class _Project extends ProjectController {
  _Project(this.dirty);

  final bool dirty;

  @override
  ProjectState build() => _FakeProjectState(dirty);
}

class _FakeProjectState implements ProjectState {
  _FakeProjectState(this.dirty);

  @override
  final bool dirty;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('runBackgroundSync', () {
    Future<BackgroundSyncResult> run(
      FakeVcs vcs, {
      WorkspaceConfig? config = _config,
      MemoryTokenStore? tokens,
      Future<bool> Function()? stopped,
    }) => runBackgroundSync(
      configStore: MemoryConfigStore(config),
      tokens: tokens ?? MemoryTokenStore(),
      vcs: vcs,
      stopped: stopped ?? () async => false,
    );

    test('pulls and pushes waiting commits with the stored sign-in', () async {
      final vcs = FakeVcs()..current = fakeStatus(ahead: 1);
      final tokens = MemoryTokenStore();
      await tokens.write(
        'github.com',
        const VcsCredentialsDto(username: 'ada', token: 't'),
      );
      expect(await run(vcs, tokens: tokens), BackgroundSyncResult.done);
      expect(vcs.calls, ['pull', 'push signed in']);
    });

    test('only pulls when there is nothing to push', () async {
      final vcs = FakeVcs();
      expect(await run(vcs), BackgroundSyncResult.done);
      expect(vcs.calls, ['pull']);
    });

    test('does nothing without a workspace, remote or permission', () async {
      final vcs = FakeVcs();
      expect(await run(vcs, config: null), BackgroundSyncResult.off);
      expect(
        await run(vcs, config: _config.copyWith(mode: SyncMode.manual)),
        BackgroundSyncResult.off,
      );
      expect(
        await run(vcs, config: _config.copyWith(background: false)),
        BackgroundSyncResult.off,
      );
      vcs.current = fakeStatus(remote: null);
      expect(await run(vcs), BackgroundSyncResult.off);
      expect(vcs.calls, isEmpty);
    });

    test('leaves open changes and conflicts to the user', () async {
      final vcs = FakeVcs()
        ..current = fakeStatus(
          changes: const [
            VcsFileStatusDto(
              path: 'projects/buck.jouleon',
              status: VcsChangeStatusDto.modified,
            ),
          ],
        );
      expect(await run(vcs), BackgroundSyncResult.needsUser);
      expect(vcs.calls, isEmpty);

      vcs
        ..current = fakeStatus(ahead: 1)
        ..pullConflicts = const [fakeConflict];
      expect(await run(vcs), BackgroundSyncResult.needsUser);
      expect(vcs.calls, ['pull'], reason: 'nothing is pushed');
    });

    test('stops before the next step when the app is back', () async {
      final vcs = FakeVcs()..current = fakeStatus(ahead: 1);
      expect(
        await run(vcs, stopped: () async => vcs.calls.isNotEmpty),
        BackgroundSyncResult.stopped,
      );
      expect(vcs.calls, ['pull']);
    });
  });

  test('the setting is stored and off by default', () {
    expect(WorkspaceConfig.fromJson({'root': '/a'})!.background, isFalse);
    expect(WorkspaceConfig.fromJson(_config.toJson())!.background, isTrue);
  });

  group('hand-over', () {
    Future<(_FakeBackground, SyncController)> app({
      WorkspaceConfig config = _config,
      bool dirty = false,
      FakeVcs? vcs,
    }) async {
      final background = _FakeBackground();
      final c = ProviderContainer(
        overrides: [
          vcsServiceProvider.overrideWithValue(vcs ?? FakeVcs()),
          workspaceConfigStoreProvider.overrideWithValue(
            MemoryConfigStore(config),
          ),
          tokenStoreProvider.overrideWithValue(MemoryTokenStore()),
          backgroundSyncProvider.overrideWithValue(background),
          projectProvider.overrideWith(() => _Project(dirty)),
        ],
      );
      addTearDown(c.dispose);
      final ctl = c.read(syncProvider.notifier);
      await pumpEventQueue();
      expect(background.calls, ['stop'], reason: 'the app starts');
      background.calls.clear();
      return (background, ctl);
    }

    test(
      'starts when the app leaves the screen, ends when it returns',
      () async {
        final (background, ctl) = await app();
        await ctl.appHidden();
        expect(background.calls, ['start']);
        await ctl.appShown();
        expect(background.calls, ['start', 'stop']);
      },
    );

    test('waiting commits go out before the hand-over', () async {
      final vcs = FakeVcs();
      final (background, ctl) = await app(vcs: vcs);
      vcs.current = fakeStatus(ahead: 1);
      await ctl.refresh();
      vcs.calls.clear();
      await ctl.appHidden();
      expect(vcs.calls, ['pull', 'push anonymous']);
      expect(background.calls, ['start']);
    });

    test('Git calls of the app wait for a running background sync', () async {
      final vcs = FakeVcs();
      final (background, ctl) = await app(vcs: vcs);
      await ctl.appHidden();
      vcs.calls.clear();
      background.running = Completer();
      final shown = ctl.appShown();
      final sync = ctl.sync();
      await pumpEventQueue();
      expect(vcs.calls, isEmpty);
      background.running!.complete();
      await shown;
      await sync;
      expect(vcs.calls, ['pull']);
    });

    testWidgets('follows the app lifecycle', (tester) async {
      final background = _FakeBackground(available: true);
      final c = ProviderContainer(
        overrides: [
          vcsServiceProvider.overrideWithValue(FakeVcs()),
          workspaceConfigStoreProvider.overrideWithValue(
            MemoryConfigStore(_config),
          ),
          tokenStoreProvider.overrideWithValue(MemoryTokenStore()),
          backgroundSyncProvider.overrideWithValue(background),
          projectProvider.overrideWith(() => _Project(false)),
        ],
      );
      addTearDown(c.dispose);
      c.read(syncProvider);
      await tester.pumpAndSettle();
      background.calls.clear();
      for (final s in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await tester.pumpAndSettle();
      expect(background.calls, ['start']);
      for (final s in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await tester.pumpAndSettle();
      expect(background.calls, ['start', 'stop']);
    });

    test('not with unsaved edits, in manual mode or switched off', () async {
      final (dirty, a) = await app(dirty: true);
      await a.appHidden();
      expect(dirty.calls, isEmpty);
      final (manual, b) = await app(
        config: _config.copyWith(mode: SyncMode.manual),
      );
      await b.appHidden();
      expect(manual.calls, isEmpty);
      final (off, d) = await app(config: _config.copyWith(background: false));
      await d.appHidden();
      expect(off.calls, isEmpty);
    });
  });
}

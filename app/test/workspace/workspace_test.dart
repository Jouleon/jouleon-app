// Widget tests of the Git workspace (Git support G4/G5): the settings card, the sync status
// chip, the conflict dialog and automatic sync after a save. The bridge is replaced by a fake
// [VcsService]; the Rust side is tested in jouleon-ffi (src/vcs_tests.rs).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/workspace/conflict_dialog.dart';
import 'package:jouleon/src/features/workspace/sync_controller.dart';
import 'package:jouleon/src/features/workspace/sync_status_chip.dart';
import 'package:jouleon/src/features/workspace/vcs_service.dart';
import 'package:jouleon/src/features/workspace/workspace_card.dart';
import 'package:jouleon/src/features/workspace/workspace_config.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:material_ui/material_ui.dart';

import '../support/l10n.dart';
import 'fakes.dart';

ProviderContainer _container(
  FakeVcs vcs,
  MemoryConfigStore store,
  MemoryTokenStore tokens,
) => ProviderContainer(
  overrides: [
    vcsServiceProvider.overrideWithValue(vcs),
    workspaceConfigStoreProvider.overrideWithValue(store),
    tokenStoreProvider.overrideWithValue(tokens),
    syncPushDelayProvider.overrideWithValue(const Duration(milliseconds: 10)),
    defaultWorkspaceFolderProvider.overrideWithValue((name) => '/ws/$name'),
  ],
);

Widget _app(ProviderContainer c, Widget child) => UncontrolledProviderScope(
  container: c,
  child: l10nApp(
    home: Scaffold(body: SingleChildScrollView(child: child)),
  ),
);

void main() {
  testWidgets('settings card creates a workspace and stores a token', (
    tester,
  ) async {
    final vcs = FakeVcs();
    final store = MemoryConfigStore();
    final tokens = MemoryTokenStore();
    final c = _container(vcs, store, tokens);
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const WorkspaceCard()));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('workspace.authorName')),
      'Ada',
    );
    await tester.enterText(
      find.byKey(const Key('workspace.authorEmail')),
      'ada@example.com',
    );
    await tester.tap(find.byKey(const Key('workspace.create')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('dialog.workspace.text')),
      'team',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('dialog.workspace.ok')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('workspace.error')), findsNothing);
    expect(vcs.calls.first, 'init /ws/team team Ada');
    expect(store.stored?.root, '/ws/team');
    expect(store.stored?.authorEmail, 'ada@example.com');
    expect(store.stored?.mode, SyncMode.automatic);
    expect(find.byKey(const Key('workspace.active')), findsOneWidget);

    // Manual mode is stored at once.
    await tester.tap(find.text('Manuell'));
    await tester.pumpAndSettle();
    expect(store.stored?.mode, SyncMode.manual);

    // Token sign-in: into the key store only, never into the settings.
    await tester.tap(find.byKey(const Key('workspace.signInToken')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('dialog.token.token')),
      'secret-token',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('dialog.token.ok')));
    await tester.pumpAndSettle();
    expect(tokens.tokens['github.com']?.token, 'secret-token');
    expect(store.stored!.toJson().toString(), isNot(contains('secret')));
    // "Sign in with GitHub" (device flow) is offered only for a remote on github.com; this new
    // workspace has no remote yet.
    expect(find.byKey(const Key('workspace.signInGitHub')), findsNothing);
  });

  testWidgets('cloning a private repository asks for a sign-in and retries', (
    tester,
  ) async {
    final vcs = FakeVcs()..cloneNeedsAuth = true;
    final store = MemoryConfigStore();
    final tokens = MemoryTokenStore();
    final c = _container(vcs, store, tokens);
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const WorkspaceCard()));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('workspace.clone')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('dialog.workspace.text')),
      'https://gitlab.com/acme/team.git',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('dialog.workspace.ok')));
    // The card shows a progress indicator while it works, so pump instead of settling.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    // The clone answered "sign-in required": the token dialog for the host opens.
    expect(find.byKey(const Key('dialog.token')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('dialog.token.user')), 'ada');
    await tester.enterText(
      find.byKey(const Key('dialog.token.token')),
      'secret-token',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('dialog.token.ok')));
    await tester.pumpAndSettle();

    expect(tokens.tokens['gitlab.com']?.token, 'secret-token');
    expect(
      vcs.calls,
      contains('clone https://gitlab.com/acme/team.git /ws/team ada'),
    );
    expect(find.byKey(const Key('workspace.error')), findsNothing);
    expect(store.stored?.root, '/ws/team');
  });

  testWidgets('status chip shows pending changes, the branch and conflicts', (
    tester,
  ) async {
    final vcs = FakeVcs()
      ..current = fakeStatus(
        changes: const [
          VcsFileStatusDto(
            path: 'projects/buck.jouleon',
            status: VcsChangeStatusDto.modified,
          ),
        ],
      );
    final store = MemoryConfigStore(
      const WorkspaceConfig(root: fakeRoot, mode: SyncMode.manual),
    );
    final c = _container(vcs, store, MemoryTokenStore());
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const SyncStatusChip()));
    await tester.pumpAndSettle();
    expect(find.text('Änderungen offen · main'), findsOneWidget);

    // A pull with a conflict: the chip turns into "Konflikt" and opens the dialog.
    vcs.pullConflicts = const [fakeConflict];
    await c.read(syncProvider.notifier).sync(message: 'mine');
    await tester.pumpAndSettle();
    expect(vcs.calls, contains('commit mine'));
    expect(find.text('Konflikt · main'), findsOneWidget);
    await tester.tap(find.byKey(const Key('sync.chip')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('dialog.conflicts')), findsOneWidget);
    expect(find.text('Gemeinsamer Stand: 200 kHz'), findsOneWidget);
    await tester.tap(
      find.byKey(
        const Key(
          'conflict.projects/buck.jouleon.study.operating_point.f_sw.theirs',
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('dialog.conflicts.apply')));
    await tester.pumpAndSettle();
    expect(vcs.resolutions.single.values.single.side, VcsSideDto.theirs);
    expect(c.read(syncProvider).conflicts, isEmpty);
    expect(find.text('Konflikt · main'), findsNothing);
  });

  testWidgets('conflict dialog: apply only when decided, per file or both', (
    tester,
  ) async {
    VcsResolutionsDto? result;
    await tester.pumpWidget(
      l10nApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async =>
                result = await showConflictDialog(context, const [
                  fakeConflict,
                  VcsConflictFileDto(
                    path: 'notes.txt',
                    title: 'notes.txt',
                    values: [],
                    reason: 'changed on both sides',
                    removedHere: false,
                    removedThere: false,
                  ),
                ]),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    FilledButton apply() => tester.widget<FilledButton>(
      find.byKey(const Key('dialog.conflicts.apply')),
    );
    expect(apply().onPressed, isNull);
    await tester.tap(
      find.byKey(const Key('conflict.projects/buck.jouleon.allOurs')),
    );
    await tester.pumpAndSettle();
    expect(apply().onPressed, isNull);
    await tester.ensureVisible(
      find.byKey(const Key('conflict.notes.txt.both')),
    );
    await tester.tap(find.byKey(const Key('conflict.notes.txt.both')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('dialog.conflicts.apply')));
    await tester.pumpAndSettle();
    expect(result!.values.single.side, VcsSideDto.ours);
    expect(result!.values.single.path, 'study.operating_point.f_sw');
    expect(result!.files.single.file, 'notes.txt');
    expect(result!.files.single.choice, VcsFileChoiceDto.both);
  });

  testWidgets('automatic mode commits on save and pushes after the delay', (
    tester,
  ) async {
    final vcs = FakeVcs()..message = 'Buck: f_sw 200 kHz → 250 kHz';
    final store = MemoryConfigStore(const WorkspaceConfig(root: fakeRoot));
    final tokens = MemoryTokenStore()
      ..tokens['github.com'] = const VcsCredentialsDto(
        username: '',
        token: 't',
      );
    final c = _container(vcs, store, tokens);
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const SyncStatusChip()));
    await tester.pumpAndSettle();
    // App start: pull (and nothing to push).
    expect(vcs.calls, ['pull']);
    vcs.calls.clear();
    // A file outside the workspace is not committed.
    await c.read(syncProvider.notifier).afterSave('/elsewhere/a.jouleon');
    expect(vcs.calls, isEmpty);
    await c
        .read(syncProvider.notifier)
        .afterSave('$fakeRoot/projects/buck.jouleon');
    expect(vcs.calls, ['commit Buck: f_sw 200 kHz → 250 kHz']);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
    expect(vcs.calls, [
      'commit Buck: f_sw 200 kHz → 250 kHz',
      'pull',
      'push signed in',
    ]);
    expect(find.text('Abgeglichen · main'), findsOneWidget);
  });

  testWidgets('phone width: the chip is an icon button', (tester) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = _container(
      FakeVcs(),
      MemoryConfigStore(
        const WorkspaceConfig(root: fakeRoot, mode: SyncMode.manual),
      ),
      MemoryTokenStore(),
    );
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const SyncStatusChip()));
    await tester.pumpAndSettle();
    expect(find.byType(IconButton), findsOneWidget);
    expect(find.byType(ActionChip), findsNothing);
  });

  test('failures carry the bridge code', () {
    final f = VcsFailure.of('[network] network: cannot reach x');
    expect(f.offline, isTrue);
    expect(f.message, 'network: cannot reach x');
    expect(VcsFailure.of('[auth] x needs credentials').authNeeded, isTrue);
    expect(VcsFailure.of('plain').code, 'git');
  });
}

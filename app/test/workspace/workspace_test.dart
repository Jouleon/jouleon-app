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

const _root = '/ws/team';
const _remote = 'https://github.com/acme/team.git';

VcsStatusDto _status({
  List<VcsFileStatusDto> changes = const [],
  String? remote = _remote,
  int ahead = 0,
}) => VcsStatusDto(
  root: _root,
  name: 'Team',
  branch: 'main',
  head: 'abc$ahead${changes.length}',
  remoteUrl: remote,
  hasUpstream: true,
  ahead: ahead,
  behind: 0,
  changes: changes,
);

const _conflict = VcsConflictFileDto(
  path: 'projects/buck.jouleon',
  title: 'Buck',
  values: [
    VcsValueConflictDto(
      path: 'study.operating_point.f_sw',
      base: '200 kHz',
      ours: '300 kHz',
      theirs: '250 kHz',
    ),
  ],
  removedHere: false,
  removedThere: false,
);

/// Records the calls; the workspace is a counter of commits.
class FakeVcs implements VcsService {
  final calls = <String>[];
  VcsStatusDto current = _status();
  String message = '';
  List<VcsConflictFileDto> pullConflicts = const [];
  final resolutions = <VcsResolutionsDto>[];

  @override
  Future<VcsStatusDto> init(
    String root,
    String name,
    VcsAuthorDto author,
  ) async {
    calls.add('init $root $name ${author.name}');
    current = VcsStatusDto(
      root: root,
      name: name,
      branch: 'main',
      head: '1',
      hasUpstream: false,
      ahead: 0,
      behind: 0,
      changes: const [],
    );
    return current;
  }

  /// Remotes that answer like a private repository without credentials.
  bool cloneNeedsAuth = false;

  @override
  Future<VcsStatusDto> clone(
    String url,
    String root,
    VcsCredentialsDto? creds,
  ) async {
    if (cloneNeedsAuth && creds == null) {
      throw '[auth] sign-in required for $url';
    }
    calls.add('clone $url $root ${creds?.username}');
    current = VcsStatusDto(
      root: root,
      name: 'team',
      branch: 'main',
      head: '1',
      remoteUrl: url,
      hasUpstream: true,
      ahead: 0,
      behind: 0,
      changes: const [],
    );
    return current;
  }

  @override
  Future<VcsStatusDto> status(String root) async => current;

  @override
  Future<String> commitMessage(String root) async => message;

  @override
  Future<String?> commitAll(
    String root,
    String message,
    VcsAuthorDto author,
  ) async {
    calls.add('commit $message');
    current = _status(ahead: current.ahead + 1);
    return 'c';
  }

  @override
  Future<VcsPullOutcomeDto> pull(
    String root,
    VcsCredentialsDto? creds,
    VcsAuthorDto author,
    VcsResolutionsDto res,
  ) async {
    calls.add('pull');
    final none = res.values.isEmpty && res.files.isEmpty;
    if (!none) resolutions.add(res);
    if (pullConflicts.isNotEmpty && none) {
      return VcsPullOutcomeDto(
        kind: VcsPullKindDto.conflicts,
        conflicts: pullConflicts,
      );
    }
    return const VcsPullOutcomeDto(
      kind: VcsPullKindDto.upToDate,
      conflicts: [],
    );
  }

  @override
  Future<VcsPushOutcomeDto> push(String root, VcsCredentialsDto? creds) async {
    calls.add('push ${creds?.token == null ? 'anonymous' : 'signed in'}');
    current = _status();
    return const VcsPushOutcomeDto(pushed: true, branch: 'main');
  }

  @override
  String? relativePath(String root, String path) =>
      path.startsWith('$root/') ? path.substring(root.length + 1) : null;

  @override
  Future<void> librarySave(String root, String json) async =>
      calls.add('library');

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class MemoryConfigStore implements WorkspaceConfigStore {
  MemoryConfigStore([this.stored]);

  WorkspaceConfig? stored;

  @override
  Future<WorkspaceConfig?> load() async => stored;

  @override
  Future<void> save(WorkspaceConfig? config) async => stored = config;
}

class MemoryTokenStore implements TokenStore {
  final tokens = <String, VcsCredentialsDto>{};

  @override
  Future<VcsCredentialsDto?> read(String host) async => tokens[host];

  @override
  Future<void> write(String host, VcsCredentialsDto c) async =>
      tokens[host] = c;

  @override
  Future<void> delete(String host) async => tokens.remove(host);
}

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
      ..current = _status(
        changes: const [
          VcsFileStatusDto(
            path: 'projects/buck.jouleon',
            status: VcsChangeStatusDto.modified,
          ),
        ],
      );
    final store = MemoryConfigStore(
      const WorkspaceConfig(root: _root, mode: SyncMode.manual),
    );
    final c = _container(vcs, store, MemoryTokenStore());
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const SyncStatusChip()));
    await tester.pumpAndSettle();
    expect(find.text('Änderungen offen · main'), findsOneWidget);

    // A pull with a conflict: the chip turns into "Konflikt" and opens the dialog.
    vcs.pullConflicts = const [_conflict];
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
                  _conflict,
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
    final store = MemoryConfigStore(const WorkspaceConfig(root: _root));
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
        .afterSave('$_root/projects/buck.jouleon');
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
        const WorkspaceConfig(root: _root, mode: SyncMode.manual),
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

// Pinned team libraries: which sign-in a server gets, and addresses the user has to allow.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/workspace/sync_controller.dart';
import 'package:jouleon/src/features/workspace/sync_status_chip.dart';
import 'package:jouleon/src/features/workspace/vcs_service.dart';
import 'package:jouleon/src/features/workspace/workspace_config.dart';
import 'package:jouleon/src/features/workspace/workspace_screen.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:material_ui/material_ui.dart';

import '../support/l10n.dart';
import 'fakes.dart';

const _same = 'https://github.com/acme/parts.git';
const _other = 'https://git.example.com/acme/parts.git';

VcsPinnedLibraryDto _pin(String name, String url) =>
    VcsPinnedLibraryDto(name: name, url: url, tag: 'library/v1.0.0');

/// The pin `b` moves to another server while `a` is fetched.
class _MovingVcs extends FakeVcs {
  @override
  Future<VcsTeamLibraryDto> teamLibrary(
    String root,
    String name,
    String url,
    VcsCredentialsDto? creds,
  ) async {
    final r = super.teamLibrary(root, name, url, creds);
    if (name == 'a') pins = [_pin('a', _same), _pin('b', _other)];
    return r;
  }
}

void main() {
  late FakeVcs vcs;
  late MemoryConfigStore store;
  late MemoryTokenStore tokens;

  setUp(() {
    vcs = FakeVcs();
    store = MemoryConfigStore(
      const WorkspaceConfig(root: fakeRoot, mode: SyncMode.manual),
    );
    tokens = MemoryTokenStore()
      ..tokens['github.com'] = const VcsCredentialsDto(
        username: 'ada',
        token: 'gh',
      );
  });

  Future<ProviderContainer> pumpTab(WidgetTester tester) async {
    final c = ProviderContainer(
      overrides: [
        vcsServiceProvider.overrideWithValue(vcs),
        workspaceConfigStoreProvider.overrideWithValue(store),
        tokenStoreProvider.overrideWithValue(tokens),
      ],
    );
    addTearDown(c.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: l10nApp(
          locale: const Locale('en'),
          home: const Scaffold(body: TeamLibraryTab()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return c;
  }

  Iterable<String> teamCalls() => vcs.calls.where((c) => c.startsWith('team'));

  test('the sign-in of a host goes only to that server', () {
    String? f(String url, [String? remote = fakeRemote]) =>
        libraryCredentialsHost(url, remote);
    expect(f(_same), 'github.com');
    expect(f('https://GitHub.com:443/x'), 'github.com');
    expect(f(_other), 'git.example.com');
    for (final none in [
      'http://github.com/x',
      'https://github.com:8443/x',
      'http://git.example.com/x',
      'https://git.example.com:8443/x',
      'https://ada:t@github.com/x',
      '/srv/parts',
      r'\\server\share\parts',
    ]) {
      expect(f(none), isNull, reason: none);
    }
    expect(f('https://h:8443/x', 'https://h:8443/w'), 'h');
    expect(f('https://h/x', 'https://h:8443/w'), isNull);
  });

  test('allowed addresses are stored and compared by server', () {
    const c = WorkspaceConfig(
      root: '/w',
      trustedLibraries: ['https://git.example.com:443', '/srv/parts'],
    );
    final back = WorkspaceConfig.fromJson(c.toJson())!;
    expect(back.trustedLibraries, c.trustedLibraries);
    expect(back.copyWith(authorName: 'x').trustedLibraries, hasLength(2));
    expect(back.trustsLibrary(_other, fakeRemote), isTrue);
    expect(back.trustsLibrary(_same, fakeRemote), isTrue);
    expect(back.trustsLibrary('/srv/parts', fakeRemote), isTrue);
    expect(back.trustsLibrary('/srv/other', fakeRemote), isFalse);
    expect(back.trustsLibrary('http://github.com/x', fakeRemote), isFalse);
    expect(back.trustsLibrary(_same, null), isFalse);
    // Two addresses without a server are not "the same server".
    expect(back.trustsLibrary('/srv/other', '/srv/other'), isFalse);
  });

  testWidgets('a library on another server waits for the user', (tester) async {
    vcs.pins = [_pin('same', _same), _pin('other', _other)];
    vcs.teamJson[_same] = '{}';
    await pumpTab(tester);
    expect(teamCalls(), ['team $_same gh']);

    // Allowed: contacted without the sign-in of the workspace's host.
    await tester.tap(find.byKey(const Key('workspace.team.other.approve')));
    await tester.pumpAndSettle();
    expect(teamCalls(), contains('team $_other anonymous'));
    expect(teamCalls(), isNot(contains('team $_other gh')));
    expect(store.stored!.trustedLibraries, ['https://git.example.com:443']);

    // It wants a sign-in: a token for its own host.
    await tester.tap(find.byKey(const Key('workspace.team.other.signIn')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('dialog.token.host')))
          .enabled,
      isFalse,
    );
    await tester.enterText(find.byKey(const Key('dialog.token.token')), 'own');
    await tester.pump();
    await tester.tap(find.byKey(const Key('dialog.token.ok')));
    await tester.pumpAndSettle();
    expect(teamCalls().last, 'team $_other own');
    expect(tokens.tokens.keys, {'github.com', 'git.example.com'});

    await tester.tap(find.byKey(const Key('workspace.team.other.signOut')));
    await tester.pumpAndSettle();
    expect(tokens.tokens.keys, {'github.com'});
  });

  testWidgets('a pin that a sync moves while others load gets no sign-in', (
    tester,
  ) async {
    final moving = _MovingVcs()
      ..pins = [_pin('a', _same), _pin('b', 'https://github.com/acme/b.git')]
      ..teamJson[_same] = '{}';
    vcs = moving;
    await pumpTab(tester);
    expect(teamCalls(), ['team $_same gh']);
  });

  testWidgets('the sync status names a library that is not loaded', (
    tester,
  ) async {
    vcs.pins = [_pin('other', _other)];
    final c = await pumpTab(tester);
    expect(c.read(teamLibraryWaitsProvider), isTrue);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: l10nApp(
          locale: const Locale('en'),
          home: const Scaffold(body: SyncStatusChip()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Team library not loaded'), findsOneWidget);
  });

  testWidgets('pinning allows the address; one with a password is refused', (
    tester,
  ) async {
    await pumpTab(tester);
    await tester.tap(find.byKey(const Key('workspace.team.pin')));
    await tester.pumpAndSettle();
    final url = find.byKey(const Key('dialog.pin.url'));
    final ok = find.byKey(const Key('dialog.pin.ok'));
    await tester.enterText(find.byKey(const Key('dialog.pin.name')), 'parts');
    await tester.enterText(url, 'https://ada:t@git.example.com/p.git');
    await tester.pump();
    expect(tester.widget<FilledButton>(ok).onPressed, isNull);
    expect(find.textContaining('without a user name'), findsOneWidget);
    await tester.enterText(url, _other);
    await tester.pump();
    await tester.tap(ok);
    await tester.pumpAndSettle();
    expect(vcs.pins.single.url, _other);
    expect(teamCalls(), contains('team $_other anonymous'));
  });
}

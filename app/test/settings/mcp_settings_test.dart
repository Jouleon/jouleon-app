// Widget tests of the MCP server settings (P3-APP-06). Needs the native library, see
// test/support/rust_library.dart (the project editor and `projectToJson` are Rust calls).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/app.dart';
import 'package:jouleon/src/features/mcp/mcp_controller.dart';
import 'package:jouleon/src/features/settings/settings_page.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/shell/app_view.dart';
import 'package:material_ui/material_ui.dart';

import '../support/layout.dart';
import '../support/rust_library.dart';

/// Records the bridge calls instead of opening a socket.
class FakeMcpBackend implements McpBackend {
  final started = <int>[];
  final tokens = <String?>[];
  int stops = 0;
  final projects = <String?>[];
  Object? failWith;

  @override
  int get defaultPort => 8765;

  @override
  Future<McpServerInfo> start(int port, String? token) async {
    if (failWith != null) throw failWith!;
    started.add(port);
    tokens.add(token);
    return McpServerInfo(
      port: port,
      url: 'http://127.0.0.1:$port/mcp',
      token: token ?? 'token-${started.length}-0123456789',
    );
  }

  @override
  Future<void> stop() async => stops++;

  @override
  void setCurrentProject(String? json) => projects.add(json);
}

/// Settings kept in memory instead of the config directory.
class FakeMcpSettingsStore implements McpSettingsStore {
  FakeMcpSettingsStore([this.stored]);

  McpSettings? stored;
  final saved = <McpSettings>[];

  @override
  Future<McpSettings?> load() async => stored;

  @override
  Future<void> save(McpSettings settings) async {
    saved.add(settings);
    stored = settings;
  }
}

/// The MCP server is a desktop feature; `flutter test` defaults to Android.
final desktop = TargetPlatformVariant.only(TargetPlatform.linux);

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  Future<ProviderContainer> pumpSettings(
    WidgetTester tester, {
    McpBackend? backend,
    McpSettingsStore? store,
  }) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          if (backend != null) mcpBackendProvider.overrideWithValue(backend),
          mcpSettingsStoreProvider.overrideWithValue(
            store ?? FakeMcpSettingsStore(),
          ),
        ],
        child: const JouleonApp(),
      ),
    );
    await tester.pumpAndSettle();
    await openView(tester, AppView.settings);
    await tester.pumpAndSettle();
    // The MCP card is the last card of the settings: scroll it into view.
    final card = find.byType(McpSettingsCard);
    if (card.evaluate().isNotEmpty) {
      await tester.ensureVisible(card);
      await tester.pumpAndSettle();
    }
    return appContainer(tester);
  }

  bool switchValue(WidgetTester tester) =>
      tester.widget<SwitchListTile>(find.byKey(const Key('mcp.enabled'))).value;

  testWidgets('server is off by default and starts only on the switch', (
    tester,
  ) async {
    final fake = FakeMcpBackend();
    final c = await pumpSettings(tester, backend: fake);

    expect(find.text('MCP-Server aktivieren'), findsOneWidget);
    expect(switchValue(tester), isFalse);
    expect(fake.started, isEmpty);
    expect(fake.projects, isEmpty, reason: 'nothing is handed over while off');
    expect(find.byKey(const Key('mcp.url')), findsNothing);
    expect(find.byKey(const Key('mcp.indicator')), findsNothing);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('mcp.port')))
          .controller!
          .text,
      '8765',
    );

    // Edits while off are not forwarded.
    c.read(projectProvider.notifier).newProject(Topology.halfBridge);
    await tester.pumpAndSettle();
    expect(fake.projects, isEmpty);
    // The new project brings its own tabs.
    await openView(tester, AppView.settings);
    await tester.ensureVisible(find.byKey(const Key('mcp.enabled')));
    await tester.pumpAndSettle();

    // Other port, then on.
    await tester.enterText(find.byKey(const Key('mcp.port')), '9000');
    await tester.pump();
    await tester.tap(find.byKey(const Key('mcp.enabled')));
    await tester.pumpAndSettle();
    expect(fake.started, [9000]);
    expect(switchValue(tester), isTrue);
    final openJson = projectFileToJson(file: c.read(projectProvider).file);
    expect(fake.projects, [
      openJson,
    ], reason: 'the open project goes over first');
    expect(find.text('http://127.0.0.1:9000/mcp'), findsOneWidget);
    expect(
      find.text(
        'claude mcp add --transport http jouleon http://127.0.0.1:9000/mcp '
        '--header "Authorization: Bearer token-1-0123456789"',
      ),
      findsOneWidget,
    );
    expect(fake.tokens, [null], reason: 'the first start creates a token');
    expect(find.text('token-1-0123456789'), findsOneWidget);
    expect(find.byKey(const Key('mcp.indicator')), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byKey(const Key('mcp.port'))).enabled,
      isFalse,
    );

    // Every edit of the open project reaches the server.
    c.read(projectProvider.notifier).newProject(Topology.b6);
    await tester.pump();
    expect(
      fake.projects.last,
      projectFileToJson(file: c.read(projectProvider).file),
    );

    // Off again.
    await openView(tester, AppView.settings);
    await tester.ensureVisible(find.byKey(const Key('mcp.enabled')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('mcp.enabled')));
    await tester.pumpAndSettle();
    expect(fake.stops, 1);
    expect(switchValue(tester), isFalse);
    expect(find.byKey(const Key('mcp.url')), findsNothing);
    expect(find.byKey(const Key('mcp.indicator')), findsNothing);
  }, variant: desktop);

  testWidgets('invalid port disables the switch, a failed start is shown', (
    tester,
  ) async {
    final fake = FakeMcpBackend();
    await pumpSettings(tester, backend: fake);

    await tester.enterText(find.byKey(const Key('mcp.port')), '70000');
    await tester.pump();
    expect(find.text('Port 0 … 65535'), findsOneWidget);
    expect(
      tester
          .widget<SwitchListTile>(find.byKey(const Key('mcp.enabled')))
          .onChanged,
      isNull,
    );

    await tester.enterText(find.byKey(const Key('mcp.port')), '8765');
    fake.failWith =
        'cannot start the MCP server on 127.0.0.1:8765: address in use';
    await tester.pump();
    await tester.tap(find.byKey(const Key('mcp.enabled')));
    await tester.pumpAndSettle();
    expect(switchValue(tester), isFalse);
    expect(find.byKey(const Key('mcp.error')), findsOneWidget);
    expect(find.textContaining('address in use'), findsOneWidget);
  }, variant: desktop);

  testWidgets('real server through the bridge on a free port', (tester) async {
    final c = await pumpSettings(tester);
    expect(mcpStatus(), isNull);

    await tester.enterText(find.byKey(const Key('mcp.port')), '0');
    await tester.pump();
    await tester.tap(find.byKey(const Key('mcp.enabled')));
    // The bridge call completes outside the fake test clock.
    await tester.runAsync(() async {
      for (var i = 0; i < 200 && c.read(mcpProvider).busy; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pumpAndSettle();
    final info = c.read(mcpProvider).info;
    expect(c.read(mcpProvider).error, isNull);
    expect(info, isNotNull);
    expect(info!.port, isNot(0));
    expect(mcpStatus(), info);
    expect(find.text(info.url), findsOneWidget);

    await tester.tap(find.byKey(const Key('mcp.enabled')));
    await tester.runAsync(() async {
      for (var i = 0; i < 200 && c.read(mcpProvider).busy; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pumpAndSettle();
    expect(c.read(mcpProvider).running, isFalse);
    expect(mcpStatus(), isNull);
  }, variant: desktop);
  testWidgets(
    'the switch is stored and restores the server at the next start',
    (tester) async {
      final fake = FakeMcpBackend();
      final store = FakeMcpSettingsStore();
      await pumpSettings(tester, backend: fake, store: store);
      await tester.enterText(find.byKey(const Key('mcp.port')), '9100');
      await tester.pump();
      await tester.tap(find.byKey(const Key('mcp.enabled')));
      await tester.pumpAndSettle();
      expect(store.stored, (
        enabled: true,
        port: 9100,
        token: 'token-1-0123456789',
      ));

      // Next app start with the stored choice: the server comes up on its own, with the
      // same token, so registered clients keep working.
      final fake2 = FakeMcpBackend();
      await tester.pumpWidget(const SizedBox());
      await pumpSettings(tester, backend: fake2, store: store);
      expect(fake2.started, [9100]);
      expect(fake2.tokens, ['token-1-0123456789']);

      // A new token restarts the server and is stored.
      await tester.tap(find.byKey(const Key('mcp.renewToken')));
      await tester.pumpAndSettle();
      expect(fake2.tokens, ['token-1-0123456789', null]);
      expect(store.stored?.token, 'token-2-0123456789');
      expect(find.text('token-2-0123456789'), findsOneWidget);
      expect(switchValue(tester), isTrue);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('mcp.port')))
            .controller!
            .text,
        '9100',
      );

      // Switched off: stored as off, the next start leaves it off.
      await tester.tap(find.byKey(const Key('mcp.enabled')));
      await tester.pumpAndSettle();
      expect(store.stored, (
        enabled: false,
        port: 9100,
        token: 'token-2-0123456789',
      ));
      final fake3 = FakeMcpBackend();
      await tester.pumpWidget(const SizedBox());
      await pumpSettings(tester, backend: fake3, store: store);
      expect(fake3.started, isEmpty);
      expect(switchValue(tester), isFalse);
    },
    variant: desktop,
  );

  testWidgets(
    'mobile hides the desktop-only MCP settings and never starts it',
    (tester) async {
      final fake = FakeMcpBackend();
      await pumpSettings(
        tester,
        backend: fake,
        store: FakeMcpSettingsStore((enabled: true, port: 8765, token: null)),
      );
      expect(find.byKey(const Key('mcp.enabled')), findsNothing);
      expect(find.byKey(const Key('settings.desktopOnly')), findsOneWidget);
      expect(fake.started, isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}

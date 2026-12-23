// The real app shell and the settings page in both languages, and switching between them
// without a restart (V23-APP-01). Needs the native library, see test/support/rust_library.dart
// (the project workspace calls Rust).
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/app.dart';
import 'package:jouleon/src/features/assistant/assistant_settings.dart';
import 'package:jouleon/src/features/mcp/mcp_controller.dart';
import 'package:jouleon/src/features/settings/language_settings.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/shell/app_view.dart';
import 'package:material_ui/material_ui.dart';

import '../settings/mcp_settings_test.dart'
    show FakeMcpBackend, FakeMcpSettingsStore;
import '../assistant/fakes.dart' show FakeSettingsStore;
import '../support/layout.dart';
import '../support/rust_library.dart';
import 'language_switch_test.dart' show FakeLanguageStore;

/// The MCP server is a desktop feature; `flutter test` defaults to Android.
final desktop = TargetPlatformVariant.only(TargetPlatform.linux);

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  Future<void> pumpShell(
    WidgetTester tester, {
    Size size = const Size(1600, 1000),
    FakeMcpBackend? backend,
    FakeLanguageStore? store,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          mcpBackendProvider.overrideWithValue(backend ?? FakeMcpBackend()),
          mcpSettingsStoreProvider.overrideWithValue(FakeMcpSettingsStore()),
          languageStoreProvider.overrideWithValue(store ?? FakeLanguageStore()),
          assistantSettingsStoreProvider.overrideWithValue(FakeSettingsStore()),
        ],
        child: const JouleonApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Entries of the sidebar and of the "+" menu.
  const viewsDe = {
    AppView.project: 'Projekt',
    AppView.field: 'Feld 2D',
    AppView.schematic: 'Schaltplan',
    AppView.magnetics: 'Magnetik',
    AppView.mission: 'Lastprofil',
    AppView.optimizer: 'Optimierer',
    AppView.plot: 'Plot',
    AppView.buck: 'Buck (Demo)',
    AppView.settings: 'Einstellungen',
  };
  const viewsEn = {
    AppView.project: 'Project',
    AppView.field: 'Field 2D',
    AppView.schematic: 'Schematic',
    AppView.magnetics: 'Magnetics',
    AppView.mission: 'Load profile',
    AppView.optimizer: 'Optimizer',
    AppView.plot: 'Plot',
    AppView.buck: 'Buck (demo)',
    AppView.settings: 'Settings',
  };

  /// Opens the "+" menu, checks its entries and closes it.
  Future<void> expectMenu(
    WidgetTester tester,
    Map<AppView, String> labels,
  ) async {
    await tester.tap(find.byKey(const Key('view.menu')));
    await tester.pumpAndSettle();
    for (final MapEntry(key: view, value: label) in labels.entries) {
      expect(
        find.descendant(
          of: find.byKey(Key('view.menu.${view.name}')),
          matching: find.text(label),
        ),
        findsOneWidget,
        reason: label,
      );
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
  }

  Finder tabLabel(AppView view, String text) => find.descendant(
    of: find.byKey(Key('tab.${view.name}')),
    matching: find.text(text),
  );

  /// A segment of the language choice (the assistant card has a language field of its own).
  Finder segment(String text) => find.descendant(
    of: find.byKey(const Key('settings.language')),
    matching: find.text(text),
  );

  testWidgets('menu, tab and settings switch from German to English and back', (
    tester,
  ) async {
    final store = FakeLanguageStore();
    await pumpShell(tester, store: store);
    await expectMenu(tester, viewsDe);

    await openView(tester, AppView.settings);
    await tester.pumpAndSettle();
    expect(find.text('Einstellungen'), findsWidgets);
    expect(find.text('Sprache'), findsOneWidget);
    expect(find.text('MCP-Server aktivieren'), findsOneWidget);
    expect(find.text('0 = freien Port wählen'), findsOneWidget);

    await tester.tap(segment('English'));
    await tester.pumpAndSettle();
    expect(tabLabel(AppView.settings, 'Settings'), findsOneWidget);
    await expectMenu(tester, viewsEn);
    // Still on the settings page: switching keeps the screen.
    expect(find.byKey(const Key('mcp.enabled')), findsOneWidget);
    expect(find.text('Language'), findsOneWidget);
    expect(find.text('Enable MCP server'), findsOneWidget);
    expect(find.text('0 = pick a free port'), findsOneWidget);
    expect(find.text('MCP-Server aktivieren'), findsNothing);
    expect(store.saved, [AppLanguage.en]);

    await tester.tap(segment('Deutsch'));
    await tester.pumpAndSettle();
    expect(tabLabel(AppView.settings, 'Einstellungen'), findsOneWidget);
    expect(find.text('MCP-Server aktivieren'), findsOneWidget);
    expect(store.saved, [AppLanguage.en, AppLanguage.de]);
  }, variant: desktop);

  testWidgets('MCP card: start error, tooltip and snackbar in English', (
    tester,
  ) async {
    final backend = FakeMcpBackend()
      ..failWith = 'calculation failed: singular system matrix (x)';
    await pumpShell(tester, backend: backend, store: FakeLanguageStore());
    await openView(tester, AppView.settings);
    await tester.pumpAndSettle();
    await tester.tap(segment('English'));
    await tester.pumpAndSettle();

    // The MCP card is the last card of the settings.
    await tester.ensureVisible(find.byKey(const Key('mcp.enabled')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('mcp.enabled')));
    await tester.pumpAndSettle();
    // English: Rust's text as it is.
    expect(
      tester.widget<Text>(find.byKey(const Key('mcp.error'))).data,
      'Start failed: calculation failed: singular system matrix (x)',
    );

    backend.failWith = null;
    await tester.tap(find.byKey(const Key('mcp.enabled')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('mcp.indicator')), findsOneWidget);
    await tester.longPress(find.byKey(const Key('mcp.indicator')));
    await tester.pumpAndSettle();
    expect(
      find.text('MCP server running: http://127.0.0.1:8765/mcp'),
      findsOneWidget,
    );
  }, variant: desktop);

  testWidgets('MCP card: start error in German is translated', (tester) async {
    final backend = FakeMcpBackend()
      ..failWith = 'calculation failed: singular system matrix (x)';
    await pumpShell(tester, backend: backend);
    await openView(tester, AppView.settings);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('mcp.enabled')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('mcp.enabled')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const Key('mcp.error'))).data,
      startsWith('Start fehlgeschlagen: Berechnung fehlgeschlagen: '),
    );
  }, variant: desktop);

  testWidgets('phone: menu and settings follow the language', (tester) async {
    await pumpShell(tester, size: const Size(412, 915));
    await expectMenu(tester, viewsDe);
    await openView(tester, AppView.settings);
    await tester.tap(segment('English'));
    await tester.pumpAndSettle();
    expect(find.text('Language'), findsOneWidget);
    await expectMenu(tester, viewsEn);
  });

  testWidgets('a French system language shows English', (tester) async {
    tester.platformDispatcher.localesTestValue = const [Locale('fr', 'FR')];
    await pumpShell(tester);
    await expectMenu(tester, viewsEn);
  });
}

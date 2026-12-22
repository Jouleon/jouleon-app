// The real app shell and the settings page in both languages, and switching between them
// without a restart (V23-APP-01). Needs the native library, see test/support/rust_library.dart
// (the project workspace calls Rust).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/app.dart';
import 'package:jouleon/src/features/assistant/assistant_settings.dart';
import 'package:jouleon/src/features/mcp/mcp_controller.dart';
import 'package:jouleon/src/features/settings/language_settings.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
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
    AssistantSettings? assistant,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          classicLayout,
          mcpBackendProvider.overrideWithValue(backend ?? FakeMcpBackend()),
          mcpSettingsStoreProvider.overrideWithValue(FakeMcpSettingsStore()),
          languageStoreProvider.overrideWithValue(store ?? FakeLanguageStore()),
          assistantSettingsStoreProvider.overrideWithValue(
            FakeSettingsStore(assistant),
          ),
        ],
        child: const JouleonApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  const railDe = [
    'Projekt',
    'Feld 2D',
    'Schaltplan',
    'Magnetik',
    'Lastprofil',
    'Optimierer',
    'Plot',
    'Buck (Demo)',
    'Einstellungen',
  ];
  const railEn = [
    'Project',
    'Field 2D',
    'Schematic',
    'Magnetics',
    'Load profile',
    'Optimizer',
    'Plot',
    'Buck (demo)',
    'Settings',
  ];

  /// A segment of the language choice (the assistant card has a language field of its own).
  Finder segment(String text) => find.descendant(
    of: find.byKey(const Key('settings.language')),
    matching: find.text(text),
  );

  Finder railLabel(String text) => find.descendant(
    of: find.byType(NavigationRail),
    matching: find.text(text),
  );

  testWidgets('rail and settings switch from German to English and back', (
    tester,
  ) async {
    final store = FakeLanguageStore();
    await pumpShell(tester, store: store);
    for (final label in railDe) {
      expect(railLabel(label), findsOneWidget, reason: label);
    }

    await tester.tap(find.byKey(const Key('nav.settings')));
    await tester.pumpAndSettle();
    expect(find.text('Einstellungen'), findsWidgets);
    expect(find.text('Sprache'), findsOneWidget);
    expect(find.text('MCP-Server aktivieren'), findsOneWidget);
    expect(find.text('0 = freien Port wählen'), findsOneWidget);

    await tester.tap(segment('English'));
    await tester.pumpAndSettle();
    for (final label in railEn) {
      expect(railLabel(label), findsOneWidget, reason: label);
    }
    // Still on the settings page: switching keeps the screen.
    expect(find.byKey(const Key('mcp.enabled')), findsOneWidget);
    expect(find.text('Language'), findsOneWidget);
    expect(find.text('Enable MCP server'), findsOneWidget);
    expect(find.text('0 = pick a free port'), findsOneWidget);
    expect(find.text('MCP-Server aktivieren'), findsNothing);
    expect(store.saved, [AppLanguage.en]);

    await tester.tap(segment('Deutsch'));
    await tester.pumpAndSettle();
    expect(railLabel('Projekt'), findsOneWidget);
    expect(find.text('MCP-Server aktivieren'), findsOneWidget);
    expect(store.saved, [AppLanguage.en, AppLanguage.de]);
  }, variant: desktop);

  testWidgets('MCP card: start error, tooltip and snackbar in English', (
    tester,
  ) async {
    final backend = FakeMcpBackend()
      ..failWith = 'calculation failed: singular system matrix (x)';
    await pumpShell(tester, backend: backend, store: FakeLanguageStore());
    await tester.tap(find.byKey(const Key('nav.settings')));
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
    await tester.tap(find.byKey(const Key('nav.settings')));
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

  testWidgets('phone: bottom bar labels follow the language', (tester) async {
    // A configured AI, so the bar has the assistant destination.
    await pumpShell(
      tester,
      size: const Size(412, 915),
      assistant: const AssistantSettings(
        mode: AssistantMode.local,
        modelPath: '/models/m.gguf',
      ),
    );
    NavigationDestination dest(String key) =>
        tester.widget<NavigationDestination>(
          find.ancestor(
            of: find.byKey(Key(key)),
            matching: find.byType(NavigationDestination),
          ),
        );
    expect(dest('nav.project').label, 'Projekt');
    expect(dest('nav.assistant').label, 'Assistent');
    expect(dest('nav.more').label, 'Mehr');

    // Settings sit in the "More" sheet on phones.
    await tester.tap(find.byKey(const Key('nav.more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('nav.settings')));
    await tester.pumpAndSettle();
    await tester.tap(segment('English'));
    await tester.pumpAndSettle();
    expect(dest('nav.project').label, 'Project');
    expect(dest('nav.field').label, 'Field 2D');
    expect(dest('nav.schematic').label, 'Schematic');
    expect(dest('nav.assistant').label, 'Assistant');
    expect(dest('nav.more').label, 'More');
    await tester.tap(find.byKey(const Key('nav.more')));
    await tester.pumpAndSettle();
    expect(find.text('Settings'), findsWidgets);
    // In the sheet; the settings page behind it has a "Magnetics" chip in the tab choice.
    expect(
      find.descendant(
        of: find.byKey(const Key('nav.moreSheet')),
        matching: find.text('Magnetics'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a French system language shows English', (tester) async {
    tester.platformDispatcher.localesTestValue = const [Locale('fr', 'FR')];
    await pumpShell(tester);
    expect(railLabel('Project'), findsOneWidget);
    expect(railLabel('Projekt'), findsNothing);
  });
}

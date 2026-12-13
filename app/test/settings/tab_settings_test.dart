// Pages (tabs) switched on and off in the settings: the default set, switching every page off,
// the reset and the phone layout. Needs the native library, see test/support/rust_library.dart
// (the project workspace calls Rust).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/app.dart';
import 'package:jouleon/src/developer_pages.dart';
import 'package:jouleon/src/features/mcp/mcp_controller.dart';
import 'package:jouleon/src/features/settings/language_settings.dart';
import 'package:jouleon/src/features/settings/tab_settings.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/language_switch_test.dart' show FakeLanguageStore;
import '../settings/mcp_settings_test.dart'
    show FakeMcpBackend, FakeMcpSettingsStore;
import '../support/rust_library.dart';

class FakeTabStore implements TabStore {
  final saved = <Set<AppTab>>[];

  @override
  Future<Set<AppTab>?> load() async => saved.lastOrNull;

  @override
  Future<void> save(Set<AppTab> visible) async => saved.add({...visible});
}

final desktop = TargetPlatformVariant.only(TargetPlatform.linux);

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  const railKeys = [
    'nav.project',
    'nav.field',
    'nav.schematic',
    'nav.magnetics',
    'nav.mission',
    'nav.optimizer',
    'nav.plot',
    'nav.buck',
    'nav.measurement',
    'nav.settings',
  ];

  Future<FakeTabStore> pumpShell(
    WidgetTester tester, {
    Size size = const Size(1600, 1000),
    Set<AppTab> tabs = defaultVisibleTabs,
    bool developerPages = true,
  }) async {
    final store = FakeTabStore();
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          mcpBackendProvider.overrideWithValue(FakeMcpBackend()),
          mcpSettingsStoreProvider.overrideWithValue(FakeMcpSettingsStore()),
          languageStoreProvider.overrideWithValue(FakeLanguageStore()),
          initialVisibleTabsProvider.overrideWithValue(tabs),
          tabStoreProvider.overrideWithValue(store),
          developerPagesProvider.overrideWithValue(developerPages),
        ],
        child: const JouleonApp(),
      ),
    );
    await tester.pumpAndSettle();
    return store;
  }

  /// Keys of the rail destinations that are shown.
  List<String> shownRail() => [
    for (final k in railKeys)
      if (find
          .descendant(
            of: find.byType(NavigationRail),
            matching: find.byKey(Key(k)),
          )
          .evaluate()
          .isNotEmpty)
        k,
  ];

  test('default is Project, Schematic and Plot', () {
    expect(defaultVisibleTabs, {AppTab.project, AppTab.schematic, AppTab.plot});
  });

  testWidgets('default rail, switch every page off, reset', (tester) async {
    final store = await pumpShell(tester);
    expect(shownRail(), [
      'nav.project',
      'nav.schematic',
      'nav.plot',
      'nav.settings',
    ]);

    await tester.tap(find.byKey(const Key('nav.settings')));
    await tester.pumpAndSettle();
    // Switch on the optimizer: it appears in rail order.
    await tester.ensureVisible(
      find.byKey(const Key('settings.tabs.optimizer')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings.tabs.optimizer')));
    await tester.pumpAndSettle();
    expect(shownRail(), [
      'nav.project',
      'nav.schematic',
      'nav.optimizer',
      'nav.plot',
      'nav.settings',
    ]);
    expect(store.saved.last, {
      AppTab.project,
      AppTab.schematic,
      AppTab.optimizer,
      AppTab.plot,
    });

    // Every page off: only the settings stay.
    for (final t in [
      AppTab.project,
      AppTab.schematic,
      AppTab.optimizer,
      AppTab.plot,
    ]) {
      await tester.ensureVisible(find.byKey(Key('settings.tabs.${t.name}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('settings.tabs.${t.name}')));
      await tester.pumpAndSettle();
    }
    expect(shownRail(), ['nav.settings']);
    expect(store.saved.last, isEmpty);
    expect(find.byKey(const Key('settings.tabs.reset')), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('settings.tabs.reset')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings.tabs.reset')));
    await tester.pumpAndSettle();
    expect(shownRail(), [
      'nav.project',
      'nav.schematic',
      'nav.plot',
      'nav.settings',
    ]);
    expect(store.saved.last, defaultVisibleTabs);
  }, variant: desktop);

  testWidgets('measurement chain is off by default and follows the buck page', (
    tester,
  ) async {
    expect(defaultVisibleTabs.contains(AppTab.measurement), isFalse);
    await pumpShell(tester, tabs: const {AppTab.buck});
    await tester.tap(find.byKey(const Key('nav.settings')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const Key('settings.tabs.measurement')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings.tabs.measurement')));
    await tester.pumpAndSettle();
    expect(shownRail(), ['nav.buck', 'nav.measurement', 'nav.settings']);
    await tester.tap(find.byKey(const Key('nav.measurement')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('measurement.page')), findsOneWidget);
  }, variant: desktop);

  testWidgets(
    'a release build hides the demo page, also a stored choice of it',
    (tester) async {
      await pumpShell(
        tester,
        tabs: {AppTab.project, AppTab.plot, AppTab.buck},
        developerPages: false,
      );
      expect(shownRail(), ['nav.project', 'nav.plot', 'nav.settings']);
      await tester.tap(find.byKey(const Key('nav.settings')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('settings.tabs.plot')), findsOneWidget);
      expect(find.byKey(const Key('settings.tabs.buck')), findsNothing);
      // The plot source list has no demo signal.
      await tester.tap(find.byKey(const Key('nav.plot')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('plot.source')));
      await tester.pumpAndSettle();
      expect(find.text('Sweep (letzter Lauf)'), findsWidgets);
      expect(find.text('Demo-Signal (100 000 Abtastwerte)'), findsNothing);
    },
  );

  testWidgets('debug and profile builds offer the demo page and signal', (
    tester,
  ) async {
    await pumpShell(tester, tabs: {AppTab.project, AppTab.plot, AppTab.buck});
    expect(shownRail(), [
      'nav.project',
      'nav.plot',
      'nav.buck',
      'nav.settings',
    ]);
    await tester.tap(find.byKey(const Key('nav.plot')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('plot.source')));
    await tester.pumpAndSettle();
    expect(find.text('Demo-Signal (100 000 Abtastwerte)'), findsWidgets);
  });

  testWidgets('without any page the shell opens the settings', (tester) async {
    await pumpShell(tester, tabs: const {});
    expect(shownRail(), ['nav.settings']);
    expect(find.byKey(const Key('settings.tabs.reset')), findsOneWidget);
  }, variant: desktop);

  testWidgets('first visible page is shown at start', (tester) async {
    await pumpShell(tester, tabs: const {AppTab.plot, AppTab.buck});
    expect(shownRail(), ['nav.plot', 'nav.buck', 'nav.settings']);
    final rail = tester.widget<NavigationRail>(find.byType(NavigationRail));
    expect(rail.selectedIndex, 0);
  }, variant: desktop);

  testWidgets('phone: bottom bar holds the visible pages, More the settings', (
    tester,
  ) async {
    await pumpShell(tester, size: const Size(412, 915));
    Finder inBar(String k) => find.descendant(
      of: find.byKey(const Key('nav.bar')),
      matching: find.byKey(Key(k)),
    );
    for (final k in ['nav.project', 'nav.schematic', 'nav.plot', 'nav.more']) {
      expect(inBar(k), findsOneWidget, reason: k);
    }
    expect(inBar('nav.field'), findsNothing);
    // No AI configured: no assistant destination.
    expect(inBar('nav.assistant'), findsNothing);

    await tester.tap(find.byKey(const Key('nav.more')));
    await tester.pumpAndSettle();
    final sheet = find.byKey(const Key('nav.moreSheet'));
    expect(
      find.descendant(
        of: sheet,
        matching: find.byKey(const Key('nav.settings')),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheet, matching: find.byKey(const Key('nav.buck'))),
      findsNothing,
    );
  });
}

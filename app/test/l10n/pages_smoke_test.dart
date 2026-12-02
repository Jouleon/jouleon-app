// Smoke test of the main pages in German and English at a desktop window (1280x800) and a small
// one (640x360). English texts are often shorter and German ones longer, so a page that fits in
// one language can overflow in the other. Every page is opened through the real shell and must
// build and lay out without a framework error (V23-VER-01). Needs the native library, see
// test/support/rust_library.dart.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:jouleon/src/app.dart';
import 'package:jouleon/src/features/mcp/mcp_controller.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/settings/language_settings.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:material_ui/material_ui.dart';

import '../settings/mcp_settings_test.dart'
    show FakeMcpBackend, FakeMcpSettingsStore;
import '../support/layout.dart';
import '../support/rust_library.dart';
import 'language_switch_test.dart' show FakeLanguageStore;

/// The MCP card of the settings page is a desktop feature; `flutter test` defaults to Android.
final desktop = TargetPlatformVariant.only(TargetPlatform.linux);

String example(String name) =>
    File('../examples/projects/$name.jouleon').readAsStringSync();

/// Navigation rail keys of the pages, in the order of the rail.
const railPages = <String, String>{
  'project': 'nav.project',
  'field 2D': 'nav.field',
  'schematic': 'nav.schematic',
  'magnetics': 'nav.magnetics',
  'load profile': 'nav.mission',
  'optimizer': 'nav.optimizer',
  'plot': 'nav.plot',
  'buck demo': 'nav.buck',
  'settings': 'nav.settings',
};

const windowSizes = <String, Size>{
  'desktop 1280x800': Size(1280, 800),
  'small 640x360': Size(640, 360),
};

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  for (final size in windowSizes.entries) {
    for (final lang in ['de', 'en']) {
      testWidgets('main pages build without overflow: $lang, ${size.key}', (
        tester,
      ) async {
        setWindowSize(tester, size.value);
        tester.platformDispatcher.localesTestValue = [Locale(lang)];
        final l = lookupAppLocalizations(Locale(lang));
        final container = ProviderContainer(
          overrides: [
            mcpBackendProvider.overrideWithValue(FakeMcpBackend()),
            mcpSettingsStoreProvider.overrideWithValue(FakeMcpSettingsStore()),
            languageStoreProvider.overrideWithValue(FakeLanguageStore()),
          ],
        );
        addTearDown(container.dispose);
        container
            .read(projectProvider.notifier)
            .openExample(example('buck-drive-cycle'));

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const JouleonApp(),
          ),
        );
        await tester.pumpAndSettle();
        final where = '$lang ${size.key}';
        final unreachable = <String>[];
        // The shell shows the language of the test: the first rail label is the project's.
        expect(find.text(l.navProject), findsWidgets, reason: where);
        expectNoFrameworkError(tester, reason: 'start: $where');

        for (final page in railPages.entries) {
          final key = Key(page.value);
          if (find.byKey(key).evaluate().isEmpty) {
            // Phone-sized windows show only the bottom bar; the study pages are not offered there.
            continue;
          }
          if (!isOnScreen(tester, find.byKey(key))) {
            // The rail clips destinations that do not fit the height; see the skipped test below.
            unreachable.add(page.key);
            continue;
          }
          await tester.tap(find.byKey(key));
          await tester.pumpAndSettle();
          expectNoFrameworkError(tester, reason: '${page.key}: $where');

          if (page.key == 'project') {
            // Below the desktop width input and results are tabs; the results tab is the one that
            // lays out the loss balance and the charts.
            final results = find.widgetWithText(Tab, l.projectTabResults);
            if (results.evaluate().isNotEmpty) {
              await tester.tap(results);
              await tester.pumpAndSettle();
              expectNoFrameworkError(tester, reason: 'results tab: $where');
            }
          }
        }

        // The help page is pushed on top of the shell; it is checked last.
        await tester.tap(find.byKey(const Key('help.open')).first);
        await tester.pumpAndSettle();
        expectNoFrameworkError(tester, reason: 'help: $where');

        if (size.key.startsWith('desktop')) {
          expect(unreachable, isEmpty, reason: where);
        }
      }, variant: desktop);
    }
  }

  // Known bug (V23-VER-01 finding, to be filed as a fix task): at 640x360 the navigation rail
  // has no room for all nine destinations, so the lowest ones are clipped and cannot be tapped.
  // The smoke test above skips them at that size; this test documents the requirement.
  testWidgets(
    'bug: every rail destination is on screen at 640x360',
    skip: true, // bug: rail clips destinations below 360 px height (V23-VER-01 finding, fix in V23-APP-05 #240)
    (tester) async {
      setWindowSize(tester, const Size(640, 360));
      tester.platformDispatcher.localesTestValue = const [Locale('de')];
      final container = ProviderContainer(
        overrides: [
          mcpBackendProvider.overrideWithValue(FakeMcpBackend()),
          mcpSettingsStoreProvider.overrideWithValue(FakeMcpSettingsStore()),
          languageStoreProvider.overrideWithValue(FakeLanguageStore()),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const JouleonApp(),
        ),
      );
      await tester.pumpAndSettle();
      for (final key in railPages.values) {
        final finder = find.byKey(Key(key));
        if (finder.evaluate().isEmpty) continue;
        expect(isOnScreen(tester, finder), isTrue, reason: key);
      }
    },
    variant: desktop,
  );
}

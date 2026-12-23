// Every view opens from the "+" menu and builds without overflow in German and English, at a
// desktop and at a phone-sized window (V23-VER-01). Needs the native library, see
// test/support/rust_library.dart.
import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/shell/app_view.dart';
import 'package:material_ui/material_ui.dart';

import '../shell/shell_support.dart';
import '../support/layout.dart';
import '../support/rust_library.dart';

/// The MCP card of the settings page is a desktop feature; `flutter test` defaults to Android.
final desktop = TargetPlatformVariant.only(TargetPlatform.linux);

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
      testWidgets('all views build without overflow: $lang, ${size.key}', (
        tester,
      ) async {
        final where = '$lang ${size.key}';
        final l = lookupAppLocalizations(Locale(lang));
        final app = ShellApp(tester);
        await app.pump(size: size.value, language: lang);
        expectNoFrameworkError(tester, reason: 'start: $where');
        await app.waitForResult(() async {
          app.container.read(projectProvider.notifier)
            ..openExample(
              File('assets/examples/buck-drive-cycle.jouleon')
                  .readAsStringSync(),
            )
            ..calculate();
        });
        expectNoFrameworkError(tester, reason: 'result card: $where');

        for (final v in AppView.values) {
          // One column at a time in the small window: the menu is in both.
          final menu = find.byKey(const Key('view.menu')).hitTestable();
          await tester.tap(menu);
          await tester.pumpAndSettle();
          final item = find.byKey(Key('view.menu.${v.name}'));
          await tester.ensureVisible(item);
          await tester.pumpAndSettle();
          expect(isOnScreen(tester, item), isTrue, reason: '${v.name}: $where');
          expect(
            find.descendant(of: item, matching: find.text(appViewLabel(l, v))),
            findsOneWidget,
            reason: '${v.name}: $where',
          );
          await tester.tap(item);
          await tester.pumpAndSettle();
          expect(app.tabs.active, v);
          expectNoFrameworkError(tester, reason: '${v.name}: $where');
        }
      }, variant: desktop);
    }
  }
}

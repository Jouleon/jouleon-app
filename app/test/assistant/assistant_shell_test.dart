// The app with the assistant off (default): the panel opens from the rail with the hint and
// leads to the settings; nothing is loaded. Needs the native library, see
// test/support/rust_library.dart (the project workspace calls Rust).
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/app.dart';
import 'package:jouleon/src/features/assistant/assistant_service.dart';
import 'package:jouleon/src/features/assistant/assistant_settings.dart';
import 'package:jouleon/src/features/mcp/mcp_controller.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:material_ui/material_ui.dart';

import '../settings/mcp_settings_test.dart' show FakeMcpSettingsStore;
import '../support/rust_library.dart';
import 'fakes.dart';

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  testWidgets('assistant off: panel shows the hint and opens the settings', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1800, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final service = FakeAssistantService();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          assistantServiceProvider.overrideWithValue(service),
          assistantSettingsStoreProvider.overrideWithValue(FakeSettingsStore()),
          mcpSettingsStoreProvider.overrideWithValue(FakeMcpSettingsStore()),
        ],
        child: const JouleonApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('assistant.panel')), findsNothing);

    await tester.tap(find.byKey(const Key('assistant.toggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('assistant.offHint')), findsOneWidget);
    expect(service.connected, isEmpty);

    await tester.tap(find.byKey(const Key('assistant.openSettings')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('assistant.mode')), findsOneWidget);
    expect(find.byKey(const Key('library.import')), findsOneWidget);

    // Ctrl+Shift+A hides the panel.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('assistant.panel')), findsNothing);
  });
}

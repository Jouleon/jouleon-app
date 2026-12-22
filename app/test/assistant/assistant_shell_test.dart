// The app with the assistant off (default): the panel opens from the rail with the hint and
// leads to the settings; nothing is loaded. With a (fake) backend on: the open project is
// passed to the session and kept up to date (V1-APP-01). Needs the native library, see
// test/support/rust_library.dart (the project workspace calls Rust).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/app.dart';
import 'package:jouleon/src/features/assistant/assistant_controller.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/assistant/assistant_service.dart';
import 'package:jouleon/src/features/assistant/assistant_settings.dart';
import 'package:jouleon/src/features/mcp/mcp_controller.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:material_ui/material_ui.dart';

import '../settings/mcp_settings_test.dart' show FakeMcpSettingsStore;
import '../support/layout.dart';
import '../support/rust_library.dart';
import 'fakes.dart';

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  testWidgets(
    'assistant off: no toggle and no panel until an AI is configured',
    (tester) async {
      tester.view.physicalSize = const Size(1800, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final service = FakeAssistantService();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            classicLayout,
            assistantServiceProvider.overrideWithValue(service),
            assistantSettingsStoreProvider.overrideWithValue(
              FakeSettingsStore(),
            ),
            mcpSettingsStoreProvider.overrideWithValue(FakeMcpSettingsStore()),
          ],
          child: const JouleonApp(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('assistant.panel')), findsNothing);
      expect(find.byKey(const Key('assistant.toggle')), findsNothing);

      Future<void> ctrlShiftA() async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
      }

      // Ctrl+Shift+A does nothing without an AI.
      await ctrlShiftA();
      expect(find.byKey(const Key('assistant.panel')), findsNothing);
      expect(service.connected, isEmpty);

      // Configuring a local model offers the assistant.
      final c = ProviderScope.containerOf(
        tester.element(find.byType(HomeShell)),
      );
      c
          .read(assistantProvider.notifier)
          .updateSettings(
            const AssistantSettings(
              mode: AssistantMode.local,
              modelPath: '/models/m.gguf',
            ),
          );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('assistant.toggle')), findsOneWidget);
      await ctrlShiftA();
      expect(find.byKey(const Key('assistant.panel')), findsOneWidget);

      // Switching the AI off again hides the toggle and the open panel.
      c
          .read(assistantProvider.notifier)
          .updateSettings(const AssistantSettings());
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('assistant.toggle')), findsNothing);
      expect(find.byKey(const Key('assistant.panel')), findsNothing);
    },
  );

  testWidgets('the assistant gets the open project and its changes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1800, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final service = FakeAssistantService();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          classicLayout,
          assistantServiceProvider.overrideWithValue(service),
          assistantSettingsStoreProvider.overrideWithValue(
            FakeSettingsStore(
              const AssistantSettings(
                mode: AssistantMode.local,
                modelPath: '/models/m.gguf',
              ),
            ),
          ),
          mcpSettingsStoreProvider.overrideWithValue(FakeMcpSettingsStore()),
        ],
        child: const JouleonApp(),
      ),
    );
    await tester.pumpAndSettle();
    final c = ProviderScope.containerOf(tester.element(find.byType(HomeShell)));
    await c.read(assistantProvider.notifier).restored;
    await tester.tap(find.byKey(const Key('assistant.toggle')));
    await tester.pumpAndSettle();
    final conn = service.connection;
    // On connect: the project as it would be saved.
    expect(conn.projects, hasLength(1));
    final project = c.read(projectProvider);
    expect(conn.projects.single, c.read(projectProvider.notifier).toJson());
    expect(
      find.text('Kennt das geöffnete Projekt „${project.project.name}“'),
      findsOneWidget,
    );

    // An edit reaches the session at once (unsaved changes included).
    await tester.enterText(find.byKey(const Key('project.name')), 'Mein Buck');
    await tester.pumpAndSettle();
    expect(conn.projects, hasLength(2));
    expect(jsonDecode(conn.projects.last!)['name'], 'Mein Buck');
    expect(
      find.text('Kennt das geöffnete Projekt „Mein Buck“'),
      findsOneWidget,
    );

    // A project with an embedded component is passed with its components section.
    c
        .read(projectProvider.notifier)
        .open(
          File('assets/examples/user-component.jouleon').readAsStringSync(),
          '/p/user-component.jouleon',
        );
    await tester.pumpAndSettle();
    expect(jsonDecode(conn.projects.last!)['components'], isNotNull);

    // Sending does not pass the unchanged project again; the message goes out.
    final before = conn.projects.length;
    await tester.enterText(
      find.byKey(const Key('assistant.input')),
      'Verluste dieses Projekts?',
    );
    await tester.tap(find.byKey(const Key('assistant.send')));
    // A running turn animates; pump instead of settling.
    await tester.pump();
    await tester.pump();
    expect(conn.sent, ['Verluste dieses Projekts?']);
    expect(conn.projects, hasLength(before));
    conn.push(ev(AssistantEventKind.answer, text: 'ok'));
    await tester.pumpAndSettle();
  });
}

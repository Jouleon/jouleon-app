// The assistant in the app shell: Ctrl+Shift+A, switching the AI on and off, and the open
// project, which is passed to the session and kept up to date (V1-APP-01). Needs the native
// library, see test/support/rust_library.dart (the project workspace calls Rust).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/assistant/assistant_controller.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/assistant/assistant_settings.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/shell/app_view.dart';
import 'package:material_ui/material_ui.dart';

import '../shell/shell_support.dart';
import '../support/rust_library.dart';
import 'fakes.dart';

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  testWidgets('Ctrl+Shift+A goes to the input line; the AI is an extra', (
    tester,
  ) async {
    final app = ShellApp(tester);
    await app.pump();
    bool inputHasFocus() => tester
        .widget<TextField>(find.byKey(const Key('assistant.input')))
        .focusNode!
        .hasFocus;
    await app.openByMenu(AppView.project);
    await app.tap('project.name');
    expect(inputHasFocus(), isFalse);
    await app.shortcut(LogicalKeyboardKey.keyA, shift: true);
    expect(inputHasFocus(), isTrue);
    expect(find.byKey(const Key('conversation.off')), findsOneWidget);

    // Configuring a local model offers the assistant, without loading it.
    final settings = app.container.read(assistantProvider.notifier);
    settings.updateSettings(localAssistant);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('conversation.off')), findsNothing);
    expect(app.assistant.connected, isEmpty);

    // Switching the AI off again leaves the commands.
    settings.updateSettings(const AssistantSettings());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('conversation.off')), findsOneWidget);
  });

  testWidgets('the assistant gets the open project and its changes', (
    tester,
  ) async {
    final app = ShellApp(tester);
    await app.pump(assistantOn: true);
    final c = app.container;
    await app.openByMenu(AppView.project);
    final conn = app.assistant.connection;
    await app.type('Hallo');
    await tester.pump();
    conn.push(ev(AssistantEventKind.answer, text: 'ok'));
    await tester.pumpAndSettle();
    // On connect: the project as it would be saved.
    expect(conn.projects, hasLength(1));
    expect(conn.projects.single, c.read(projectProvider.notifier).toJson());

    // An edit reaches the session at once (unsaved changes included).
    await tester.enterText(find.byKey(const Key('project.name')), 'Mein Buck');
    await tester.pumpAndSettle();
    expect(conn.projects, hasLength(2));
    expect(jsonDecode(conn.projects.last!)['name'], 'Mein Buck');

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
    expect(conn.sent, ['Hallo', 'Verluste dieses Projekts?']);
    expect(conn.projects, hasLength(before));
    conn.push(ev(AssistantEventKind.answer, text: 'ok'));
    await tester.pumpAndSettle();
  });
}

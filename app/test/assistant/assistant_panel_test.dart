// The assistant in the conversation with a fake backend: off state, streaming, tool-call trace,
// highlighted unverified numbers, cancel, new conversation, badges, connect errors. Needs the
// native library, see test/support/rust_library.dart (the app shell calls Rust).
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:jouleon/src/features/assistant/assistant_controller.dart';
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

  Future<ShellApp> pumpChat(
    WidgetTester tester, {
    required FakeAssistantService service,
    AssistantSettings? stored,
    String language = 'de',
  }) async {
    final app = ShellApp(tester)..assistant = service;
    await app.pump(settings: stored, language: language);
    await app.container.read(assistantProvider.notifier).restored;
    await tester.pumpAndSettle();
    return app;
  }

  /// Sends [text]; the backend is connected with the first message.
  Future<void> ask(WidgetTester tester, String text) async {
    await tester.enterText(find.byKey(const Key('assistant.input')), text);
    await tester.tap(find.byKey(const Key('assistant.send')));
    // A running turn animates; pump instead of settling.
    await tester.pump();
    await tester.pump();
  }

  testWidgets('off: hint and commands only, nothing is loaded', (tester) async {
    final service = FakeAssistantService();
    final app = await pumpChat(tester, service: service);

    expect(find.byKey(const Key('conversation.off')), findsOneWidget);
    expect(find.byKey(const Key('assistant.badge.local')), findsNothing);
    expect(find.byKey(const Key('assistant.example.b6-losses')), findsNothing);
    await ask(tester, 'Verluste?');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('input.notACommand')), findsOneWidget);
    expect(service.connected, isEmpty, reason: 'no backend while off');

    await app.tap('conversation.setup');
    expect(app.tabs.active, AppView.settings);
  });

  testWidgets('streams the answer, shows the tool trace and marks unverified '
      'numbers', (tester) async {
    final service = FakeAssistantService();
    final conn = service.connection;
    await pumpChat(tester, service: service, stored: localAssistant);
    expect(service.connected, isEmpty, reason: 'connects on first use');

    // Example chips of the assistant's language (German by default).
    expect(
      find.byKey(const Key('assistant.example.b6-losses')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('assistant.example.buck-losses')),
      findsNothing,
    );

    await ask(tester, 'Verluste?');
    expect(service.connected.single.modelPath, '/models/m.gguf');
    expect(find.byKey(const Key('assistant.badge.local')), findsOneWidget);
    expect(find.text('lokal'), findsOneWidget);
    expect(conn.sent, ['Verluste?']);
    expect(find.byKey(const Key('assistant.cancel')), findsOneWidget);
    expect(find.byKey(const Key('assistant.send')), findsNothing);

    conn.push(
      ev(
        AssistantEventKind.toolCallStarted,
        id: 'c1',
        name: 'buck_losses',
        json: '{\n  "v_in": 48\n}',
      ),
    );
    await tester.pump();
    expect(find.textContaining('buck_losses'), findsOneWidget);
    conn.push(
      ev(
        AssistantEventKind.toolCallFinished,
        id: 'c1',
        name: 'buck_losses',
        json: '{\n  "total_w": 7.5\n}',
      ),
    );
    conn.push(ev(AssistantEventKind.token, text: 'Gesamt: '));
    await tester.pump();
    expect(find.textContaining('Gesamt:'), findsOneWidget);
    conn.push(ev(AssistantEventKind.token, text: '7.5 W'));
    await tester.pump();
    expect(find.textContaining('Gesamt: 7.5 W'), findsOneWidget);

    // A retry discards the streamed text (invented tool result); streaming starts again.
    conn.push(
      ev(AssistantEventKind.retry, text: 'tool result without a tool call'),
    );
    await tester.pump();
    expect(find.textContaining('Gesamt: 7.5 W'), findsNothing);
    conn.push(ev(AssistantEventKind.token, text: 'Gesamt: 7.5 W'));
    await tester.pump();
    expect(find.textContaining('Gesamt: 7.5 W'), findsOneWidget);

    // Final answer: "µ" before the number checks UTF-16 indices as Dart uses them.
    const answer = 'Gesamt: 7.5 W, µ-Anteil 99 W.';
    final start = answer.indexOf('99 W');
    conn.push(
      ev(
        AssistantEventKind.answer,
        text: answer,
        unverified: [
          UnverifiedNumberDto(
            text: '99 W',
            value: 99,
            start: start,
            end: start + 4,
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    final mark = find.byKey(const Key('assistant.unverified.0.0'));
    expect(mark, findsOneWidget);
    expect(
      find.descendant(of: mark, matching: find.text('99 W')),
      findsOneWidget,
    );
    final tooltip = tester.widget<Tooltip>(
      find.ancestor(of: mark, matching: find.byType(Tooltip)).first,
    );
    expect(tooltip.message, 'nicht durch ein Werkzeug belegt');
    expect(
      find.byKey(const Key('assistant.unverifiedSummary.0')),
      findsOneWidget,
    );
    // 7.5 W is backed by the tool result: not marked.
    expect(find.byKey(const Key('assistant.unverified.0.1')), findsNothing);
    expect(find.byKey(const Key('assistant.send')), findsOneWidget);

    // The trace is collapsed; expanding shows arguments and result.
    expect(find.byKey(const Key('assistant.trace.0.0.args')), findsNothing);
    await tester.tap(find.byKey(const Key('assistant.trace.0')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('assistant.trace.0.0.args')), findsOneWidget);
    expect(find.textContaining('"v_in": 48'), findsOneWidget);
    expect(find.textContaining('"total_w": 7.5'), findsOneWidget);
  });

  testWidgets('a finished answer is selectable and copied by its button', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final service = FakeAssistantService();
    final conn = service.connection;
    await pumpChat(tester, service: service, stored: localAssistant);
    await ask(tester, 'L?');
    conn.push(ev(AssistantEventKind.token, text: 'L = 11'));
    await tester.pump();
    // No copy button while the answer streams.
    expect(find.byKey(const Key('assistant.copy.0')), findsNothing);
    const answer = 'L = 11,25 µH (lc_from_parameters).';
    conn.push(ev(AssistantEventKind.answer, text: answer));
    await tester.pumpAndSettle();
    expect(
      find.ancestor(
        of: find.byKey(const Key('assistant.answer.0')),
        matching: find.byType(SelectionArea),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('assistant.copy.0')));
    await tester.pump();
    expect(copied, answer);
    expect(find.text('Antwort in die Zwischenablage kopiert.'), findsOneWidget);
  });

  testWidgets('cancel ends the turn; a new conversation empties the backend', (
    tester,
  ) async {
    final service = FakeAssistantService();
    final conn = service.connection;
    final app = await pumpChat(
      tester,
      service: service,
      stored: localAssistant,
    );
    final c = app.container;

    await app.tapOnly('assistant.example.b6-losses');
    await tester.pump();
    await tester.pump();
    expect(conn.sent.single, contains('B6'));
    await tester.tap(find.byKey(const Key('assistant.cancel')));
    expect(conn.cancels, 1);
    conn.push(ev(AssistantEventKind.cancelled));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('assistant.cancelled.0')), findsOneWidget);
    expect(c.read(assistantProvider).busy, isFalse);

    await ask(tester, 'x');
    conn.push(
      ev(AssistantEventKind.error, text: 'no answer after 8 model turns'),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('no answer after 8'), findsOneWidget);

    await app.tap('conversation.new');
    expect(conn.resets, 1);
    expect(c.read(assistantProvider).turns, isEmpty);
    expect(app.entries, isEmpty);
  });

  testWidgets('cloud badge and English texts', (tester) async {
    final service = FakeAssistantService(
      connection: FakeConnection(isLocal: false, backendName: 'cloud: x'),
    );
    await pumpChat(
      tester,
      service: service,
      stored: const AssistantSettings(
        mode: AssistantMode.cloud,
        cloudConsent: true,
        apiKey: 'k',
      ),
      language: 'en',
    );
    expect(find.text('Examples'), findsOneWidget);
    expect(
      find.byKey(const Key('assistant.example.buck-losses')),
      findsOneWidget,
    );
    await ask(tester, 'Losses?');
    service.connection.push(ev(AssistantEventKind.answer, text: 'ok'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('assistant.badge.cloud')), findsOneWidget);
    expect(find.text('Cloud'), findsOneWidget);
    expect(service.connected.single.cloudAllowed, isTrue);
  });

  testWidgets('a failed start is shown with retry', (tester) async {
    final service = FakeAssistantService(
      failWith: 'model could not be loaded: file not found: /models/m.gguf',
    );
    await pumpChat(tester, service: service, stored: localAssistant);
    await ask(tester, 'Verluste?');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('assistant.connectError')), findsOneWidget);
    // Above the input line and as the end of the turn.
    expect(find.textContaining('file not found'), findsNWidgets(2));

    service.failWith = null;
    await tester.tap(find.byKey(const Key('assistant.retry')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('assistant.connectError')), findsNothing);
    expect(find.byKey(const Key('assistant.badge.local')), findsOneWidget);
    expect(service.connected, hasLength(2));
  });

  testWidgets('shows loading while the model loads', (tester) async {
    final service = FakeAssistantService()..gate = Completer();
    await pumpChat(tester, service: service, stored: localAssistant);
    await ask(tester, 'Verluste?');
    expect(find.byKey(const Key('assistant.connecting')), findsOneWidget);
    service.gate!.complete();
    await tester.pump();
    await tester.pump();
    service.connection.push(ev(AssistantEventKind.answer, text: 'ok'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('assistant.connecting')), findsNothing);
  });

  testWidgets('a bridge error ends the turn; clearing while running stops it', (
    tester,
  ) async {
    final service = FakeAssistantService();
    final conn = service.connection;
    final app = await pumpChat(
      tester,
      service: service,
      stored: localAssistant,
    );
    final c = app.container;
    final ctl = c.read(assistantProvider.notifier);

    final first = ctl.send('a');
    await tester.pump();
    conn.controller!.addError('bridge failed');
    await first;
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('assistant.error.0')), findsOneWidget);
    expect(c.read(assistantProvider).busy, isFalse);

    final second = ctl.send('b');
    await tester.pump();
    expect(c.read(assistantProvider).busy, isTrue);
    await ctl.clear();
    await second; // completes although Rust never sent a final event
    expect(c.read(assistantProvider).turns, isEmpty);
    expect(conn.cancels, 1);
    // A late event of the cleared reply is ignored.
    conn.controller!.add(ev(AssistantEventKind.token, text: 'late'));
    await tester.pumpAndSettle();
    expect(c.read(assistantProvider).turns, isEmpty);
  });

  testWidgets('English: tooltip of an unverified number', (tester) async {
    final service = FakeAssistantService();
    final conn = service.connection;
    final app = await pumpChat(
      tester,
      service: service,
      stored: localAssistant,
      language: 'en',
    );
    final first = app.container.read(assistantProvider.notifier).send('x');
    await tester.pump();
    conn.push(
      ev(
        AssistantEventKind.answer,
        text: 'Loss 99 W',
        unverified: const [
          UnverifiedNumberDto(text: '99 W', value: 99, start: 5, end: 9),
        ],
      ),
    );
    await first;
    await tester.pumpAndSettle();
    final tooltip = tester.widget<Tooltip>(
      find
          .ancestor(
            of: find.byKey(const Key('assistant.unverified.0.0')),
            matching: find.byType(Tooltip),
          )
          .first,
    );
    expect(tooltip.message, 'not backed by a tool result');
    expect(
      find.text('1 number is not backed by a tool result (marked).'),
      findsOneWidget,
    );
  });

  testWidgets('a change of the app language starts a new session (the model '
      'answers in the app language)', (tester) async {
    setActiveLanguageCode('de');
    final service = FakeAssistantService();
    final app = await pumpChat(
      tester,
      service: service,
      stored: localAssistant,
    );
    final c = app.container;
    final ctl = c.read(assistantProvider.notifier);
    final first = ctl.send('a');
    await tester.pump();
    service.connection.push(ev(AssistantEventKind.answer, text: 'ok'));
    await first;
    expect(service.connected.length, 1);
    expect(c.read(assistantProvider).turns.length, 1);

    setActiveLanguageCode('en');
    final second = ctl.send('b');
    await tester.pump();
    service.connection.push(ev(AssistantEventKind.answer, text: 'ok'));
    await second;
    expect(service.connected.length, 2);
    // The chat goes on: the new session is told what was said (since v3.4.0).
    expect(c.read(assistantProvider).turns.map((t) => t.user), ['a', 'b']);
    final past = service.connection.restored.single.single;
    expect((past.user, past.answer), ('a', 'ok'));
  });
}

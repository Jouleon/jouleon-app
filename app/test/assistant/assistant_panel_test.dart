// Widget tests of the assistant side panel with a fake backend (no Rust): off state, streaming,
// tool-call trace, highlighted unverified numbers, cancel, clear, badges, connect errors.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:jouleon/src/features/assistant/assistant_controller.dart';
import 'package:jouleon/src/features/assistant/assistant_panel.dart';
import 'package:jouleon/src/features/assistant/assistant_service.dart';
import 'package:jouleon/src/features/assistant/assistant_settings.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:material_ui/material_ui.dart';

import '../support/l10n.dart';
import 'fakes.dart';

void main() {
  Future<ProviderContainer> pumpPanel(
    WidgetTester tester, {
    required FakeAssistantService service,
    AssistantSettings? stored,
    VoidCallback? onOpenSettings,
    bool settle = true,
    Locale locale = const Locale('de'),
  }) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = FakeSettingsStore(stored);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          assistantServiceProvider.overrideWithValue(service),
          assistantProjectProvider.overrideWithValue(null),
          assistantSettingsStoreProvider.overrideWithValue(store),
        ],
        child: l10nApp(
          locale: locale,
          home: Scaffold(
            body: Row(
              children: [
                const Expanded(child: SizedBox()),
                AssistantPanel(onOpenSettings: onOpenSettings),
              ],
            ),
          ),
        ),
      ),
    );
    final c = ProviderScope.containerOf(
      tester.element(find.byType(AssistantPanel)),
    );
    await c.read(assistantProvider.notifier).restored;
    c.read(assistantProvider.notifier).setPanelOpen(true);
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
    }
    return c;
  }

  const local = AssistantSettings(
    mode: AssistantMode.local,
    modelPath: '/models/m.gguf',
  );

  testWidgets('off: hint instead of the chat, nothing is loaded', (
    tester,
  ) async {
    final service = FakeAssistantService();
    var opened = 0;
    await pumpPanel(tester, service: service, onOpenSettings: () => opened++);

    expect(find.byKey(const Key('assistant.offHint')), findsOneWidget);
    expect(find.byKey(const Key('assistant.input')), findsNothing);
    expect(find.byKey(const Key('assistant.badge.local')), findsNothing);
    expect(service.connected, isEmpty, reason: 'no backend while off');

    await tester.tap(find.byKey(const Key('assistant.openSettings')));
    expect(opened, 1);
  });

  testWidgets('streams the answer, shows the tool trace and marks unverified '
      'numbers', (tester) async {
    final service = FakeAssistantService();
    final conn = service.connection;
    await pumpPanel(tester, service: service, stored: local);

    expect(service.connected.single.modelPath, '/models/m.gguf');
    expect(find.byKey(const Key('assistant.badge.local')), findsOneWidget);
    expect(find.text('lokal'), findsOneWidget);

    // Example chips of the assistant's language (German by default).
    expect(
      find.byKey(const Key('assistant.example.b6-losses')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('assistant.example.buck-losses')),
      findsNothing,
    );

    await tester.enterText(
      find.byKey(const Key('assistant.input')),
      'Verluste?',
    );
    await tester.tap(find.byKey(const Key('assistant.send')));
    await tester.pump();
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
    await pumpPanel(tester, service: service, stored: local);
    await tester.enterText(find.byKey(const Key('assistant.input')), 'L?');
    await tester.tap(find.byKey(const Key('assistant.send')));
    await tester.pump();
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

  testWidgets('cancel ends the turn; clear empties the chat and the backend', (
    tester,
  ) async {
    final service = FakeAssistantService();
    final conn = service.connection;
    final c = await pumpPanel(tester, service: service, stored: local);

    await tester.tap(find.byKey(const Key('assistant.example.b6-losses')));
    await tester.pump();
    expect(conn.sent.single, contains('B6'));
    await tester.tap(find.byKey(const Key('assistant.cancel')));
    expect(conn.cancels, 1);
    conn.push(ev(AssistantEventKind.cancelled));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('assistant.cancelled.0')), findsOneWidget);
    expect(c.read(assistantProvider).busy, isFalse);

    await tester.enterText(find.byKey(const Key('assistant.input')), 'x');
    await tester.tap(find.byKey(const Key('assistant.send')));
    await tester.pump();
    conn.push(
      ev(AssistantEventKind.error, text: 'no answer after 8 model turns'),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('no answer after 8'), findsOneWidget);

    await tester.tap(find.byKey(const Key('assistant.clear')));
    await tester.pumpAndSettle();
    expect(conn.resets, 1);
    expect(c.read(assistantProvider).turns, isEmpty);
    expect(
      find.byKey(const Key('assistant.example.b6-losses')),
      findsOneWidget,
    );
  });

  testWidgets('cloud badge and English texts', (tester) async {
    final service = FakeAssistantService(
      connection: FakeConnection(isLocal: false, backendName: 'cloud: x'),
    );
    await pumpPanel(
      tester,
      service: service,
      stored: const AssistantSettings(
        mode: AssistantMode.cloud,
        cloudConsent: true,
        apiKey: 'k',
      ),
      locale: const Locale('en'),
    );
    expect(find.byKey(const Key('assistant.badge.cloud')), findsOneWidget);
    expect(find.text('Cloud'), findsOneWidget);
    expect(find.text('Assistant'), findsOneWidget);
    expect(find.text('Ask the assistant'), findsOneWidget);
    expect(find.text('Examples'), findsOneWidget);
    expect(
      find.byKey(const Key('assistant.example.buck-losses')),
      findsOneWidget,
    );
    expect(service.connected.single.cloudAllowed, isTrue);
  });

  testWidgets('a failed start is shown with retry', (tester) async {
    final service = FakeAssistantService(
      failWith: 'model could not be loaded: file not found: /models/m.gguf',
    );
    await pumpPanel(tester, service: service, stored: local);
    expect(find.byKey(const Key('assistant.connectError')), findsOneWidget);
    expect(find.textContaining('file not found'), findsOneWidget);

    service.failWith = null;
    await tester.tap(find.byKey(const Key('assistant.retry')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('assistant.connectError')), findsNothing);
    expect(find.byKey(const Key('assistant.badge.local')), findsOneWidget);
    expect(service.connected, hasLength(2));
  });

  testWidgets('shows loading while the model loads', (tester) async {
    final service = FakeAssistantService()..gate = Completer();
    // pumpAndSettle would wait for the spinner forever; one frame is enough.
    await pumpPanel(tester, service: service, stored: local, settle: false);
    expect(find.byKey(const Key('assistant.connecting')), findsOneWidget);
    service.gate!.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('assistant.connecting')), findsNothing);
  });

  testWidgets('a bridge error ends the turn; clearing while running stops it', (
    tester,
  ) async {
    final service = FakeAssistantService();
    final conn = service.connection;
    final c = await pumpPanel(tester, service: service, stored: local);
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

  testWidgets('English: tooltip of an unverified number and the project line', (
    tester,
  ) async {
    final service = FakeAssistantService();
    final conn = service.connection;
    final c = await pumpPanel(
      tester,
      service: service,
      stored: local,
      locale: const Locale('en'),
    );
    final first = c.read(assistantProvider.notifier).send('x');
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
    expect(find.text('Knows no project (invalid inputs)'), findsOneWidget);
  });

  testWidgets('a change of the app language starts a new session (the model '
      'answers in the app language)', (tester) async {
    setActiveLanguageCode('de');
    final service = FakeAssistantService();
    final c = await pumpPanel(tester, service: service, stored: local);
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

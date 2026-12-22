// Saved conversations (jouleon/jouleon#382): one per project, there again after a restart, in
// the sidebar and the settings, deleted for good. Needs the native library, see
// test/support/rust_library.dart.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/assistant/assistant_controller.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/shell/app_view.dart';
import 'package:jouleon/src/shell/conversation.dart';
import 'package:jouleon/src/shell/conversation_store.dart';
import 'package:material_ui/material_ui.dart';

import '../assistant/fakes.dart';
import '../support/layout.dart';
import '../support/rust_library.dart';
import 'shell_support.dart';

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  String example(String id) =>
      File('assets/examples/$id.jouleon').readAsStringSync();

  /// An app that knows the projects /p/a.jouleon and /p/b.jouleon, the last used first.
  ShellApp appWithFiles(WidgetTester tester, [FakeConversationStore? chats]) {
    final app = ShellApp(tester);
    app.files.files['/p/a.jouleon'] = example('buck-inductor');
    app.files.files['/p/b.jouleon'] = example('half-bridge');
    app.recent.paths = ['/p/a.jouleon', '/p/b.jouleon'];
    if (chats != null) app.chats = chats;
    return app;
  }

  Future<void> open(ShellApp app, String path) async {
    final recent = app.recent.paths.indexOf(path);
    await app.type('/open ${recent + 1}');
    await app.tester.pumpAndSettle();
    expect(app.container.read(projectProvider).path, path);
  }

  testWidgets('a conversation is there again after a restart', (tester) async {
    final first = appWithFiles(tester);
    await first.pump(assistantOn: true);
    await open(first, '/p/a.jouleon');
    await first.waitForResult(() => first.type('f_sw 400k'));
    await first.type('Und jetzt?');
    await tester.pump();
    first.assistant.connection
      ..push(
        ev(AssistantEventKind.toolCallStarted, id: '1', name: 'buck_losses'),
      )
      ..push(
        ev(
          AssistantEventKind.toolCallFinished,
          id: '1',
          name: 'buck_losses',
          json: '{"total_loss_w": 3.5}',
        ),
      )
      ..push(ev(AssistantEventKind.answer, text: 'Es sind 3,5 W.'));
    await tester.pumpAndSettle();
    final total = first.results.last.totalW;
    expect(first.chats.files, hasLength(1));
    // On this device only: the project file knows nothing of it.
    expect(first.files.files['/p/a.jouleon'], example('buck-inductor'));

    await tester.pumpWidget(const SizedBox());
    final app = appWithFiles(tester, first.chats);
    app.recent.paths = first.recent.paths;
    await app.pump(assistantOn: true);
    expect(app.saved, hasLength(1));
    await app.tap('sidebar.chat.0');
    expect(app.container.read(projectProvider).path, '/p/a.jouleon');
    expect(find.text('Es sind 3,5 W.', findRichText: true), findsOneWidget);
    expect(app.results.single.totalW, total);
    expect(app.results.single.stored, isTrue);
    // The numbers of then are not those of the results tab now, and there is nothing to undo.
    expect(find.byKey(const Key('result.show')), findsNothing);
    expect(find.byKey(const Key('change.undo')), findsNothing);
    expect(app.chats.files, hasLength(1));

    // The assistant knows what was said.
    await app.type('Weiter');
    await tester.pump();
    final past = app.assistant.connection.restored.last.single;
    expect(past.user, 'Und jetzt?');
    expect(past.answer, 'Es sind 3,5 W.');
    expect(past.toolResults.single, contains('3.5'));
    app.assistant.connection.push(ev(AssistantEventKind.answer, text: 'Ja.'));
    await tester.pumpAndSettle();
    expect(app.saved, hasLength(1));
    expectNoFrameworkError(tester);
  });

  testWidgets('each project has its own; "new" keeps the old one', (
    tester,
  ) async {
    final app = appWithFiles(tester);
    await app.pump();
    await open(app, '/p/a.jouleon');
    await app.waitForResult(() => app.type('f_sw 400k'));
    final a = app.saved.single;
    expect(a.project, '/p/a.jouleon');
    expect(a.title, '/open 1');

    await app.tap('conversation.new');
    expect(app.entries, isEmpty);
    expect(app.saved, hasLength(1));
    await app.type('/hilfe');
    await tester.pumpAndSettle();
    expect(app.saved, hasLength(2));
    expect(app.saved.first.title, '/hilfe');
    // Opened by a click: the other conversation comes with its project.
    await app.tap('sidebar.chat.1');
    expect(
      app.entries.whereType<CommandEntry>().map((c) => c.text),
      contains('f_sw 400k'),
    );
  });

  testWidgets('deleting one and all', (tester) async {
    final app = ShellApp(tester);
    for (var i = 0; i < 3; i++) {
      await app.chats.save(
        SavedConversation(
          id: '$i-abc',
          title: 'Gespräch $i',
          updated: DateTime(2026, 12, i + 1),
          entries: [
            {'type': 'command', 'text': 'f_sw ${i}00k'},
          ],
        ),
      );
    }
    await app.pump();
    expect(app.saved.map((c) => c.id), ['2-abc', '1-abc', '0-abc']);
    await app.tap('sidebar.chat.0');
    expect(app.entries, hasLength(1));
    await app.tap('chat.delete.2-abc');
    expect(app.chats.files, hasLength(3), reason: 'asks first');
    await app.tap('chat.delete.confirm');
    expect(app.chats.files.keys, unorderedEquals(['0-abc', '1-abc']));
    expect(app.entries, isEmpty, reason: 'it was the shown one');

    app.tabsCtl.open(AppView.settings);
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const Key('settings.chats.deleteAll')),
    );
    await app.tap('settings.chats.deleteAll');
    await app.tap('chat.delete.confirm');
    expect(app.saved, isEmpty);
    expect(app.chats.files, isEmpty);
    expect(find.byKey(const Key('sidebar.chat.0')), findsNothing);
    expectNoFrameworkError(tester);
  });

  testWidgets('answers of a local model do not go to the cloud', (
    tester,
  ) async {
    final app = ShellApp(tester);
    await app.pump(assistantOn: true);
    await app.type('Hallo');
    await tester.pump();
    app.assistant.connection.push(
      ev(AssistantEventKind.answer, text: 'Lokale Antwort'),
    );
    await tester.pumpAndSettle();
    final cloud = FakeConnection(isLocal: false, backendName: 'cloud: x');
    app.assistant.connection = cloud;
    final ctl = app.container.read(assistantProvider.notifier);
    ctl.updateSettings(
      app.container
          .read(assistantProvider)
          .settings
          .copyWith(modelPath: () => '/x'),
    );
    await tester.pumpAndSettle();
    expect(app.container.read(assistantProvider).turns, hasLength(1));
    await app.type('Weiter');
    await tester.pump();
    expect(cloud.sent, ['Weiter']);
    for (final turns in cloud.restored) {
      expect(turns.map((t) => t.answer), isNot(contains('Lokale Antwort')));
    }
  });

  test('stored form: unknown and open entries', () {
    var id = 0;
    final (turns, entries) = conversationFromJson([
      {'type': 'question', 'user': 'Hallo'},
      {'type': 'answer'},
      {'type': 'hologram', 'x': 1},
      'nonsense',
      {'type': 'change', 'phase': 'pending', 'changes': 3},
      {'type': 'result', 'name': 'P', 'phase': 'running', 'warnings': 'x'},
    ], () => ++id);
    expect(turns.single.user, 'Hallo');
    expect(entries.map((e) => e.runtimeType), [
      QuestionEntry,
      AnswerEntry,
      ChangeEntry,
      ResultEntry,
    ]);
    expect((entries[2] as ChangeEntry).phase, ChangePhase.discarded);
    expect((entries[3] as ResultEntry).phase, ResultPhase.replaced);
    expect(SavedConversation.fromJson({'version': 99}), isNull);
    // An id becomes a file name.
    expect(
      SavedConversation.fromJson({
        'version': 1,
        'id': '../x',
        'title': '',
        'updated': '',
        'entries': <Object?>[],
      }),
      isNull,
    );
  });

  test('the store writes, reads and deletes files', () async {
    final dir = await Directory.systemTemp.createTemp('jouleon-chats');
    addTearDown(() => dir.delete(recursive: true));
    final store = JsonConversationStore(Directory('${dir.path}/c'));
    expect(await store.load(), isEmpty);
    final c = SavedConversation(
      id: '1-ab',
      title: 'T',
      project: '/p/a.jouleon',
      updated: DateTime(2026, 12, 22),
      entries: const [
        {'type': 'answer'},
      ],
    );
    await store.save(c);
    await File('${dir.path}/c/broken.json').writeAsString('{');
    final back = (await store.load()).single;
    expect(jsonEncode(back.toJson()), jsonEncode(c.toJson()));
    await store.delete('1-ab');
    expect(await store.load(), isEmpty);
    expect(await File('${dir.path}/c/broken.json').exists(), isTrue);
  });
}

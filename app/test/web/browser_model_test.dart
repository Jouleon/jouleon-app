// The assistant of the web demo with a scripted model in place of WebLLM: offer, download with
// progress and cancel, the conversation through the Rust loop, delete. The real model is tried in
// the browser (docs/web-demo.md).
import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/app.dart';
import 'package:jouleon/src/features/assistant/assistant_controller.dart';
import 'package:jouleon/src/features/assistant/browser_model.dart';
import 'package:jouleon/src/rust/dart_calls.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/web/web_services.dart';
import 'package:jouleon/src/web/web_shell.dart';
import 'package:material_ui/material_ui.dart';

import '../support/rust_library.dart';

class FakeBrowserModel implements BrowserModel {
  FakeBrowserModel({this.problem, this.stored = false, List<String>? replies})
    : replies = replies ?? [];

  final BrowserModelProblem? problem;
  bool stored;

  /// Whether the browser has a part of the model from a download that did not end.
  bool part = false;

  /// What [chat] answers, in order.
  final List<String> replies;
  final prompts = <ChatPromptDto>[];

  /// If set, [chat] waits for it.
  Completer<void>? writing;
  int interrupts = 0;

  /// The running load and its progress callback; the test ends it.
  Completer<void>? loading;
  void Function(BrowserModelProgress)? onProgress;
  bool loaded = false;
  int loads = 0;
  int removed = 0;

  @override
  String get name => 'Test 2B';
  @override
  int get downloadBytes => 1440000000;
  @override
  int get tokenLimit => 6000;

  @override
  Future<BrowserModelCheck> check() async =>
      (problem: problem, stored: stored, files: stored || part);

  @override
  Future<void> load(void Function(BrowserModelProgress) onProgress) async {
    if (loaded) return;
    loads++;
    this.onProgress = onProgress;
    onProgress((fraction: 0, download: true));
    await (loading = Completer<void>()).future;
    loaded = true;
  }

  @override
  void cancelLoad() {
    if (loading case final l? when !l.isCompleted) {
      l.completeError(StateError('cancelled'));
    }
  }

  @override
  Future<ChatReplyDto> chat(ChatPromptDto prompt) async {
    prompts.add(prompt);
    await writing?.future;
    return ChatReplyDto(text: replies.removeAt(0), cancelled: false);
  }

  @override
  void interrupt() => interrupts++;

  @override
  Future<void> remove() async {
    removed++;
    if (!loaded) cancelLoad();
    stored = loaded = false;
  }
}

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  Finder key(String k) => find.byKey(Key(k));

  Future<ProviderContainer> pumpDemo(
    WidgetTester tester,
    FakeBrowserModel model,
  ) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [...webDemoOverrides(download: (_, _, _) {}, model: model)],
        child: const JouleonApp(home: WebDemoShell()),
      ),
    );
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(tester.element(find.byType(WebDemoShell)));
  }

  Future<void> send(WidgetTester tester, String text) async {
    await tester.enterText(key('assistant.input'), text);
    await tester.pumpAndSettle();
    await tester.tap(key('assistant.send'));
    await tester.pumpAndSettle();
  }

  /// Lets Rust work in real time until [done].
  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 250 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(done(), isTrue);
  }

  testWidgets('nothing is loaded before the visitor agrees', (tester) async {
    final model = FakeBrowserModel();
    final c = await pumpDemo(tester, model);
    expect(find.textContaining('(1,4 GB)'), findsOneWidget);
    expect(key('assistant.model.load'), findsOneWidget);
    expect(key('assistant.model.remove'), findsNothing);
    await send(tester, 'Wie warm wird der Schalter?');
    expect(find.textContaining('Das ist kein Befehl.'), findsOneWidget);
    expect(key('assistant.model.ask'), findsOneWidget);
    expect(key('assistant.model.load'), findsNothing);
    expect(model.loads, 0);
    expect(c.read(assistantProvider).enabled, isFalse);
  });

  testWidgets('a question loads the model, then the assistant uses the app', (
    tester,
  ) async {
    final model = FakeBrowserModel(
      replies: [
        jsonEncode({
          'tool': 'app_new_project',
          'arguments': {'template': 'buck'},
        }),
        jsonEncode({'answer': 'Das Projekt ist offen.'}),
      ],
    );
    final c = await pumpDemo(tester, model);
    await send(tester, 'Leg einen Tiefsetzsteller an.');
    await tester.tap(key('assistant.model.ask'));
    await tester.pump();
    await tester.pump();
    expect(model.loads, 1);
    expect(find.text('Leg einen Tiefsetzsteller an.'), findsWidgets);
    model.onProgress!((fraction: 0.42, download: true));
    await tester.pump();
    expect(
      find.text('Sprachmodell wird geladen: 42 % von 1,4 GB'),
      findsOneWidget,
    );
    model.onProgress!((fraction: 0.5, download: false));
    await tester.pump();
    expect(find.text('Sprachmodell wird vorbereitet …'), findsOneWidget);
    model.loading!.complete();
    await until(
      tester,
      () => find.text('Das Projekt ist offen.').evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(key('tab.project'), findsOneWidget);
    expect(model.prompts, hasLength(2));
    expect(model.prompts.first.grammar, contains('root ::='));
    expect(c.read(assistantProvider).isLocal, isTrue);
    expect(key('assistant.model.progress'), findsNothing);
    expect(key('assistant.model.remove'), findsOneWidget);
  });

  testWidgets('the download can be cancelled and started again', (
    tester,
  ) async {
    final model = FakeBrowserModel();
    final c = await pumpDemo(tester, model);
    await tester.tap(key('assistant.model.load'));
    await tester.pump();
    await tester.pump();
    await tester.tap(key('assistant.model.cancel'));
    await tester.pumpAndSettle();
    expect(c.read(assistantProvider).enabled, isFalse);
    expect(c.read(assistantProvider).connectError, isNull);
    expect(key('assistant.model.progress'), findsNothing);
    await tester.tap(key('assistant.model.load'));
    await tester.pump();
    expect(model.loads, 2);
    model.loading!.complete();
    await until(
      tester,
      () => c.read(assistantProvider).connection == ConnectionStatus.ready,
    );
  });

  testWidgets('a failed download says why and can be tried again', (
    tester,
  ) async {
    final model = FakeBrowserModel();
    await pumpDemo(tester, model);
    await tester.tap(key('assistant.model.load'));
    await tester.pump();
    await tester.pump();
    model.loading!.completeError(StateError('network'));
    await tester.pumpAndSettle();
    expect(find.textContaining('network'), findsOneWidget);
    expect(key('assistant.model.progress'), findsNothing);
    await tester.tap(find.text('Erneut versuchen'));
    await tester.pump();
    await tester.pump();
    expect(model.loads, 2);
    expect(key('assistant.model.progress'), findsOneWidget);
    model.cancelLoad();
    await tester.pumpAndSettle();
  });

  testWidgets('the stop button of a question ends the download', (
    tester,
  ) async {
    final model = FakeBrowserModel();
    final c = await pumpDemo(tester, model);
    await send(tester, 'Wie warm wird der Schalter?');
    await tester.tap(key('assistant.model.ask'));
    await tester.pump();
    await tester.pump();
    await tester.tap(key('assistant.cancel'));
    await tester.pumpAndSettle();
    expect(c.read(assistantProvider).busy, isFalse);
    expect(c.read(assistantProvider).enabled, isFalse);
  });

  testWidgets('the stop button ends a reply without waiting for the model', (
    tester,
  ) async {
    final model = FakeBrowserModel(
      stored: true,
      replies: ['{"answer": "Zu spät."}', '{"answer": "Hallo."}'],
    )..loaded = true;
    model.writing = Completer<void>();
    final c = await pumpDemo(tester, model);
    AssistantState state() => c.read(assistantProvider);
    Future<void> ask(String text) async {
      await tester.enterText(key('assistant.input'), text);
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(key('assistant.send'));
    }

    await ask('Wer bist du?');
    await until(tester, () => model.prompts.isNotEmpty);
    expect(state().busy, isTrue);
    await tester.tap(key('assistant.cancel'));
    await until(tester, () => !state().busy);
    expect(state().turns.last.status, TurnStatus.cancelled);
    expect(model.interrupts, 1);
    // The late reply goes nowhere, and the next question gets its own.
    model.writing!.complete();
    await ask('Hallo');
    await until(tester, () => find.text('Hallo.').evaluate().isNotEmpty);
    expect(find.text('Zu spät.'), findsNothing);
  });

  testWidgets('what a cancelled download left can be deleted', (tester) async {
    final model = FakeBrowserModel()..part = true;
    await pumpDemo(tester, model);
    expect(key('assistant.model.load'), findsOneWidget);
    expect(key('assistant.model.remove'), findsOneWidget);
  });

  testWidgets('deleted while loading, the model can be loaded again', (
    tester,
  ) async {
    final model = FakeBrowserModel(stored: true);
    final c = await pumpDemo(tester, model);
    await tester.enterText(
      key('assistant.input'),
      'Wie warm wird der Schalter?',
    );
    await tester.pumpAndSettle();
    await tester.tap(key('assistant.send'));
    await tester.pump();
    await tester.pump();
    expect(model.loads, 1);
    await tester.tap(key('assistant.model.remove'));
    await tester
        .pump(); // The running question turns a wheel: no pumpAndSettle.
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(key('assistant.model.remove.confirm'));
    await tester.pumpAndSettle();
    expect(c.read(assistantProvider).enabled, isFalse);
    expect(key('assistant.model.remove'), findsNothing);
    await tester.tap(key('assistant.model.load'));
    await tester.pump();
    await tester.pump();
    expect(model.loads, 2);
    model.loading!.complete();
    await until(
      tester,
      () => c.read(assistantProvider).connection == ConnectionStatus.ready,
    );
  });

  testWidgets('too little space is only found while loading', (tester) async {
    final model = FakeBrowserModel();
    final c = await pumpDemo(tester, model);
    await tester.tap(key('assistant.model.load'));
    await tester.pump();
    await tester.pump();
    model.loading!.completeError(BrowserModelProblem.storage);
    await tester.pumpAndSettle();
    expect(find.textContaining('zu wenig Speicherplatz'), findsOneWidget);
    expect(key('assistant.model.load'), findsNothing);
    expect(c.read(assistantProvider).enabled, isFalse);
  });

  for (final (problem, text) in [
    (BrowserModelProblem.webgpu, 'WebGPU'),
    (BrowserModelProblem.device, 'für dieses Gerät zu groß'),
    (BrowserModelProblem.storage, 'zu wenig Speicherplatz'),
  ]) {
    testWidgets('$problem: says why, offers nothing', (tester) async {
      await pumpDemo(tester, FakeBrowserModel(problem: problem));
      expect(find.textContaining(text), findsOneWidget);
      expect(key('assistant.model.load'), findsNothing);
      await send(tester, 'Wie warm wird der Schalter?');
      expect(key('input.notACommand'), findsOneWidget);
      expect(find.textContaining(text), findsOneWidget);
      expect(key('assistant.model.ask'), findsNothing);
    });
  }

  testWidgets('a stored model is ready without a question and can be deleted', (
    tester,
  ) async {
    final model = FakeBrowserModel(stored: true);
    final c = await pumpDemo(tester, model);
    // On, but loaded only with the first message.
    expect(c.read(assistantProvider).enabled, isTrue);
    expect(model.loads, 0);
    expect(key('assistant.model.load'), findsNothing);
    await tester.tap(key('assistant.model.remove'));
    await tester.pumpAndSettle();
    expect(find.textContaining('1,4 GB im Browser frei'), findsOneWidget);
    expect(model.removed, 0);
    await tester.tap(key('assistant.model.remove.confirm'));
    await tester.pumpAndSettle();
    expect(model.removed, 1);
    expect(c.read(assistantProvider).enabled, isFalse);
    expect(key('assistant.model.load'), findsOneWidget);
    expect(key('assistant.model.remove'), findsNothing);
  });
}

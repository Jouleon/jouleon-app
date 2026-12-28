// What the assistant and typed commands do in the app (jouleon/jouleon#380, #381): every action
// by the assistant and by a command, the card that asks before a change, taking a change back,
// and what no action can do. Needs the native library, see test/support/rust_library.dart.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/assistant/assistant_controller.dart';
import 'package:jouleon/src/features/plot/plot_controller.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/project/project_edit.dart';
import 'package:jouleon/src/features/report/report_view.dart';
import 'package:jouleon/src/features/results/simulation_run.dart';
import 'package:jouleon/src/units.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/app_actions.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/rust/magnetics.dart';
import 'package:jouleon/src/rust/mission.dart';
import 'package:jouleon/src/shell/app_actions.dart';
import 'package:jouleon/src/shell/app_view.dart';
import 'package:jouleon/src/shell/conversation.dart';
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

  ProjectState project(ShellApp app) => app.container.read(projectProvider);
  double fSw(ShellApp app) => project(app).project.study.buck!.fSw;
  List<ChangeEntry> changes(ShellApp app) =>
      app.entries.whereType<ChangeEntry>().toList();
  List<CommandEntry> commands(ShellApp app) =>
      app.entries.whereType<CommandEntry>().toList();

  /// The app with the calculated buck example.
  Future<ShellApp> withBuck(
    WidgetTester tester, {
    bool assistantOn = false,
    String language = 'de',
  }) async {
    final app = ShellApp(tester);
    await app.pump(assistantOn: assistantOn, language: language);
    await app.waitForResult(() => app.tapOnly('start.example.buck-inductor'));
    return app;
  }

  /// Asks the assistant something, so that it is at work.
  Future<FakeConnection> ask(ShellApp app, [String text = 'Bitte']) async {
    await app.type(text);
    await app.tester.pump();
    final conn = app.assistant.connection;
    expect(conn.sent.last, text);
    expect(conn.app, isNotNull);
    return conn;
  }

  /// Runs [a] as the assistant does; [meanwhile] happens while it waits.
  Future<AppActionReplyDto> act(
    ShellApp app,
    AppActionDto a, {
    Future<void> Function()? meanwhile,
  }) async {
    AppActionReplyDto? reply;
    app.assistant.connection.app!(a).then((r) => reply = r);
    await app.tester.pump();
    await app.tester.pump();
    if (meanwhile != null) await meanwhile();
    for (var i = 0; i < 200 && reply == null; i++) {
      await app.tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await app.tester.pump();
    }
    expect(reply, isNotNull);
    return reply!;
  }

  Map<String, Object?> result(AppActionReplyDto r) {
    expect(r.error, isNull);
    return (jsonDecode(r.resultJson) as Map).cast();
  }

  group('by the assistant', () {
    testWidgets('a change asks first, then calculates and can be taken back', (
      tester,
    ) async {
      final app = await withBuck(tester, assistantOn: true);
      final before = fSw(app);
      final results = app.results.length;
      final conn = await ask(app);
      final r = await act(
        app,
        action(AppActionKindDto.changeProject, values: {'f_sw': 400e3}),
        meanwhile: () async {
          expect(changes(app).single.phase, ChangePhase.pending);
          expect(fSw(app), before, reason: 'nothing changes before the click');
          expect(app.results, hasLength(results));
          expect(find.byKey(const Key('change.apply')), findsOneWidget);
          await app.tapOnly('change.apply');
        },
      );
      final json = result(r);
      expect(json['status'], 'applied');
      expect((json['changes'] as List).single, contains('f_sw'));
      expect(fSw(app), 400e3);
      expect(changes(app).single.phase, ChangePhase.applied);
      // The numbers for the model are those of the card.
      final run = json['result'] as Map;
      expect(app.results, hasLength(results + 1));
      expect(run['total_loss_w'], app.results.last.totalW);
      expect(
        jsonDecode(r.projectJson!),
        isA<Map<String, Object?>>(),
        reason: 'the next tool call sees the changed project',
      );

      conn.push(ev(AssistantEventKind.answer, text: 'Fertig.'));
      await tester.pumpAndSettle();
      // Card and result stand between question and answer.
      expect(app.entries.map((e) => e.runtimeType).toList().sublist(2), [
        QuestionEntry,
        ChangeEntry,
        ResultEntry,
        AnswerEntry,
      ]);
      await app.tapAndCalculate('change.undo');
      expect(fSw(app), before);
      expect(changes(app).single.phase, ChangePhase.undone);
      expect(find.byKey(const Key('change.undo')), findsNothing);
      expectNoFrameworkError(tester);
    });

    testWidgets('a discarded change leaves the project as it is', (
      tester,
    ) async {
      final app = await withBuck(tester, assistantOn: true);
      final before = project(app).project;
      await ask(app);
      final r = await act(
        app,
        action(AppActionKindDto.changeProject, values: {'v_in': 60.0}),
        meanwhile: () => app.tapOnly('change.discard'),
      );
      expect(result(r)['status'], 'discarded');
      expect(project(app).project, before);
      expect(changes(app).single.phase, ChangePhase.discarded);
      expect(app.results, hasLength(1));
    });

    testWidgets('"apply directly" does not ask', (tester) async {
      final app = await withBuck(tester, assistantOn: true);
      await app.tap('input.approval');
      await app.tap('input.approval.direct');
      expect(
        app.container.read(assistantProvider).settings.applyDirectly,
        isTrue,
      );
      await ask(app);
      final r = await act(
        app,
        action(AppActionKindDto.changeProject, values: {'f_sw': 300e3}),
      );
      expect(result(r)['status'], 'applied');
      expect(fSw(app), 300e3);
      // The receipt is there, and it can be taken back by the assistant too.
      expect(changes(app).single.phase, ChangePhase.applied);
      final undo = result(await act(app, action(AppActionKindDto.undo)));
      expect((undo['undone'] as List).single, contains('f_sw'));
      expect(fSw(app), isNot(300e3));
    });

    testWidgets('stop discards the open card', (tester) async {
      final app = await withBuck(tester, assistantOn: true);
      final before = project(app).project;
      final conn = await ask(app);
      final r = await act(
        app,
        action(AppActionKindDto.changeProject, values: {'f_sw': 400e3}),
        meanwhile: () => app.tapOnly('assistant.cancel'),
      );
      expect(result(r)['status'], 'discarded');
      expect(conn.cancels, 1);
      expect(project(app).project, before);
    });

    testWidgets('new project, view, example and the errors', (tester) async {
      final app = ShellApp(tester);
      await app.pump(assistantOn: true);
      await ask(app);
      final made = result(
        await act(
          app,
          action(
            AppActionKindDto.newProject,
            template: 'buck',
            name: 'Wandler',
            values: {'v_in': 24.0, 'v_out': 5.0},
          ),
        ),
      );
      expect(project(app).project.name, 'Wandler');
      expect(project(app).project.study.buck!.vIn, 24);
      expect(project(app).path, isNull);
      expect((made['result'] as Map)['total_loss_w'], app.results.last.totalW);

      expect(
        result(
          await act(app, action(AppActionKindDto.openView, view: 'magnetics')),
        ),
        {'opened': 'magnetics'},
      );
      // The assistant is still at work, so the frames do not settle.
      await tester.pump(const Duration(milliseconds: 300));
      expect(app.tabs.active, AppView.magnetics);

      // Unsaved: the user is asked before the example replaces the project.
      final kept = result(
        await act(
          app,
          action(AppActionKindDto.openExample, example: 'b6-heatsink'),
          meanwhile: () async {
            await tester.pump(const Duration(milliseconds: 300));
            await app.tapOnly('dialog.unsaved.cancel');
          },
        ),
      );
      expect(kept['status'], 'discarded');
      expect(project(app).project.name, 'Wandler');

      for (final (a, text) in [
        (
          action(AppActionKindDto.openExample, example: 'nope'),
          'buck-inductor',
        ),
        (action(AppActionKindDto.openRecent, recent: 7), '0 recent'),
        (action(AppActionKindDto.openView, view: 'nope'), 'nope'),
        (action(AppActionKindDto.undo), 'no change'),
        (action(AppActionKindDto.plot, signals: ['v(out)']), 'analytic'),
        (action(AppActionKindDto.changeProject, values: {'nope': 1.0}), 'nope'),
      ]) {
        final r = await act(app, a);
        expect(r.error, contains(text), reason: '${a.kind}');
        expect(r.resultJson, isEmpty);
      }
      expectNoFrameworkError(tester);
    });

    testWidgets('a released version is not changed', (tester) async {
      final app = await withBuck(tester, assistantOn: true);
      app.container
          .read(projectProvider.notifier)
          .openVersion(example('buck-inductor'), 'v1.0');
      await tester.pumpAndSettle();
      expect(project(app).readOnly, isTrue);
      final before = project(app).project;
      await ask(app);
      final r = await act(
        app,
        action(AppActionKindDto.changeProject, values: {'f_sw': 400e3}),
      );
      expect(result(r)['status'], 'refused');
      expect(project(app).project, before);
      expect(changes(app), isEmpty);
    });

    testWidgets('waveforms: calculate in the switching mode, then plot', (
      tester,
    ) async {
      final app = await withBuck(tester, assistantOn: true);
      app.container
          .read(projectProvider.notifier)
          .updateSimulation(
            const SimulationDto(mode: SimulationModeDto.shooting, cOut: 100e-6),
          );
      await tester.pumpAndSettle();
      await ask(app);
      final run = result(await act(app, action(AppActionKindDto.calculate)));
      expect(run['total_loss_w'], app.results.last.totalW);
      final known = app.container
          .read(plotSourceStatusProvider(PlotSourceKind.project))
          .data!
          .signals
          .map((s) => s.name)
          .toList();
      final r = result(
        await act(app, action(AppActionKindDto.plot, signals: [known.first])),
      );
      expect(r, {
        'plotted': [known.first],
      });
      await tester.pump(const Duration(milliseconds: 300));
      expect(app.tabs.active, AppView.plot);
      final wrong = await act(
        app,
        action(AppActionKindDto.plot, signals: ['v(nirgends)']),
      );
      expect(wrong.error, contains(known.first));
      expectNoFrameworkError(tester);
    });
  });

  group('by command, without an assistant', () {
    testWidgets('a value changes at once and shows its receipt', (
      tester,
    ) async {
      final app = await withBuck(tester);
      await app.waitForResult(() => app.type('f_sw 400k'));
      expect(app.assistant.connected, isEmpty);
      expect(fSw(app), 400e3);
      expect(commands(app).single.text, 'f_sw 400k');
      expect(commands(app).single.note, isNull);
      expect(changes(app).single.phase, ChangePhase.applied);
      expect(changes(app).single.byAssistant, isFalse);
      // The form of the project tab shows the new value.
      await app.tap('tab.project');
      final field = tester.widget<EditableText>(
        find.descendant(
          of: find.byKey(const Key('project.buck.fSw')),
          matching: find.byType(EditableText),
        ),
      );
      expect(field.controller.text, '400k');

      final undone = fSw(app);
      await app.waitForResult(() => app.type('/zurück'));
      expect(fSw(app), isNot(undone));
      await app.type('/zurück');
      await tester.pumpAndSettle();
      expect(commands(app).last.note, isNotNull);
    });

    testWidgets('the result equals the same change by hand', (tester) async {
      final app = await withBuck(tester);
      await app.waitForResult(() => app.type('i_out = 30'));
      final typed = app.results.last.totalW;
      await app.waitForResult(() => app.type('/undo'));
      await app.tap('tab.project');
      await tester.enterText(find.byKey(const Key('project.buck.iOut')), '30');
      await tester.pumpAndSettle();
      await app.tapAndCalculate('project.calculate');
      expect(app.results.last.totalW, typed);
    });

    testWidgets('new, show, report, help and calc in both languages', (
      tester,
    ) async {
      final app = ShellApp(tester);
      await app.pump();
      await app.waitForResult(() => app.type('/neu buck v_in=24 v_out=5'));
      expect(project(app).project.study.buck!.vIn, 24);
      // Not the default name, which tells the values of the template.
      expect(project(app).project.name, 'Buck (synchron)');
      await app.type('/zeige Ergebnisse');
      await tester.pumpAndSettle();
      expect(app.tabs.active, AppView.results);
      await app.type('/bericht');
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();
      expect(app.tabs.active, AppView.report);
      expect(find.byKey(const Key('report.empty')), findsNothing);
      await app.type('/help');
      await tester.pumpAndSettle();
      expect(app.tabs.active, AppView.help);
      final n = app.results.length;
      await app.waitForResult(() => app.type('/rechnen'));
      expect(app.results, hasLength(n + 1));
      expect(app.results.last.totalW, app.results.first.totalW);
      expectNoFrameworkError(tester);
    });

    testWidgets('open: example and recent project', (tester) async {
      final app = ShellApp(tester);
      app.files.files['/p/hb.jouleon'] = example('half-bridge');
      app.recent.paths = ['/p/hb.jouleon', '/p/weg.jouleon'];
      await app.pump();
      await app.type('/öffnen 1');
      await tester.pumpAndSettle();
      expect(project(app).path, '/p/hb.jouleon');
      await app.type('/open 2');
      await tester.pumpAndSettle();
      expect(project(app).path, '/p/hb.jouleon');
      expect(commands(app).last.note, isNotNull);
      await app.waitForResult(() => app.type('/open b6-heatsink'));
      expect(project(app).project.study.b6, isNotNull);
    });

    testWidgets('errors stand under the command; a sentence is no command', (
      tester,
    ) async {
      final app = await withBuck(tester);
      final before = project(app).project;
      for (final text in [
        '/gibtsnicht',
        'f_sw 400 V',
        '/zeige nirgends',
        '/plot v(out)',
        '/open nope',
      ]) {
        await app.type(text);
        await tester.pumpAndSettle();
        expect(commands(app).last.text, text);
        expect(commands(app).last.note, isNotEmpty, reason: text);
      }
      final n = app.entries.length;
      await app.type('Warum wird der MOSFET so heiß?');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('input.notACommand')), findsOneWidget);
      expect(app.entries, hasLength(n));
      expect(project(app).project, before);
      expectNoFrameworkError(tester);
    });

    testWidgets('no command saves, deletes, publishes or changes settings', (
      tester,
    ) async {
      final app = await withBuck(tester);
      final files = {...app.files.files};
      for (final text in ['/save', '/delete', '/push', '/release', '/set x']) {
        await app.type(text);
        await tester.pumpAndSettle();
        expect(commands(app).last.note, isNotEmpty, reason: text);
      }
      expect(app.files.files, files);
      // The actions themselves: the list is closed.
      expect(AppActionKindDto.values, hasLength(8));
    });

    testWidgets('completions: arrow and Enter take one, Enter sends', (
      tester,
    ) async {
      final app = await withBuck(tester);
      final field = find.byKey(const Key('assistant.input'));
      await tester.enterText(field, '/zei');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('input.completions')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, '/zeige ');
      expect(
        find.byKey(const Key('input.completion.magnetics')),
        findsOneWidget,
      );
      await app.tap('input.completion.magnetics');
      await app.tapOnly('assistant.send');
      await tester.pumpAndSettle();
      expect(app.tabs.active, AppView.magnetics);
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      expect(find.byKey(const Key('input.completions')), findsNothing);
    });
  });

  group('results and report follow the inputs (jouleon-app#51)', () {
    final outdated = find.byKey(const Key('results.outdated'));

    testWidgets('/undo calculates again', (tester) async {
      final app = await withBuck(tester);
      final first = app.results.last.totalW;
      await app.waitForResult(() => app.type('f_sw 400k'));
      expect(app.results.last.totalW, isNot(first));
      await app.waitForResult(() => app.type('/undo'));
      expect(app.results.last.totalW, first);
      expect(project(app).calculated!.project.study.buck!.fSw, 200e3);
      await app.tap('tab.results');
      expect(outdated, findsNothing);
    });

    testWidgets('"Take back" replaces the error of a change', (tester) async {
      final app = await withBuck(tester);
      await app.waitForResult(() => app.type('v_out 60'));
      expect(app.results.last.phase, ResultPhase.failed);
      await app.waitForResult(() => app.tapOnly('change.undo'));
      expect(app.results.last.phase, ResultPhase.done);
      await app.tap('tab.results');
      expect(find.byKey(const Key('results.error')), findsNothing);
      expect(outdated, findsNothing);
    });

    testWidgets('the card of a change taken back reads from new to old', (
      tester,
    ) async {
      final app = await withBuck(tester);
      await app.waitForResult(() => app.type('f_sw 400k'));
      final id = changes(app).single.id;
      List<String?> texts() => tester
          .widgetList<Text>(
            find.descendant(
              of: find.byKey(Key('change.$id')),
              matching: find.textContaining('kHz'),
            ),
          )
          .map((t) => t.data)
          .toList();
      expect(texts(), ['200 kHz', '400 kHz']);
      await app.waitForResult(() => app.type('/undo'));
      expect(texts(), ['400 kHz', '200 kHz']);
    });

    testWidgets('the assistant gets the result after it takes a change back', (
      tester,
    ) async {
      final app = await withBuck(tester, assistantOn: true);
      await app.waitForResult(() => app.type('f_sw 400k'));
      await ask(app);
      final r = result(await act(app, action(AppActionKindDto.undo)));
      expect(r['undone'], isNotEmpty);
      expect((r['result'] as Map)['total_loss_w'], app.results.last.totalW);
    });

    testWidgets('an input changed by hand marks results and report', (
      tester,
    ) async {
      final app = await withBuck(tester);
      Future<void> iOut(String text) async {
        app.tabsCtl.open(AppView.project);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('project.buck.iOut')),
          text,
        );
        await tester.pumpAndSettle();
      }

      await iOut('30');
      await app.tap('tab.results');
      expect(outdated, findsOneWidget);
      app.tabsCtl.open(AppView.report);
      await tester.pumpAndSettle();
      expect(find.byType(ReportView), findsOneWidget);
      expect(outdated, findsOneWidget);

      // The calculated value again: the results are right.
      await iOut('20');
      await app.tap('tab.results');
      expect(outdated, findsNothing);

      await iOut('30');
      await app.tapAndCalculate('project.calculate');
      await app.tap('tab.results');
      expect(outdated, findsNothing);
    });

    testWidgets('what does not enter the balance does not mark it', (
      tester,
    ) async {
      final app = await withBuck(tester);
      final ctl = app.container.read(projectProvider.notifier);
      final p = project(app).project;
      ctl.update(
        p.copyWith(
          name: 'Another name',
          loadProfile: () => loadProfileNew(loadCurrent: 20),
        ),
      );
      ctl.markSaved('/p/a.jouleon', ctl.toJson());
      await tester.pumpAndSettle();
      await app.tap('tab.results');
      expect(outdated, findsNothing);
    });

    testWidgets('of a magnetics design only the loss factor marks it', (
      tester,
    ) async {
      final app = await withBuck(tester);
      await app.tap('tab.results');
      final ctl = app.container.read(projectProvider.notifier);
      Future<void> design(double gap, {double? ct0}) async {
        final p = project(app).project;
        final inductor = p.study.inductor!.copyWith(
          design: () => InductorDesignDto(
            core: 'example-toroid',
            gap: gap,
            fringing: true,
            conductor: const ConductorDto(
              kind: ConductorKind.round,
              d: 1e-3,
              dOuter: 1.1e-3,
            ),
            steinmetzT: ct0 == null
                ? null
                : SteinmetzTemperatureDto(ct0: ct0, ct1: 0, ct2: 0),
          ),
        );
        ctl.update(
          p.copyWith(study: p.study.copyWith(inductor: () => inductor)),
        );
        await tester.pumpAndSettle();
      }

      await design(1e-3);
      expect(outdated, findsNothing);
      await design(2e-3);
      expect(outdated, findsNothing);
      await design(2e-3, ct0: 1.5);
      expect(outdated, findsOneWidget);
    });
  });

  testWidgets('a change by hand afterwards protects it from undo', (
    tester,
  ) async {
    final app = await withBuck(tester);
    await app.waitForResult(() => app.type('f_sw 400k'));
    expect(find.byKey(const Key('change.undo')), findsOneWidget);
    await app.tap('tab.project');
    await tester.enterText(find.byKey(const Key('project.buck.iOut')), '30');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('change.undo')), findsNothing);
    await app.type('/undo');
    await tester.pumpAndSettle();
    expect(fSw(app), 400e3);
    expect(commands(app).last.note, isNotNull);
  });

  testWidgets('edits by hand that end at the same values are not taken back', (
    tester,
  ) async {
    final app = await withBuck(tester);
    await app.waitForResult(() => app.type('f_sw 400k'));
    await app.tap('tab.project');
    final before = project(app).project.study.buck!.iOut;
    final field = find.byKey(const Key('project.buck.iOut'));
    await tester.enterText(field, '${before + 10}');
    await tester.pumpAndSettle();
    await tester.enterText(field, '$before');
    await tester.pumpAndSettle();
    expect(project(app).project.study.buck!.iOut, before);
    // Taking back would undo the typing and leave f_sw, so it is refused.
    expect(find.byKey(const Key('change.undo')), findsNothing);
    await app.type('/undo');
    await tester.pumpAndSettle();
    expect(fSw(app), 400e3);
    expect(changes(app).last.phase, ChangePhase.applied);
    expect(commands(app).last.note, isNotNull);

    // The own edit undone (and also redone and undone again), the change is the last one.
    final ctl = app.container.read(projectProvider.notifier);
    ctl
      ..undo()
      ..redo()
      ..undo();
    await tester.pumpAndSettle();
    await app.waitForResult(() => app.type('/undo'));
    expect(fSw(app), isNot(400e3));
    expect(changes(app).last.phase, ChangePhase.undone);
  });

  testWidgets('Ctrl+Z in the input line does not touch the project', (
    tester,
  ) async {
    final app = await withBuck(tester);
    await app.waitForResult(() => app.type('f_sw 400k'));
    final input = find.byKey(const Key('assistant.input'));
    final text = tester.widget<TextField>(input).controller!;
    await tester.enterText(input, 'f_sw');
    await tester.pump(const Duration(seconds: 1));
    await tester.enterText(input, 'f_sw 5');
    await tester.pump(const Duration(seconds: 1));
    await app.shortcut(LogicalKeyboardKey.keyZ);
    expect(text.text, 'f_sw');
    await app.shortcut(LogicalKeyboardKey.keyY);
    expect(text.text, 'f_sw 5');
    for (var i = 0; i < 4; i++) {
      await app.shortcut(LogicalKeyboardKey.keyZ);
    }
    expect(fSw(app), 400e3);
    expect(changes(app).single.phase, ChangePhase.applied);
  });

  testWidgets('a command runs while the assistant answers', (tester) async {
    final app = await withBuck(tester, assistantOn: true);
    final conn = await ask(app);
    final input = find.byKey(const Key('assistant.input'));
    await tester.enterText(input, 'Noch eine Frage');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pump();
    expect(conn.sent, hasLength(1));
    expect(tester.widget<TextField>(input).controller!.text, 'Noch eine Frage');
    await tester.enterText(input, 'f_sw 400k');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    for (var i = 0; i < 200 && changes(app).isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(fSw(app), 400e3);
    expect(tester.widget<TextField>(input).controller!.text, isEmpty);
  });

  testWidgets('a question comes to the front of the tabs', (tester) async {
    final app = await withBuck(tester, assistantOn: true);
    await ask(app);
    app.tabsCtl
      ..open(AppView.results)
      ..toggleExpanded();
    await tester.pump();
    expect(app.tabs.expanded, isTrue);
    app.assistant.connection.app!(
      action(AppActionKindDto.changeProject, values: {'f_sw': 400e3}),
    );
    await tester.pump();
    await tester.pump();
    expect(changes(app).single.phase, ChangePhase.pending);
    expect(app.tabs.expanded, isFalse);
    expect(app.tabs.chatInFront, isTrue);
  });

  testWidgets('the report has the numbers of the simulated run', (
    tester,
  ) async {
    final app = await withBuck(tester);
    app.container
        .read(projectProvider.notifier)
        .updateSimulation(
          // Small enough that the output ripple shows in the printed digits.
          const SimulationDto(mode: SimulationModeDto.shooting, cOut: 5e-7),
        );
    await tester.pumpAndSettle();
    await app.waitForResult(() => app.type('/calc'));
    app.tabsCtl.open(AppView.report);
    await tester.pumpAndSettle();
    final p = project(app).calculated!;
    final run = app.container.read(simulationRunProvider(p)).run!;
    final analytic = await tester.runAsync(
      () => projectEvaluate(project: p.project),
    );
    String w(double v) => formatSi(v, 'W');
    expect(w(run.balance.totalW), isNot(w(analytic!.totalW)));
    final report = find.byType(ReportView);
    Finder text(String s) =>
        find.descendant(of: report, matching: find.text(s));
    expect(text(w(run.balance.totalW)), findsOneWidget);
    expect(
      text(simulationModeLabel(SimulationModeDto.shooting)),
      findsOneWidget,
    );
    expect(text(w(analytic.totalW)), findsNothing);
  });

  testWidgets('without the shell there are no app actions', (tester) async {
    final app = await withBuck(tester, assistantOn: true);
    expect(app.container.read(appActionsProvider), isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    expect(app.container.read(appActionsProvider), isFalse);
  });

  for (final lang in ['de', 'en']) {
    testWidgets('cards without overflow in a narrow window: $lang', (
      tester,
    ) async {
      final app = ShellApp(tester);
      await app.pump(
        size: const Size(640, 480),
        language: lang,
        assistantOn: true,
      );
      await app.waitForResult(() => app.tapOnly('start.example.buck-inductor'));
      await app.waitForResult(() => app.type('f_sw 400k'));
      await app.type('/gibtsnicht');
      await tester.pumpAndSettle();
      await ask(app);
      await act(
        app,
        action(
          AppActionKindDto.changeProject,
          values: {'f_sw': 250e3, 'i_out': 12.0, 'v_in': 36.0},
        ),
        meanwhile: () async {
          await tester.pump(const Duration(milliseconds: 300));
          expectNoFrameworkError(tester, reason: 'pending');
          await app.tapOnly('change.apply');
        },
      );
      expectNoFrameworkError(tester, reason: 'applied');
      // A small window of a phone would show the classic layout.
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
  }
}

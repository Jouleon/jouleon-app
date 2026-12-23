// The assistant layout (jouleon/jouleon#379): examples in both layouts, tabs that open by
// themselves, result cards, the assistant in the conversation, narrow windows and switching the
// layout. Needs the native library, see test/support/rust_library.dart.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/app.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/results/results_view.dart';
import 'package:jouleon/src/features/schematic/schematic_canvas.dart';
import 'package:jouleon/src/features/schematic/schematic_controller.dart';
import 'package:jouleon/src/features/schematic/schematic_model.dart';
import 'package:jouleon/src/features/schematic/schematic_project.dart';
import 'package:jouleon/src/features/settings/layout_settings.dart';
import 'package:jouleon/src/features/settings/tab_settings.dart';
import 'package:jouleon/src/features/start/start_panel.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/shell/app_view.dart';
import 'package:jouleon/src/shell/assistant_shell.dart';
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
  String circuit() => File(
    '../jouleon-ffi/tests/shared/jouleon-io/data/v12_circuit_sweep.jouleon',
  ).readAsStringSync();

  for (final e in exampleProjects) {
    testWidgets('example ${e.id} opens, calculates and shows in both layouts', (
      tester,
    ) async {
      final app = ShellApp(tester);
      await app.pump();
      await tester.ensureVisible(find.byKey(Key('start.example.${e.id}')));
      await tester.tap(find.byKey(Key('start.example.${e.id}')));
      ProjectState project() => app.container.read(projectProvider);
      // The analytic examples calculate at once.
      await app.waitFor(
        () =>
            project().generation > 0 &&
            (project().calculated == null ||
                app.results.lastOrNull?.phase == ResultPhase.done),
      );
      if (project().calculated == null) {
        await app.openByMenu(AppView.project);
        await app.tapAndCalculate('project.calculate');
      }
      final result = app.results.single;
      expect(result.phase, ResultPhase.done, reason: result.error);
      expect(result.totalW, greaterThan(0));
      expect(find.byKey(Key('result.${result.id}.total')), findsOneWidget);
      // The page the example is about is in front, its results are one tab away.
      if (e.page != AppTab.project) {
        expect(app.tabs.active, AppView.ofPage(e.page));
      }
      await app.tap('tab.results');
      expect(find.byType(ResultsView), findsOneWidget);
      expect(find.byKey(const Key('results.totalW')), findsOneWidget);
      expectNoFrameworkError(tester, reason: e.id);

      // The same project in the classic layout.
      app.container.read(layoutProvider.notifier).set(AppLayout.classic);
      await tester.pumpAndSettle();
      expect(find.byType(AssistantShell), findsNothing);
      await app.tap('nav.project');
      await app.waitFor(
        () => find.byKey(const Key('results.totalW')).evaluate().isNotEmpty,
      );
      expectNoFrameworkError(tester, reason: '${e.id} classic');
    });
  }

  test('the assistant layout is the default; a stored choice stays', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    expect(c.read(layoutProvider), AppLayout.assistant);
    expect(AppLayout.fromName('classic'), AppLayout.classic);
    expect(AppLayout.fromName('unknown'), AppLayout.assistant);
  });

  testWidgets('switching the layout keeps project and settings', (
    tester,
  ) async {
    final app = ShellApp(tester);
    await app.pump(layout: AppLayout.classic);
    expect(find.byType(HomeShell), findsOneWidget);
    app.container
        .read(projectProvider.notifier)
        .open(example('half-bridge'), '/p/hb.jouleon');
    app.container.read(startVisibleProvider.notifier).hide();
    await app.tap('nav.settings');

    Future<void> choose(String label) async {
      await tester.tap(
        find.descendant(
          of: find.byKey(const Key('settings.layout')),
          matching: find.text(label),
        ),
      );
      await tester.pumpAndSettle();
    }

    await choose('Assistent mit Reitern');
    expect(find.byType(AssistantShell), findsOneWidget);
    expect(app.layoutStore.stored, AppLayout.assistant);
    // The settings are still in front, the open project is next to them.
    expect(app.tabs.active, AppView.settings);
    expect(app.tabs.open, contains(AppView.project));
    expect(app.container.read(projectProvider).path, '/p/hb.jouleon');
    expect(app.entries.single, isA<ProjectEntry>());

    await choose('Klassisch');
    expect(find.byType(HomeShell), findsOneWidget);
    expect(find.byKey(const Key('settings.layout')), findsOneWidget);
    expect(app.layoutStore.stored, AppLayout.classic);
  });

  testWidgets('phones get the same layout', (tester) async {
    final app = ShellApp(tester);
    await app.pump(size: const Size(412, 915));
    expect(find.byType(AssistantShell), findsOneWidget);
    expect(find.byKey(const Key('shell.menu')), findsOneWidget);
  });

  testWidgets('a result card keeps its numbers; only the last one links', (
    tester,
  ) async {
    final app = ShellApp(tester);
    await app.pump();
    await app.waitForResult(() => app.tapOnly('start.example.buck-inductor'));
    final first = app.results.single;
    await app.tap('tab.project');
    await tester.enterText(find.byKey(const Key('project.buck.iOut')), '30');
    await tester.pumpAndSettle();
    await app.tapAndCalculate('project.calculate');
    expect(app.results, hasLength(2));
    expect(app.results.first.totalW, first.totalW);
    expect(app.results.last.totalW, greaterThan(first.totalW!));
    expect(find.byKey(const Key('result.show')), findsOneWidget);
    // Card and results tab show the same calculation.
    final card = tester.widget<Text>(
      find.descendant(
        of: find.byKey(Key('result.${app.results.last.id}.total')),
        matching: find.byType(Text),
      ),
    );
    expect(
      find.descendant(
        of: find.byType(ResultsView),
        matching: find.text(card.data!),
      ),
      findsWidgets,
    );

    // "New conversation" empties the conversation, not the project.
    await app.tap('conversation.new');
    expect(app.entries, isEmpty);
    expect(app.container.read(projectProvider).calculated, isNotNull);
  });

  testWidgets('a run goes on while its tab is closed, and stops when another '
      'project comes', (tester) async {
    final app = ShellApp(tester);
    app.files.files['/p/a.jouleon'] = example('half-bridge');
    app.files.openPaths.add('/p/a.jouleon');
    await app.pump();
    await app.waitForResult(() => app.tapOnly('start.example.buck-inductor'));
    final ctl = app.container.read(projectProvider.notifier);
    ctl.updateSimulation(
      const SimulationDto(mode: SimulationModeDto.shooting, cOut: 100e-6),
    );
    await tester.pumpAndSettle();
    await app.tap('tab.results.close');
    await app.tapAndCalculate('project.calculate');
    expect(app.tabs.open, isNot(contains(AppView.results)));
    expect(app.results.last.phase, ResultPhase.done);

    // Started and left at once.
    await app.keys(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(app.results.last.phase, ResultPhase.running);
    final first = app.container.read(conversationProvider.notifier).id;
    ctl.markSaved('/p/x.jouleon', ctl.toJson());
    await app.tapOnly('sidebar.open');
    await app.waitFor(
      () => app.container.read(projectProvider).path == '/p/a.jouleon',
    );
    // The other project has its own conversation; the first one keeps what happened.
    expect(app.entries.single, isA<ProjectEntry>());
    final kept = app.saved.singleWhere((c) => c.id == first);
    expect(
      kept.entries.whereType<Map>().lastWhere(
        (e) => e['type'] == 'result',
      )['phase'],
      'replaced',
    );
  });

  testWidgets('the schematic of a template follows the width of its tab', (
    tester,
  ) async {
    final app = ShellApp(tester);
    await app.pump();
    await app.waitForResult(() => app.tapOnly('start.example.boost-converter'));
    await app.openByMenu(AppView.schematic);
    final canvas = find.byType(SchematicCanvas);
    SchematicCanvasState state() => tester.state(canvas);
    final narrow = state().view;
    expect(state().isFitted, isTrue);

    app.tabsCtl.toggleExpanded();
    await tester.pumpAndSettle();
    expect(state().view.scale, greaterThan(narrow.scale));

    // Zoomed by hand: the view stays when the width changes.
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(canvas),
        scrollDelta: const Offset(0, 60),
      ),
    );
    await tester.pumpAndSettle();
    expect(state().isFitted, isFalse);
    final zoomed = state().view;
    app.tabsCtl.toggleExpanded();
    await tester.pumpAndSettle();
    expect(state().view, same(zoomed));
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('an own circuit opens its schematic and calculates', (
    tester,
  ) async {
    final app = ShellApp(tester);
    app.files.files['/p/c.jouleon'] = circuit();
    app.files.openPaths.add('/p/c.jouleon');
    await app.pump();
    await app.tap('sidebar.open');
    expect(app.tabs.open, [AppView.project, AppView.schematic]);
    expect(app.tabs.active, AppView.schematic);
    expect(app.container.read(schematicLinkedProvider), isTrue);
    await app.tap('tab.project');
    await app.tapAndCalculate('project.calculate');
    expect(app.results.single.phase, ResultPhase.done);
    expect(app.tabs.active, AppView.results);
    expect(find.byKey(const Key('circuitResults')), findsOneWidget);
    expectNoFrameworkError(tester);
  });

  testWidgets('an unsaved drawing in the editor is not replaced', (
    tester,
  ) async {
    final app = ShellApp(tester);
    app.files.files['/p/c.jouleon'] = circuit();
    app.files.openPaths.add('/p/c.jouleon');
    await app.pump();
    final editor = app.container.read(schematicProvider.notifier);
    editor.commit(
      app.container.read(schematicProvider).doc.copyWith(title: 'Meins'),
    );
    expect(app.container.read(schematicProvider).dirty, isTrue);
    await app.tap('sidebar.open');
    expect(app.container.read(schematicProvider).doc.title, 'Meins');
    expect(app.tabs.open, [AppView.project]);
  });

  testWidgets('the assistant answers between the results; a proposal is a card '
      'and brings the project tab', (tester) async {
    final app = ShellApp(tester);
    await app.pump(assistantOn: true);
    await tester.enterText(
      find.byKey(const Key('assistant.input')),
      'Kleinere Verluste?',
    );
    await tester.tap(find.byKey(const Key('assistant.send')));
    await tester.pump();
    await tester.pump();
    final conn = app.assistant.connection;
    expect(conn.sent, ['Kleinere Verluste?']);
    expect(find.byKey(const Key('start.panel')), findsNothing);
    expect(app.tabs.open, isEmpty);
    conn
      ..push(ev(AssistantEventKind.toolCallStarted, id: '1', name: 'optimize'))
      ..push(
        ev(
          AssistantEventKind.toolCallFinished,
          id: '1',
          name: 'optimize',
          json: jsonEncode({'project': jsonDecode(example('buck-optimizer'))}),
        ),
      )
      ..push(ev(AssistantEventKind.answer, text: 'Ein Vorschlag.'));
    await tester.pumpAndSettle();
    expect(app.tabs.open, [AppView.project]);
    final before = app.container.read(projectProvider).project;
    expect(find.byKey(const Key('assistant.proposal.0.0')), findsOneWidget);
    // Nothing is applied before the user has seen the changes and agreed.
    expect(app.container.read(projectProvider).project, before);
    expect(find.byKey(const Key('assistant.answer.0')), findsOneWidget);

    await app.tapAndCalculate('project.calculate');
    expect(app.entries.map((e) => e.runtimeType), [
      QuestionEntry,
      AnswerEntry,
      ResultEntry,
    ]);
    expectNoFrameworkError(tester);
  });

  testWidgets(
    'assistant off: the conversation works and leads to the settings',
    (tester) async {
      final app = ShellApp(tester);
      await app.pump();
      // Commands work without it.
      expect(find.byKey(const Key('assistant.input')), findsOneWidget);
      expect(find.byKey(const Key('input.approval')), findsNothing);
      await app.tap('conversation.setup');
      expect(app.tabs.active, AppView.settings);
      expect(app.assistant.connected, isEmpty);
    },
  );

  testWidgets('narrow window: one column at a time', (tester) async {
    final app = ShellApp(tester);
    await app.pump(size: const Size(700, 900));
    await app.waitForResult(() => app.tapOnly('start.example.buck-inductor'));
    // The conversation stays in front and tells what happened.
    expect(find.byKey(const Key('side.panel')).hitTestable(), findsNothing);
    expect(find.byKey(const Key('conversation')), findsOneWidget);
    await app.tap('conversation.showTabs');
    expect(find.byKey(const Key('conversation')), findsNothing);
    expect(app.tabs.active, AppView.results);
    expectNoFrameworkError(tester);
    await app.tap('side.chat');
    expect(find.byKey(const Key('conversation')), findsOneWidget);
    await app.tap('result.show');
    expect(find.byKey(const Key('view.results')), findsOneWidget);
    expectNoFrameworkError(tester);
  });

  for (final lang in ['de', 'en']) {
    for (final size in const [
      Size(1920, 1080),
      Size(1280, 800),
      Size(1000, 700),
      Size(640, 480),
    ]) {
      testWidgets('shell without overflow: $lang ${size.width.toInt()} px', (
        tester,
      ) async {
        final app = ShellApp(tester);
        await app.pump(size: size, language: lang, assistantOn: true);
        expectNoFrameworkError(tester, reason: 'start');
        await app.waitForResult(() => app.tapOnly('start.example.b6-heatsink'));
        expectNoFrameworkError(tester, reason: 'result');
        for (final v in AppView.values) {
          app.tabsCtl.open(v);
          await tester.pumpAndSettle();
          expectNoFrameworkError(tester, reason: v.name);
        }
      }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
    }
  }
}

// Phone layout (V11-APP-01, jouleon/jouleon#384): the app at 360x640 and 412x915 dp portrait and
// 640x360 and 915x412 dp landscape. The conversation is the start page, tabs open full screen,
// and the conversation floats above them as a bubble (test/shell/chat_bubble_test.dart). All of it must work without layout overflow (an overflow
// fails the test on its own).
// Needs the native library, see test/support/rust_library.dart (the project workspace calls
// Rust).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/app.dart';
import 'package:jouleon/src/features/assistant/assistant_service.dart';
import 'package:jouleon/src/features/assistant/assistant_settings.dart';
import 'package:jouleon/src/features/mcp/mcp_controller.dart';
import 'package:jouleon/src/features/project/project_io.dart';
import 'package:jouleon/src/features/results/results_providers.dart';
import 'package:jouleon/src/features/results/results_view.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/shell/app_view.dart';
import 'package:jouleon/src/widgets/outline_rail.dart';
import 'package:material_ui/material_ui.dart';

import '../assistant/fakes.dart';
import '../project/project_workspace_test.dart'
    show MemoryFileSystem, MemoryRecentStore;
import '../results/fixtures.dart';
import '../results/mode_results_test.dart'
    show ControlledApi, FakeWaveforms, shooting, shootingRun;
import '../settings/mcp_settings_test.dart' show FakeMcpSettingsStore;
import '../support/rust_library.dart';
import '../support/l10n.dart';

/// Phone screens in logical pixels.
const phones = {
  'small 360x640': Size(360, 640),
  'large 412x915': Size(412, 915),
};

/// Phones in landscape: wider than the compact breakpoint (the large one even as wide as a
/// desktop window), but low.
const landscapes = {
  'landscape 640x360': Size(640, 360),
  'landscape 915x412': Size(915, 412),
};

/// Sets the test window to [size] logical pixels (at a phone's pixel ratio).
void setScreen(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 2.625;
  tester.view.physicalSize = size * 2.625;
  addTearDown(tester.view.reset);
}

/// Scrolls every visible vertical scrollable to its end and back, so all of its content is
/// laid out once (overflows are reported during layout).
Future<void> scrollThrough(WidgetTester tester) async {
  final scrollables = find
      .byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      )
      .hitTestable();
  final count = scrollables.evaluate().length;
  for (var n = 0; n < count; n++) {
    final all = scrollables.evaluate().toList();
    if (n >= all.length) break;
    final e = all[n] as StatefulElement;
    if (!e.mounted) continue;
    final pos = (e.state as ScrollableState).position;
    if (!pos.hasContentDimensions) continue;
    for (var i = 0; i < 50 && pos.pixels < pos.maxScrollExtent; i++) {
      pos.jumpTo(
        (pos.pixels + pos.viewportDimension * 0.8).clamp(
          0,
          pos.maxScrollExtent,
        ),
      );
      await tester.pump();
    }
    pos.jumpTo(0);
    await tester.pump();
  }
}

/// Lets Rust work for a while: real async time in between frames (no `pumpAndSettle`, a
/// running computation animates its progress bar).
Future<void> letRustRun(WidgetTester tester, {int rounds = 40}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Taps Calculate and waits until the results show the total loss.
Future<void> calculate(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('project.calculate')));
  for (
    var i = 0;
    i < 100 && find.byKey(const Key('results.totalW')).evaluate().isEmpty;
    i++
  ) {
    await letRustRun(tester, rounds: 1);
  }
  await letRustRun(tester);
}

/// Touch targets of the shell's navigation are at least 48 dp.
void expectTouchTarget(WidgetTester tester, Finder f) {
  final size = tester.getSize(f);
  expect(size.width, greaterThanOrEqualTo(48), reason: '$f');
  expect(size.height, greaterThanOrEqualTo(48), reason: '$f');
}

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  Future<FakeAssistantService> pumpApp(
    WidgetTester tester,
    Size size, {
    AssistantSettings? assistant,
  }) async {
    setScreen(tester, size);
    final service = FakeAssistantService();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          projectFileSystemProvider.overrideWithValue(MemoryFileSystem()),
          recentFilesStoreProvider.overrideWithValue(MemoryRecentStore()),
          assistantServiceProvider.overrideWithValue(service),
          assistantSettingsStoreProvider.overrideWithValue(
            FakeSettingsStore(assistant),
          ),
          mcpSettingsStoreProvider.overrideWithValue(FakeMcpSettingsStore()),
        ],
        child: const JouleonApp(),
      ),
    );
    await tester.pumpAndSettle();
    return service;
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  Finder hit(String key) => find.byKey(Key(key)).hitTestable();

  /// Opens [view] with the "+" menu, from the conversation or from another tab.
  Future<void> openView(WidgetTester tester, AppView view) async {
    await tester.tap(hit('view.menu'));
    await tester.pumpAndSettle();
    final item = find.byKey(Key('view.menu.${view.name}'));
    await tester.ensureVisible(item);
    await tester.pumpAndSettle();
    await tester.tap(item);
    await tester.pumpAndSettle();
    expect(hit('view.${view.name}'), findsOneWidget, reason: view.name);
  }

  /// Taps the tab of [view], scrolling the tab bar to it like a finger does.
  Future<void> tapTab(WidgetTester tester, AppView view) async {
    final tab = find.byKey(Key('tab.${view.name}'));
    final bar = find.byKey(const Key('side.tabs'));
    await tester.drag(bar, const Offset(3000, 0));
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(tab, bar, const Offset(-60, 0));
    await tester.pumpAndSettle();
    await tester.tap(tab);
    await tester.pumpAndSettle();
    expect(hit('view.${view.name}'), findsOneWidget);
  }

  Future<void> tapFieldTab(WidgetTester tester, String tab) async {
    await tester.ensureVisible(find.byKey(Key('field.tab.$tab')));
    await tester.pumpAndSettle();
    await tap(tester, 'field.tab.$tab');
  }

  /// The system's "back" button.
  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  }

  /// An entry of the drawer.
  Future<void> drawer(WidgetTester tester, String key) async {
    await tap(tester, 'shell.menu');
    expect(find.byKey(const Key('shell.drawer')), findsOneWidget);
    await tap(tester, key);
    expect(find.byKey(const Key('shell.drawer')), findsNothing);
  }

  for (final MapEntry(key: name, value: size) in phones.entries) {
    group(name, () {
      testWidgets('every view opens full screen, "back" leads to the '
          'conversation', (tester) async {
        await pumpApp(tester, size);
        // The conversation with the start page is in front; no navigation bar.
        expect(find.byType(NavigationBar), findsNothing);
        expect(find.byType(NavigationRail), findsNothing);
        expect(hit('assistant.input'), findsOneWidget);
        expect(hit('side.panel'), findsNothing);
        await scrollThrough(tester);
        for (final k in ['shell.menu', 'menu.file', 'view.menu']) {
          expectTouchTarget(tester, find.byKey(Key(k)));
        }

        for (final view in AppView.values) {
          await openView(tester, view);
          expect(hit('assistant.input'), findsNothing);
          expect(
            tester.getSize(find.byKey(Key('view.${view.name}'))).width,
            size.width,
          );
          await scrollThrough(tester);
          expectTouchTarget(tester, find.byKey(const Key('chat.bubble')));
          expectTouchTarget(tester, find.byKey(Key('tab.${view.name}')));
          expectTouchTarget(tester, find.byKey(Key('tab.${view.name}.close')));
          await back(tester);
          expect(hit('assistant.input'), findsOneWidget, reason: view.name);
        }
        // The open tabs are counted and stay.
        final showTabs = find.byKey(const Key('conversation.showTabs'));
        expect(
          find.descendant(
            of: showTabs,
            matching: find.text('${AppView.values.length}'),
          ),
          findsOneWidget,
        );
        await tester.tap(showTabs);
        await tester.pumpAndSettle();
        expect(hit('view.${AppView.values.last.name}'), findsOneWidget);
        // The bubble leads back as well.
        await tap(tester, 'chat.bubble');
        expect(hit('assistant.input'), findsOneWidget);
        // In the conversation "back" is the system's (leaves the app).
        expect(
          tester
              .widget<PopScope>(find.byWidgetPredicate((w) => w is PopScope))
              .canPop,
          isTrue,
        );
      });

      testWidgets('the pages of field, plot and schematic fit', (tester) async {
        await pumpApp(tester, size);
        // Plot: nothing calculated yet; the menu sheet opens and fits.
        await openView(tester, AppView.plot);
        expect(find.byKey(const Key('plot.noData')), findsOneWidget);
        await tap(tester, 'plot.menu');
        expect(find.byKey(const Key('plot.sheet')), findsOneWidget);
        await scrollThrough(tester);
        await back(tester); // closes the sheet, not the tab
        expect(find.byKey(const Key('plot.sheet')), findsNothing);
        expect(hit('view.plot'), findsOneWidget);

        await openView(tester, AppView.field);
        expect(find.byKey(const Key('field.compute')), findsOneWidget);
        for (final tab in ['thermal', 'transient', 'geometry', 'templates']) {
          await tapFieldTab(tester, tab);
          await scrollThrough(tester);
        }

        // The schematic editor in its touch layout: tools, symbol strip, canvas.
        // The default project is a template project: it shows its stored schematic
        // read-only, and the free editor is one tap away.
        await openView(tester, AppView.schematic);
        expect(
          find.byKey(const Key('schematic.template.hint')),
          findsOneWidget,
        );
        await tap(tester, 'schematic.template.freeEditor');
        expect(find.byKey(const Key('schematic.toolbar')), findsOneWidget);
        expect(find.byKey(const Key('schematic.palette')), findsOneWidget);
        expect(find.byKey(const Key('schematic.touch.view')), findsOneWidget);
        // Help of the shown page, from the drawer.
        await tap(tester, 'chat.bubble');
        await drawer(tester, 'sidebar.help');
        expect(find.byKey(const Key('help.schematic')), findsOneWidget);
        await scrollThrough(tester);
      });

      testWidgets('the drawer: "back" closes it, its entries act', (
        tester,
      ) async {
        await pumpApp(tester, size);
        await tap(tester, 'shell.menu');
        expect(find.byKey(const Key('shell.drawer')), findsOneWidget);
        for (final k in ['new', 'open', 'newChat', 'help', 'settings']) {
          expectTouchTarget(tester, find.byKey(Key('sidebar.$k')));
        }
        await back(tester);
        expect(find.byKey(const Key('shell.drawer')), findsNothing);
        expect(hit('assistant.input'), findsOneWidget);

        await drawer(tester, 'sidebar.settings');
        expect(hit('view.settings'), findsOneWidget);
        // Over a tab the drawer closes first, then the tab makes way.
        final shell = tester.state<ScaffoldState>(
          find
              .ancestor(
                of: find.byKey(const Key('side.panel')),
                matching: find.byType(Scaffold),
              )
              .first,
        );
        shell.openDrawer();
        await tester.pumpAndSettle();
        await back(tester);
        expect(find.byKey(const Key('shell.drawer')), findsNothing);
        expect(hit('view.settings'), findsOneWidget);
        await back(tester);
        expect(hit('assistant.input'), findsOneWidget);
      });

      testWidgets('Calculate switches from the input to the results; from the '
          'conversation only the card appears', (tester) async {
        await pumpApp(tester, size);
        // The file menu sits in the header of the conversation.
        await tap(tester, 'menu.file');
        expect(find.byKey(const Key('menu.saveAs')), findsOneWidget);
        await tester.tapAt(Offset(size.width / 2, size.height - 4));
        await tester.pumpAndSettle();
        await openView(tester, AppView.project);

        // The full input form: inductor, shared heat sink, solver options.
        Future<void> tapVisible(Finder f) async {
          await tester.ensureVisible(f);
          await tester.pumpAndSettle();
          await tester.tap(f);
          await tester.pumpAndSettle();
        }

        await tapVisible(find.byKey(const Key('inductor.enabled')));
        await tapVisible(find.text('Gemeinsamer Kühlkörper'));
        await tester.enterText(
          find.byKey(const Key('project.thermal.rSinkAmbient')),
          '0.5',
        );
        await tester.pumpAndSettle();
        await tapVisible(find.byKey(const Key('sim.mode.shooting')));
        await tapVisible(find.byKey(const Key('sim.advanced')));
        await scrollThrough(tester);
        await tapVisible(find.byKey(const Key('sim.mode.analytic')));
        await scrollThrough(tester);

        await calculate(tester);
        // Inductor results are part of the balance.
        expect(find.byKey(const Key('results.inductor.total')), findsOne);
        expect(hit('view.results'), findsOneWidget);
        expect(hit('project.calculate'), findsNothing);
        await scrollThrough(tester);

        // Back to the input; the results stay.
        await tapTab(tester, AppView.project);
        expect(hit('project.calculate'), findsOne);
        await tapTab(tester, AppView.results);
        expect(find.byKey(const Key('results.totalW')), findsOne);

        // A command in the conversation: its card stays open.
        await tap(tester, 'chat.bubble');
        await tester.enterText(
          find.byKey(const Key('assistant.input')),
          '/iout 25',
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('assistant.send')));
        await letRustRun(tester);
        await tester.pumpAndSettle();
        expect(hit('assistant.input'), findsOneWidget);
        expect(hit('view.results'), findsNothing);
        await scrollThrough(tester);
        final show = find.byKey(const Key('result.show'));
        await tester.ensureVisible(show);
        await tester.pumpAndSettle();
        await tester.tap(show);
        await tester.pumpAndSettle();
        expect(hit('view.results'), findsOneWidget);
      });

      testWidgets('results view: analytic balance and sweep', (tester) async {
        setScreen(tester, size);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [resultsApiProvider.overrideWithValue(FakeResultsApi())],
            child: l10nApp(
              home: Scaffold(body: ResultsView(project: buckProject)),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('results.totalW')), findsOneWidget);
        await scrollThrough(tester);
        // The device table scrolls sideways instead of overflowing.
        final table = find.byKey(const Key('results.table'));
        await tester.ensureVisible(table);
        expect(tester.getSize(table).width, greaterThan(size.width));
      });

      testWidgets('results view: shooting run with waveforms', (tester) async {
        setScreen(tester, size);
        final api = ControlledApi();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [resultsApiProvider.overrideWithValue(api)],
            child: l10nApp(
              home: Scaffold(
                body: ResultsView(project: buckProject, simulation: shooting),
              ),
            ),
          ),
        );
        await tester.pump();
        // Progress line with the cancel button fits.
        expect(find.byKey(const Key('run.cancel')), findsOneWidget);
        api.runs.single.finish(shootingRun, FakeWaveforms());
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const Key('run.details')));
        await tester.tap(find.byKey(const Key('run.details')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('run.iterations')), findsOneWidget);
        await scrollThrough(tester);
      });

      testWidgets('assistant page: chat with a tool trace', (tester) async {
        final service = await pumpApp(
          tester,
          size,
          assistant: const AssistantSettings(
            mode: AssistantMode.local,
            modelPath: '/models/m.gguf',
          ),
        );
        await scrollThrough(tester);
        await tester.enterText(
          find.byKey(const Key('assistant.input')),
          'Wie hoch sind die Verluste des geöffneten Projekts bei 200 kHz?',
        );
        await tester.tap(find.byKey(const Key('assistant.send')));
        await tester.pump();
        final conn = service.connection;
        conn.push(
          ev(
            AssistantEventKind.toolCallStarted,
            id: 'c1',
            name: 'evaluate_project',
            json: '{"project": "buck", "f_sw": 200000}',
          ),
        );
        conn.push(
          ev(
            AssistantEventKind.toolCallFinished,
            id: 'c1',
            json: '{"total_w": 4.72, "devices": ["hs", "ls"]}',
          ),
        );
        conn.push(
          ev(
            AssistantEventKind.answer,
            text: 'Die Gesamtverluste betragen 4,72 W bei 200 kHz.',
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('assistant.badge.local')), findsOneWidget);
        expect(find.byKey(const Key('assistant.answer.0')), findsOneWidget);
        await tap(tester, 'assistant.trace.0');
        await scrollThrough(tester);

        // The settings of a local model fit as well.
        await openView(tester, AppView.settings);
        await scrollThrough(tester);
        await tap(tester, 'chat.bubble');
        // The conversation is still there (the list was scrolled to its start above).
        await tester.dragUntilVisible(
          find.byKey(const Key('assistant.answer.0')),
          find.byKey(const Key('conversation')),
          const Offset(0, -80),
        );
      });

      testWidgets('keyboard open: input, completions and start page fit', (
        tester,
      ) async {
        await pumpApp(
          tester,
          size,
          assistant: const AssistantSettings(
            mode: AssistantMode.local,
            modelPath: '/models/m.gguf',
          ),
        );
        tester.view.viewInsets = const FakeViewPadding(bottom: 300 * 2.625);
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('assistant.input')), '/');
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('input.completions')), findsOneWidget);
        expect(hit('assistant.send'), findsOneWidget);
        await scrollThrough(tester);
      });
    });
  }

  for (final MapEntry(key: name, value: size) in {
    ...phones,
    ...landscapes,
  }.entries) {
    testWidgets('$name: project dialogs fit the screen', (tester) async {
      await pumpApp(tester, size);
      Future<void> menu(String item) async {
        await tap(tester, 'menu.file');
        await tap(tester, item);
      }

      await menu('menu.new');
      expect(find.byKey(const Key('dialog.new')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('dialog.new.b6')));
      await tap(tester, 'dialog.new.b6');
      await openView(tester, AppView.project);
      expect(find.byKey(const Key('part.diode_c_lower')), findsOneWidget);

      final uniform = find.byKey(const Key('parts.b6Uniform'));
      await tester.ensureVisible(uniform);
      await tester.pumpAndSettle();
      await tester.tap(uniform);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('dialog.b6Uniform')), findsOneWidget);
      await scrollThrough(tester);
      final apply = find.byKey(const Key('dialog.b6Uniform.apply'));
      await tester.ensureVisible(apply);
      await tester.pumpAndSettle();
      await tester.tap(apply);
      await tester.pumpAndSettle();

      // Unsaved changes: the prompt fits as well.
      await tester.enterText(find.byKey(const Key('project.name')), 'Handy');
      await tester.pumpAndSettle();
      await tap(tester, 'chat.bubble');
      await menu('menu.new');
      expect(find.byKey(const Key('dialog.unsaved')), findsOneWidget);
      await tap(tester, 'dialog.unsaved.cancel');

      // Cloud opt-in of the assistant settings.
      await drawer(tester, 'sidebar.settings');
      final cloud = find.byKey(const Key('assistant.mode.cloud'));
      await tester.ensureVisible(cloud);
      await tester.pumpAndSettle();
      await tester.tap(cloud);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('assistant.optIn')), findsOneWidget);
      await scrollThrough(tester);
      await tap(tester, 'assistant.optIn.cancel');
    });
  }

  testWidgets('the long pages have an outline of their sections', (
    tester,
  ) async {
    await pumpApp(tester, const Size(412, 915));
    List<String> outline(AppView view) => [
      for (final rail in tester.widgetList<OutlineRail>(
        find.descendant(
          of: find.byKey(Key('view.${view.name}')),
          matching: find.byType(OutlineRail),
        ),
      ))
        for (final e in rail.entries) e.title,
    ];
    await openView(tester, AppView.project);
    await calculate(tester);
    for (final (view, titles) in [
      (AppView.project, ['Arbeitspunkt', 'Bauteile', 'Thermik', 'Simulation']),
      (AppView.results, ['Verlustbilanz', 'Parameter-Sweep']),
      (AppView.magnetics, ['Kern und Material', 'Wicklung und Luftspalt']),
      (AppView.mission, ['Lastprofil', 'Profil']),
      (AppView.optimizer, ['Parameter', 'Rasterauswertung', 'Optimierung']),
      (AppView.measurement, ['Testsignal', 'Sensor', 'Wandler (ADC)']),
      (AppView.help, ['Eingaben', 'Bericht', 'Dateien']),
      (AppView.settings, ['Einstellungen', 'Sprache', 'Assistent']),
      (AppView.report, ['Eingaben', 'Bauteile', 'Verlustbilanz']),
      (AppView.field, ['Feld 2D', 'Geometrie und Material', 'Feldbild']),
    ]) {
      await openView(tester, view);
      if (const {
        AppView.magnetics,
        AppView.mission,
        AppView.optimizer,
      }.contains(view)) {
        // Before its data is created the page is an empty state with one heading.
        expect(outline(view), isEmpty, reason: view.name);
        await tap(tester, '${view.name}.create');
      }
      await letRustRun(tester, rounds: 5);
      final found = outline(view);
      expect(found.length, greaterThan(1), reason: view.name);
      expect(found, containsAllInOrder(titles), reason: view.name);
    }
    for (final (tab, titles) in [
      ('thermal', ['Randbedingung', 'Temperaturfeld']),
      ('transient', ['Anregung', 'Kurvenformen']),
      ('geometry', ['Vorschau', 'Formen', 'Leiter und Spulen', 'Rechnen']),
    ]) {
      await tapFieldTab(tester, tab);
      expect(outline(AppView.field), containsAllInOrder(titles), reason: tab);
    }
  });

  for (final MapEntry(key: name, value: size) in landscapes.entries) {
    testWidgets('$name: one column, every view fits', (tester) async {
      await pumpApp(
        tester,
        size,
        assistant: const AssistantSettings(
          mode: AssistantMode.local,
          modelPath: '/models/m.gguf',
        ),
      );
      expect(hit('assistant.input'), findsOneWidget);
      expect(find.byKey(const Key('sidebar')), findsNothing);
      await scrollThrough(tester);
      // Its keyboard leaves little more than the input line.
      tester.view.viewInsets = const FakeViewPadding(bottom: 200 * 2.625);
      await tester.enterText(find.byKey(const Key('assistant.input')), '/');
      await tester.pumpAndSettle();
      expect(hit('assistant.input'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('assistant.input')), '');
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();

      await openView(tester, AppView.project);
      expect(hit('assistant.input'), findsNothing);
      await scrollThrough(tester);
      await calculate(tester);
      expect(hit('results.totalW'), findsOne);
      await scrollThrough(tester);
      for (final view in AppView.values) {
        await openView(tester, view);
        await scrollThrough(tester);
      }
      await tapTab(tester, AppView.field);
      for (final tab in ['thermal', 'transient', 'geometry', 'templates']) {
        await tapFieldTab(tester, tab);
        await scrollThrough(tester);
      }
      await tap(tester, 'chat.bubble');
      expect(hit('assistant.input'), findsOneWidget);
      // On the small one the card covers the tab bar; "back" closes it.
      expect(hit('side.tabs'), size.height < 400 ? findsNothing : findsOne);
      await scrollThrough(tester);
      tester.view.viewInsets = const FakeViewPadding(bottom: 200 * 2.625);
      await tester.enterText(find.byKey(const Key('assistant.input')), '/');
      await tester.pumpAndSettle();
      expect(hit('assistant.input'), findsOneWidget);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      await back(tester);
      expect(hit('view.field'), findsOneWidget);
    });
  }
}

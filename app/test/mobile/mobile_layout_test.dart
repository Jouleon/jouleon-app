// Phone layout (V11-APP-01): the app at 360x640 and 412x915 dp portrait and 640x360 dp
// landscape. Shell navigation, project input → results, the results view and the assistant
// page must work there without layout overflow (an overflow fails the test on its own).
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
import 'package:material_ui/material_ui.dart';

import '../assistant/fakes.dart';
import '../project/project_workspace_test.dart'
    show MemoryFileSystem, MemoryRecentStore;
import '../results/fixtures.dart';
import '../results/mode_results_test.dart'
    show ControlledApi, FakeWaveforms, shooting, shootingRun;
import '../settings/mcp_settings_test.dart' show FakeMcpSettingsStore;
import '../support/layout.dart';
import '../support/rust_library.dart';
import '../support/l10n.dart';

/// Phone screens in logical pixels.
const phones = {
  'small 360x640': Size(360, 640),
  'large 412x915': Size(412, 915),
};

/// A phone in landscape: wider than the compact breakpoint, but low.
const landscape = Size(640, 360);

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

/// Selected tab of the narrow project layout: 0 input, 1 results.
int tabIndex(WidgetTester tester) => tester
    .widget<TabBar>(find.byKey(const Key('project.tabs')))
    .controller!
    .index;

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
          classicLayout,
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

  /// Pages of the "More" sheet on phones.
  const morePages = {
    'nav.magnetics',
    'nav.mission',
    'nav.optimizer',
    'nav.buck',
    'nav.settings',
  };

  Future<void> tap(WidgetTester tester, String key) async {
    // On phones the pages that do not fit into the bottom bar sit in the "More" sheet.
    if (morePages.contains(key) &&
        find.byKey(const Key('nav.more')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key('nav.more')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('nav.moreSheet')), findsOneWidget);
    }
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  for (final MapEntry(key: name, value: size) in phones.entries) {
    group(name, () {
      testWidgets('bottom navigation reaches every phone screen', (
        tester,
      ) async {
        await pumpApp(tester, size);
        expect(find.byType(NavigationRail), findsNothing);
        expect(find.byKey(const Key('nav.bar')), findsOneWidget);
        // The magnetics designer, load profile, optimizer, Buck calculator and settings sit
        // in the "More" sheet.
        expect(find.byKey(const Key('nav.buck')), findsNothing);
        for (final k in [
          'nav.project',
          'nav.field',
          'nav.schematic',
          'nav.plot',
          'nav.more',
        ]) {
          expectTouchTarget(
            tester,
            find.ancestor(
              of: find.byKey(Key(k)),
              matching: find.byType(NavigationDestination),
            ),
          );
        }

        // Start page of the project workspace, then the input tab.
        expect(find.byKey(const Key('project.tabs')), findsOneWidget);
        await scrollThrough(tester);
        await tap(tester, 'project.tab.input');
        expect(find.byKey(const Key('project.calculate')), findsOneWidget);
        await scrollThrough(tester);

        // Plot: nothing calculated yet; the menu sheet opens and fits.
        await tap(tester, 'nav.plot');
        expect(find.byKey(const Key('plot.noData')), findsOneWidget);
        await tap(tester, 'plot.menu');
        expect(find.byKey(const Key('plot.sheet')), findsOneWidget);
        await scrollThrough(tester);
        await tester.tapAt(const Offset(10, 10)); // closes the sheet
        await tester.pumpAndSettle();

        await tap(tester, 'nav.field');
        expect(find.byKey(const Key('field.compute')), findsOneWidget);
        await scrollThrough(tester);
        // The thermal, transient and geometry tabs of the field page fit as well.
        for (final tab in ['thermal', 'transient', 'geometry', 'templates']) {
          await tap(tester, 'field.tab.$tab');
          await scrollThrough(tester);
        }
        await tap(tester, 'help.open');
        expect(find.byKey(const Key('help.field')), findsOneWidget);
        await scrollThrough(tester);
        await tester.tap(
          find.byTooltip('Zurück'),
        ); // German, like the app (test/flutter_test_config.dart)
        await tester.pumpAndSettle();

        // The schematic editor in its touch layout: tools, symbol strip, canvas.
        // The default project is a template project: it shows its stored schematic
        // read-only, and the free editor is one tap away.
        await tap(tester, 'nav.schematic');
        expect(
          find.byKey(const Key('schematic.template.hint')),
          findsOneWidget,
        );
        await tap(tester, 'schematic.template.freeEditor');
        expect(find.byKey(const Key('schematic.toolbar')), findsOneWidget);
        expect(find.byKey(const Key('schematic.palette')), findsOneWidget);
        expect(find.byKey(const Key('schematic.touch.view')), findsOneWidget);

        await tap(tester, 'nav.settings');
        expect(find.byKey(const Key('assistant.mode')), findsOneWidget);
        await scrollThrough(tester);

        // Without a configured AI the bar has no assistant (2.13.2); with one it is a
        // destination of its own, see 'assistant page: chat with a tool trace'.
        expect(find.byKey(const Key('nav.assistant')), findsNothing);

        await tap(tester, 'nav.project');
        await tap(tester, 'help.open');
        expect(find.byKey(const Key('help.project')), findsOneWidget);
        await scrollThrough(tester);
      });

      testWidgets('the More sheet opens magnetics, load profile, optimizer and '
          'Buck calculator without overflow', (tester) async {
        await pumpApp(tester, size);
        // Example project with a load profile and an optimizer study.
        for (final (key, page) in [
          ('nav.magnetics', 'magnetics.page'),
          ('nav.mission', 'mission.page'),
          ('nav.optimizer', 'optimizer.page'),
          ('nav.buck', 'buck.page'),
        ]) {
          await tap(tester, key);
          expect(find.byKey(Key(page)), findsOneWidget, reason: key);
          // The bar marks "More" while one of its pages is shown (slot 4: four pages, no
          // assistant without a configured AI).
          expect(
            tester
                .widget<NavigationBar>(find.byKey(const Key('nav.bar')))
                .selectedIndex,
            4,
          );
          await scrollThrough(tester);
        }
        // Help of a "More" page is in the app bar.
        await tap(tester, 'help.open');
        await scrollThrough(tester);
      });

      testWidgets('Calculate switches from the input to the results tab', (
        tester,
      ) async {
        await pumpApp(tester, size);
        await tap(tester, 'project.tab.input');
        // The file menu sits in the app bar.
        await tap(tester, 'menu.file');
        expect(find.byKey(const Key('menu.saveAs')), findsOneWidget);
        await tester.tapAt(Offset.zero);
        await tester.pumpAndSettle();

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
        // Shown (not just built): the results tab is selected.
        expect(tabIndex(tester), 1);
        expect(
          find.byKey(const Key('project.calculate')).hitTestable(),
          findsNothing,
        );
        await scrollThrough(tester);

        // Back to the input; the results stay.
        await tap(tester, 'project.tab.input');
        expect(
          find.byKey(const Key('project.calculate')).hitTestable(),
          findsOne,
        );
        expect(tabIndex(tester), 0);
        await tap(tester, 'project.tab.results');
        expect(tabIndex(tester), 1);
        expect(find.byKey(const Key('results.totalW')), findsOne);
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
        await tap(tester, 'nav.assistant');
        expect(find.byKey(const Key('assistant.badge.local')), findsOneWidget);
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
        expect(find.byKey(const Key('assistant.answer.0')), findsOneWidget);
        await tap(tester, 'assistant.trace.0');
        await scrollThrough(tester);

        // The settings of a local model fit as well.
        await tap(tester, 'nav.settings');
        expect(find.byKey(const Key('assistant.panel')), findsNothing);
        await scrollThrough(tester);
        await tap(tester, 'nav.assistant');
        expect(find.byKey(const Key('assistant.answer.0')), findsOneWidget);

        // Close returns to the screen below.
        await tap(tester, 'assistant.close');
        expect(find.byKey(const Key('assistant.panel')), findsNothing);
        expect(find.byKey(const Key('assistant.mode')), findsOneWidget);
      });
    });
  }

  for (final MapEntry(key: name, value: size) in {
    ...phones,
    'landscape 640x360': landscape,
  }.entries) {
    testWidgets('$name: project dialogs fit the screen', (tester) async {
      await pumpApp(tester, size);
      Future<void> menu(String item) async {
        await tap(tester, 'menu.file');
        await tap(tester, item);
      }

      await tap(tester, 'project.tab.input');
      await menu('menu.new');
      expect(find.byKey(const Key('dialog.new')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('dialog.new.b6')));
      await tap(tester, 'dialog.new.b6');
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
      await menu('menu.new');
      expect(find.byKey(const Key('dialog.unsaved')), findsOneWidget);
      await tap(tester, 'dialog.unsaved.cancel');

      // Cloud opt-in of the assistant settings (phones: in the "More" sheet).
      if (find.byKey(const Key('nav.more')).evaluate().isNotEmpty) {
        await tap(tester, 'nav.more');
      }
      final nav = find.byKey(const Key('nav.settings'));
      await tester.ensureVisible(nav);
      await tester.pumpAndSettle();
      await tester.tap(nav);
      await tester.pumpAndSettle();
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

  group('landscape 640x360', () {
    testWidgets('bottom bar, project tabs and full-screen assistant', (
      tester,
    ) async {
      // A configured AI, so the assistant toggle is offered.
      await pumpApp(
        tester,
        landscape,
        assistant: const AssistantSettings(
          mode: AssistantMode.local,
          modelPath: '/models/m.gguf',
        ),
      );
      // Too low for a rail with nine destinations: they sit in a bar along the bottom edge.
      expect(find.byType(NavigationRail), findsNothing);
      expect(find.byKey(const Key('nav.bar')), findsOneWidget);
      await scrollThrough(tester);
      await tap(tester, 'project.tab.input');
      await scrollThrough(tester);

      await calculate(tester);
      expect(tabIndex(tester), 1);
      expect(find.byKey(const Key('results.totalW')).hitTestable(), findsOne);
      await scrollThrough(tester);

      final settings = find.byKey(const Key('nav.settings'));
      await tester.ensureVisible(settings);
      await tester.pumpAndSettle();
      await tester.tap(settings);
      await tester.pumpAndSettle();
      await scrollThrough(tester);

      final field = find.byKey(const Key('nav.field'));
      await tester.ensureVisible(field);
      await tester.pumpAndSettle();
      await tester.tap(field);
      await tester.pumpAndSettle();
      await scrollThrough(tester);
      for (final tab in ['thermal', 'transient', 'geometry', 'templates']) {
        await tester.tap(find.byKey(Key('field.tab.$tab')));
        await tester.pumpAndSettle();
        await scrollThrough(tester);
      }

      // The assistant replaces the screen (no room for a side panel).
      final toggle = find.byKey(const Key('assistant.toggle'));
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('assistant.panel')), findsOneWidget);
      expect(find.byKey(const Key('field.compute')), findsNothing);
      await scrollThrough(tester);
    });
  });
}

// Start page and help pages with the real Rust library (see test/support/rust_library.dart).
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/app.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/magnetics/magnetics_page.dart';
import 'package:jouleon/src/features/mission/mission_page.dart';
import 'package:jouleon/src/features/optimizer/optimizer_page.dart';
import 'package:jouleon/src/features/project/project_io.dart';
import 'package:jouleon/src/features/schematic/schematic_page.dart';
import 'package:jouleon/src/features/settings/tab_settings.dart';
import 'package:jouleon/src/features/start/start_panel.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:material_ui/material_ui.dart';

import '../support/layout.dart';
import '../support/rust_library.dart';

class _NoRecent implements RecentFilesStore {
  @override
  Future<List<String>> load() async => const [];

  @override
  Future<void> save(List<String> paths) async {}
}

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  Future<void> pumpApp(WidgetTester tester, {Set<AppTab>? tabs}) async {
    tester.view.physicalSize = const Size(1600, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          classicLayout,
          recentFilesStoreProvider.overrideWithValue(_NoRecent()),
          if (tabs != null) initialVisibleTabsProvider.overrideWithValue(tabs),
        ],
        child: const JouleonApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  ProjectState state(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(HomeShell)))
          .read(projectProvider);

  Set<AppTab> visibleTabs(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(HomeShell)))
          .read(visibleTabsProvider);

  /// Pumps (in real time) until the project's results pane shows the total loss, at most 2 s.
  Future<void> waitForResults(WidgetTester tester) async {
    for (
      var i = 0;
      i < 100 && find.byKey(const Key('results.totalW')).evaluate().isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 500));
  }

  /// Waits (in real time) until the example card [id] has opened its project and its results
  /// are calculated.
  Future<void> openExample(WidgetTester tester, String id) async {
    final title = exampleById(id)!.title(currentL10n);
    await tester.ensureVisible(find.byKey(Key('start.example.$id')));
    await tester.tap(find.byKey(Key('start.example.$id')));
    for (var i = 0; i < 100 && state(tester).project.name != title; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(state(tester).project.name, title);
    await waitForResults(tester);
  }

  // assets/examples/ holds copies of examples/projects/ of the umbrella repo jouleon/jouleon;
  // scripts/test-data.sh there checks that they are equal (multi-repo split R5, #324).
  test('bundled examples are the files of assets/examples/', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final files = Directory('assets/examples')
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.jouleon'))
        .map((f) => f.uri.pathSegments.last.replaceAll('.jouleon', ''))
        .toSet();
    expect(exampleProjects.map((e) => e.id).toSet(), files);
    for (final e in exampleProjects) {
      expect(
        await rootBundle.loadString(e.asset),
        File('assets/examples/${e.id}.jouleon').readAsStringSync(),
        reason: '${e.asset} is not the bundled file',
      );
    }
  });

  testWidgets('first start shows the examples and the guided steps', (
    tester,
  ) async {
    await pumpApp(tester);
    expect(find.byKey(const Key('start.panel')), findsOneWidget);
    for (final e in exampleProjects) {
      expect(find.byKey(Key('start.example.${e.id}')), findsOneWidget);
      expect(find.text(e.title(currentL10n)), findsOneWidget);
    }
    expect(find.byKey(const Key('start.new')), findsOneWidget);
    for (var i = 0; i < startSteps.length; i++) {
      expect(find.byKey(Key('start.step.$i')), findsOneWidget);
    }
    expect(find.text('1. Topologie wählen'), findsOneWidget);
    expect(find.text('5. Bericht'), findsOneWidget);
  });

  testWidgets('opening an example and calculating shows its results', (
    tester,
  ) async {
    await pumpApp(tester);
    // The example file is English; the German interface names the project like the card.
    final title = const ExampleProject(id: 'buck-inductor').title(currentL10n);
    expect(title, isNot(startsWith('Example')));
    await tester.tap(find.byKey(const Key('start.example.buck-inductor')));
    for (var i = 0; i < 50 && state(tester).path == null; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
      if (state(tester).project.name == title) break;
    }
    // The example is calculated at once: wait for its results (the spinner never settles).
    await waitForResults(tester);
    final s = state(tester);
    expect(s.project.name, title);
    expect(s.path, isNull); // unsaved copy: "Speichern" asks for a path
    expect(s.dirty, isFalse);
    expect(s.project.study.buck!.inductor, isNotNull);
    expect(find.byKey(const Key('start.panel')), findsNothing);

    await tester.tap(find.byKey(const Key('project.calculate')));
    for (
      var i = 0;
      i < 100 && find.byKey(const Key('results.totalW')).evaluate().isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    // Total loss 10.9017 W from the independent oracle in examples/projects/README.md
    // (shown with the German decimal comma: the tests run with a German system language).
    expect(
      tester.widget<Text>(find.byKey(const Key('results.totalW'))).data,
      '10,9 W',
    );
  });

  testWidgets('a project example is calculated at once and shows results', (
    tester,
  ) async {
    await pumpApp(tester, tabs: defaultVisibleTabs);
    await openExample(tester, 'buck-inductor');
    expect(state(tester).calculated, isNotNull);
    for (
      var i = 0;
      i < 100 && find.byKey(const Key('results.totalW')).evaluate().isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    // Total loss 10.9017 W, the oracle of examples/projects/README.md, without "Calculate".
    expect(
      tester.widget<Text>(find.byKey(const Key('results.totalW'))).data,
      '10,9 W',
    );
    // The project page stays; no other page was switched on.
    expect(visibleTabs(tester), defaultVisibleTabs);
  });

  for (final (id, tab, page) in [
    ('buck-optimizer', AppTab.optimizer, OptimizerPage),
    ('buck-drive-cycle', AppTab.mission, MissionPage),
    ('buck-inductor-design', AppTab.magnetics, MagneticsPage),
  ]) {
    testWidgets('example $id switches on and opens its page', (tester) async {
      await pumpApp(tester, tabs: defaultVisibleTabs);
      expect(find.byKey(Key('nav.${tab.name}')), findsNothing);
      await openExample(tester, id);
      expect(visibleTabs(tester), contains(tab));
      expect(find.byType(page), findsOneWidget);
      expect(find.byKey(Key('nav.${tab.name}')), findsOneWidget);
      // Cheap analytic results wait on the project page.
      expect(state(tester).calculated, isNotNull);
    });
  }

  testWidgets('"More tools" lists the other pages and opens them', (
    tester,
  ) async {
    await pumpApp(tester, tabs: defaultVisibleTabs);
    expect(find.byKey(const Key('start.tools')), findsOneWidget);
    // The developer page is never offered; the project is the page itself.
    expect(find.byKey(const Key('start.tool.buck')), findsNothing);
    expect(find.byKey(const Key('start.tool.project')), findsNothing);
    // Already in the navigation: "Öffnen"; switched off: "Einschalten und öffnen".
    expect(find.byKey(const Key('start.tool.schematic.open')), findsOneWidget);
    expect(find.byKey(const Key('start.tool.plot.open')), findsOneWidget);
    for (final t in [
      AppTab.field,
      AppTab.magnetics,
      AppTab.mission,
      AppTab.optimizer,
      AppTab.measurement,
    ]) {
      expect(find.byKey(Key('start.tool.${t.name}.enable')), findsOneWidget);
    }
    expect(find.text('Einschalten und öffnen'), findsNWidgets(5));

    final enable = find.byKey(const Key('start.tool.optimizer.enable'));
    await tester.ensureVisible(enable);
    await tester.tap(enable);
    await tester.pumpAndSettle();
    expect(visibleTabs(tester), contains(AppTab.optimizer));
    expect(find.byType(OptimizerPage), findsOneWidget);
    expect(find.byKey(const Key('nav.optimizer')), findsOneWidget);

    // Back on the project page, the optimizer is offered with "Öffnen" now.
    await tester.tap(find.byKey(const Key('nav.project')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('start.tool.optimizer.open')), findsOneWidget);
    final open = find.byKey(const Key('start.tool.schematic.open'));
    await tester.ensureVisible(open);
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('nav.schematic')), findsOneWidget);
    expect(find.byType(SchematicPage), findsOneWidget);
  });

  testWidgets('the start page and the guided steps are English in English', (
    tester,
  ) async {
    tester.platformDispatcher.localesTestValue = const [Locale('en')];
    await pumpApp(tester);
    expect(find.text('Welcome to Jouleon'), findsOneWidget);
    expect(find.text('Open an example'), findsOneWidget);
    expect(find.text('1. Choose a topology'), findsOneWidget);
    expect(find.text('5. Report'), findsOneWidget);
    for (final e in exampleProjects) {
      expect(find.text(e.title(currentL10n)), findsOneWidget);
    }
    expect(find.text('Buck 48 V → 12 V with storage inductor'), findsOneWidget);
  });

  testWidgets('the start page comes back through the File menu', (
    tester,
  ) async {
    await pumpApp(tester);
    await tester.tap(find.byKey(const Key('start.close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('start.panel')), findsNothing);
    await tester.tap(find.byKey(const Key('menu.file')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('menu.start')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('start.panel')), findsOneWidget);
  });

  testWidgets('"?" opens the help page of the current screen', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byKey(const Key('help.open')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('help.project')), findsOneWidget);
    expect(find.text('Hilfe: Projekt'), findsOneWidget);
    await tester.tap(
      find.byTooltip('Zurück'),
    ); // German, like the app (test/flutter_test_config.dart)
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('nav.field')));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.f1);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('help.field')), findsOneWidget);
  });

  // V23-APP-05: one example per new template with a stored layout; each opens, has a schematic
  // and calculates (the values themselves are Rust's, checked against oracles in the core).
  for (final (id, topology) in [
    ('boost-converter', Topology.boost),
    ('dab-800v-400v', Topology.dab),
    ('full-bridge-dc-dc', Topology.fullBridge),
    ('flyback-converter', Topology.flyback),
    ('push-pull-converter', Topology.pushPull),
    ('cllc-converter', Topology.cllc),
    ('bidirectional-cll', Topology.bidirectionalCll),
  ]) {
    test('example $id opens and calculates', () async {
      final json = File('assets/examples/$id.jouleon').readAsStringSync();
      final file = projectFileFromJson(json: json);
      expect(file.project.study.topology, topology);
      expect(file.project.study.schematic, isNotNull);
      expect(file.project.name, startsWith('Example: '));
      final b = await projectEvaluate(project: file.project);
      expect(b.totalW, greaterThan(0));
      expect(b.clampW != null, topology == Topology.flyback);
    });
  }
}

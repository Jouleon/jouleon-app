// Study pages on a phone (issue #277): magnetics designer, load profile (mode 4), optimizer
// and Buck calculator at 360x640 dp portrait with filled example projects, against the real
// Rust library. Forms and results must fit in one column (a layout overflow fails the test on
// its own); the optimizer limits its grid by device and can be cancelled; the heat map shows
// a cell's value on tap and zooms with a pinch.
// Needs `cargo build -p jouleon-ffi` first (see test/support/rust_library.dart).
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/device_limits.dart';
import 'package:jouleon/src/features/buck/buck_page.dart';
import 'package:jouleon/src/features/magnetics/magnetics_page.dart';
import 'package:jouleon/src/features/mission/mission_page.dart';
import 'package:jouleon/src/features/optimizer/optimizer_page.dart';
import 'package:jouleon/src/features/optimizer/surrogate_run.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/sweep/sweep_model.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:material_ui/material_ui.dart';

import '../support/l10n.dart';
import '../support/rust_library.dart';
import 'mobile_layout_test.dart' show scrollThrough, setScreen;

String example(String name) =>
    File('../examples/projects/$name.jouleon').readAsStringSync();

const phone = Size(360, 640);

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  tearDown(() => DeviceResources.current = null);

  Future<ProviderContainer> pump(
    WidgetTester tester,
    Widget page, {
    String? project,
  }) async {
    setScreen(tester, phone);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    if (project != null) {
      container.read(projectProvider.notifier).openExample(project);
    }
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: l10nApp(home: Scaffold(body: page)),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  Future<void> waitFor(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 1500 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(done(), isTrue, reason: 'async run did not finish');
  }

  /// Scrolls the page's list until [key] is built and on screen (lists build lazily).
  Future<Finder> reveal(WidgetTester tester, String key) async {
    final f = find.byKey(Key(key));
    if (f.evaluate().isEmpty) {
      // Jump the page's own list (the outermost one) down until [key] is built; a drag could
      // land on an inner list such as the profile table.
      final list = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byType(ListView).first,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      final pos = list.position;
      for (var i = 0; i < 60 && f.evaluate().isEmpty; i++) {
        pos.jumpTo((pos.pixels + 200).clamp(0, pos.maxScrollExtent));
        await tester.pump();
      }
    }
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    return f;
  }

  Future<void> tapVisible(WidgetTester tester, String key) async {
    await tester.tap(await reveal(tester, key));
    await tester.pump();
  }

  testWidgets('magnetics designer: evaluate and propose in one column', (
    tester,
  ) async {
    await pump(
      tester,
      MagneticsPage(onOpenField: () {}),
      project: example('buck-inductor-design'),
    );
    await scrollThrough(tester);
    await tapVisible(tester, 'magnetics.evaluate');
    await waitFor(
      tester,
      () =>
          find.byKey(const Key('magnetics.result')).evaluate().isNotEmpty ||
          find.byKey(const Key('magnetics.error')).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('magnetics.result')), findsOneWidget);
    await tapVisible(tester, 'magnetics.propose');
    await waitFor(
      tester,
      () => find
          .byKey(const Key('magnetics.proposalSummary'))
          .evaluate()
          .isNotEmpty,
    );
    await tester.pumpAndSettle();
    await scrollThrough(tester);
  });

  testWidgets('load profile: table, run and results fit', (tester) async {
    final c = await pump(
      tester,
      const MissionPage(),
      project: example('buck-drive-cycle'),
    );
    expect(find.byKey(const Key('mission.table')), findsOneWidget);
    await scrollThrough(tester);
    await tapVisible(tester, 'mission.run');
    await waitFor(tester, () => !c.read(missionRunProvider).running);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('mission.error')), findsNothing);
    await scrollThrough(tester);
  });

  testWidgets(
    'optimizer sweep: device grid limit, heat map tap and pinch zoom',
    (tester) async {
      // A phone with 8 cores: 8 · 125 = 1000 grid points, so 31 values for two parameters.
      DeviceResources.current = const DeviceResources(
        totalMemory: 8 << 30,
        availableMemory: 4 << 30,
        cores: 8,
      );
      final c = await pump(
        tester,
        const OptimizerPage(),
        project: example('buck-optimizer'),
      );
      await tester.tap(find.byKey(const Key('optimizer.addParam')));
      await tester.pumpAndSettle();
      await reveal(tester, 'optimizer.lower.1');
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('optimizer.lower.1')),
          matching: find.byType(TextField),
        ),
        '10',
      );
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('optimizer.upper.1')),
          matching: find.byType(TextField),
        ),
        '20',
      );
      // The page's list builds lazily and grows on the way: reveal the panel first.
      await reveal(tester, 'sweep.panel');
      await tapVisible(tester, 'sweep.add');
      await tester.pumpAndSettle();
      Future<void> points(String n) async {
        for (final k in [0, 1]) {
          await reveal(tester, 'sweep.points.$k');
          await tester.enterText(
            find.descendant(
              of: find.byKey(Key('sweep.points.$k')),
              matching: find.byType(TextField),
            ),
            n,
          );
          await tester.pump();
        }
      }

      // 101 × 101 values exceed the device budget: the panel says so and does not run.
      await points('101');
      expect(find.textContaining('höchstens 1000'), findsOneWidget);
      final run = await reveal(tester, 'sweep.run');
      expect(tester.widget<FilledButton>(run).onPressed, isNull);
      // 31 × 31 = 961 fit.
      await points('31');
      await tapVisible(tester, 'sweep.run');
      await waitFor(tester, () => !c.read(projectSweepRunProvider).running);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sweep.error')), findsNothing);
      expect(
        c.read(projectSweepRunProvider).result!.out.points,
        hasLength(31 * 31),
      );

      final map = await reveal(tester, 'optimizer.heatmap.touch');
      final hint = tester
          .widget<Text>(find.byKey(const Key('optimizer.heatmapTip')))
          .data;
      await tester.tap(map);
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const Key('optimizer.heatmapTip'))).data,
        isNot(hint),
      );
      expect(find.byKey(const Key('optimizer.heatmap.zoom')), findsOneWidget);
      // Pinch: two fingers move apart, the view zooms in.
      final center = tester.getCenter(map);
      final a = await tester.startGesture(center - const Offset(20, 0));
      final b = await tester.startGesture(center + const Offset(20, 0));
      await a.moveBy(const Offset(-40, 0));
      await b.moveBy(const Offset(40, 0));
      await a.up();
      await b.up();
      await tester.pumpAndSettle();
      final transform = tester.widget<Transform>(
        find
            .descendant(
              of: find.byKey(const Key('optimizer.heatmap.zoom')),
              matching: find.byType(Transform),
            )
            .first,
      );
      expect(transform.transform.getMaxScaleOnAxis(), greaterThan(1.2));
      await scrollThrough(tester);
    },
  );

  testWidgets('optimizer: a running sweep shows the cancel button', (
    tester,
  ) async {
    final c = await pump(
      tester,
      const OptimizerPage(),
      project: example('buck-optimizer'),
    );
    await tapVisible(tester, 'sweep.add');
    await tester.pumpAndSettle();
    await reveal(tester, 'sweep.points.0');
    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('sweep.points.0')),
        matching: find.byType(TextField),
      ),
      '101',
    );
    await tester.pump();
    await tapVisible(tester, 'sweep.run');
    await tester.tap(await reveal(tester, 'run.cancel'));
    await waitFor(tester, () => !c.read(projectSweepRunProvider).running);
    await tester.pumpAndSettle();
    final st = c.read(projectSweepRunProvider);
    expect(st.error == 'Abgebrochen.' || st.result != null, isTrue);
  });

  testWidgets('optimizer surrogate: options, run, table and plot fit', (
    tester,
  ) async {
    final c = await pump(
      tester,
      const OptimizerPage(),
      project: example('buck-optimizer'),
    );
    await tapVisible(tester, 'optimizer.surrogate.switch');
    await tester.pumpAndSettle();
    // A second parameter, so the table has two parameter columns.
    await tapVisible(tester, 'optimizer.addParam');
    await tester.pumpAndSettle();
    await reveal(tester, 'optimizer.lower.1');
    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('optimizer.lower.1')),
        matching: find.byType(TextField),
      ),
      '10',
    );
    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('optimizer.upper.1')),
        matching: find.byType(TextField),
      ),
      '20',
    );
    await tester.pump();
    await reveal(tester, 'optimizer.surrogate.model');
    await scrollThrough(tester);
    await tapVisible(tester, 'optimizer.run');
    await waitFor(tester, () => !c.read(surrogateRunProvider).running);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('optimizer.surrogate.error')), findsNothing);
    await reveal(tester, 'optimizer.surrogate.plot');
    await reveal(tester, 'optimizer.surrogate.table');
    await tapVisible(tester, 'optimizer.surrogate.showInitial');
    await tester.pumpAndSettle();
    await scrollThrough(tester);
  });

  testWidgets('Buck calculator stacks inputs above results', (tester) async {
    await pump(tester, const BuckPage());
    await scrollThrough(tester);
  });
}

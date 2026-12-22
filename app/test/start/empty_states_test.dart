// Empty states of the study pages (optimizer, magnetics, load profile) in the app shell with
// the real Rust library: each says what the page is for and offers the next step and its
// example. Needs `cargo build -p jouleon-ffi` first (see test/support/rust_library.dart).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/app.dart';
import 'package:jouleon/src/features/optimizer/optimizer_page.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/project/project_io.dart';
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

  Future<ProviderContainer> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1600, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          classicLayout,
          recentFilesStoreProvider.overrideWithValue(_NoRecent()),
        ],
        child: const JouleonApp(),
      ),
    );
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(tester.element(find.byType(HomeShell)));
  }

  /// Lets the async example loading and the results evaluation run.
  Future<void> settleAsync(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 200 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(done(), isTrue);
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets('empty optimizer: purpose, create and its example', (
    tester,
  ) async {
    final c = await pumpApp(tester);
    await tester.tap(find.byKey(const Key('nav.optimizer')));
    await tester.pumpAndSettle();
    expect(c.read(projectProvider).project.optimizer, isNull);
    expect(find.byKey(const Key('optimizer.empty')), findsOneWidget);
    expect(find.textContaining('Der Optimierer variiert'), findsOneWidget);
    expect(find.byKey(const Key('optimizer.create')), findsOneWidget);

    await tester.tap(find.byKey(const Key('optimizer.openExample')));
    await settleAsync(
      tester,
      () => c.read(projectProvider).project.optimizer != null,
    );
    expect(c.read(projectProvider).project.name, contains('Schaltfrequenz'));
    // Still (again) on the optimizer page, now with the example's settings.
    expect(find.byType(OptimizerPage), findsOneWidget);
    expect(find.byKey(const Key('optimizer.empty')), findsNothing);
  });

  testWidgets('magnetics without a buck: new buck project, then a design', (
    tester,
  ) async {
    final c = await pumpApp(tester);
    c.read(projectProvider.notifier).newProject(Topology.halfBridge);
    await tester.tap(find.byKey(const Key('nav.magnetics')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('magnetics.noBuck')), findsOneWidget);
    expect(find.byKey(const Key('magnetics.openExample')), findsOneWidget);

    await tester.tap(find.byKey(const Key('magnetics.newBuck')));
    await tester.pumpAndSettle();
    expect(c.read(projectProvider).project.study.topology, Topology.buck);
    expect(find.byKey(const Key('magnetics.noBuck')), findsNothing);
    expect(find.byKey(const Key('magnetics.noDesign')), findsOneWidget);
    await tester.tap(find.byKey(const Key('magnetics.create')));
    await tester.pumpAndSettle();
    expect(
      c.read(projectProvider).project.study.buck!.inductor!.design,
      isNotNull,
    );
  });

  testWidgets('empty load profile offers the drive-cycle example', (
    tester,
  ) async {
    final c = await pumpApp(tester);
    await tester.tap(find.byKey(const Key('nav.mission')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('mission.empty')), findsOneWidget);
    expect(find.byKey(const Key('mission.create')), findsOneWidget);
    await tester.tap(find.byKey(const Key('mission.openExample')));
    await settleAsync(
      tester,
      () => c.read(projectProvider).project.loadProfile != null,
    );
    expect(find.byKey(const Key('mission.empty')), findsNothing);
    expect(find.byKey(const Key('mission.table')), findsOneWidget);
  });
}

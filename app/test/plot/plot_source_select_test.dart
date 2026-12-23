// Plot source selection in the app shell with the real Rust library (B13 of the 2.15 review):
// after a schematic run the plot page shows that run instead of the empty project source, and
// sources without data are marked "(keine Daten)" in the source list.
// Needs `cargo build -p jouleon-ffi` first (see test/support/rust_library.dart).
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/app.dart';
import 'package:jouleon/src/features/plot/plot_controller.dart';
import 'package:jouleon/src/features/project/project_io.dart';
import 'package:jouleon/src/features/schematic/schematic_api.dart';
import 'package:jouleon/src/features/schematic/schematic_controller.dart';
import 'package:jouleon/src/features/schematic/schematic_run.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/rust/schematic.dart';
import 'package:jouleon/src/shell/app_view.dart';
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
        overrides: [recentFilesStoreProvider.overrideWithValue(_NoRecent())],
        child: const JouleonApp(),
      ),
    );
    await tester.pumpAndSettle();
    await openView(tester, AppView.project);
    return appContainer(tester);
  }

  /// Loads the buck fixture into the editor and runs it (periodic steady state) to the end.
  Future<void> runSchematic(WidgetTester tester, ProviderContainer c) async {
    final json = File(
      '../jouleon-ffi/tests/shared/jouleon-io/data/schematic_buck.jsch.json',
    ).readAsStringSync();
    c
        .read(schematicProvider.notifier)
        .load(c.read(schematicApiProvider).fromJson(json));
    final run = c.read(schematicRunProvider.notifier);
    run.set(
      c
          .read(schematicRunProvider)
          .copyWith(analysis: SchematicAnalysis.periodicShooting, hMax: 0.1e-6),
    );
    run.start();
    for (
      var i = 0;
      i < 500 && c.read(schematicRunProvider).phase != SchematicRunPhase.done;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(c.read(schematicRunProvider).phase, SchematicRunPhase.done);
    await tester.pump();
  }

  testWidgets('a schematic run replaces the empty project source', (
    tester,
  ) async {
    final c = await pumpApp(tester);
    // The analytic calculation has no waveforms.
    await tester.tap(find.byKey(const Key('project.calculate')));
    final results = find.byKey(const Key('results.totalW'));
    for (var i = 0; i < 100 && results.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await openView(tester, AppView.plot);
    await tester.pump();
    await tester.pump();
    expect(c.read(plotControllerProvider).source, PlotSourceKind.project);
    expect(find.byKey(const Key('plot.noData')), findsOneWidget);

    // The run finishes while the plot page is shown: the empty source gives way.
    await runSchematic(tester, c);
    await tester.pump();
    expect(c.read(plotControllerProvider).source, PlotSourceKind.schematic);
    expect(find.byKey(const Key('plot.noData')), findsNothing);

    // The source list marks the project (analytic) as without data.
    await tester.tap(find.byKey(const Key('plot.menu')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('plot.status')), findsOneWidget);
    await tester.tap(find.byKey(const Key('plot.source')));
    await tester.pumpAndSettle();
    expect(
      find.text('Projekt (letzte Berechnung) (keine Daten)'),
      findsWidgets,
    );
    expect(find.byKey(const Key('plot.source.field.noData')), findsWidgets);
    expect(find.byKey(const Key('plot.source.schematic')), findsWidgets);
    // A choice by hand stays while nothing new is calculated.
    await tester.tap(find.byKey(const Key('plot.source.field.noData')).last);
    await tester.pumpAndSettle();
    expect(c.read(plotControllerProvider).source, PlotSourceKind.field);
  });

  testWidgets('opening the plot page after a run shows that run', (
    tester,
  ) async {
    final c = await pumpApp(tester);
    await runSchematic(tester, c);
    expect(c.read(plotControllerProvider).source, PlotSourceKind.project);
    await openView(tester, AppView.plot);
    await tester.pump();
    await tester.pump();
    expect(c.read(plotControllerProvider).source, PlotSourceKind.schematic);
    expect(find.byKey(const Key('plot.noData')), findsNothing);

    // Back to the project and again to the plot without a new run: the choice stays.
    c.read(plotControllerProvider.notifier).setSource(PlotSourceKind.sweep);
    await openView(tester, AppView.project);
    await tester.pump();
    await openView(tester, AppView.plot);
    await tester.pump();
    await tester.pump();
    // The sweep has no data, so the newest source with data is shown again.
    expect(c.read(plotControllerProvider).source, PlotSourceKind.schematic);
  });
}

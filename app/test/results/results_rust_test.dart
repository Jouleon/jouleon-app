// Results screen through the real Rust library: the totals and T_j shown are the values that
// project_evaluate returns, formatted. Needs `cargo build -p jouleon-ffi` first
// (see test/support/rust_library.dart).
import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/results/results_view.dart';
import 'package:jouleon/src/features/project/project_edit.dart'
    show topologyAvailable;
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/units.dart';
import 'package:material_ui/material_ui.dart';

import '../support/rust_library.dart';
import '../support/l10n.dart';

Future<void> main() async {
  // Initialised before the tests are declared: which templates exist and are calculated
  // comes from the template registry of Rust (`topologyAvailable`).
  await RustLib.init(externalLibrary: ExternalLibrary.open(rustLibraryPath()));

  // Every template the registry marks as calculated (`topologyAvailable`).
  for (final topology in Topology.values.where(
    (t) => t != Topology.circuit && topologyAvailable(t),
  )) {
    testWidgets('$topology: shown values equal project_evaluate', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1400, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final project = projectNew(topology: topology);
      final expected = (await tester.runAsync(
        () => projectEvaluate(project: project),
      ))!;
      await tester.pumpWidget(
        ProviderScope(
          child: l10nApp(
            home: Scaffold(body: ResultsView(project: project)),
          ),
        ),
      );
      // The Rust call completes on a real thread, outside the fake test clock.
      final totalKey = find.byKey(const Key('results.totalW'));
      for (var i = 0; i < 100 && totalKey.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(
        tester.widget<Text>(totalKey).data,
        formatSi(expected.totalW, 'W'),
      );
      final table = find.byKey(const Key('results.table'));
      for (final d in expected.devices) {
        expect(
          find.descendant(of: table, matching: find.text(formatCelsius(d.tJ))),
          findsWidgets,
        );
      }
      if (expected.tSink != null) {
        expect(
          tester.widget<Text>(find.byKey(const Key('results.tSink'))).data,
          formatCelsius(expected.tSink!),
        );
      }
    });
  }
  testWidgets('flyback: the RCD clamp is its own row and the rows add up', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final project = projectNew(topology: Topology.flyback);
    final expected = (await tester.runAsync(
      () => projectEvaluate(project: project),
    ))!;
    expect(expected.clampW, isNotNull);
    expect(expected.clampW, greaterThan(0));
    await tester.pumpWidget(
      ProviderScope(
        child: l10nApp(
          home: Scaffold(body: ResultsView(project: project)),
        ),
      ),
    );
    final totalKey = find.byKey(const Key('results.totalW'));
    for (var i = 0; i < 100 && totalKey.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(find.byKey(const Key('results.clamp.total')), findsOneWidget);
    expect(find.text('RCD-Klemmschaltung'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('results.clamp.total'))).data,
      formatSi(expected.clampW!, 'W'),
    );
    // The rows add up to the total (checked on the values, not the formatted texts).
    final rows =
        expected.devices.fold<double>(0, (s, d) => s + d.totalW) +
        (expected.inductor?.totalW ?? 0) +
        expected.clampW!;
    expect(rows, closeTo(expected.totalW, expected.totalW * 1e-9));
  });

  testWidgets('a template without a clamp has no clamp row', (tester) async {
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final project = projectNew(topology: Topology.dab);
    await tester.pumpWidget(
      ProviderScope(
        child: l10nApp(
          home: Scaffold(body: ResultsView(project: project)),
        ),
      ),
    );
    final totalKey = find.byKey(const Key('results.totalW'));
    for (var i = 0; i < 100 && totalKey.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(totalKey, findsOneWidget);
    expect(find.byKey(const Key('results.clamp.total')), findsNothing);
  });

  testWidgets('buck in mode shooting: shown values equal project_run', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final json = File(
      '../crates/jouleon-ffi/tests/shared/jouleon-io/data/v4_buck_switching.jouleon',
    ).readAsStringSync();
    final read = projectFileFromJson(json: json);
    final file = ProjectFileDto(
      project: read.project,
      simulation: SimulationDto(
        mode: SimulationModeDto.shooting,
        cOut: read.simulation.cOut,
      ),
    );
    final expected = (await tester.runAsync(() => projectRun(file: file)))!;
    await tester.pumpWidget(
      ProviderScope(
        child: l10nApp(
          home: Scaffold(
            body: ResultsView(
              project: file.project,
              simulation: file.simulation,
            ),
          ),
        ),
      ),
    );
    final plot = find.byKey(const Key('waveform.plot'));
    for (var i = 0; i < 200 && plot.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(
      tester.widget<Text>(find.byKey(const Key('results.totalW'))).data,
      formatSi(expected.balance.totalW, 'W'),
    );
    await tester.ensureVisible(find.byKey(const Key('run.details')));
    await tester.tap(find.byKey(const Key('run.details')));
    await tester.pump(const Duration(seconds: 1));
    expect(
      tester.widget<Text>(find.byKey(const Key('run.mode'))).data,
      'Eingeschwungen',
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('run.energyResidual'))).data,
      formatSi(expected.periodic!.energyResidual, 'W'),
    );
    // The Rust core reports how long it computed (machine-dependent, so only shown).
    expect(find.byKey(const Key('run.computeTime')), findsOneWidget);
    expect(find.byKey(const Key('results.compare.total')), findsOneWidget);
    expect(plot, findsOneWidget);
    expect(find.byKey(const Key('waveform.signal.I(L)')), findsOneWidget);
  });
}

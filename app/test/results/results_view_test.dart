// Widget tests of the results screen with a fake bridge (no Rust): the numbers shown are the
// Rust values from the fixture, formatted; only the share part/total is computed in Dart.
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:jouleon/src/features/results/results_format.dart';
import 'package:jouleon/src/features/results/results_providers.dart';
import 'package:jouleon/src/features/results/results_view.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/widgets/line_plot.dart';
import 'package:material_ui/material_ui.dart';

import 'fixtures.dart';
import '../support/l10n.dart';
import '../support/rust_library.dart';

Future<FakeResultsApi> pumpResults(
  WidgetTester tester, {
  FakeResultsApi? api,
}) async {
  tester.view.physicalSize = const Size(1400, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final fake = api ?? FakeResultsApi();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [resultsApiProvider.overrideWithValue(fake)],
      child: l10nApp(
        home: Scaffold(body: ResultsView(project: buckProject)),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return fake;
}

Finder inRow(String id, String text) => find.descendant(
  of: find.byKey(ValueKey('results.row.$id')),
  matching: find.text(text),
);

void main() {
  // The role labels of v2.3.0 templates come from the template registry of Rust.
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  testWidgets('table and totals show the Rust values', (tester) async {
    await pumpResults(tester);
    expect(
      tester.widget<Text>(find.byKey(const Key('results.totalW'))).data,
      '4,72 W',
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('results.efficiency'))).data,
      '–',
    );
    expect(find.byKey(const Key('results.tSink')), findsNothing);
    expect(
      tester.widget<Text>(find.byKey(const Key('results.table.total'))).data,
      '4,72 W',
    );

    // DataRow keys are not widgets; find the cells through the row text instead.
    final table = find.byKey(const Key('results.table'));
    for (final t in [
      'High-Side', 'hs · example-a', '850 mW', '1,5 W', '2,35 W', '61,0 °C',
      '49,8 %', // 2,35 / 4,72
      'Low-Side', 'ls · example-b', '2,25 W', '120 mW', '2,37 W', '71,0 °C',
      '50,2 %', // 2,37 / 4,72
    ]) {
      expect(
        find.descendant(of: table, matching: find.text(t)),
        findsOneWidget,
        reason: t,
      );
    }
    // Zero switching (low side) and zero recovery (high side).
    expect(
      find.descendant(of: table, matching: find.text('0 W')),
      findsNWidgets(2),
    );
  });

  testWidgets('shared heat sink shows T_sink and a given efficiency', (
    tester,
  ) async {
    await pumpResults(
      tester,
      api: FakeResultsApi(
        balance: LossBalance(
          warnings: [],
          devices: buckBalance.devices,
          totalW: 4.72,
          tSink: 55.3,
          efficiency: 0.9876,
        ),
      ),
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('results.tSink'))).data,
      '55,3 °C',
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('results.efficiency'))).data,
      '98,8 %',
    );
  });

  testWidgets('a Rust error is shown', (tester) async {
    await pumpResults(
      tester,
      api: FakeResultsApi(evaluateError: 'v_out must be below v_in'),
    );
    expect(
      find.text('Berechnung fehlgeschlagen: v_out muss kleiner als v_in sein.'),
      findsOne,
    );
  });

  testWidgets('sweep passes the range to Rust and plots with a gap', (
    tester,
  ) async {
    final fake = await pumpResults(tester);
    await tester.enterText(find.byKey(const Key('sweep.from')), '10');
    await tester.enterText(find.byKey(const Key('sweep.to')), '50');
    await tester.enterText(find.byKey(const Key('sweep.n')), '5');
    await tester.tap(find.byKey(const Key('sweep.run')));
    await tester.pumpAndSettle();

    expect(fake.sweeps.single, (SweepParam.loadCurrent, 10.0, 50.0, 5));
    expect(find.textContaining('1 von 5 Punkten nicht berechenbar'), findsOne);
    for (final l in ['Gesamt', 'High-Side', 'Low-Side']) {
      expect(
        find.descendant(
          of: find.byKey(const Key('sweep.lossPlot')),
          matching: find.text(l),
        ),
        findsOne,
      );
    }
    final loss = tester.state<LinePlotState>(
      find.byKey(const Key('sweep.lossPlot')),
    );
    final total = loss.allSamples.first;
    expect(total.x, [10, 20, 30, 40, 50]);
    expect(total.y[0], 31); // 3·v + 1 from the fake balance
    expect(total.y[2], isNaN); // failed point → gap
    final tj = tester.state<LinePlotState>(
      find.byKey(const Key('sweep.tjPlot')),
    );
    expect(tj.allSamples.map((s) => s.y[4]), [140, 190]);

    // Cursor read-out at x = 20 (a quarter of the data area right of the 72 px axis).
    final box = tester.getRect(find.byKey(const Key('sweep.lossPlot')));
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(gesture.removePointer);
    await gesture.addPointer(location: box.topLeft + const Offset(1, 1));
    await gesture.moveTo(box.topLeft + Offset(72 + (box.width - 72) / 4, 50));
    await tester.pump();
    final readout = find.byKey(const Key('linePlot.readout'));
    expect(readout, findsOne);
    for (final t in [
      '20 A',
      'Gesamt: 61 W',
      'High-Side: 21 W',
      'Low-Side: 40 W',
    ]) {
      expect(
        find.descendant(of: readout, matching: find.text(t)),
        findsOne,
        reason: t,
      );
    }
  });

  testWidgets('invalid sweep input is rejected before calling Rust', (
    tester,
  ) async {
    final fake = await pumpResults(tester);
    await tester.enterText(find.byKey(const Key('sweep.from')), '5');
    await tester.enterText(find.byKey(const Key('sweep.to')), '5');
    await tester.tap(find.byKey(const Key('sweep.run')));
    await tester.pump();
    expect(find.byKey(const Key('sweep.inputError')), findsOne);
    await tester.enterText(find.byKey(const Key('sweep.to')), '9');
    await tester.enterText(find.byKey(const Key('sweep.n')), '1');
    await tester.tap(find.byKey(const Key('sweep.run')));
    await tester.pump();
    expect(find.byKey(const Key('sweep.inputError')), findsOne);
    expect(fake.sweeps, isEmpty);
  });

  testWidgets('model warnings are shown next to the results in German', (
    tester,
  ) async {
    await pumpResults(
      tester,
      api: FakeResultsApi(
        balance: LossBalance(
          warnings: const [
            'core loss outside the Steinmetz fit range: frequency 500000 Hz is '
                'outside [25000, 200000] Hz; the Steinmetz value is extrapolated',
          ],
          devices: buckBalance.devices,
          totalW: 4.72,
        ),
      ),
    );
    expect(find.byKey(const Key('results.warnings')), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('results.warning.0'))).data,
      startsWith('• Kernverluste außerhalb des Steinmetz-Fitbereichs'),
    );
  });

  testWidgets('no warning card without warnings', (tester) async {
    await pumpResults(tester);
    expect(find.byKey(const Key('results.warnings')), findsNothing);
  });

  testWidgets('a sweep with Von > Bis is an input error, not swapped', (
    tester,
  ) async {
    final fake = await pumpResults(tester);
    await tester.enterText(find.byKey(const Key('sweep.from')), '20');
    await tester.enterText(find.byKey(const Key('sweep.to')), '5');
    await tester.tap(find.byKey(const Key('sweep.run')));
    await tester.pump();
    expect(
      tester.widget<Text>(find.byKey(const Key('sweep.inputError'))).data,
      '„Von“ muss kleiner als „Bis“ sein',
    );
    expect(fake.sweeps, isEmpty);
  });

  test('only parameters of the topology are offered', () {
    List<SweepParam> of(Topology t) =>
        sweepParamsFor(t).map((p) => p.param).toList();
    for (final t in [Topology.buck, Topology.halfBridge]) {
      expect(of(t), [
        SweepParam.loadCurrent,
        SweepParam.switchingFrequency,
        SweepParam.inputVoltage,
        SweepParam.outputVoltage,
        SweepParam.rippleCurrent,
        SweepParam.ambientTemperature,
      ]);
    }
    expect(of(Topology.b6), [
      SweepParam.loadCurrent,
      SweepParam.switchingFrequency,
      SweepParam.inputVoltage,
      SweepParam.modulationIndex,
      SweepParam.powerFactor,
      SweepParam.ambientTemperature,
    ]);
  });

  test('role labels and percentages', () {
    setActiveLanguageCode('de');
    expect(roleLabel('high_side'), 'High-Side');
    expect(roleLabel('igbt_a_upper'), 'IGBT A oben');
    expect(roleLabel('diode_c_lower'), 'Diode C unten');
    expect(roleLabel('something_else'), 'something_else');
    expect(formatPercent(0.25), '25,0 %');
    expect(formatPercent(displayShare(1, 0)), '–');
  });

  test('role labels, percentages and sweep labels in English', () {
    setActiveLanguageCode('en');
    expect(roleLabel('high_side'), 'High side');
    expect(roleLabel('igbt_a_upper'), 'IGBT A upper');
    expect(roleLabel('diode_c_lower'), 'Diode C lower');
    expect(formatPercent(0.25), '25.0 %');
    final b6 = sweepParamsFor(Topology.b6).map((p) => p.label).toList();
    expect(b6.first, 'Load current (peak)');
    expect(b6, contains('Power factor cos φ'));
  });
}

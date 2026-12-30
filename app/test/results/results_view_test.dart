// Widget tests of the results screen with a fake bridge (no Rust): the numbers shown are the
// Rust values from the fixture, formatted; only the share part/total is computed in Dart.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:jouleon/src/features/results/results_format.dart';
import 'package:jouleon/src/features/results/results_providers.dart';
import 'package:jouleon/src/features/results/results_view.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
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
      // One prefix per column: 0,85 W under 2,25 W (not 850 mW), 0 mW above 120 mW.
      'High-Side', 'MOSFET · example-a', '0,85 W', '1,5 W', '2,35 W', '61,0 °C',
      '49,8 %', // 2,35 / 4,72
      'Low-Side', 'MOSFET · example-b', '2,25 W', '120 mW', '2,37 W', '71,0 °C',
      '50,2 %', // 2,37 / 4,72
    ]) {
      expect(
        find.descendant(of: table, matching: find.text(t)),
        findsOneWidget,
        reason: t,
      );
    }
    // The internal placement ids (`hs`, `ls`) stay out of the table (#346): the sub-line
    // shows the device class and the library part.
    expect(
      find.descendant(
        of: table,
        matching: find.textContaining(RegExp(r'\b(hs|ls)\b')),
      ),
      findsNothing,
    );
    // Zero switching (low side) and zero recovery (high side), each with the prefix of its column. Nothing
    // says that the recovery is part of the switching loss.
    expect(
      find.descendant(of: table, matching: find.text('0 W')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: table, matching: find.text('0 mW')),
      findsOneWidget,
    );
    expect(find.text('in Schalten enthalten'), findsNothing);
    expect(find.byKey(const Key('results.recoveryNote')), findsNothing);
  });

  for (final (place, partner, watts, cell) in [
    (
      RecoveryPlace.inSwitching,
      DeviceKind.mosfet,
      0.0,
      'in Schalten enthalten',
    ),
    // The heat in the diode is a loss of its own next to the share in the switch.
    (RecoveryPlace.inSwitching, DeviceKind.diode, 1.0, 'in Schalten enthalten'),
    (RecoveryPlace.absent, DeviceKind.diode, 0.0, 'keine'),
    (RecoveryPlace.notCounted, DeviceKind.mosfet, 0.0, 'fehlt'),
    (RecoveryPlace.unknown, DeviceKind.mosfet, 0.0, 'nicht bekannt'),
    (RecoveryPlace.ownValue, DeviceKind.mosfet, 0.0, null),
  ]) {
    testWidgets('recovery column: $place, partner $partner with $watts W', (
      tester,
    ) async {
      await pumpResults(
        tester,
        api: FakeResultsApi(
          balance: recoveryBalance(
            recovery: place,
            partner: partner,
            recoveryW: watts,
          ),
        ),
      );
      if (cell != null) expect(find.text(cell), findsOneWidget);
      if (watts > 0) {
        final own = tester.widget<Text>(
          find.byKey(const Key('results.recovery.ls')),
        );
        expect(own.data, '1 W');
      }
      expect(
        find.byKey(const Key('results.recoveryNote')),
        cell == null ? findsNothing : findsOneWidget,
      );
    });
  }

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

  testWidgets(
    'a "calculation failed" error is not prefixed twice and offers no '
    'report',
    (tester) async {
      await pumpResults(
        tester,
        api: FakeResultsApi(
          evaluateError:
              'calculation failed: invalid parameter: v_in (V) must be > 0',
        ),
      );
      expect(
        tester.widget<Text>(find.byKey(const Key('results.error'))).data,
        'Berechnung fehlgeschlagen: Ungültiger Parameter: v_in (V) muss > 0 sein.',
      );
      expect(find.byKey(const Key('report.export')), findsNothing);
    },
  );

  testWidgets('the report button is shown with a balance', (tester) async {
    await pumpResults(tester);
    expect(find.byKey(const Key('report.export')), findsOneWidget);
  });

  testWidgets('the results page holds the shared sweep panel', (tester) async {
    await pumpResults(tester);
    // The interactive sweep is the shared panel (features/sweep, tested in
    // test/sweep/sweep_panel_test.dart); it edits the open project's sweep section.
    expect(find.byKey(const Key('sweep.panel')), findsOneWidget);
    expect(find.byKey(const Key('sweep.add')), findsOneWidget);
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

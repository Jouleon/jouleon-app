// L/C calculator dialog through the real Rust library (tools lc_from_parameters and
// converter_filter_design of jouleon-ai). Needs the native library, see
// test/support/rust_library.dart. Expected values are hand-worked closed forms.
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/project/lc_calculator.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:material_ui/material_ui.dart';

import '../support/l10n.dart';
import '../support/rust_library.dart';

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  Future<List<double>> open(
    WidgetTester tester, {
    required String unit,
    LcRippleContext? ripple,
  }) async {
    tester.view.physicalSize = const Size(1000, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final applied = <double>[];
    await tester.pumpWidget(
      l10nApp(
        home: Scaffold(
          body: LcCalculatorButton(
            fieldKey: 'test',
            unit: unit,
            label: 'L',
            ripple: ripple,
            onApply: applied.add,
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('lc.test')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('lc.dialog')), findsOneWidget);
    return applied;
  }

  Future<void> type(WidgetTester tester, String key, String text) async {
    await tester.enterText(
      find.descendant(
        of: find.byKey(Key('lc.input.$key')),
        matching: find.byType(TextField),
      ),
      text,
    );
    await tester.pump();
  }

  testWidgets('A_L and turns: L = A_L·N² = 100 nH·20² = 40 µH, applied', (
    tester,
  ) async {
    final applied = await open(tester, unit: 'H');
    await tester.tap(find.byKey(const Key('lc.model')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('A_L-Wert und Windungen').last);
    await tester.pumpAndSettle();
    await type(tester, 'a_l', '100n');
    await type(tester, 'turns', '20');
    await tester.tap(find.byKey(const Key('lc.calculate')));
    await tester.pump();
    expect(find.byKey(const Key('lc.result')), findsOneWidget);
    expect(find.textContaining('40'), findsWidgets);
    await tester.tap(find.byKey(const Key('lc.apply')));
    await tester.pumpAndSettle();
    expect(applied.single, closeTo(40e-6, 1e-15));
    expect(find.byKey(const Key('lc.dialog')), findsNothing);
  });

  testWidgets('buck ripple mode: L = (48 − 12)·0.25/(4 A·200 kHz) = 11.25 µH', (
    tester,
  ) async {
    final applied = await open(
      tester,
      unit: 'H',
      ripple: const LcRippleContext(
        topology: 'buck',
        values: {
          'v_in': 48,
          'v_out': 12,
          'i_out': 20,
          'f_sw': 200e3,
          'i_ripple': 4,
        },
      ),
    );
    await tester.tap(find.byKey(const Key('lc.calculate')));
    await tester.pump();
    // CCM boundary at ΔI = 2·20 A: 1.125 µH.
    expect(find.textContaining('1,125 µH'), findsOneWidget);
    await tester.tap(find.byKey(const Key('lc.apply')));
    await tester.pumpAndSettle();
    expect(applied.single, closeTo(11.25e-6, 1e-12));
  });

  testWidgets('output capacitor: C = ΔI/(8·f·ΔV) = 50 µF; errors are shown', (
    tester,
  ) async {
    final applied = await open(
      tester,
      unit: 'F',
      ripple: const LcRippleContext(
        topology: 'buck',
        values: {
          'v_in': 48,
          'v_out': 12,
          'i_out': 20,
          'f_sw': 200e3,
          'i_ripple': 4,
        },
      ),
    );
    // Without ΔV the tool has no capacitor target.
    await tester.tap(find.byKey(const Key('lc.calculate')));
    await tester.pump();
    expect(find.byKey(const Key('lc.error')), findsOneWidget);
    await type(tester, 'delta_v', '50m');
    await tester.tap(find.byKey(const Key('lc.calculate')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('lc.apply')));
    await tester.pumpAndSettle();
    expect(applied.single, closeTo(50e-6, 1e-12));
  });
}

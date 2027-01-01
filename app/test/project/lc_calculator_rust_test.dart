// L/C calculator dialog through the real Rust library (tools lc_from_parameters and
// converter_filter_design of jouleon-ai). Needs the native library, see
// test/support/rust_library.dart. Expected values are hand-worked closed forms.
import 'dart:math' as math;

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/project/lc_calculator.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/units.dart';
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
      ProviderScope(
        child: l10nApp(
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

  // μ0·N²·A_e/(l_g + (l_e − l_g)/μ_r) with A_e = 800 mm², l_e = 200 mm, μ_r = 2300, l_g = 5.84 mm,
  // N = 50: the core of the get-started guide.
  Future<List<double>> gappedCore(WidgetTester tester) async {
    final applied = await open(tester, unit: 'H');
    await type(tester, 'a_e', '800');
    await type(tester, 'l_e', '200');
    await type(tester, 'mu_r', '2300');
    await type(tester, 'l_g', '5.84');
    await type(tester, 'turns', '50');
    return applied;
  }

  final byHand =
      4e-7 *
      math.pi *
      50 *
      50 *
      8e-4 /
      (5.84e-3 + (0.2 - 5.84e-3) / 2300); // 424.2 µH

  testWidgets('core with a gap: the note says that fringing is left out, and '
      'the field gets the value as shown', (tester) async {
    final applied = await gappedCore(tester);
    await tester.tap(find.byKey(const Key('lc.calculate')));
    await tester.pump();
    expect(find.textContaining('Ohne Randfeld gerechnet'), findsOneWidget);
    final shown = tester.widget<Text>(find.byKey(const Key('lc.result'))).data!;
    await tester.tap(find.byKey(const Key('lc.apply')));
    await tester.pumpAndSettle();
    expect(applied.single, closeTo(byHand, 5e-4 * byHand));
    expect(shown, 'L = ${formatSi(applied.single, 'H')}');
    // Four significant digits, not the 16 of the calculation.
    expect(applied.single, double.parse(byHand.toStringAsExponential(3)));
  });

  testWidgets('core with a gap and the window height: McLyman factor '
      'F = 1 + l_g/√A_e·ln(2·G/l_g)', (tester) async {
    final applied = await gappedCore(tester);
    await type(tester, 'fringing_window', '56');
    await tester.tap(find.byKey(const Key('lc.calculate')));
    await tester.pump();
    final f = 1 + 5.84e-3 / math.sqrt(8e-4) * math.log(2 * 56e-3 / 5.84e-3);
    expect(
      find.textContaining('Randfeldfaktor F = ${formatSiAny(f, '')}'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('lc.apply')));
    await tester.pumpAndSettle();
    // The gap reluctance is divided by F.
    final l =
        4e-7 * math.pi * 2500 * 8e-4 / (5.84e-3 / f + (0.2 - 5.84e-3) / 2300);
    expect(applied.single, closeTo(l, 5e-4 * l));
  });

  testWidgets(
    'from a ripple target the value is rounded up: '
    'C = 11.76·0.52941/(100 kHz·8.6 V) = 7.2394 µF gives 7.24 µF, not 7.239 µF',
    (tester) async {
      final applied = await open(
        tester,
        unit: 'F',
        ripple: const LcRippleContext(
          topology: 'boost',
          values: {
            'v_in': 400,
            'v_out': 850,
            'i_out': 11.76,
            'f_sw': 100e3,
            'i_ripple': 5,
          },
        ),
      );
      await type(tester, 'delta_v', '8.6');
      await tester.tap(find.byKey(const Key('lc.calculate')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('lc.apply')));
      await tester.pumpAndSettle();
      const exact = 11.76 * (1 - 400 / 850) / (100e3 * 8.6);
      expect(applied.single, greaterThanOrEqualTo(exact));
      expect(applied.single, lessThan(exact * 1.001));
      expect(formatSi(applied.single, 'F'), '7,24 µF');
    },
  );
}

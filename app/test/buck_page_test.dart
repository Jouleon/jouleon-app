// Widget test of the buck screen with a mocked Rust API: checks that the UI passes the inputs
// to Rust in SI units and shows the returned values. The real Rust library is exercised in
// buck_rust_test.dart.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/buck/buck_page.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';

import 'support/l10n.dart';

class _FakeRustApi implements RustLibApi {
  BuckInput? lastInput;

  @override
  String crateApiCoreVersion() => '9.9.9-test';

  @override
  List<ComponentInfo> crateApiListComponents() => const [
    ComponentInfo(
      isExample: true,
      id: 'example-a',
      description: 'A',
      technology: 'Si',
      kind: DeviceKind.mosfet,
      origin: ComponentOriginDto.builtin,
    ),
    ComponentInfo(
      isExample: true,
      id: 'example-b',
      description: 'B',
      technology: 'GaN',
      kind: DeviceKind.mosfet,
      origin: ComponentOriginDto.builtin,
    ),
    ComponentInfo(
      isExample: true,
      id: 'example-igbt',
      description: 'IGBT, not offered for the buck',
      technology: 'Si IGBT',
      kind: DeviceKind.igbt,
      origin: ComponentOriginDto.builtin,
    ),
  ];

  @override
  Future<BuckResult> crateApiBuckLosses({required BuckInput input}) async {
    lastInput = input;
    if (input.vOut >= input.vIn) {
      throw 'v_out must be below v_in';
    }
    return const BuckResult(
      highSideConductionW: 0.85,
      highSideSwitchingW: 1.5,
      lowSideConductionW: 2.25,
      highSideTJ: 61.04,
      lowSideTJ: 70.96,
      totalW: 4.6,
    );
  }

  @override
  Future<void> crateApiInitApp() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final api = _FakeRustApi();
  setUpAll(() => RustLib.initMock(api: api));

  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // The buck demo is no longer the start screen; pump it on its own (no project API mocked).
    await tester.pumpWidget(ProviderScope(child: l10nApp(home: BuckPage())));
  }

  testWidgets('shows core version and library parts', (tester) async {
    await pumpApp(tester);
    expect(find.textContaining('9.9.9-test'), findsOneWidget);
    expect(find.text('example-a · Si'), findsOneWidget);
    expect(find.text('Parameter eingeben und berechnen.'), findsOneWidget);
  });

  testWidgets('passes SI inputs to Rust and shows the result', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byKey(const Key('buck.calculate')));
    await tester.pumpAndSettle();

    final input = api.lastInput!;
    expect(input.vIn, 48);
    expect(input.vOut, 12);
    expect(input.iOut, 20);
    expect(input.iRipple, 4);
    expect(input.fSw, 200e3);
    expect(input.tAmbient, 40);
    expect(input.rThCaseAmbient, 2);
    expect(input.highSide, 'example-a');
    expect(input.lowSide, 'example-a');

    expect(find.text('850 mW'), findsOneWidget);
    expect(find.text('1,5 W'), findsOneWidget);
    expect(find.text('2,25 W'), findsOneWidget);
    expect(find.text('61,0 °C'), findsOneWidget);
    expect(find.text('71,0 °C'), findsOneWidget);
    expect(find.text('4,6 W'), findsOneWidget);
  });

  testWidgets('shows English texts and decimal points in English', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: l10nApp(locale: const Locale('en'), home: BuckPage()),
      ),
    );
    expect(find.text('Enter the parameters and calculate.'), findsOneWidget);
    expect(find.text('Switch (both)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('buck.calculate')));
    await tester.pumpAndSettle();
    expect(find.text('Total'), findsOneWidget);
    expect(find.text('2.25 W'), findsOneWidget);
    expect(find.text('71.0 °C'), findsOneWidget);
  });

  testWidgets('rejects non-numeric input without calling Rust', (tester) async {
    api.lastInput = null;
    await pumpApp(tester);
    await tester.enterText(find.byKey(const Key('buck.iOut')), 'zwanzig');
    await tester.tap(find.byKey(const Key('buck.calculate')));
    await tester.pumpAndSettle();
    expect(find.text('Keine Zahl'), findsOneWidget);
    expect(api.lastInput, isNull);
  });

  testWidgets('shows errors returned by Rust', (tester) async {
    await pumpApp(tester);
    await tester.enterText(find.byKey(const Key('buck.vOut')), '60');
    await tester.tap(find.byKey(const Key('buck.calculate')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('v_out muss kleiner als v_in sein'),
      findsOneWidget,
    );
  });
}

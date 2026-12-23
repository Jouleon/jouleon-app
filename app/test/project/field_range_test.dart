// Range errors at the field (B1 of the 2.15 review): a value outside the range that the
// field's tooltip states marks the field red at once and blocks "Calculate", like a text that
// is no number. Real Rust library, see test/support/rust_library.dart.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/app.dart';
import 'package:jouleon/src/features/help/field_help.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/shell/app_view.dart';
import 'package:material_ui/material_ui.dart';

import '../support/layout.dart';
import '../support/rust_library.dart';

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  Future<ProviderContainer> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(child: const JouleonApp()));
    await tester.pumpAndSettle();
    await openView(tester, AppView.project);
    return appContainer(tester);
  }

  String? errorOf(WidgetTester tester, String key) => tester
      .widget<TextField>(find.byKey(Key('project.$key')))
      .decoration!
      .errorText;

  bool calculateEnabled(WidgetTester tester) =>
      tester
          .widget<FilledButton>(find.byKey(const Key('project.calculate')))
          .onPressed !=
      null;

  Future<void> enter(WidgetTester tester, String key, String text) async {
    final f = find.byKey(Key('project.$key'));
    await tester.ensureVisible(f);
    await tester.enterText(f, text);
    await tester.pumpAndSettle();
  }

  test('bounds give the range text of the tooltip', () {
    expect(FieldBounds.positive.text, '> 0');
    expect(FieldBounds.nonNegative.text, '≥ 0');
    expect(FieldBounds.unitInterval.text, '0 … 1');
    expect(FieldBounds.signedUnit.text, '−1 … 1');
    expect(FieldBounds.finite.text, isNull);
    expect(FieldBounds.positive.accepts(0), isFalse);
    expect(FieldBounds.nonNegative.accepts(0), isTrue);
    expect(FieldBounds.unitInterval.accepts(1), isTrue);
    expect(FieldBounds.unitInterval.accepts(1.01), isFalse);
    expect(FieldBounds.count.accepts(2.5), isFalse);
    expect(FieldBounds.finite.accepts(double.nan), isFalse);
    expect(fieldBounds('buck.vIn'), same(FieldBounds.positive));
    expect(fieldBounds('thermal.rTh.3'), same(FieldBounds.nonNegative));
  });

  testWidgets('buck: V_in = -5 is marked at the field and blocks Calculate', (
    tester,
  ) async {
    final c = await pumpApp(tester);
    c.read(projectProvider.notifier).newProject(Topology.buck);
    await tester.pumpAndSettle();
    expect(calculateEnabled(tester), isTrue);

    await enter(tester, 'buck.vIn', '-5');
    expect(errorOf(tester, 'buck.vIn'), 'Außerhalb des gültigen Bereichs: > 0');
    expect(calculateEnabled(tester), isFalse);
    // The study keeps its last valid value; Rust never sees the invalid one.
    expect(c.read(projectProvider).project.study.buck!.vIn, 48);

    await enter(tester, 'buck.vIn', '48');
    expect(errorOf(tester, 'buck.vIn'), isNull);
    expect(calculateEnabled(tester), isTrue);
  });

  testWidgets('B6: m above 1 shows the range 0 … 1', (tester) async {
    final c = await pumpApp(tester);
    c.read(projectProvider.notifier).newProject(Topology.b6);
    await tester.pumpAndSettle();
    await enter(tester, 'b6.m', '1.5');
    expect(errorOf(tester, 'b6.m'), 'Außerhalb des gültigen Bereichs: 0 … 1');
    expect(calculateEnabled(tester), isFalse);
    await enter(tester, 'b6.m', '0.8');
    expect(calculateEnabled(tester), isTrue);
  });

  testWidgets('DAB: n = 0 is out of the registry range', (tester) async {
    final c = await pumpApp(tester);
    c.read(projectProvider.notifier).newProject(Topology.dab);
    await tester.pumpAndSettle();
    expect(calculateEnabled(tester), isTrue);
    await enter(tester, 'dab.n', '0');
    expect(errorOf(tester, 'dab.n'), startsWith('Außerhalb des gültigen'));
    expect(errorOf(tester, 'dab.n'), contains('> 0'));
    expect(calculateEnabled(tester), isFalse);
    await enter(tester, 'dab.n', '2');
    expect(errorOf(tester, 'dab.n'), isNull);
    expect(calculateEnabled(tester), isTrue);
  });
}

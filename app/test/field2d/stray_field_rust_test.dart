// The card "Stray field" of the 2D field pages against the real Rust library. Expected: the closed form
// of two thin wires with +I and −I.
//
// Needs the native library built first, see test/support/rust_library.dart.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/field2d/field_controller.dart';
import 'package:jouleon/src/features/field2d/field_page.dart';
import 'package:jouleon/src/features/field2d/field_templates.dart';
import 'package:jouleon/src/features/field2d/geometry_controller.dart';
import 'package:jouleon/src/features/field2d/geometry_tab.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/widgets/line_plot.dart';
import 'package:material_ui/material_ui.dart';

import '../support/l10n.dart';
import '../support/rust_library.dart';

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
    final dir = Platform.environment['JOULEON_FONTS'];
    if (dir == null) return;
    for (final (family, file) in const [
      ('Roboto', 'Roboto-Regular.ttf'),
      ('MaterialIcons', 'MaterialIcons-Regular.otf'),
    ]) {
      final bytes = File('$dir/$file').readAsBytesSync();
      final loader = FontLoader(family)
        ..addFont(Future.value(ByteData.sublistView(bytes)));
      await loader.load();
    }
  });

  Future<ProviderContainer> pump(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(1300, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = ProviderContainer();
    addTearDown(c.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: l10nApp(
          home: RepaintBoundary(
            key: const Key('test.shot'),
            child: Material(child: page),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return c;
  }

  Future<void> shot(WidgetTester tester, String name) async {
    final dir = Platform.environment['JOULEON_SHOTS'];
    if (dir == null) return;
    final b = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const Key('test.shot')),
    );
    await tester.runAsync(() async {
      final image = await b.toImage();
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$dir/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  Future<void> compute(WidgetTester tester) async {
    final button = find.byKey(const Key('field.stray.compute'));
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pump();
    final busy = find.byKey(const Key('field.stray.busy'));
    for (var i = 0; i < 3000 && busy.evaluate().isNotEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  testWidgets('two wires: flux density over the distance, induced voltage', (
    tester,
  ) async {
    final c = await pump(tester, const FieldTemplatesTab());
    expect(find.byKey(const Key('field.stray')), findsNothing);
    final ctl = c.read(fieldProvider.notifier)
      ..selectTemplate(FieldTemplate.twoWire)
      ..setCurrentPeak(10);
    await tester.pumpAndSettle();
    await compute(tester);
    expect(find.byKey(const Key('field.stray.error')), findsNothing);
    final plot = tester.widget<LinePlot>(
      find.byKey(const Key('field.stray.plot')),
    );
    final s = plot.series.single.decimate(plot.xStart, plot.xEnd, 800);
    // Wires at ±1 mm, the line from 5 mm to 50 mm: B = µ0·I/2π·(1/(x − a) − 1/(x + a)). The solid
    // wires at 100 kHz carry more current on their inner sides, so the first point is a bit lower.
    double b(double x) => 2e-7 * 10 * (1 / (x - 1e-3) - 1 / (x + 1e-3));
    expect(s.y[0], closeTo(b(5e-3), 0.1 * b(5e-3)));
    final k = s.x.indexWhere((d) => d >= 15e-3);
    expect(s.y[k], closeTo(b(5e-3 + s.x[k]), 0.1 * b(5e-3 + s.x[k])));
    // V = ω·M·Î through the loop from 14 mm to 18.5 mm, 0.1 m long.
    double flux(double x) => 2e-7 * 10 * math.log((x - 1e-3) / (x + 1e-3));
    final v = 2 * math.pi * 100e3 * 0.1 * (flux(18.5e-3) - flux(14e-3));
    final shown = tester
        .widget<Text>(find.byKey(const Key('field.stray.voltage')))
        .data!;
    expect(shown, endsWith(' mV'));
    final mV = double.parse(shown.split(' ').first.replaceAll(',', '.'));
    expect(mV * 1e-3, closeTo(v, 0.1 * v));
    expect(find.byKey(const Key('field.stray.outdated')), findsNothing);
    await shot(tester, 'stray-two-wires');

    ctl.setCurrentPeak(20);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('field.stray.outdated')), findsOne);

    // Outside the model: the message of the solver.
    await tester.enterText(find.byKey(const Key('field.stray.toX')), '5000');
    await tester.pumpAndSettle();
    await compute(tester);
    expect(find.byKey(const Key('field.stray.error')), findsOne);
  });

  testWidgets('a pair of busbars has a stray field', (tester) async {
    final c = await pump(tester, const FieldTemplatesTab());
    c.read(fieldProvider.notifier).selectTemplate(FieldTemplate.busbarPair);
    await tester.pumpAndSettle();
    await compute(tester);
    expect(find.byKey(const Key('field.stray.result')), findsOne);
    await shot(tester, 'stray-busbars');
  });

  testWidgets('a free model has a stray field', (tester) async {
    final c = await pump(tester, const GeometryTab());
    for (var i = 0; i < 500; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      if (c.read(geometryProvider).check != null) break;
    }
    await tester.pumpAndSettle();
    await compute(tester);
    await shot(tester, 'stray-free-model');
    expect(find.byKey(const Key('field.stray.error')), findsNothing);
  });
}

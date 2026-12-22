// Plot screen against the real Rust library (jouleon-ffi): decimation of the
// 100 000-sample demo waveform through the bridge, the plot screen, and timing figures.
//
// Needs the native library built first, see test/support/rust_library.dart. Timing numbers are
// printed, not asserted: they depend on the machine and on a debug or release Rust build.
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/app.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/widgets/line_plot.dart';
import 'package:material_ui/material_ui.dart';

import 'support/layout.dart';
import 'support/rust_library.dart';

String _stats(List<int> microseconds) {
  final s = [...microseconds]..sort();
  double ms(int us) => us / 1000;
  return 'median ${ms(s[s.length ~/ 2]).toStringAsFixed(3)} ms, '
      'p95 ${ms(s[(s.length * 0.95).floor()]).toStringAsFixed(3)} ms, '
      'max ${ms(s.last).toStringAsFixed(3)} ms (n = ${s.length})';
}

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  test('demo waveform: 100 000 samples, decimated to <= 2 per column', () {
    final w = Waveform.demo(n: 100000);
    addTearDown(w.dispose);
    expect(w.len, 100000);
    expect(w.xStart, 0);
    expect(w.xEnd, closeTo(20e-3, 1e-15));
    final d = w.decimate(xMin: w.xStart, xMax: w.xEnd, width: 1920);
    expect(d.x.length, lessThanOrEqualTo(2 * 1920));
    expect(d.y.length, d.x.length);
    // The planted spikes (+1.8 V, -1.6 V) exceed the sine and ripple (|y| <= 1.1 V).
    expect(d.yMax, 1.8);
    expect(d.yMin, -1.6);
    for (var i = 1; i < d.x.length; i++) {
      expect(d.x[i], greaterThanOrEqualTo(d.x[i - 1]));
    }
  });

  test('Waveform rejects decreasing x', () {
    expect(() => Waveform(x: [1, 0], y: [0, 0]), throwsA(anything));
  });

  test('timing: decimate 100 000 samples across the bridge', () {
    final w = Waveform.demo(n: 100000);
    addTearDown(w.dispose);
    final rnd = math.Random(1);
    for (final width in [1920, 3840]) {
      final full = <int>[];
      final zoomed = <int>[];
      for (var i = 0; i < 200; i++) {
        var sw = Stopwatch()..start();
        w.decimate(xMin: 0, xMax: 20e-3, width: width);
        full.add(sw.elapsedMicroseconds);
        final lo = rnd.nextDouble() * 15e-3;
        sw = Stopwatch()..start();
        w.decimate(xMin: lo, xMax: lo + 5e-3, width: width);
        zoomed.add(sw.elapsedMicroseconds);
      }
      // ignore: avoid_print
      print(
        'decimate width $width, full view (100 000 samples): ${_stats(full)}',
      );
      // ignore: avoid_print
      print(
        'decimate width $width, 1/4 view (25 000 samples): ${_stats(zoomed)}',
      );
    }
  });

  testWidgets('plot screen pans and zooms the Rust waveform', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(overrides: [classicLayout], child: const JouleonApp()),
    );
    await tester.tap(find.byKey(const Key('nav.plot')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('plot.source')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Demo-Signal (100 000 Abtastwerte)').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('100000 Abtastwerte'), findsOneWidget);

    final plot = find.byKey(const Key('plot.pane.V'));
    final state = tester.state<LinePlotState>(plot);
    expect(state.samples!.x.length, lessThanOrEqualTo(2 * 1920));
    expect(state.samples!.yMax, 1.8);

    // Zoom in with the wheel, then drag back and forth; time each frame (build, layout and
    // paint recording in the test binding; no GPU rasterisation).
    final center = tester.getCenter(plot);
    final mouse = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(mouse.hover(center));
    final frames = <int>[];
    for (var i = 0; i < 20; i++) {
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, -60)));
      final sw = Stopwatch()..start();
      await tester.pump();
      frames.add(sw.elapsedMicroseconds);
    }
    final (lo0, hi0) = state.view;
    expect(hi0 - lo0, lessThan(20e-3));

    final drag = await tester.startGesture(center);
    for (var i = 0; i < 120; i++) {
      await drag.moveBy(Offset(i < 60 ? -10 : 10, 0));
      final sw = Stopwatch()..start();
      await tester.pump();
      frames.add(sw.elapsedMicroseconds);
    }
    await drag.up();
    // Let the double-tap recognizer's timer expire.
    await tester.pump(const Duration(seconds: 1));
    // ignore: avoid_print
    print('plot frame (pump: build+layout+paint, 1920 px): ${_stats(frames)}');
    expect(state.samples!.x.length, lessThanOrEqualTo(2 * 1920));
  });
}

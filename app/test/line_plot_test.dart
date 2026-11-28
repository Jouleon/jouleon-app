// Widget test of LinePlot with a fake decimator (no Rust): checks that the widget asks for the
// visible range at one column per physical pixel, and that pan, zoom and reset change the view
// as expected. The decimation itself is tested in Rust (crates/jouleon-ffi/src/decimate.rs).
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/widgets/line_plot.dart';
import 'package:material_ui/material_ui.dart';

/// Records every request and returns a straight line through the requested range.
class _FakeDecimator {
  final calls = <(double, double, int)>[];

  PlotSamples call(double xMin, double xMax, int width) {
    calls.add((xMin, xMax, width));
    return (
      x: Float64List.fromList([xMin, xMax]),
      y: Float64List.fromList([-1, 1]),
      yMin: -1,
      yMax: 1,
    );
  }
}

void main() {
  // Plot is 800 x 400 logical px; the y axis takes 72 px, so the data area is 728 px wide.
  const plotWidth = 800.0;
  const dataWidth = plotWidth - 72;

  Future<(_FakeDecimator, LinePlotState)> pumpPlot(
    WidgetTester tester, {
    double dpr = 1,
  }) async {
    tester.view.physicalSize = Size(plotWidth * dpr, 400 * dpr);
    tester.view.devicePixelRatio = dpr;
    addTearDown(tester.view.reset);
    final fake = _FakeDecimator();
    await tester.pumpWidget(
      MaterialApp(
        home: LinePlot(
          key: const Key('plot'),
          decimate: fake.call,
          xStart: 0,
          xEnd: 10,
          xUnit: 's',
          yUnit: 'V',
          sampleCount: 100000,
        ),
      ),
    );
    return (fake, tester.state<LinePlotState>(find.byKey(const Key('plot'))));
  }

  testWidgets('requests the full range at one column per physical pixel', (
    tester,
  ) async {
    final (fake, state) = await pumpPlot(tester, dpr: 2);
    expect(state.view, (0.0, 10.0));
    expect(fake.calls.last, (0.0, 10.0, (dataWidth * 2).round()));
    expect(find.textContaining('100000 Abtastwerte · 2 gezeichnet'), findsOne);
  });

  testWidgets('drag pans by the dragged fraction of the view', (tester) async {
    final (fake, state) = await pumpPlot(tester);
    state.setView(2, 4); // span 2 s
    await tester.pump();
    // Drag right by a quarter of the data area: the view moves left by 0.5 s.
    await tester.timedDrag(
      find.byKey(const Key('plot')),
      const Offset(dataWidth / 4, 0),
      const Duration(milliseconds: 300),
    );
    await tester.pump();
    final (lo, hi) = state.view;
    expect(lo, closeTo(1.5, 1e-9));
    expect(hi, closeTo(3.5, 1e-9));
    expect(fake.calls.last.$1, closeTo(1.5, 1e-9));
  });

  testWidgets('pan stops at the ends of the series', (tester) async {
    final (_, state) = await pumpPlot(tester);
    state.setView(1, 3);
    state.pan(-5);
    expect(state.view, (0.0, 2.0));
    state.pan(100);
    expect(state.view, (8.0, 10.0));
  });

  testWidgets('mouse wheel zooms around the pointer', (tester) async {
    final (_, state) = await pumpPlot(tester);
    // Pointer at x = 2.5 s (a quarter of the data area).
    final box = tester.getTopLeft(find.byKey(const Key('plot')));
    final at = box + const Offset(72 + dataWidth / 4, 200);
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(pointer.hover(at));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, -300)));
    await tester.pump();
    final (lo, hi) = state.view;
    expect(hi - lo, lessThan(10));
    // The x under the pointer stays at the same screen position: a quarter of the view.
    expect(lo + (hi - lo) / 4, closeTo(2.5, 1e-9));
  });

  testWidgets('keys zoom and reset; double click shows all', (tester) async {
    final (_, state) = await pumpPlot(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.equal);
    await tester.pump();
    expect(state.view.$2 - state.view.$1, closeTo(8, 1e-9));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(state.view.$1, closeTo(1.8, 1e-9));
    await tester.sendKeyEvent(LogicalKeyboardKey.digit0);
    await tester.pump();
    expect(state.view, (0.0, 10.0));

    state.setView(4, 5);
    await tester.pump();
    final center = tester.getCenter(find.byKey(const Key('plot')));
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(center);
    await tester.pumpAndSettle();
    expect(state.view, (0.0, 10.0));
  });

  testWidgets('does not decimate again when the view is unchanged', (
    tester,
  ) async {
    final (fake, state) = await pumpPlot(tester);
    final n = fake.calls.length;
    state.setView(0, 10);
    await tester.pump();
    expect(fake.calls.length, n);
  });

  test('niceTicks uses 1-2-5 steps inside the range', () {
    expect(niceTicks(0, 10, 5), [0, 2, 4, 6, 8, 10]);
    expect(niceTicks(-1.1, 1.1, 5), [-1, -0.5, 0, 0.5, 1]);
    expect(niceTicks(-1.1, 1.1, 4), [-1, 0, 1]);
    expect(niceTicks(0.0013, 0.0021, 4), [
      closeTo(0.0014, 1e-15),
      closeTo(0.0016, 1e-15),
      closeTo(0.0018, 1e-15),
      closeTo(0.002, 1e-15),
    ]);
    expect(niceTicks(1, 1, 5), isEmpty);
  });
}

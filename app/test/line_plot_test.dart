// Widget test of LinePlot with a fake decimator (no Rust): checks that the widget asks for the
// visible range at one column per physical pixel, and that pan, zoom and reset change the view
// as expected. The decimation itself is tested in Rust (crates/jouleon-ffi/src/decimate.rs).
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/widgets/line_plot.dart';
import 'package:material_ui/material_ui.dart';

import 'support/l10n.dart';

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
      l10nApp(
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

  testWidgets('no sample caption when every sample is drawn', (tester) async {
    tester.view.physicalSize = const Size(plotWidth, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // Two samples in all, both drawn: nothing was decimated.
    await tester.pumpWidget(
      l10nApp(
        home: LinePlot(
          decimate: _FakeDecimator().call,
          xStart: 0,
          xEnd: 10,
          xUnit: 's',
          yUnit: 'V',
          sampleCount: 2,
        ),
      ),
    );
    expect(find.byKey(const Key('linePlot.status')), findsNothing);
    expect(find.textContaining('gezeichnet'), findsNothing);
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

  group('cursors, taps and a shared view', () {
    // Data area: x from 72 to 800 px (0 … 10 s), y from 0 to 372 px (fitted -1.1 … 1.1 V).
    Future<LinePlotState> pumpCursorPlot(
      WidgetTester tester, {
      required List<(double, double, bool)> taps,
      required List<(PlotCursor, double)> moves,
      required List<(double, double)> views,
      (double, double)? view,
      double? cursorA,
    }) async {
      tester.view.physicalSize = const Size(plotWidth, 400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        l10nApp(
          home: LinePlot(
            key: const Key('plot'),
            decimate: _FakeDecimator().call,
            xStart: 0,
            xEnd: 10,
            showStatus: false,
            view: view,
            onViewChanged: views.add,
            cursorA: cursorA,
            onCursorMoved: (c, x) => moves.add((c, x)),
            onTap: (x, y, {required secondary}) => taps.add((x, y, secondary)),
            marks: const [PlotMark(x: 5, y: 0, text: 'note')],
          ),
        ),
      );
      return tester.state<LinePlotState>(find.byKey(const Key('plot')));
    }

    testWidgets('a click reports x and y; a right click is secondary', (
      tester,
    ) async {
      final taps = <(double, double, bool)>[];
      await pumpCursorPlot(tester, taps: taps, moves: [], views: []);
      final origin = tester.getTopLeft(find.byKey(const Key('plot')));
      // x = 72 + 728/4 px is 2.5 s; y = 186 px is the middle of the data area: 0 V.
      await tester.tapAt(origin + const Offset(72 + dataWidth / 4, 186));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tapAt(
        origin + const Offset(72 + dataWidth * 0.75, 186),
        buttons: kSecondaryButton,
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(taps.length, 2);
      expect(taps[0].$1, closeTo(2.5, 1e-9));
      expect(taps[0].$2, closeTo(0, 1e-9));
      expect(taps[0].$3, isFalse);
      expect(taps[1].$1, closeTo(7.5, 1e-9));
      expect(taps[1].$3, isTrue);
    });

    testWidgets('dragging a cursor line moves the cursor, not the view', (
      tester,
    ) async {
      final moves = <(PlotCursor, double)>[];
      final views = <(double, double)>[];
      final state = await pumpCursorPlot(
        tester,
        taps: [],
        moves: moves,
        views: views,
        cursorA: 5,
      );
      final origin = tester.getTopLeft(find.byKey(const Key('plot')));
      await tester.dragFrom(
        origin + const Offset(72 + dataWidth / 2 + 2, 100),
        const Offset(dataWidth / 10, 0),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(state.view, (0.0, 10.0));
      expect(views, isEmpty);
      expect(moves.last.$1, PlotCursor.a);
      // The pointer ends 0.1 of the width (1 s) right of where it started.
      expect(moves.last.$2, closeTo(6 + 2 / dataWidth * 10, 1e-6));
    });

    testWidgets(
      'a view from outside moves the plot; its own moves are reported',
      (tester) async {
        final views = <(double, double)>[];
        final state = await pumpCursorPlot(
          tester,
          taps: [],
          moves: [],
          views: views,
          view: (2, 4),
        );
        expect(state.view, (2.0, 4.0));
        state.reset();
        await tester.pump();
        expect(views.last, (0.0, 10.0));
      },
    );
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

  test('fitYRange fits min/max of all series with a margin', () {
    PlotSamples s(double lo, double hi) =>
        (x: Float64List(0), y: Float64List(0), yMin: lo, yMax: hi);
    // Extent [-2, 8] over both series, 5 % of 10 on each side.
    final r = fitYRange([s(0, 8), s(-2, 3)]);
    expect(r.yMin, closeTo(-2.5, 1e-12));
    expect(r.yMax, closeTo(8.5, 1e-12));
    // Series with only gaps are ignored.
    expect(fitYRange([s(double.nan, double.nan), s(1, 3)]), (
      yMin: 0.9,
      yMax: 3.1,
    ));
    expect(fitYRange([s(double.nan, double.nan)]), (yMin: -1.0, yMax: 1.0));
    // Flat line: ±10 % of the value, ±1 at zero.
    expect(fitYRange([s(5, 5)]), (yMin: 4.5, yMax: 5.5));
    expect(fitYRange([s(0, 0)]), (yMin: -1.0, yMax: 1.0));
  });

  test('samplesInRange keeps one neighbour and ranges y inside the view', () {
    final x = Float64List.fromList([0, 1, 2, 3, 4]);
    final y = Float64List.fromList([10, 20, double.nan, 40, 50]);
    final s = samplesInRange(x, y, 1.5, 3.5);
    expect(s.x, [1, 2, 3, 4]);
    expect((s.yMin, s.yMax), (40.0, 40.0)); // only x = 2 (gap) and 3 are inside
    expect(samplesInRange(x, y, 0, 4).x, x);
  });

  testWidgets('y axis follows the visible data unless locked', (tester) async {
    tester.view.physicalSize = const Size(800, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // y = x: the visible y extent equals the visible x range.
    await tester.pumpWidget(
      l10nApp(
        home: LinePlot(
          key: const Key('plot'),
          decimate: (lo, hi, _) => (
            x: Float64List.fromList([lo, hi]),
            y: Float64List.fromList([lo, hi]),
            yMin: lo,
            yMax: hi,
          ),
          xStart: 0,
          xEnd: 10,
        ),
      ),
    );
    final state = tester.state<LinePlotState>(find.byKey(const Key('plot')));
    expect(state.yRange, (yMin: -0.5, yMax: 10.5));
    state.setView(2, 4);
    await tester.pump();
    expect(state.yRange.yMin, closeTo(1.9, 1e-12));
    expect(state.yRange.yMax, closeTo(4.1, 1e-12));

    await tester.tap(find.byKey(const Key('linePlot.yLock')));
    await tester.pump();
    expect(state.yLocked, isTrue);
    state.setView(6, 8);
    await tester.pump();
    expect(state.yRange.yMin, closeTo(1.9, 1e-12));

    await tester.tap(find.byKey(const Key('linePlot.yLock')));
    await tester.pump();
    expect(state.yLocked, isFalse);
    expect(state.yRange.yMin, closeTo(5.9, 1e-12));
    expect(state.yRange.yMax, closeTo(8.1, 1e-12));
  });

  group('inside a scroll view (schematic results)', () {
    Future<LinePlotState> pumpScrolled(WidgetTester tester) async {
      tester.view.physicalSize = const Size(plotWidth, 400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        l10nApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  SizedBox(
                    height: 320,
                    child: LinePlot(
                      key: const Key('plot'),
                      decimate: _FakeDecimator().call,
                      xStart: 0,
                      xEnd: 10,
                      autofocus: false,
                    ),
                  ),
                  const SizedBox(height: 600),
                ],
              ),
            ),
          ),
        ),
      );
      return tester.state<LinePlotState>(find.byKey(const Key('plot')));
    }

    double scrollPixels(WidgetTester tester) => tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position
        .pixels;

    testWidgets('zoom buttons zoom in, out and reset around the centre', (
      tester,
    ) async {
      final state = await pumpScrolled(tester);
      await tester.tap(find.byKey(const Key('linePlot.zoomIn')));
      await tester.pump();
      expect(state.view.$1, closeTo(2.5, 1e-9));
      expect(state.view.$2, closeTo(7.5, 1e-9));
      await tester.tap(find.byKey(const Key('linePlot.zoomIn')));
      await tester.tap(find.byKey(const Key('linePlot.zoomOut')));
      await tester.pump();
      expect(state.view.$1, closeTo(2.5, 1e-9));
      await tester.tap(find.byKey(const Key('linePlot.reset')));
      await tester.pump();
      expect(state.view, (0.0, 10.0));
    });

    testWidgets(
      'a trackpad scroll zooms the plot and does not scroll the page',
      (tester) async {
        final state = await pumpScrolled(tester);
        final pad = TestPointer(7, PointerDeviceKind.trackpad);
        const at = Offset(72 + 364, 150); // centre of the data area, x = 5 s
        Future<void> swipe(double dy) async {
          await tester.sendEventToBinding(pad.panZoomStart(at));
          for (var i = 1; i <= 10; i++) {
            await tester.sendEventToBinding(
              pad.panZoomUpdate(at, pan: Offset(0, dy * i)),
            );
            await tester.pump();
          }
          await tester.sendEventToBinding(pad.panZoomEnd());
          await tester.pump();
        }

        // Fingers down: zoom in around the pointer (like the wheel turned up).
        await swipe(10);
        final (lo, hi) = state.view;
        expect(hi - lo, lessThan(10));
        expect((lo + hi) / 2, closeTo(5, 1e-6));
        // Fingers up: zoom out again; the page would scroll down without the plot's claim.
        await swipe(-10);
        expect(state.view.$2 - state.view.$1, greaterThan(hi - lo));
        expect(scrollPixels(tester), 0);
      },
    );

    testWidgets('a horizontal trackpad swipe pans with the fingers', (
      tester,
    ) async {
      final state = await pumpScrolled(tester);
      await tester.tap(find.byKey(const Key('linePlot.zoomIn')));
      await tester.pump();
      final pad = TestPointer(8, PointerDeviceKind.trackpad);
      const at = Offset(400, 150);
      await tester.sendEventToBinding(pad.panZoomStart(at));
      // 72.8 px to the right = 1/10 of the 728 px data area = 0.5 s of the 5 s view.
      await tester.sendEventToBinding(
        pad.panZoomUpdate(at, pan: const Offset(72.8, 0)),
      );
      await tester.sendEventToBinding(pad.panZoomEnd());
      await tester.pump();
      expect(state.view.$1, closeTo(2.0, 1e-9));
      expect(state.view.$2, closeTo(7.0, 1e-9));
    });

    testWidgets('the mouse wheel zooms and does not scroll the page', (
      tester,
    ) async {
      final state = await pumpScrolled(tester);
      final mouse = TestPointer(9, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(mouse.hover(const Offset(436, 150)));
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, -300)));
      await tester.pump();
      expect(state.view.$2 - state.view.$1, lessThan(10));
      expect(scrollPixels(tester), 0);
    });
  });
}

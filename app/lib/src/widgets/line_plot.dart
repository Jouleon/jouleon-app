// Interactive line plot for long sampled series (waveforms) with pan and zoom.
//
// The widget never sees the full series. On every view change it asks [LinePlot.decimate] for
// the samples to draw in the visible x range at the plot's width in physical pixels; the Rust
// side (jouleon-ffi `Waveform.decimate`) returns at most two samples (min and max) per pixel
// column. Dart only maps those samples to pixels and draws them. No physics here.
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../units.dart';

/// Samples selected for one view: x and y in the series' units, plus the y range of `y`.
typedef PlotSamples = ({
  Float64List x,
  Float64List y,
  double yMin,
  double yMax,
});

/// Returns the samples to draw for the visible range `[xMin, xMax]` on a plot [width] pixel
/// columns wide (at most `2 · width` samples, in x order).
typedef PlotDecimator = PlotSamples Function(
  double xMin,
  double xMax,
  int width,
);

/// Line plot with mouse, trackpad and keyboard navigation (desktop first).
///
/// - Drag: pan. Mouse wheel / pinch: zoom around the pointer. Double click: show all.
/// - Keys (when focused): `+`/`-` zoom, arrow left/right pan, `0` or Home: show all.
///
/// The y axis is fixed to the range of the whole series so that panning does not rescale it.
class LinePlot extends StatefulWidget {
  const LinePlot({
    super.key,
    required this.decimate,
    required this.xStart,
    required this.xEnd,
    this.xUnit = '',
    this.yUnit = '',
    this.sampleCount,
  });

  /// Source of the samples for a view, see [PlotDecimator].
  final PlotDecimator decimate;

  /// First and last x of the series, in its x unit. The view never leaves this range.
  final double xStart;
  final double xEnd;

  /// SI units for the axis labels, e.g. `s` and `V`.
  final String xUnit;
  final String yUnit;

  /// Number of samples in the whole series, shown in the status line if given.
  final int? sampleCount;

  @override
  State<LinePlot> createState() => LinePlotState();
}

/// State of [LinePlot]; public so that tests and the page can read and set the view.
class LinePlotState extends State<LinePlot> {
  static const double _axisLeft = 72; // logical px reserved for y labels
  static const double _axisBottom = 28; // logical px reserved for x labels
  static const double _wheelZoomPerPixel = 0.002;

  late double _xMin = widget.xStart;
  late double _xMax = widget.xEnd;
  final _focus = FocusNode(debugLabel: 'LinePlot');

  // Cache of the last decimation, keyed by view and width.
  PlotSamples? _samples;
  (double, double, int)? _samplesKey;
  ({double yMin, double yMax})? _yRange;
  int? _yRangeWidth;
  Duration _lastDecimation = Duration.zero;

  // Gesture state.
  double _scaleStartMin = 0, _scaleStartMax = 0, _scaleStartFocusX = 0;
  double _plotWidth = 1;
  double? _downX; // pointer-down x, so a drag includes the movement before the touch slop

  /// Visible x range, in the series' x unit.
  (double, double) get view => (_xMin, _xMax);

  /// Samples drawn in the last frame (for tests and the status line).
  PlotSamples? get samples => _samples;

  /// Duration of the last [LinePlot.decimate] call, including the bridge round trip.
  Duration get lastDecimation => _lastDecimation;

  double get _fullSpan => widget.xEnd - widget.xStart;
  double get _minSpan => _fullSpan * 1e-6;

  /// Sets the visible range, clamped to the series and to a minimum span.
  void setView(double xMin, double xMax) {
    var span = (xMax - xMin).clamp(_minSpan, _fullSpan);
    if (!span.isFinite || span <= 0) span = _fullSpan;
    var lo = xMin.isFinite ? xMin : widget.xStart;
    lo = lo.clamp(widget.xStart, widget.xEnd - span);
    if (lo == _xMin && lo + span == _xMax) return;
    setState(() {
      _xMin = lo;
      _xMax = lo + span;
    });
  }

  /// Zooms by [factor] (> 1 zooms in) around the x position [anchor].
  void zoom(double factor, double anchor) {
    final lo = anchor - (anchor - _xMin) / factor;
    final hi = anchor + (_xMax - anchor) / factor;
    setView(lo, hi);
  }

  /// Pans by [dx] in the series' x unit.
  void pan(double dx) => setView(_xMin + dx, _xMax + dx);

  /// Shows the whole series.
  void reset() => setView(widget.xStart, widget.xEnd);

  double _xAt(double localDx) =>
      _xMin + (localDx - _axisLeft) / _plotWidth * (_xMax - _xMin);

  @override
  void didUpdateWidget(LinePlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A new callback may be an equal closure from a parent rebuild: drop the cache, keep the
    // view. A new x range means a new series: show it whole.
    if (oldWidget.decimate != widget.decimate) {
      _samplesKey = null;
      _yRange = null;
    }
    if (oldWidget.xStart != widget.xStart || oldWidget.xEnd != widget.xEnd) {
      _samplesKey = null;
      _yRange = null;
      _xMin = widget.xStart;
      _xMax = widget.xEnd;
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  PlotSamples _samplesFor(int columns) {
    final key = (_xMin, _xMax, columns);
    if (_samplesKey != key) {
      final sw = Stopwatch()..start();
      _samples = widget.decimate(_xMin, _xMax, columns);
      _lastDecimation = sw.elapsed;
      _samplesKey = key;
    }
    return _samples!;
  }

  ({double yMin, double yMax}) _yRangeFor(int columns) {
    if (_yRange == null || _yRangeWidth != columns) {
      final all = widget.decimate(widget.xStart, widget.xEnd, columns);
      var lo = all.yMin, hi = all.yMax;
      if (!(hi > lo)) {
        lo -= 1;
        hi += 1;
      }
      final pad = 0.05 * (hi - lo);
      _yRange = (yMin: lo - pad, yMax: hi + pad);
      _yRangeWidth = columns;
    }
    return _yRange!;
  }

  void _onPointerSignal(PointerSignalEvent e) {
    if (e is PointerScrollEvent) {
      GestureBinding.instance.pointerSignalResolver.register(e, (event) {
        final s = event as PointerScrollEvent;
        zoom(
          math.exp(-s.scrollDelta.dy * _wheelZoomPerPixel),
          _xAt(s.localPosition.dx),
        );
      });
    }
  }

  void _onScaleStart(ScaleStartDetails d) {
    _focus.requestFocus();
    _scaleStartMin = _xMin;
    _scaleStartMax = _xMax;
    // The recognizer starts after the pointer moved beyond the slop; anchor the gesture at the
    // pointer-down position so the curve sticks to the cursor from the first pixel.
    _scaleStartFocusX = d.pointerCount <= 1 && _downX != null
        ? _downX!
        : d.localFocalPoint.dx;
    _downX = null;
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    // Pan and pinch relative to the view at gesture start, so rounding does not accumulate.
    final span0 = _scaleStartMax - _scaleStartMin;
    final scale = d.horizontalScale > 0 ? d.horizontalScale : 1.0;
    final span = span0 / scale;
    final anchor =
        _scaleStartMin +
        (_scaleStartFocusX - _axisLeft) /
            _plotWidth *
            span0; // x under the start focus
    final frac = (d.localFocalPoint.dx - _axisLeft) / _plotWidth;
    setView(anchor - frac * span, anchor - frac * span + span);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final center = (_xMin + _xMax) / 2;
    final span = _xMax - _xMin;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.equal ||
        k == LogicalKeyboardKey.add ||
        k == LogicalKeyboardKey.numpadAdd) {
      zoom(1.25, center);
    } else if (k == LogicalKeyboardKey.minus ||
        k == LogicalKeyboardKey.numpadSubtract) {
      zoom(1 / 1.25, center);
    } else if (k == LogicalKeyboardKey.arrowLeft) {
      pan(-0.1 * span);
    } else if (k == LogicalKeyboardKey.arrowRight) {
      pan(0.1 * span);
    } else if (k == LogicalKeyboardKey.digit0 || k == LogicalKeyboardKey.home) {
      reset();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: LayoutBuilder(
        builder: (context, c) {
          _plotWidth = math.max(1, c.maxWidth - _axisLeft);
          // One decimation column per physical pixel.
          final columns = math.max(1, (_plotWidth * dpr).round());
          final yRange = _yRangeFor(columns);
          final samples = _samplesFor(columns);
          final status = [
            if (widget.sampleCount != null) '${widget.sampleCount} Abtastwerte',
            '${samples.x.length} gezeichnet',
            'Dezimierung ${(_lastDecimation.inMicroseconds / 1000).toStringAsFixed(2)} ms',
          ].join(' · ');
          return Listener(
            onPointerSignal: _onPointerSignal,
            onPointerDown: (e) => _downX = e.localPosition.dx,
            onPointerPanZoomStart: (e) => _downX = e.localPosition.dx,
            child: GestureDetector(
              onScaleStart: _onScaleStart,
              onScaleUpdate: _onScaleUpdate,
              onDoubleTap: reset,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: RepaintBoundary(
                      child: CustomPaint(
                        key: const Key('linePlot.paint'),
                        painter: LinePlotPainter(
                          samples: samples,
                          xMin: _xMin,
                          xMax: _xMax,
                          yMin: yRange.yMin,
                          yMax: yRange.yMax,
                          xUnit: widget.xUnit,
                          yUnit: widget.yUnit,
                          lineColor: theme.colorScheme.primary,
                          gridColor: theme.colorScheme.outlineVariant,
                          labelStyle: theme.textTheme.labelSmall!.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                          padding: const EdgeInsets.only(
                            left: _axisLeft,
                            bottom: _axisBottom,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    right: 8,
                    top: 4,
                    child: Text(
                      status,
                      key: const Key('linePlot.status'),
                      style: theme.textTheme.labelSmall,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Paints grid, axis labels and the polyline of [samples]. Exposed for golden tests later.
class LinePlotPainter extends CustomPainter {
  LinePlotPainter({
    required this.samples,
    required this.xMin,
    required this.xMax,
    required this.yMin,
    required this.yMax,
    required this.xUnit,
    required this.yUnit,
    required this.lineColor,
    required this.gridColor,
    required this.labelStyle,
    required this.padding,
  });

  final PlotSamples samples;
  final double xMin, xMax, yMin, yMax;
  final String xUnit, yUnit;
  final Color lineColor, gridColor;
  final TextStyle labelStyle;
  final EdgeInsets padding;

  @override
  void paint(Canvas canvas, Size size) {
    final plot = padding.deflateRect(Offset.zero & size);
    if (plot.width <= 0 || plot.height <= 0) return;
    final sx = plot.width / (xMax - xMin);
    final sy = plot.height / (yMax - yMin);

    final grid = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    for (final t in niceTicks(xMin, xMax, math.max(2, plot.width ~/ 110))) {
      final px = plot.left + (t - xMin) * sx;
      canvas.drawLine(Offset(px, plot.top), Offset(px, plot.bottom), grid);
      _label(canvas, formatSi(t, xUnit), Offset(px, plot.bottom + 4), 0.5, 0);
    }
    for (final t in niceTicks(yMin, yMax, math.max(2, plot.height ~/ 60))) {
      final py = plot.bottom - (t - yMin) * sy;
      canvas.drawLine(Offset(plot.left, py), Offset(plot.right, py), grid);
      _label(canvas, formatSi(t, yUnit), Offset(plot.left - 6, py), 1, 0.5);
    }
    canvas.drawRect(plot, grid..style = PaintingStyle.stroke);

    final n = samples.x.length;
    if (n == 0) return;
    final pts = Float32List(2 * n);
    for (var i = 0; i < n; i++) {
      pts[2 * i] = plot.left + (samples.x[i] - xMin) * sx;
      pts[2 * i + 1] = plot.bottom - (samples.y[i] - yMin) * sy;
    }
    canvas.save();
    canvas.clipRect(plot);
    final line = Paint()
      ..color = lineColor
      ..strokeWidth = 1.2
      ..isAntiAlias = true;
    if (n == 1) {
      canvas.drawCircle(Offset(pts[0], pts[1]), 2, line);
    } else {
      canvas.drawRawPoints(ui.PointMode.polygon, pts, line);
    }
    canvas.restore();
  }

  void _label(Canvas canvas, String text, Offset at, double ax, double ay) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: labelStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, at - Offset(tp.width * ax, tp.height * ay));
    tp.dispose();
  }

  @override
  bool shouldRepaint(LinePlotPainter old) =>
      !identical(old.samples, samples) ||
      old.xMin != xMin ||
      old.xMax != xMax ||
      old.yMin != yMin ||
      old.yMax != yMax ||
      old.lineColor != lineColor ||
      old.gridColor != gridColor ||
      old.labelStyle != labelStyle;
}

/// Axis tick positions in `[lo, hi]` with a step of 1, 2 or 5 × 10^k, about [target] ticks.
List<double> niceTicks(double lo, double hi, int target) {
  final span = hi - lo;
  if (!(span > 0) || !span.isFinite || target < 1) return const [];
  final raw = span / target;
  final mag = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
  final norm = raw / mag;
  final step =
      (norm <= 1
          ? 1
          : norm <= 2
          ? 2
          : norm <= 5
          ? 5
          : 10) *
      mag;
  final first = (lo / step).ceil();
  final last = (hi / step).floor();
  return [
    for (var i = first; i <= last; i++)
      // Snap tiny rounding residues (e.g. 1e-19) to exactly zero.
      (i * step).abs() < step * 1e-9 ? 0.0 : i * step,
  ];
}

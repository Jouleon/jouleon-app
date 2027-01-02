// Interactive line plot for sampled series (waveforms, sweeps) with pan, zoom and a cursor.
//
// The widget never sees a full long series. On every view change it asks each series'
// [PlotSeries.decimate] for the samples to draw in the visible x range at the plot's width in
// physical pixels; for waveforms the Rust side (jouleon-ffi `Waveform.decimate`) returns at most
// two samples (min and max) per pixel column. Short series that live in Dart anyway (sweeps,
// at most 10 000 points) use [samplesInRange]. Dart only maps samples to pixels and draws them.
// No physics here.
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../units.dart';
import '../../l10n/l10n.dart';

/// Samples selected for one view: x and y in the series' units, plus the y range of the
/// samples inside the view. A non-finite y (NaN) is a gap: the line is not drawn through it.
typedef PlotSamples = ({
  Float64List x,
  Float64List y,
  double yMin,
  double yMax,
});

/// Returns the samples to draw for the visible range `[xMin, xMax]` on a plot [width] pixel
/// columns wide (at most `2 · width` samples for long series, in x order).
typedef PlotDecimator = PlotSamples Function(
  double xMin,
  double xMax,
  int width,
);

/// Grid line positions in `[lo, hi]`, about [target] of them.
typedef PlotTicks = List<double> Function(double lo, double hi, int target);

/// Formats an axis or read-out value (value in the series' SI unit).
typedef PlotFormatter = String Function(double value);

/// One line of a [LinePlot].
class PlotSeries {
  const PlotSeries({
    required this.label,
    required this.decimate,
    this.color,
    this.dashed = false,
    this.stemsFrom,
  });

  /// Legend and read-out label; empty for an unlabelled single series.
  final String label;

  /// Source of the samples for a view, see [PlotDecimator].
  final PlotDecimator decimate;

  /// Line colour; `null` picks one from [plotColorsOf].
  final Color? color;

  /// Draws a dashed line without sample dots, e.g. for a limit.
  final bool dashed;

  /// Draws each sample as a vertical line from this y instead of joining the samples, e.g. for the
  /// lines of a spectrum; `null`: a curve.
  final double? stemsFrom;
}

/// Which of the two measurement cursors of a [LinePlot].
enum PlotCursor { a, b }

/// A text note pinned to a point of a [LinePlot] (x and y in the series' units).
class PlotMark {
  const PlotMark({required this.x, required this.y, required this.text});

  final double x, y;
  final String text;

  @override
  bool operator ==(Object other) =>
      other is PlotMark && other.x == x && other.y == y && other.text == text;

  @override
  int get hashCode => Object.hash(x, y, text);
}

/// Called for a click on the plot area at ([x], [y]) in the series' units; [secondary] is
/// true for a right click or a click with Shift held.
typedef PlotTapCallback = void Function(
  double x,
  double y, {
  required bool secondary,
});

/// Default series colours (colour-blind friendly, Okabe-Ito first, then extras).
const List<Color> plotPalette = [
  Color(0xFF0072B2),
  Color(0xFFE69F00),
  Color(0xFF009E73),
  Color(0xFFCC79A7),
  Color(0xFFD55E00),
  Color(0xFF56B4E9),
  Color(0xFF8C6D1F),
  Color(0xFF6A3D9A),
  Color(0xFF1B9E77),
  Color(0xFFB15928),
  Color(0xFF666666),
  Color(0xFFE7298A),
];

/// The plot colours of a theme that has its own; [plotColorsOf] reads those of the series.
class PlotColors extends ThemeExtension<PlotColors> {
  const PlotColors(this.series, {required this.cursorB});

  /// As many colours as [plotPalette], and each for the same purpose.
  final List<Color> series;

  /// Cursor B; cursor A has the error colour of the theme.
  final Color cursorB;

  @override
  PlotColors copyWith({List<Color>? series, Color? cursorB}) =>
      PlotColors(series ?? this.series, cursorB: cursorB ?? this.cursorB);

  @override
  PlotColors lerp(PlotColors? other, double t) =>
      other == null || t < 0.5 ? this : other;
}

/// The series colours of [theme]: [plotPalette], unless it has its own.
List<Color> plotColorsOf(ThemeData theme) =>
    theme.extension<PlotColors>()?.series ?? plotPalette;

/// Y range that fits the y extent of all [samples] plus [margin] (fraction of the extent) on
/// each side. Non-finite extents (empty series, gaps only) are ignored. A flat line gets ±10 %
/// of its value (±1 at zero); no data at all gives `[-1, 1]`.
({double yMin, double yMax}) fitYRange(
  Iterable<PlotSamples> samples, {
  double margin = 0.05,
}) {
  var lo = double.infinity, hi = double.negativeInfinity;
  for (final s in samples) {
    if (s.yMin.isFinite) lo = math.min(lo, s.yMin);
    if (s.yMax.isFinite) hi = math.max(hi, s.yMax);
  }
  if (!lo.isFinite || !hi.isFinite || hi < lo) return (yMin: -1, yMax: 1);
  if (hi == lo) {
    final d = lo == 0 ? 1.0 : lo.abs() * 0.1;
    return (yMin: lo - d, yMax: hi + d);
  }
  final pad = margin * (hi - lo);
  return (yMin: lo - pad, yMax: hi + pad);
}

/// Samples of a short series held in Dart ([x] ascending) for the view `[xMin, xMax]`: the
/// points inside the view plus one neighbour on each side, so lines run to the plot edge.
/// `yMin`/`yMax` cover only the finite y inside the view (NaN if there is none).
PlotSamples samplesInRange(
  Float64List x,
  Float64List y,
  double xMin,
  double xMax,
) {
  var i0 = 0;
  while (i0 < x.length && x[i0] < xMin) {
    i0++;
  }
  var i1 = x.length - 1;
  while (i1 >= 0 && x[i1] > xMax) {
    i1--;
  }
  var lo = double.nan, hi = double.nan;
  for (var i = i0; i <= i1; i++) {
    final v = y[i];
    if (!v.isFinite) continue;
    if (!(v >= lo)) lo = v;
    if (!(v <= hi)) hi = v;
  }
  final a = math.max(0, i0 - 1);
  final b = math.min(x.length - 1, i1 + 1);
  if (b < a) {
    return (x: Float64List(0), y: Float64List(0), yMin: lo, yMax: hi);
  }
  return (
    x: Float64List.sublistView(x, a, b + 1),
    y: Float64List.sublistView(y, a, b + 1),
    yMin: lo,
    yMax: hi,
  );
}

/// Line plot with mouse, trackpad and keyboard navigation (desktop first).
///
/// - Drag: pan. Mouse wheel / pinch: zoom around the pointer. Double click: show all.
/// - Keys (when focused): `+`/`-` zoom, arrow left/right pan, `0` or Home: show all.
/// - Hover: vertical cursor with the value of every series at the nearest sample.
///
/// The y axis fits the visible data (min/max plus a 5 % margin) after every zoom or pan. The
/// lock button keeps the current y range until it is released (decision of Lukas, issue #91).
class LinePlot extends StatefulWidget {
  /// Either a single [decimate] source or a list of labelled [series].
  LinePlot({
    super.key,
    PlotDecimator? decimate,
    List<PlotSeries>? series,
    required this.xStart,
    required this.xEnd,
    this.xUnit = '',
    this.yUnit = '',
    this.xFormat,
    this.yFormat,
    this.sampleCount,
    this.showStatus = true,
    this.autofocus = true,
    this.view,
    this.onViewChanged,
    this.cursorA,
    this.cursorB,
    this.onCursorMoved,
    this.onTap,
    this.marks = const [],
    this.xTicks,
  }) : assert(
         (decimate == null) != (series == null),
         'pass either decimate or series',
       ),
       series = series ?? [PlotSeries(label: '', decimate: decimate!)];

  /// The lines to draw, in legend order.
  final List<PlotSeries> series;

  /// First and last x of the series, in its x unit. The view never leaves this range.
  final double xStart;
  final double xEnd;

  /// SI units for the axis labels, e.g. `s` and `V` (used when no formatter is given).
  final String xUnit;
  final String yUnit;

  /// Axis and read-out formatting; defaults to [formatSi] with [xUnit] / [yUnit].
  final PlotFormatter? xFormat;
  final PlotFormatter? yFormat;

  /// Number of samples in the whole series; the status line shows the counts only while a
  /// series is drawn with fewer samples than this.
  final int? sampleCount;

  /// Whether to show the status line (sample counts, decimation time).
  final bool showStatus;

  /// Whether the plot takes keyboard focus when first shown.
  final bool autofocus;

  /// Visible x range to show (e.g. shared by several plots); `null` keeps the plot's own.
  /// A change of this value moves the view; the plot reports its own moves through
  /// [onViewChanged].
  final (double, double)? view;

  /// Called after every pan or zoom with the new visible x range.
  final ValueChanged<(double, double)>? onViewChanged;

  /// Measurement cursors A and B (x in the series' unit), drawn as vertical lines; `null`
  /// for none. A drag that starts on a cursor line moves it through [onCursorMoved].
  final double? cursorA, cursorB;

  /// Called while a cursor line is dragged, with its new x.
  final void Function(PlotCursor cursor, double x)? onCursorMoved;

  /// Called for a click on the plot area (a long press counts as a secondary click), see
  /// [PlotTapCallback].
  final PlotTapCallback? onTap;

  /// Notes pinned to points of the plot.
  final List<PlotMark> marks;

  /// Positions of the x grid lines; `null`: [niceTicks]. For an axis that is not linear.
  final PlotTicks? xTicks;

  @override
  State<LinePlot> createState() => LinePlotState();
}

/// State of [LinePlot]; public so that tests and the page can read and set the view.
class LinePlotState extends State<LinePlot> {
  static const double _axisLeft = 72; // logical px reserved for y labels
  static const double _axisBottom = 28; // logical px reserved for x labels
  static const double _wheelZoomPerPixel = 0.002;

  late double _xMin = widget.view?.$1 ?? widget.xStart;
  late double _xMax = widget.view?.$2 ?? widget.xEnd;
  final _focus = FocusNode(debugLabel: 'LinePlot');

  // Cache of the last decimation, keyed by view and width.
  List<PlotSamples> _samples = const [];
  (double, double, int)? _samplesKey;
  Duration _lastDecimation = Duration.zero;

  // Y axis: auto-fit to the visible data unless locked.
  ({double yMin, double yMax}) _yRange = (yMin: -1, yMax: 1);
  bool _yLocked = false;

  // Cursor position in logical px relative to the plot, null when the pointer is outside.
  double? _cursorPx;

  // Gesture state.
  double _scaleStartMin = 0, _scaleStartMax = 0, _scaleStartFocusX = 0;
  double _plotWidth = 1;
  double _plotHeight = 1;
  PlotCursor? _dragCursor; // cursor line being dragged
  double? _downX; // pointer-down x, so a drag includes the movement before the touch slop

  /// Visible x range, in the series' x unit.
  (double, double) get view => (_xMin, _xMax);

  /// Visible y range in the last frame, in the series' y unit.
  ({double yMin, double yMax}) get yRange => _yRange;

  /// Whether the y range is locked (does not follow zoom and pan).
  bool get yLocked => _yLocked;

  /// Samples of the first series drawn in the last frame (for tests and the status line).
  PlotSamples? get samples => _samples.isEmpty ? null : _samples.first;

  /// Samples of every series drawn in the last frame, in series order.
  List<PlotSamples> get allSamples => _samples;

  /// Duration of the last decimation of all series, including the bridge round trips.
  Duration get lastDecimation => _lastDecimation;

  double get _fullSpan => widget.xEnd - widget.xStart;
  double get _minSpan => _fullSpan * 1e-6;

  PlotFormatter get _fx => widget.xFormat ?? (v) => formatSi(v, widget.xUnit);
  PlotFormatter get _fy => widget.yFormat ?? (v) => formatSi(v, widget.yUnit);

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
    widget.onViewChanged?.call((_xMin, _xMax));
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

  /// Locks the y range to the current one, or releases it to follow the visible data again.
  void setYLocked(bool locked) => setState(() => _yLocked = locked);

  double _xAt(double localDx) =>
      _xMin + (localDx - _axisLeft) / _plotWidth * (_xMax - _xMin);

  double _yAt(double localDy) =>
      _yRange.yMax - localDy / _plotHeight * (_yRange.yMax - _yRange.yMin);

  double _pxOf(double x) =>
      _axisLeft + (x - _xMin) / (_xMax - _xMin) * _plotWidth;

  /// The cursor whose line is within a few pixels of [localDx], if any.
  PlotCursor? _cursorNear(double localDx) {
    if (widget.onCursorMoved == null) return null;
    for (final (c, x) in [
      (PlotCursor.a, widget.cursorA),
      (PlotCursor.b, widget.cursorB),
    ]) {
      if (x != null && (_pxOf(x) - localDx).abs() <= 6) return c;
    }
    return null;
  }

  void _tap(Offset p, {required bool secondary}) {
    final cb = widget.onTap;
    if (cb == null || p.dx < _axisLeft || p.dy > _plotHeight) return;
    cb(_xAt(p.dx), _yAt(p.dy), secondary: secondary);
  }

  @override
  void didUpdateWidget(LinePlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A new callback may be an equal closure from a parent rebuild: drop the cache, keep the
    // view. A new x range means a new series: show it whole and fit y again.
    final o = oldWidget.series, n = widget.series;
    var changed = o.length != n.length;
    for (var i = 0; !changed && i < n.length; i++) {
      changed = o[i].decimate != n[i].decimate;
    }
    if (changed) _samplesKey = null;
    if (oldWidget.xStart != widget.xStart || oldWidget.xEnd != widget.xEnd) {
      _samplesKey = null;
      _yLocked = false;
      _xMin = widget.xStart;
      _xMax = widget.xEnd;
    }
    // A view set from outside (another plot of the same page moved): follow it, clamped.
    final v = widget.view;
    if (v != null && v != (_xMin, _xMax)) {
      var span = (v.$2 - v.$1).clamp(_minSpan, _fullSpan);
      if (!span.isFinite || span <= 0) span = _fullSpan;
      final lo = v.$1.isFinite
          ? v.$1.clamp(widget.xStart, widget.xEnd - span)
          : widget.xStart;
      _xMin = lo;
      _xMax = lo + span;
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  List<PlotSamples> _samplesFor(int columns) {
    final key = (_xMin, _xMax, columns);
    if (_samplesKey != key) {
      final sw = Stopwatch()..start();
      _samples = [
        for (final s in widget.series) s.decimate(_xMin, _xMax, columns),
      ];
      _lastDecimation = sw.elapsed;
      _samplesKey = key;
    }
    return _samples;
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

  // Trackpad gesture (two-finger scroll / pinch): scale at the last update.
  double _panZoomScale = 1;

  void _onPanZoomStart(PointerPanZoomStartEvent e) {
    _focus.requestFocus();
    _panZoomScale = 1;
  }

  /// Trackpad: a vertical two-finger scroll zooms like the mouse wheel, a horizontal one pans
  /// (the curve follows the fingers), a pinch zooms; all around the pointer.
  void _onPanZoomUpdate(PointerPanZoomUpdateEvent e) {
    final anchor = _xAt(e.localPosition.dx);
    final d = e.localPanDelta;
    var factor = math.exp(d.dy * _wheelZoomPerPixel);
    if (e.scale > 0 && _panZoomScale > 0) {
      factor *= e.scale / _panZoomScale;
      _panZoomScale = e.scale;
    }
    if (factor != 1) zoom(factor, anchor);
    if (d.dx != 0) pan(-d.dx / _plotWidth * (_xMax - _xMin));
  }

  void _onScaleStart(ScaleStartDetails d) {
    _focus.requestFocus();
    _dragCursor = d.pointerCount <= 1
        ? _cursorNear(_downX ?? d.localFocalPoint.dx)
        : null;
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
    if (_dragCursor case final c?) {
      final x = _xAt(d.localFocalPoint.dx).clamp(_xMin, _xMax);
      widget.onCursorMoved?.call(c, x);
      return;
    }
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

  List<Color> _colors(ThemeData theme) {
    final palette = plotColorsOf(theme);
    return [
      for (var i = 0; i < widget.series.length; i++)
        widget.series[i].color ??
            (widget.series.length == 1
                ? theme.colorScheme.primary
                : palette[i % palette.length]),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final colors = _colors(theme);
    final showLegend =
        widget.series.length > 1 || widget.series.first.label.isNotEmpty;
    final plot = LayoutBuilder(
      builder: (context, c) {
        _plotWidth = math.max(1, c.maxWidth - _axisLeft);
        _plotHeight = math.max(1, c.maxHeight - _axisBottom);
        // One decimation column per physical pixel.
        final columns = math.max(1, (_plotWidth * dpr).round());
        final samples = _samplesFor(columns);
        if (!_yLocked) _yRange = fitYRange(samples);
        final cursorX = _cursorPx == null ? null : _xAt(_cursorPx!);
        final markers = [
          for (final s in samples)
            cursorX == null ? null : _nearest(s, cursorX),
        ];
        final drawn = samples.fold<int>(0, (n, s) => n + s.x.length);
        // The counts are shown only while a series is drawn with fewer samples than it has
        // (decimated or cut to the view); a fully drawn series needs no caption.
        final total = widget.sampleCount;
        final reduced = total != null && samples.any((s) => s.x.length < total);
        final status = reduced
            ? [
                currentL10n.widgetsLinePlotSampleCount(total),
                currentL10n.widgetsLinePlotDrawn(drawn),
                currentL10n.widgetsLinePlotDecimation(
                  formatSi(
                    _lastDecimation.inMicroseconds / 1e6,
                    's',
                    digits: 3,
                  ),
                ),
              ].join(' · ')
            : null;
        return Listener(
          onPointerSignal: _onPointerSignal,
          onPointerDown: (e) => _downX = e.localPosition.dx,
          onPointerPanZoomStart: _onPanZoomStart,
          onPointerPanZoomUpdate: _onPanZoomUpdate,
          // Trackpad gestures belong to the plot, not to a scrollable around it.
          child: RawGestureDetector(
            gestures: {
              _PanZoomClaim:
                  GestureRecognizerFactoryWithHandlers<_PanZoomClaim>(
                    _PanZoomClaim.new,
                    (_) {},
                  ),
            },
            child: MouseRegion(
              onHover: (e) {
                final p = e.localPosition;
                final inside =
                    p.dx >= _axisLeft && p.dy <= c.maxHeight - _axisBottom;
                final px = inside ? p.dx : null;
                if (px != _cursorPx) setState(() => _cursorPx = px);
              },
              onExit: (_) => setState(() => _cursorPx = null),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: GestureDetector(
                      onScaleStart: _onScaleStart,
                      onScaleUpdate: _onScaleUpdate,
                      onScaleEnd: (_) => _dragCursor = null,
                      onDoubleTap: reset,
                      onTapUp: widget.onTap == null
                          ? null
                          : (d) => _tap(
                              d.localPosition,
                              secondary:
                                  HardwareKeyboard.instance.isShiftPressed,
                            ),
                      onSecondaryTapUp: widget.onTap == null
                          ? null
                          : (d) => _tap(d.localPosition, secondary: true),
                      // Touch screens: a long press is the right click.
                      onLongPressStart: widget.onTap == null
                          ? null
                          : (d) => _tap(d.localPosition, secondary: true),
                      child: RepaintBoundary(
                        child: CustomPaint(
                          key: const Key('linePlot.paint'),
                          painter: LinePlotPainter(
                            series: samples,
                            colors: colors,
                            xMin: _xMin,
                            xMax: _xMax,
                            yMin: _yRange.yMin,
                            yMax: _yRange.yMax,
                            xFormat: _fx,
                            yFormat: _fy,
                            gridColor: theme.colorScheme.outlineVariant,
                            cursorColor: theme.colorScheme.onSurfaceVariant,
                            labelStyle: theme.textTheme.labelSmall!.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                            padding: const EdgeInsets.only(
                              left: _axisLeft,
                              bottom: _axisBottom,
                            ),
                            cursorX: cursorX,
                            markers: markers,
                            cursorA: widget.cursorA,
                            cursorB: widget.cursorB,
                            cursorAColor: theme.colorScheme.error,
                            cursorBColor:
                                theme.extension<PlotColors>()?.cursorB ??
                                theme.colorScheme.tertiary,
                            marks: widget.marks,
                            markColor: theme.colorScheme.onSurface,
                            markFill: theme.colorScheme.surfaceContainerHigh,
                            xTicks: widget.xTicks ?? niceTicks,
                            dashed: [for (final s in widget.series) s.dashed],
                            stems: [for (final s in widget.series) s.stemsFrom],
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: _axisLeft + 2,
                    top: 2,
                    child: IconButton(
                      key: const Key('linePlot.yLock'),
                      iconSize: 18,
                      visualDensity: VisualDensity.compact,
                      isSelected: _yLocked,
                      tooltip: _yLocked
                          ? currentL10n.widgetsLinePlotYLocked
                          : currentL10n.widgetsLinePlotYAuto,
                      icon: const Icon(Icons.lock_open),
                      selectedIcon: const Icon(Icons.lock),
                      onPressed: () => setYLocked(!_yLocked),
                    ),
                  ),
                  Positioned(
                    left: _axisLeft + 34,
                    top: 2,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _toolButton(
                          'linePlot.zoomIn',
                          Icons.zoom_in,
                          currentL10n.widgetsLinePlotZoomIn,
                          () => zoom(2, (_xMin + _xMax) / 2),
                        ),
                        _toolButton(
                          'linePlot.zoomOut',
                          Icons.zoom_out,
                          currentL10n.widgetsLinePlotZoomOut,
                          () => zoom(0.5, (_xMin + _xMax) / 2),
                        ),
                        _toolButton(
                          'linePlot.reset',
                          Icons.zoom_out_map,
                          currentL10n.widgetsLinePlotReset,
                          reset,
                        ),
                      ],
                    ),
                  ),
                  if (widget.showStatus && status != null)
                    Positioned(
                      right: 8,
                      top: 4,
                      child: Text(
                        status,
                        key: const Key('linePlot.status'),
                        style: theme.textTheme.labelSmall,
                      ),
                    ),
                  if (cursorX != null)
                    _readout(theme, colors, cursorX, markers, c.maxWidth),
                ],
              ),
            ),
          ),
        );
      },
    );
    return Focus(
      focusNode: _focus,
      autofocus: widget.autofocus,
      onKeyEvent: _onKey,
      child: showLegend
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: plot),
                Padding(
                  padding: const EdgeInsets.only(left: _axisLeft, top: 4),
                  child: Wrap(
                    key: const Key('linePlot.legend'),
                    spacing: 16,
                    runSpacing: 4,
                    children: [
                      for (var i = 0; i < widget.series.length; i++)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(width: 16, height: 3, color: colors[i]),
                            const SizedBox(width: 6),
                            // A long label wraps instead of overflowing on a phone.
                            Flexible(
                              child: Text(
                                widget.series[i].label,
                                style: theme.textTheme.labelMedium,
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ],
            )
          : plot,
    );
  }

  Widget _toolButton(
    String key,
    IconData icon,
    String tooltip,
    VoidCallback onPressed,
  ) => IconButton(
    key: Key(key),
    iconSize: 18,
    visualDensity: VisualDensity.compact,
    tooltip: tooltip,
    icon: Icon(icon),
    onPressed: onPressed,
  );

  Widget _readout(
    ThemeData theme,
    List<Color> colors,
    double cursorX,
    List<(double, double)?> markers,
    double width,
  ) {
    final style = theme.textTheme.labelSmall;
    String value((double, double)? m) =>
        m == null || !m.$2.isFinite ? '–' : _fy(m.$2);
    final rows = <Widget>[
      Text(
        _fx(
          markers.firstWhere((m) => m != null, orElse: () => null)?.$1 ??
              cursorX,
        ),
        style: style?.copyWith(fontWeight: FontWeight.bold),
      ),
      for (var i = 0; i < markers.length; i++)
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(width: 8, height: 8, color: colors[i]),
            const SizedBox(width: 4),
            Text(
              widget.series[i].label.isEmpty
                  ? value(markers[i])
                  : '${widget.series[i].label}: ${value(markers[i])}',
              style: style,
            ),
          ],
        ),
    ];
    final left = _cursorPx! < width / 2;
    return Positioned(
      left: left ? _cursorPx! + 8 : null,
      right: left ? null : width - _cursorPx! + 8,
      top: 36,
      child: IgnorePointer(
        child: Container(
          key: const Key('linePlot.readout'),
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHigh.withValues(
              alpha: 0.92,
            ),
            border: Border.all(color: theme.colorScheme.outlineVariant),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: rows,
          ),
        ),
      ),
    );
  }
}

/// The sample of [s] whose x is nearest to [x] (x ascending), or null if [s] is empty.
(double, double)? _nearest(PlotSamples s, double x) {
  final n = s.x.length;
  if (n == 0) return null;
  var lo = 0, hi = n - 1;
  while (hi - lo > 1) {
    final mid = (lo + hi) >> 1;
    if (s.x[mid] < x) {
      lo = mid;
    } else {
      hi = mid;
    }
  }
  final i = (x - s.x[lo]).abs() <= (s.x[hi] - x).abs() ? lo : hi;
  return (s.x[i], s.y[i]);
}

/// Paints grid, axis labels, the polylines of [series] (broken at non-finite y) and the cursor.
/// Exposed for golden tests.
class LinePlotPainter extends CustomPainter {
  LinePlotPainter({
    required this.series,
    required this.colors,
    required this.xMin,
    required this.xMax,
    required this.yMin,
    required this.yMax,
    required this.xFormat,
    required this.yFormat,
    required this.gridColor,
    required this.labelStyle,
    required this.padding,
    this.cursorColor = const Color(0xFF808080),
    this.cursorX,
    this.markers = const [],
    this.cursorA,
    this.cursorB,
    this.cursorAColor = const Color(0xFFD62728),
    this.cursorBColor = const Color(0xFF2CA02C),
    this.marks = const [],
    this.markColor = const Color(0xFF202020),
    this.markFill = const Color(0xFFF0F0F0),
    this.xTicks = niceTicks,
    this.dashed = const [],
    this.stems = const [],
  });

  final List<PlotSamples> series;
  final List<Color> colors;
  final double xMin, xMax, yMin, yMax;
  final PlotFormatter xFormat, yFormat;
  final Color gridColor, cursorColor;
  final TextStyle labelStyle;
  final EdgeInsets padding;

  /// Cursor x in the series' x unit, null for no cursor.
  final double? cursorX;

  /// Per series the sample marked at the cursor, null for none.
  final List<(double, double)?> markers;

  /// Measurement cursors A and B (x in the series' unit), null for none.
  final double? cursorA, cursorB;
  final Color cursorAColor, cursorBColor;

  /// Notes pinned to points, drawn as a dot with a label.
  final List<PlotMark> marks;
  final Color markColor, markFill;

  /// Positions of the x grid lines.
  final PlotTicks xTicks;

  /// Per series whether it is dashed ([PlotSeries.dashed]); empty for none.
  final List<bool> dashed;

  /// Per series where its stems start ([PlotSeries.stemsFrom]); empty for none.
  final List<double?> stems;

  @override
  void paint(Canvas canvas, Size size) {
    final plot = padding.deflateRect(Offset.zero & size);
    if (plot.width <= 0 || plot.height <= 0) return;
    final sx = plot.width / (xMax - xMin);
    final sy = plot.height / (yMax - yMin);
    Offset at(double x, double y) =>
        Offset(plot.left + (x - xMin) * sx, plot.bottom - (y - yMin) * sy);

    final grid = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    for (final t in xTicks(xMin, xMax, math.max(2, plot.width ~/ 110))) {
      final px = plot.left + (t - xMin) * sx;
      canvas.drawLine(Offset(px, plot.top), Offset(px, plot.bottom), grid);
      _label(canvas, xFormat(t), Offset(px, plot.bottom + 4), 0.5, 0);
    }
    for (final t in niceTicks(yMin, yMax, math.max(2, plot.height ~/ 60))) {
      final py = plot.bottom - (t - yMin) * sy;
      canvas.drawLine(Offset(plot.left, py), Offset(plot.right, py), grid);
      _label(canvas, yFormat(t), Offset(plot.left - 6, py), 1, 0.5);
    }
    canvas.drawRect(plot, grid..style = PaintingStyle.stroke);

    canvas.save();
    canvas.clipRect(plot);
    for (var k = 0; k < series.length; k++) {
      final s = series[k];
      final n = s.x.length;
      if (n == 0) continue;
      final color = colors[k % colors.length];
      final line = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..isAntiAlias = true;
      final dot = Paint()..color = color;
      // Few samples on screen: mark each one, so single points between gaps stay visible.
      final dashes = k < dashed.length && dashed[k];
      final sparse = !dashes && n <= plot.width / 8;
      if (k < stems.length ? stems[k] : null case final base?) {
        for (var i = 0; i < n; i++) {
          if (!s.y[i].isFinite) continue;
          final top = at(s.x[i], s.y[i]);
          canvas.drawLine(at(s.x[i], base), top, line..strokeWidth = 2.5);
          // Lines of no height would hide the axis.
          if (s.y[i] != base) canvas.drawCircle(top, 2.5, dot);
        }
        continue;
      }
      final path = Path();
      var open = false;
      for (var i = 0; i < n; i++) {
        final y = s.y[i];
        if (!y.isFinite) {
          open = false;
          continue;
        }
        final p = at(s.x[i], y);
        final isolated =
            (i == 0 || !s.y[i - 1].isFinite) &&
            (i == n - 1 || !s.y[i + 1].isFinite);
        if (sparse || isolated) canvas.drawCircle(p, 2.5, dot);
        if (open) {
          path.lineTo(p.dx, p.dy);
        } else {
          path.moveTo(p.dx, p.dy);
          open = true;
        }
      }
      canvas.drawPath(dashes ? _dashed(path) : path, line);
    }
    for (final (x, label, color) in [
      (cursorA, 'A', cursorAColor),
      (cursorB, 'B', cursorBColor),
    ]) {
      if (x == null || x < xMin || x > xMax) continue;
      final px = plot.left + (x - xMin) * sx;
      final pen = Paint()
        ..color = color
        ..strokeWidth = 1.5;
      for (var y = plot.top; y < plot.bottom; y += 8) {
        canvas.drawLine(
          Offset(px, y),
          Offset(px, math.min(y + 5, plot.bottom)),
          pen,
        );
      }
      _label(
        canvas,
        label,
        Offset(px + 3, plot.top + 2),
        0,
        0,
        style: labelStyle.copyWith(color: color, fontWeight: FontWeight.bold),
      );
    }
    for (final m in marks) {
      if (!m.x.isFinite || !m.y.isFinite) continue;
      final p = at(m.x, m.y);
      canvas.drawCircle(p, 3.5, Paint()..color = markColor);
      final tp = TextPainter(
        text: TextSpan(
          text: m.text,
          style: labelStyle.copyWith(color: markColor),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 3,
        ellipsis: '…',
      )..layout(maxWidth: 220);
      // Label right of the dot, or left of it near the right edge.
      final left = p.dx + 8 + tp.width + 4 > plot.right
          ? p.dx - 8 - tp.width - 4
          : p.dx + 8;
      final box = Rect.fromLTWH(
        left,
        p.dy - tp.height - 6,
        tp.width + 8,
        tp.height + 4,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(box, const Radius.circular(3)),
        Paint()..color = markFill.withValues(alpha: 0.9),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(box, const Radius.circular(3)),
        Paint()
          ..color = markColor.withValues(alpha: 0.5)
          ..style = PaintingStyle.stroke,
      );
      tp.paint(canvas, box.topLeft + const Offset(4, 2));
      tp.dispose();
    }
    if (cursorX != null) {
      final px = plot.left + (cursorX! - xMin) * sx;
      canvas.drawLine(
        Offset(px, plot.top),
        Offset(px, plot.bottom),
        Paint()
          ..color = cursorColor
          ..strokeWidth = 1,
      );
      for (var k = 0; k < markers.length; k++) {
        final m = markers[k];
        if (m == null || !m.$2.isFinite) continue;
        canvas.drawCircle(
          at(m.$1, m.$2),
          4,
          Paint()..color = colors[k % colors.length],
        );
      }
    }
    canvas.restore();
  }

  /// [path] in dashes of 7 px with gaps of 5 px.
  static Path _dashed(Path path) {
    final out = Path();
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 12) {
        out.addPath(m.extractPath(d, d + 7), Offset.zero);
      }
    }
    return out;
  }

  void _label(
    Canvas canvas,
    String text,
    Offset at,
    double ax,
    double ay, {
    TextStyle? style,
  }) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: style ?? labelStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, at - Offset(tp.width * ax, tp.height * ay));
    tp.dispose();
  }

  @override
  bool shouldRepaint(LinePlotPainter old) =>
      !listEquals(old.series, series) ||
      !listEquals(old.colors, colors) ||
      !listEquals(old.markers, markers) ||
      old.cursorX != cursorX ||
      old.cursorA != cursorA ||
      old.cursorB != cursorB ||
      !listEquals(old.marks, marks) ||
      !listEquals(old.dashed, dashed) ||
      !listEquals(old.stems, stems) ||
      old.xMin != xMin ||
      old.xMax != xMax ||
      old.yMin != yMin ||
      old.yMax != yMax ||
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

/// Claims every trackpad pan/zoom gesture that starts on the plot, so that a scrollable
/// around it does not scroll while the plot zooms (the plot handles the events itself, see
/// `LinePlotState._onPanZoomUpdate`). Mouse and touch pointers are not affected.
class _PanZoomClaim extends OneSequenceGestureRecognizer {
  @override
  bool isPointerAllowed(PointerDownEvent event) => false;

  @override
  void addAllowedPointerPanZoom(PointerPanZoomStartEvent event) {
    startTrackingPointer(event.pointer, event.transform);
    resolve(GestureDisposition.accepted);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerPanZoomEndEvent || event is PointerCancelEvent) {
      stopTrackingPointer(event.pointer);
    }
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  String get debugDescription => 'plot pan/zoom claim';
}

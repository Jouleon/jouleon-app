// Field image: the triangles of a Rust field map coloured by value (viridis), region
// outlines, a legend with the unit, zoom/pan and a value readout under the cursor.
//
// No physics: the values, the mesh and the outlines come from Rust (`FieldMapDto`); Dart only
// maps values to colours and metres to pixels. One `drawVertices` call draws all triangles,
// so a 10 000-triangle map is one draw call per frame.
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../rust/api.dart';
import '../units.dart';
import 'colormap.dart';
import '../../l10n/l10n.dart';

/// GPU-ready geometry of a [FieldMapDto]: three vertices per triangle (positions in m,
/// relative to the centre of the bounding box, as float32), their colours, and the outline
/// segments.
class FieldMapGeometry {
  FieldMapGeometry._(
    this.positions,
    this.colors,
    this.outlines,
    this.center,
    this.width,
    this.height,
    this.norm,
    this.isoLines,
  );

  /// [isoLines]: contour lines of the map's nodal potential from Rust (flux lines or
  /// equipotentials), drawn over the triangles.
  factory FieldMapGeometry(
    FieldMapDto map,
    ColorScale scale, {
    List<IsoLineDto> isoLines = const [],
  }) {
    final xs = map.xs, ys = map.ys;
    var x0 = double.infinity, x1 = -double.infinity;
    var y0 = double.infinity, y1 = -double.infinity;
    for (var i = 0; i < xs.length; i++) {
      x0 = math.min(x0, xs[i]);
      x1 = math.max(x1, xs[i]);
      y0 = math.min(y0, ys[i]);
      y1 = math.max(y1, ys[i]);
    }
    if (xs.isEmpty) x0 = x1 = y0 = y1 = 0;
    final cx = (x0 + x1) / 2, cy = (y0 + y1) / 2;
    final tri = map.triangles;
    final nt = tri.length ~/ 3;
    final pos = Float32List(6 * nt);
    for (var k = 0; k < 3 * nt; k++) {
      final v = tri[k];
      pos[2 * k] = xs[v] - cx;
      pos[2 * k + 1] = ys[v] - cy;
    }
    final norm = ColorNormalizer(map.min, map.max, scale: scale);
    final perTri = valueColors(map.values, norm);
    final colors = Int32List(3 * nt);
    for (var t = 0; t < nt; t++) {
      colors[3 * t] = colors[3 * t + 1] = colors[3 * t + 2] = perTri[t];
    }
    final o = map.outlines;
    final lines = Float32List(o.length);
    for (var i = 0; i < o.length; i += 2) {
      lines[i] = o[i] - cx;
      lines[i + 1] = o[i + 1] - cy;
    }
    final isoCount = isoLines.fold(0, (n, l) => n + l.segments.length);
    final iso = Float32List(isoCount);
    var k = 0;
    for (final l in isoLines) {
      final sg = l.segments;
      for (var i = 0; i + 1 < sg.length; i += 2) {
        iso[k++] = sg[i] - cx;
        iso[k++] = sg[i + 1] - cy;
      }
    }
    return FieldMapGeometry._(
      pos,
      colors,
      lines,
      Offset(cx, cy),
      x1 - x0,
      y1 - y0,
      norm,
      iso,
    );
  }

  /// x, y per vertex in m relative to [center], three vertices per triangle.
  final Float32List positions;

  /// ARGB colour per vertex (the colour of its triangle).
  final Int32List colors;

  /// Outline segments (x0, y0, x1, y1) in m relative to [center].
  final Float32List outlines;

  /// Centre of the bounding box in m.
  final Offset center;

  /// Bounding box size in m.
  final double width, height;

  /// The value → colour mapping of [colors].
  final ColorNormalizer norm;

  /// Contour segments (x0, y0, x1, y1) in m relative to [center].
  final Float32List isoLines;

  late final ui.Vertices vertices = ui.Vertices.raw(
    ui.VertexMode.triangles,
    positions,
    colors: colors,
  );

  /// Index of the triangle containing the point (m, relative to [center]), or -1.
  int triangleAt(double x, double y) {
    final p = positions;
    for (var t = 0; t < p.length ~/ 6; t++) {
      final ax = p[6 * t], ay = p[6 * t + 1];
      final bx = p[6 * t + 2], by = p[6 * t + 3];
      final cx = p[6 * t + 4], cy = p[6 * t + 5];
      final d1 = (x - bx) * (ay - by) - (ax - bx) * (y - by);
      final d2 = (x - cx) * (by - cy) - (bx - cx) * (y - cy);
      final d3 = (x - ax) * (cy - ay) - (cx - ax) * (y - ay);
      final neg = d1 < 0 || d2 < 0 || d3 < 0;
      final pos = d1 > 0 || d2 > 0 || d3 > 0;
      if (!(neg && pos)) return t;
    }
    return -1;
  }
}

/// Pixels per metre and the screen offset of the map centre for a [FieldMapGeometry] fitted
/// into [size], zoomed by [zoom] and moved by [pan] (px).
({double scale, Offset origin}) fieldViewTransform(
  FieldMapGeometry g,
  Size size,
  double zoom,
  Offset pan,
) {
  final w = g.width > 0 ? g.width : 1.0, h = g.height > 0 ? g.height : 1.0;
  final fit = 0.95 * math.min(size.width / w, size.height / h);
  return (
    scale: fit * zoom,
    origin: Offset(size.width / 2, size.height / 2) + pan,
  );
}

/// Bounding box (x0, y0, x1, y1 in m, as a [Rect] of map coordinates) of the triangles of
/// [map] whose value is not zero: the conductors of a current-density or loss-density map,
/// which are zero in air. `null` if no value is zero or the box covers most of the map
/// (nothing to zoom to). Display framing only.
Rect? fieldMapSupport(FieldMapDto map) {
  final peak = math.max(map.min.abs(), map.max.abs());
  if (!(peak > 0)) return null;
  final tol = 1e-9 * peak;
  final xs = map.xs, ys = map.ys, tri = map.triangles;
  var x0 = double.infinity, x1 = -double.infinity;
  var y0 = double.infinity, y1 = -double.infinity;
  var ax0 = double.infinity, ax1 = -double.infinity;
  var ay0 = double.infinity, ay1 = -double.infinity;
  for (var t = 0; t < map.values.length && 3 * t + 2 < tri.length; t++) {
    final on = map.values[t].abs() > tol;
    for (var k = 0; k < 3; k++) {
      final v = tri[3 * t + k];
      final x = xs[v], y = ys[v];
      ax0 = math.min(ax0, x);
      ax1 = math.max(ax1, x);
      ay0 = math.min(ay0, y);
      ay1 = math.max(ay1, y);
      if (!on) continue;
      x0 = math.min(x0, x);
      x1 = math.max(x1, x);
      y0 = math.min(y0, y);
      y1 = math.max(y1, y);
    }
  }
  if (!x0.isFinite || !(ax1 > ax0) || !(ay1 > ay0)) return null;
  final most = (x1 - x0) > 0.6 * (ax1 - ax0) && (y1 - y0) > 0.6 * (ay1 - ay0);
  return most ? null : Rect.fromLTRB(x0, y0, x1, y1);
}

/// A numbered marker on the field image (a field probe), at (x, y) in m.
class FieldMapMarker {
  const FieldMapMarker({required this.x, required this.y, required this.label});

  /// Position in m (axisymmetric: r, z).
  final double x, y;

  /// Text next to the marker, e.g. `1`.
  final String label;
}

/// Interactive field image with legend. Mouse wheel / pinch zooms around the pointer, drag
/// pans, double click or `0` shows the whole map, `+`/`-` zoom. With [onPoint] a click or tap
/// reports the map point under it (m); [markers] are drawn on top.
class FieldMapView extends StatefulWidget {
  const FieldMapView({
    super.key,
    required this.map,
    this.scale = ColorScale.linear,
    this.isoLines = const [],
    this.markers = const [],
    this.onPoint,
    this.focus,
  });

  final FieldMapDto map;
  final ColorScale scale;

  /// Part of the map (m, map coordinates, e.g. [fieldMapSupport]) that a new map shows first,
  /// with a margin; `null`: the whole map. Double click or `0` shows the whole map.
  final Rect? focus;

  /// Contour lines drawn over the map (empty: none).
  final List<IsoLineDto> isoLines;

  /// Markers drawn over the map (field probes).
  final List<FieldMapMarker> markers;

  /// Called with the map point (x, y in m) of a click or tap; `null`: clicks do nothing.
  final void Function(double x, double y)? onPoint;

  @override
  State<FieldMapView> createState() => FieldMapViewState();
}

class FieldMapViewState extends State<FieldMapView> {
  late FieldMapGeometry _g = _geometry();

  FieldMapGeometry _geometry() =>
      FieldMapGeometry(widget.map, widget.scale, isoLines: widget.isoLines);
  double _zoom = 1;
  Offset _pan = Offset.zero;
  double _zoomAtStart = 1;
  Offset _panAtStart = Offset.zero;
  Offset _focalAtStart = Offset.zero;
  Offset? _hover;
  final _focus = FocusNode(debugLabel: 'FieldMapView');

  /// Current zoom factor (1 = whole map), for tests.
  double get zoom => _zoom;

  /// Current pan in logical px, for tests.
  Offset get pan => _pan;

  /// A new map: its first layout shows [FieldMapView.focus].
  bool _focusPending = true;

  @override
  void didUpdateWidget(FieldMapView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget;
    if (!identical(old.map, widget.map) ||
        old.scale != widget.scale ||
        !identical(old.isoLines, widget.isoLines)) {
      _g = _geometry();
      if (!identical(old.map, widget.map)) {
        _reset();
        _focusPending = true;
      }
    }
  }

  /// Zoom and pan that show [FieldMapView.focus] with a margin of a third of its size on each
  /// side in a view of [size]; only ever zooms in.
  void _applyFocus(Size size) {
    _focusPending = false;
    final f = widget.focus;
    if (f == null || size.isEmpty) return;
    final w = _g.width > 0 ? _g.width : 1.0,
        h = _g.height > 0 ? _g.height : 1.0;
    final fw = math.max(f.width, 1e-12) * (1 + 2 / 3);
    final fh = math.max(f.height, 1e-12) * (1 + 2 / 3);
    final base = 0.95 * math.min(size.width / w, size.height / h);
    final zoom = 0.95 * math.min(size.width / fw, size.height / fh) / base;
    if (!(zoom > 1)) return;
    _zoom = zoom.clamp(1.0, 1e4).toDouble();
    final scale = base * _zoom;
    final cx = f.center.dx - _g.center.dx, cy = f.center.dy - _g.center.dy;
    _pan = Offset(-cx * scale, cy * scale);
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _reset() {
    _zoom = 1;
    _pan = Offset.zero;
  }

  /// Zooms by [factor] keeping the map point under [focal] (px, local) in place.
  void _zoomAround(Offset focal, double factor, Size size) {
    final z = (_zoom * factor).clamp(0.2, 1e4);
    final f = z / _zoom;
    final c = Offset(size.width / 2, size.height / 2);
    // focal = c + pan + p·s  →  keep p fixed: pan' = focal − c − (focal − c − pan)·f
    _pan = focal - c - (focal - c - _pan) * f;
    _zoom = z;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final unit = displayUnit(widget.map.unit);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              final size = Size(box.maxWidth, box.maxHeight);
              if (_focusPending) _applyFocus(size);
              final tr = fieldViewTransform(_g, size, _zoom, _pan);
              String? readout;
              if (_hover != null) {
                final x = (_hover!.dx - tr.origin.dx) / tr.scale;
                final y = -(_hover!.dy - tr.origin.dy) / tr.scale;
                final t = _g.triangleAt(x, y);
                final px = formatSi(x + _g.center.dx, 'm', digits: 3);
                final py = formatSi(y + _g.center.dy, 'm', digits: 3);
                readout = t < 0
                    ? currentL10n.widgetsFieldMapReadoutPoint(px, py)
                    : currentL10n.widgetsFieldMapReadoutValue(
                        px,
                        py,
                        widget.map.symbol,
                        formatSiAny(widget.map.values[t], widget.map.unit),
                      );
              }
              return Focus(
                focusNode: _focus,
                onKeyEvent: (node, e) {
                  if (e is! KeyDownEvent && e is! KeyRepeatEvent) {
                    return KeyEventResult.ignored;
                  }
                  final c = Offset(size.width / 2, size.height / 2);
                  final k = e.logicalKey;
                  if (k == LogicalKeyboardKey.equal ||
                      k == LogicalKeyboardKey.add ||
                      k == LogicalKeyboardKey.numpadAdd) {
                    setState(() => _zoomAround(c, 1.25, size));
                  } else if (k == LogicalKeyboardKey.minus ||
                      k == LogicalKeyboardKey.numpadSubtract) {
                    setState(() => _zoomAround(c, 0.8, size));
                  } else if (k == LogicalKeyboardKey.digit0 ||
                      k == LogicalKeyboardKey.numpad0) {
                    setState(_reset);
                  } else {
                    return KeyEventResult.ignored;
                  }
                  return KeyEventResult.handled;
                },
                child: MouseRegion(
                  cursor: widget.onPoint == null
                      ? MouseCursor.defer
                      : SystemMouseCursors.precise,
                  onHover: (e) => setState(() => _hover = e.localPosition),
                  onExit: (_) => setState(() => _hover = null),
                  child: Listener(
                    onPointerDown: (_) => _focus.requestFocus(),
                    onPointerSignal: (e) {
                      if (e is PointerScrollEvent) {
                        final f = math.pow(1.0015, -e.scrollDelta.dy);
                        setState(
                          () =>
                              _zoomAround(e.localPosition, f.toDouble(), size),
                        );
                      }
                    },
                    child: GestureDetector(
                      onDoubleTap: () => setState(_reset),
                      onTapUp: widget.onPoint == null
                          ? null
                          : (d) => widget.onPoint!(
                              (d.localPosition.dx - tr.origin.dx) / tr.scale +
                                  _g.center.dx,
                              -(d.localPosition.dy - tr.origin.dy) / tr.scale +
                                  _g.center.dy,
                            ),
                      onScaleStart: (d) {
                        _zoomAtStart = _zoom;
                        _panAtStart = _pan;
                        _focalAtStart = d.localFocalPoint;
                      },
                      onScaleUpdate: (d) => setState(() {
                        _zoom = _zoomAtStart;
                        _pan = _panAtStart;
                        _zoomAround(_focalAtStart, d.scale, size);
                        _pan += d.localFocalPoint - _focalAtStart;
                      }),
                      child: Stack(
                        children: [
                          Positioned.fill(
                            // The page around the image can change and scroll
                            // without drawing the triangles again.
                            child: RepaintBoundary(
                              child: CustomPaint(
                                key: const Key('field.image'),
                                painter: FieldMapPainter(
                                  geometry: _g,
                                  scale: tr.scale,
                                  origin: tr.origin,
                                  outlineColor: theme.colorScheme.onSurface
                                      .withValues(alpha: 0.8),
                                  isoLineColor: Colors.white.withValues(
                                    alpha: 0.75,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          if (widget.markers.isNotEmpty)
                            Positioned.fill(
                              child: IgnorePointer(
                                child: CustomPaint(
                                  key: const Key('field.markers'),
                                  painter: FieldMarkerPainter(
                                    markers: widget.markers,
                                    center: _g.center,
                                    scale: tr.scale,
                                    origin: tr.origin,
                                    color: theme.colorScheme.error,
                                    textStyle:
                                        theme.textTheme.labelMedium ??
                                        const TextStyle(fontSize: 12),
                                    haloColor: theme.colorScheme.surface,
                                  ),
                                ),
                              ),
                            ),
                          if (readout != null)
                            Positioned(
                              left: 8,
                              bottom: 8,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: theme.colorScheme.surface.withValues(
                                    alpha: 0.85,
                                  ),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  child: Text(
                                    readout,
                                    key: const Key('field.readout'),
                                    style: theme.textTheme.labelSmall,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(width: 12),
        FieldLegend(norm: _g.norm, symbol: widget.map.symbol, unit: unit),
      ],
    );
  }
}

/// Paints the triangles and outlines of a [FieldMapGeometry]: map point p (m) appears at
/// `origin + (p.x, −p.y)·scale` (px).
class FieldMapPainter extends CustomPainter {
  FieldMapPainter({
    required this.geometry,
    required this.scale,
    required this.origin,
    required this.outlineColor,
    this.isoLineColor = Colors.white,
  });

  final FieldMapGeometry geometry;

  /// Colour of the contour lines.
  final Color isoLineColor;

  /// px per m.
  final double scale;

  /// Screen position of the map centre (px).
  final Offset origin;
  final Color outlineColor;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(origin.dx, origin.dy);
    canvas.scale(scale, -scale);
    // BlendMode.dst: the vertex colours alone.
    canvas.drawVertices(geometry.vertices, BlendMode.dst, Paint());
    if (geometry.outlines.isNotEmpty) {
      canvas.drawRawPoints(
        ui.PointMode.lines,
        geometry.outlines,
        Paint()
          ..color = outlineColor
          // Hairline: one device pixel at every zoom level.
          ..strokeWidth = 0,
      );
    }
    if (geometry.isoLines.isNotEmpty) {
      canvas.drawRawPoints(
        ui.PointMode.lines,
        geometry.isoLines,
        Paint()
          ..color = isoLineColor
          ..strokeWidth = 0,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(FieldMapPainter old) =>
      old.isoLineColor != isoLineColor ||
      !identical(old.geometry, geometry) ||
      old.scale != scale ||
      old.origin != origin ||
      old.outlineColor != outlineColor;
}

/// Paints [markers] (map points in m) as rings with their label: map point p appears at
/// `origin + ((p.x − center.x), −(p.y − center.y))·scale` (px), as in [FieldMapPainter].
class FieldMarkerPainter extends CustomPainter {
  FieldMarkerPainter({
    required this.markers,
    required this.center,
    required this.scale,
    required this.origin,
    required this.color,
    required this.textStyle,
    required this.haloColor,
  });

  final List<FieldMapMarker> markers;

  /// Centre of the map's bounding box in m.
  final Offset center;

  /// px per m.
  final double scale;

  /// Screen position of the map centre (px).
  final Offset origin;
  final Color color, haloColor;
  final TextStyle textStyle;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final ring = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final halo = Paint()
      ..color = haloColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4;
    for (final m in markers) {
      final p =
          origin +
          Offset((m.x - center.dx) * scale, -(m.y - center.dy) * scale);
      canvas.drawCircle(p, 6, halo);
      canvas.drawCircle(p, 6, ring);
      canvas.drawCircle(p, 1.5, Paint()..color = color);
      final tp = TextPainter(
        text: TextSpan(
          text: m.label,
          style: textStyle.copyWith(
            color: color,
            fontWeight: FontWeight.bold,
            shadows: [Shadow(color: haloColor, blurRadius: 3)],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, p + const Offset(8, -20));
      tp.dispose();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(FieldMarkerPainter old) =>
      !identical(old.markers, markers) ||
      old.center != center ||
      old.scale != scale ||
      old.origin != origin ||
      old.color != color ||
      old.haloColor != haloColor ||
      old.textStyle != textStyle;
}

/// Vertical colour bar with five value ticks in [unit].
class FieldLegend extends StatelessWidget {
  const FieldLegend({
    super.key,
    required this.norm,
    required this.symbol,
    required this.unit,
  });

  final ColorNormalizer norm;
  final String symbol;

  /// Display unit, e.g. `A/m²`.
  final String unit;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelSmall;
    return SizedBox(
      width: 120,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            currentL10n.widgetsFieldMapLegendUnit(symbol, unit),
            key: const Key('field.legend.unit'),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 18,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: viridisAnchors,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final (i, t) in const [
                        1.0,
                        0.75,
                        0.5,
                        0.25,
                        0.0,
                      ].indexed)
                        Text(
                          formatSiAny(norm.valueAt(t), unit, digits: 3),
                          key: Key('field.legend.tick.$i'),
                          style: style,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (norm.scale == ColorScale.log)
            Text(currentL10n.widgetsFieldMapLogarithmic, style: style),
        ],
      ),
    );
  }
}

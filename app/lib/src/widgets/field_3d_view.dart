// 3D view of a 2D field result: the cross-section of a planar model extruded along z, or the
// r–z half plane of an axisymmetric model revolved about the axis with a cut-away, with the
// field image on the cut faces (#308 A5).
//
// No physics and no new number: the mesh, the values per triangle and the colour scale are the
// ones of the 2D field image (`FieldMapDto`, `ColorNormalizer`). Dart only places the
// triangles in space. Drawing: orthographic projection, back faces dropped, the rest sorted
// back to front (painter's algorithm) and drawn in one `drawVertices` call. Faces that
// interpenetrate can show sorting errors; for this view of extruded and revolved
// cross-sections they are rare and do not change a value.
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../rust/api.dart';
import '../units.dart';
import 'colormap.dart';
import 'field_map_view.dart';
import '../../l10n/l10n.dart';

/// How the cross-section becomes a body.
enum Field3dKind {
  /// Planar model: the cross-section (x, y) extruded along z by a depth.
  planar,

  /// Axisymmetric model: the half plane (x = r ≥ 0, y = z) revolved about the axis x = 0.
  axisymmetric,
}

/// Angle of the revolved body in rad: 270°, so the 90° cut-away shows the field on two cut
/// faces.
const double field3dSweep = 1.5 * math.pi;

/// Largest number of wall triangles of a body (keeps a frame below a few ms).
const int field3dMaxWallTriangles = 40000;

/// Triangles of a body in space: three vertices per triangle (m, the centre of the map's
/// bounding box at the origin), an outward normal and a colour per triangle.
class Field3dBody {
  Field3dBody._(
    this.xyz,
    this.normals,
    this.colors,
    this.shaded,
    this.radius,
    this.norm,
    this.hidden,
  );

  /// Builds the body of [map] with the colours of [scale].
  ///
  /// [depth]: extrusion length in m (planar; > 0). [hideOuter]: leave out the regions that
  /// reach the outer boundary of the map (air box, surrounding dielectric), so the bodies inside
  /// stand free; ignored when every region reaches it. [outlineColor]: colour of the region
  /// borders drawn on the faces (ARGB).
  factory Field3dBody(
    FieldMapDto map,
    ColorScale scale, {
    required Field3dKind kind,
    double depth = 1,
    bool hideOuter = false,
    int outlineColor = 0xE6FFFFFF,
  }) {
    final xs = map.xs, ys = map.ys, tri = map.triangles;
    final nt = tri.length ~/ 3;
    final axi = kind == Field3dKind.axisymmetric;
    var x0 = double.infinity, x1 = -double.infinity;
    var y0 = double.infinity, y1 = -double.infinity;
    for (var i = 0; i < xs.length; i++) {
      x0 = math.min(x0, xs[i]);
      x1 = math.max(x1, xs[i]);
      y0 = math.min(y0, ys[i]);
      y1 = math.max(y1, ys[i]);
    }
    if (xs.isEmpty) x0 = x1 = y0 = y1 = 0;
    // Planar: centre of the bounding box; axisymmetric: the axis stays at x = 0.
    final cx = axi ? 0.0 : (x0 + x1) / 2, cy = (y0 + y1) / 2;
    final size = math.max(x1 - x0, y1 - y0);
    final norm = ColorNormalizer(map.min, map.max, scale: scale);
    final color = valueColors(map.values, norm);

    // Edges: key = lower vertex index · n + higher; value = first triangle, then -2 once a
    // second triangle shares it.
    final nv = xs.length;
    final owner = <int, int>{};
    final second = <int, int>{};
    for (var t = 0; t < nt; t++) {
      for (var k = 0; k < 3; k++) {
        final a = tri[3 * t + k], b = tri[3 * t + (k + 1) % 3];
        final key = a < b ? a * nv + b : b * nv + a;
        if (owner.containsKey(key)) {
          second[key] = t;
        } else {
          owner[key] = t;
        }
      }
    }
    bool onAxis(int a, int b) => axi && xs[a] == 0 && xs[b] == 0;

    // Regions that reach the outer boundary (edges of one triangle, not on the axis).
    final hidden = <int>{};
    if (hideOuter) {
      for (final e in owner.entries) {
        if (second.containsKey(e.key)) continue;
        final a = e.key ~/ nv, b = e.key % nv;
        if (!onAxis(a, b)) hidden.add(map.regions[e.value]);
      }
      final all = {for (var t = 0; t < nt; t++) map.regions[t]};
      if (hidden.length >= all.length) hidden.clear();
    }
    bool kept(int t) => !hidden.contains(map.regions[t]);

    // Open edges (walls) and region borders (outlines) of the kept triangles. Each open edge
    // is stored as (a, b, owner triangle).
    final open = <(int, int, int)>[];
    final borders = <(int, int, int)>[];
    for (final e in owner.entries) {
      final a = e.key ~/ nv, b = e.key % nv;
      final t0 = e.value, t1 = second[e.key];
      final k0 = kept(t0), k1 = t1 != null && kept(t1);
      if (k0 && !k1) {
        open.add((a, b, t0));
      } else if (!k0 && k1) {
        open.add((a, b, t1));
      } else if (k0 && k1 && map.regions[t0] != map.regions[t1]) {
        borders.add((a, b, t0));
      }
      if (k0 && !k1 || !k0 && k1) borders.add((a, b, k0 ? t0 : t1!));
    }

    final out = _Builder();
    // In-plane outward normal of edge (a, b) of triangle t (away from its third vertex).
    (double, double) edgeNormal(int a, int b, int t) {
      final ex = xs[b] - xs[a], ey = ys[b] - ys[a];
      final l = math.sqrt(ex * ex + ey * ey);
      var nx = ey / l, ny = -ex / l;
      var c = 0;
      for (var k = 0; k < 3; k++) {
        final v = tri[3 * t + k];
        if (v != a && v != b) c = v;
      }
      if ((xs[c] - xs[a]) * nx + (ys[c] - ys[a]) * ny > 0) {
        nx = -nx;
        ny = -ny;
      }
      return (nx, ny);
    }

    final ribbon = 0.004 * size;
    if (!axi) {
      final h = depth / 2;
      // Faces: the field image at z = ±h.
      for (final z in [h, -h]) {
        final nz = z > 0 ? 1.0 : -1.0;
        for (var t = 0; t < nt; t++) {
          if (!kept(t)) continue;
          final p = [
            for (var k = 0; k < 3; k++) ...[
              xs[tri[3 * t + k]] - cx,
              ys[tri[3 * t + k]] - cy,
              z,
            ],
          ];
          out.add(p, 0, 0, nz, color[t], false);
        }
        // Region borders as thin ribbons just above the face.
        for (final (a, b, _) in borders) {
          out.ribbon(
            xs[a] - cx,
            ys[a] - cy,
            xs[b] - cx,
            ys[b] - cy,
            (x, y) => (x, y, z + nz * 1e-4 * size),
            ribbon,
            (0, 0, nz),
            outlineColor,
          );
        }
      }
      // Walls along the open edges, split along z so the depth sort stays local.
      const pieces = 6;
      for (final (a, b, t) in open) {
        final (nx, ny) = edgeNormal(a, b, t);
        final ax = xs[a] - cx, ay = ys[a] - cy;
        final bx = xs[b] - cx, by = ys[b] - cy;
        for (var i = 0; i < pieces; i++) {
          final za = -h + depth * i / pieces,
              zb = -h + depth * (i + 1) / pieces;
          out.quad(
            [ax, ay, za],
            [bx, by, za],
            [bx, by, zb],
            [ax, ay, zb],
            nx,
            ny,
            0,
            color[t],
          );
        }
      }
    } else {
      // Point (r, z) at angle φ: (r·cos φ, z, −r·sin φ), so the cut-away φ ∈ (270°, 360°)
      // faces the starting camera (front right).
      (double, double, double) at(double r, double z, double phi) =>
          (r * math.cos(phi), z - cy, -r * math.sin(phi));
      // Cut faces at φ = 0 (outward normal −φ̂(0)) and φ = sweep (+φ̂(sweep)), with
      // φ̂ = (−sin φ, 0, −cos φ).
      for (final (phi, sign) in [(0.0, -1.0), (field3dSweep, 1.0)]) {
        final nx = -math.sin(phi) * sign, nz = -math.cos(phi) * sign;
        for (var t = 0; t < nt; t++) {
          if (!kept(t)) continue;
          final p = <double>[];
          for (var k = 0; k < 3; k++) {
            final v = tri[3 * t + k];
            final (x, y, z) = at(xs[v], ys[v], phi);
            p.addAll([x, y, z]);
          }
          out.add(p, nx, 0, nz, color[t], false);
        }
        for (final (a, b, _) in borders) {
          out.ribbon(
            xs[a],
            ys[a],
            xs[b],
            ys[b],
            (r, z) {
              final (x, y, w) = at(r, z, phi);
              final o = 1e-4 * size;
              return (x + nx * o, y, w + nz * o);
            },
            ribbon,
            (nx, 0, nz),
            outlineColor,
          );
        }
      }
      // Surfaces of revolution of the open edges (edges on the axis revolve to nothing).
      final walls = open.where((e) => !onAxis(e.$1, e.$2)).toList();
      final steps = walls.isEmpty
          ? 1
          : (field3dMaxWallTriangles / (2 * walls.length)).floor().clamp(6, 48);
      for (final (a, b, t) in walls) {
        final (nr, nzz) = edgeNormal(a, b, t);
        for (var i = 0; i < steps; i++) {
          final p0 = field3dSweep * i / steps,
              p1 = field3dSweep * (i + 1) / steps;
          final pm = (p0 + p1) / 2;
          final (ax0, ay0, az0) = at(xs[a], ys[a], p0);
          final (bx0, by0, bz0) = at(xs[b], ys[b], p0);
          final (bx1, by1, bz1) = at(xs[b], ys[b], p1);
          final (ax1, ay1, az1) = at(xs[a], ys[a], p1);
          out.quad(
            [ax0, ay0, az0],
            [bx0, by0, bz0],
            [bx1, by1, bz1],
            [ax1, ay1, az1],
            nr * math.cos(pm),
            nzz,
            -nr * math.sin(pm),
            color[t],
          );
        }
      }
    }
    var r2 = 0.0;
    final p = out.xyz;
    for (var i = 0; i < p.length; i += 3) {
      r2 = math.max(
        r2,
        p[i] * p[i] + p[i + 1] * p[i + 1] + p[i + 2] * p[i + 2],
      );
    }
    return Field3dBody._(
      Float64List.fromList(out.xyz),
      Float32List.fromList(out.normals),
      Int32List.fromList(out.colors),
      out.shaded,
      math.sqrt(r2),
      norm,
      hidden,
    );
  }

  /// x, y, z (m) of the three vertices of each triangle.
  final Float64List xyz;

  /// Outward unit normal per triangle (x, y, z).
  final Float32List normals;

  /// ARGB colour per triangle (the field colour of the face, or the outline colour).
  final Int32List colors;

  /// Per triangle: `true` for a wall (shaded by its angle to the light), `false` for a face
  /// of the field image (drawn in its legend colour).
  final List<bool> shaded;

  /// Radius of the bounding sphere around the origin in m.
  final double radius;

  /// The value → colour mapping of the field colours.
  final ColorNormalizer norm;

  /// Region ids left out by `hideOuter`.
  final Set<int> hidden;

  /// Number of triangles.
  int get triangleCount => colors.length;

  /// The visible triangles seen from camera angles [yaw] (about the vertical axis) and [pitch]
  /// (about the horizontal screen axis), both in rad, scaled by [scale] (px per m) around
  /// [origin] (px), sorted back to front.
  Field3dFrame frame(double yaw, double pitch, double scale, Offset origin) {
    final cy = math.cos(yaw), sy = math.sin(yaw);
    final cp = math.cos(pitch), sp = math.sin(pitch);
    // View coordinates: u right, v up, w towards the viewer. Positive yaw turns the front to
    // the right, positive pitch looks from above.
    final n = triangleCount;
    final u = Float64List(3 * n), v = Float64List(3 * n);
    final depth = Float64List(n);
    final visible = <int>[];
    for (var t = 0; t < n; t++) {
      final nx = normals[3 * t],
          ny = normals[3 * t + 1],
          nz = normals[3 * t + 2];
      final nw = sp * ny + cp * (-sy * nx + cy * nz);
      if (nw <= 1e-9) continue;
      var w = 0.0;
      for (var k = 0; k < 3; k++) {
        final i = 9 * t + 3 * k;
        final x = xyz[i], y = xyz[i + 1], z = xyz[i + 2];
        final x1 = cy * x + sy * z, z1 = -sy * x + cy * z;
        u[3 * t + k] = x1;
        v[3 * t + k] = cp * y - sp * z1;
        w += sp * y + cp * z1;
      }
      depth[t] = w;
      visible.add(t);
    }
    visible.sort((a, b) => depth[a].compareTo(depth[b]));
    final pos = Float32List(6 * visible.length);
    final col = Int32List(3 * visible.length);
    // Light from the upper left, in view coordinates.
    const lu = -0.35, lv = 0.5, lw = 0.79;
    for (var j = 0; j < visible.length; j++) {
      final t = visible[j];
      for (var k = 0; k < 3; k++) {
        pos[6 * j + 2 * k] = origin.dx + scale * u[3 * t + k];
        pos[6 * j + 2 * k + 1] = origin.dy - scale * v[3 * t + k];
      }
      var c = colors[t];
      if (shaded[t]) {
        final nx = normals[3 * t],
            ny = normals[3 * t + 1],
            nz = normals[3 * t + 2];
        final nu = cy * nx + sy * nz, z1 = -sy * nx + cy * nz;
        final nv = cp * ny - sp * z1, nw = sp * ny + cp * z1;
        final f = 0.45 + 0.55 * math.max(0.0, nu * lu + nv * lv + nw * lw);
        c = _shade(c, f);
      }
      col[3 * j] = col[3 * j + 1] = col[3 * j + 2] = c;
    }
    return Field3dFrame(pos, col, visible.length);
  }

  static int _shade(int argb, double f) {
    int ch(int s) => ((argb >> s & 0xFF) * f).round().clamp(0, 255);
    return (argb & 0xFF000000) | ch(16) << 16 | ch(8) << 8 | ch(0);
  }
}

/// One projected frame: screen positions (px) and colours of the visible triangles, back to
/// front.
class Field3dFrame {
  Field3dFrame(this.positions, this.colors, this.triangles);

  final Float32List positions;
  final Int32List colors;

  /// Number of visible triangles.
  final int triangles;

  late final ui.Vertices vertices = ui.Vertices.raw(
    ui.VertexMode.triangles,
    positions,
    colors: colors,
  );
}

class _Builder {
  final xyz = <double>[];
  final normals = <double>[];
  final colors = <int>[];
  final shaded = <bool>[];

  void add(List<double> p, double nx, double ny, double nz, int c, bool s) {
    xyz.addAll(p);
    normals.addAll([nx, ny, nz]);
    colors.add(c);
    shaded.add(s);
  }

  /// Wall quad p0 p1 p2 p3 with outward normal (nx, ny, nz).
  void quad(
    List<double> p0,
    List<double> p1,
    List<double> p2,
    List<double> p3,
    double nx,
    double ny,
    double nz,
    int c,
  ) {
    final l = math.sqrt(nx * nx + ny * ny + nz * nz);
    add([...p0, ...p1, ...p2], nx / l, ny / l, nz / l, c, true);
    add([...p0, ...p2, ...p3], nx / l, ny / l, nz / l, c, true);
  }

  /// A ribbon of width [w] (m) along the segment (x0, y0)–(x1, y1) of the cross-section,
  /// placed in space by [place].
  void ribbon(
    double x0,
    double y0,
    double x1,
    double y1,
    (double, double, double) Function(double, double) place,
    double w,
    (double, double, double) n,
    int c,
  ) {
    final ex = x1 - x0, ey = y1 - y0;
    final l = math.sqrt(ex * ex + ey * ey);
    if (l == 0) return;
    final ox = -ey / l * w / 2, oy = ex / l * w / 2;
    List<double> p(double x, double y) {
      final (a, b, d) = place(x, y);
      return [a, b, d];
    }

    final a0 = p(x0 - ox, y0 - oy), a1 = p(x1 - ox, y1 - oy);
    final b1 = p(x1 + ox, y1 + oy), b0 = p(x0 + ox, y0 + oy);
    add([...a0, ...a1, ...b1], n.$1, n.$2, n.$3, c, false);
    add([...a0, ...b1, ...b0], n.$1, n.$2, n.$3, c, false);
  }
}

/// Starting camera: from the front, a little from the right and from above (rad).
const double field3dYaw = -0.6, field3dPitch = 0.45;

/// Interactive 3D view of a field map with the legend of the 2D image. Drag rotates, mouse
/// wheel / pinch zooms, double click or `0` returns to the starting view, arrow keys rotate,
/// `+`/`-` zoom.
class Field3dView extends StatefulWidget {
  const Field3dView({
    super.key,
    required this.map,
    required this.kind,
    this.scale = ColorScale.linear,
    this.depth = 1,
    this.hideOuter = false,
  });

  final FieldMapDto map;
  final Field3dKind kind;
  final ColorScale scale;

  /// Extrusion length of a planar model in m.
  final double depth;

  /// Leave out the regions that reach the outer boundary.
  final bool hideOuter;

  @override
  State<Field3dView> createState() => Field3dViewState();
}

class Field3dViewState extends State<Field3dView> {
  Field3dBody? _body;
  int? _outline;
  double _yaw = field3dYaw, _pitch = field3dPitch, _zoom = 1;
  double _zoomAtStart = 1;
  final _focus = FocusNode(debugLabel: 'Field3dView');

  /// Camera yaw in rad, for tests.
  double get yaw => _yaw;

  /// Camera pitch in rad, for tests.
  double get pitch => _pitch;

  /// Zoom factor (1 = whole body), for tests.
  double get zoom => _zoom;

  /// The body drawn, for tests.
  Field3dBody? get body => _body;

  Field3dBody _bodyFor(int outline) => Field3dBody(
    widget.map,
    widget.scale,
    kind: widget.kind,
    depth: widget.depth,
    hideOuter: widget.hideOuter,
    outlineColor: outline,
  );

  @override
  void didUpdateWidget(Field3dView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget;
    if (!identical(old.map, widget.map) ||
        old.scale != widget.scale ||
        old.kind != widget.kind ||
        old.depth != widget.depth ||
        old.hideOuter != widget.hideOuter) {
      _body = null;
      if (!identical(old.map, widget.map)) _reset();
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _reset() {
    _yaw = field3dYaw;
    _pitch = field3dPitch;
    _zoom = 1;
  }

  void _rotate(double dYaw, double dPitch) {
    _yaw += dYaw;
    _pitch = (_pitch + dPitch).clamp(-math.pi / 2, math.pi / 2);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final outline = theme.colorScheme.onSurface
        .withValues(alpha: 0.8)
        .toARGB32();
    if (_body == null || _outline != outline) {
      _body = _bodyFor(outline);
      _outline = outline;
    }
    final body = _body!;
    final unit = displayUnit(widget.map.unit);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              final size = Size(box.maxWidth, box.maxHeight);
              final r = body.radius > 0 ? body.radius : 1.0;
              final scale =
                  0.95 * math.min(size.width, size.height) / (2 * r) * _zoom;
              final origin = Offset(size.width / 2, size.height / 2);
              return Focus(
                focusNode: _focus,
                onKeyEvent: (node, e) {
                  if (e is! KeyDownEvent && e is! KeyRepeatEvent) {
                    return KeyEventResult.ignored;
                  }
                  final k = e.logicalKey;
                  const step = 0.1;
                  void Function()? action = switch (k) {
                    LogicalKeyboardKey.arrowLeft => () => _rotate(-step, 0),
                    LogicalKeyboardKey.arrowRight => () => _rotate(step, 0),
                    LogicalKeyboardKey.arrowUp => () => _rotate(0, step),
                    LogicalKeyboardKey.arrowDown => () => _rotate(0, -step),
                    LogicalKeyboardKey.equal ||
                    LogicalKeyboardKey.add ||
                    LogicalKeyboardKey.numpadAdd =>
                      () => _zoom = (_zoom * 1.25).clamp(0.2, 50),
                    LogicalKeyboardKey.minus ||
                    LogicalKeyboardKey.numpadSubtract =>
                      () => _zoom = (_zoom * 0.8).clamp(0.2, 50),
                    LogicalKeyboardKey.digit0 ||
                    LogicalKeyboardKey.numpad0 => _reset,
                    _ => null,
                  };
                  if (action == null) return KeyEventResult.ignored;
                  setState(action);
                  return KeyEventResult.handled;
                },
                child: Listener(
                  onPointerDown: (_) => _focus.requestFocus(),
                  onPointerSignal: (e) {
                    if (e is PointerScrollEvent) {
                      final f = math.pow(1.0015, -e.scrollDelta.dy).toDouble();
                      setState(() => _zoom = (_zoom * f).clamp(0.2, 50));
                    }
                  },
                  child: GestureDetector(
                    onDoubleTap: () => setState(_reset),
                    onScaleStart: (_) => _zoomAtStart = _zoom,
                    onScaleUpdate: (d) => setState(() {
                      if (d.pointerCount > 1) {
                        _zoom = (_zoomAtStart * d.scale).clamp(0.2, 50);
                      } else {
                        _rotate(
                          d.focalPointDelta.dx * 0.01,
                          d.focalPointDelta.dy * 0.01,
                        );
                      }
                    }),
                    // The page around the body can change and scroll without sorting
                    // the triangles again.
                    child: RepaintBoundary(
                      child: CustomPaint(
                        key: const Key('field.view3d.image'),
                        size: size,
                        painter: Field3dPainter(
                          body: body,
                          yaw: _yaw,
                          pitch: _pitch,
                          scale: scale,
                          origin: origin,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(width: 12),
        FieldLegend(norm: body.norm, symbol: widget.map.symbol, unit: unit),
      ],
    );
  }
}

/// Paints one [Field3dFrame] of a [Field3dBody].
class Field3dPainter extends CustomPainter {
  Field3dPainter({
    required this.body,
    required this.yaw,
    required this.pitch,
    required this.scale,
    required this.origin,
  });

  final Field3dBody body;

  /// Camera angles in rad.
  final double yaw, pitch;

  /// px per m.
  final double scale;

  /// Screen position of the body centre (px).
  final Offset origin;

  @override
  void paint(Canvas canvas, Size size) {
    final f = body.frame(yaw, pitch, scale, origin);
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    // BlendMode.dst: the vertex colours alone.
    canvas.drawVertices(f.vertices, BlendMode.dst, Paint());
    canvas.restore();
  }

  @override
  bool shouldRepaint(Field3dPainter old) =>
      !identical(old.body, body) ||
      old.yaw != yaw ||
      old.pitch != pitch ||
      old.scale != scale ||
      old.origin != origin;
}

/// The field image with a 2D/3D switch: the 2D image of [FieldMapView] or the body of
/// [Field3dView]. [kind] and [depth] describe the model (planar depth in m).
class FieldMapPanel extends StatefulWidget {
  const FieldMapPanel({
    super.key,
    required this.map,
    required this.kind,
    this.scale = ColorScale.linear,
    this.isoLines = const [],
    this.depth,
    this.keyPrefix = 'field',
    this.markers = const [],
    this.onPoint,
    this.focus,
  });

  final FieldMapDto map;
  final Field3dKind kind;

  /// Part of the map the 2D image shows first ([FieldMapView.focus]).
  final Rect? focus;
  final ColorScale scale;

  /// Contour lines of the 2D image.
  final List<IsoLineDto> isoLines;

  /// Length of a planar model in m (`null`: a per-length result; the view then extrudes by the
  /// size of the cross-section).
  final double? depth;

  /// Prefix of the widget keys (`<prefix>.view`, `<prefix>.view3d`, `<prefix>.dim`, …).
  final String keyPrefix;

  /// Markers of the 2D image (field probes).
  final List<FieldMapMarker> markers;

  /// Click or tap on the 2D image at a map point (x, y in m); `null`: none.
  final void Function(double x, double y)? onPoint;

  @override
  State<FieldMapPanel> createState() => _FieldMapPanelState();
}

class _FieldMapPanelState extends State<FieldMapPanel> {
  bool _threeD = false;
  bool _hideOuter = false;

  /// Shown extrusion length (m) and whether it differs from the model length.
  ({double shown, bool shortened}) _depth() {
    final m = widget.map;
    var w = 0.0;
    if (m.xs.isNotEmpty) {
      var x0 = double.infinity, x1 = -double.infinity;
      var y0 = double.infinity, y1 = -double.infinity;
      for (var i = 0; i < m.xs.length; i++) {
        x0 = math.min(x0, m.xs[i]);
        x1 = math.max(x1, m.xs[i]);
        y0 = math.min(y0, m.ys[i]);
        y1 = math.max(y1, m.ys[i]);
      }
      w = math.max(x1 - x0, y1 - y0);
    }
    if (w <= 0) w = 1;
    final d = widget.depth;
    if (d == null || !(d > 0)) return (shown: w, shortened: false);
    final shown = d.clamp(0.05 * w, 3 * w).toDouble();
    return (shown: shown, shortened: shown != d);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final p = widget.keyPrefix;
    final axi = widget.kind == Field3dKind.axisymmetric;
    final depth = _depth();
    final String caption;
    if (axi) {
      caption = l.widgetsField3dAxisymmetricInfo;
    } else if (widget.depth == null) {
      caption = l.widgetsField3dPerLengthInfo(formatSi(depth.shown, 'm'));
    } else if (depth.shortened) {
      caption = l.widgetsField3dShortenedInfo(
        formatSi(widget.depth!, 'm'),
        formatSi(depth.shown, 'm'),
      );
    } else {
      caption = l.widgetsField3dPlanarInfo(formatSi(depth.shown, 'm'));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SegmentedButton<bool>(
              key: Key('$p.dim'),
              segments: [
                ButtonSegment(
                  value: false,
                  label: Text(l.widgetsField3dMode2d, key: Key('$p.dim.2d')),
                ),
                ButtonSegment(
                  value: true,
                  label: Text(l.widgetsField3dMode3d, key: Key('$p.dim.3d')),
                ),
              ],
              selected: {_threeD},
              onSelectionChanged: (v) => setState(() => _threeD = v.single),
            ),
            if (_threeD) ...[
              FilterChip(
                key: Key('$p.hideOuter'),
                label: Text(l.widgetsField3dHideOuter),
                selected: _hideOuter,
                onSelected: (v) => setState(() => _hideOuter = v),
              ),
              Text(
                caption,
                key: Key('$p.view3d.info'),
                style: theme.textTheme.bodySmall,
              ),
            ],
          ],
        ),
        const SizedBox(height: 8),
        Expanded(
          child: _threeD
              ? Field3dView(
                  key: Key('$p.view3d'),
                  map: widget.map,
                  kind: widget.kind,
                  scale: widget.scale,
                  depth: depth.shown,
                  hideOuter: _hideOuter,
                )
              : FieldMapView(
                  key: Key('$p.view'),
                  map: widget.map,
                  scale: widget.scale,
                  isoLines: widget.isoLines,
                  markers: widget.markers,
                  onPoint: widget.onPoint,
                  focus: widget.focus,
                ),
        ),
        if (_threeD)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(l.widgetsField3dHint, style: theme.textTheme.bodySmall),
          ),
      ],
    );
  }
}

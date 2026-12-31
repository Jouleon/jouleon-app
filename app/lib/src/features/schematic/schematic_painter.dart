// Drawing of the schematic: grid, wires, junction dots, symbols, pins, selection, diagnostics,
// the symbol about to be placed, the wire in progress and the rubber band.
//
// Symbol bodies are drawn in the symbol's own frame (rotation 0, pins on the vertical axis)
// with the canvas transform translate(position) · rotate(rotation) · scale(mirror ? −1 : 1, 1),
// which is the order of `jouleon_io::schematic::transform`; the pins themselves are drawn at the
// positions Rust returns (`SchematicApi.pins`). Drawing only, no physics.
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show PointMode;

import 'package:material_ui/material_ui.dart';

import '../../rust/schematic.dart';
import 'schematic_api.dart';
import 'schematic_controller.dart';
import 'schematic_model.dart';
import 'schematic_texts.dart';

/// Colours of the drawing, from the theme.
class SchematicColors {
  const SchematicColors({
    required this.background,
    required this.grid,
    required this.wire,
    required this.symbol,
    required this.selected,
    required this.error,
    required this.warning,
    required this.text,
    required this.net,
  });

  factory SchematicColors.of(ColorScheme c) => SchematicColors(
    background: c.surface,
    grid: c.outlineVariant,
    // Neutral wires, so that the selection in the theme's primary colour stands out.
    wire: c.onSurfaceVariant,
    symbol: c.onSurface,
    selected: c.primary,
    error: c.error,
    warning: Colors.orange.shade700,
    text: c.onSurfaceVariant,
    net: c.secondary,
  );

  final Color background, grid, wire, symbol, selected, error, warning, text;

  /// Halo of the highlighted net.
  final Color net;
}

/// View of the canvas: [origin] is the screen position (logical px) of grid point (0, 0),
/// [scale] the logical pixels per grid unit.
class SchematicView {
  const SchematicView({this.origin = const Offset(60, 60), this.scale = 20});

  final Offset origin;
  final double scale;

  Offset toScreen(num x, num y) =>
      Offset(origin.dx + x * scale, origin.dy + y * scale);

  /// Grid coordinates (fractional) of screen point [p].
  (double, double) toGrid(Offset p) =>
      ((p.dx - origin.dx) / scale, (p.dy - origin.dy) / scale);

  /// Nearest grid point of screen point [p].
  GridPointDto snap(Offset p) {
    final (x, y) = toGrid(p);
    return gp(x.round(), y.round());
  }
}

class SchematicPainter extends CustomPainter {
  SchematicPainter({
    required this.state,
    required this.api,
    required this.view,
    required this.colors,
    this.dragDelta,
    this.rubberBand,
    this.readOnly = false,
    this.labels = true,
    this.grid = true,
  });

  final SchematicState state;
  final SchematicApi api;
  final SchematicView view;
  final SchematicColors colors;

  /// Grid offset of the selection while it is dragged.
  final GridPointDto? dragDelta;

  /// Rubber band in screen coordinates.
  final Rect? rubberBand;
  final bool readOnly;

  /// Draw the symbol names and net labels (off in small previews).
  final bool labels;

  /// Draw the grid dots (off for a palette icon).
  final bool grid;

  double get s => view.scale;

  /// Size factor of the marks drawn in screen px (wire width, dots, pin squares): 1 at the
  /// editor's scales, smaller in a zoomed-out picture (a template preview), where full-size
  /// dots and pins would cover the small symbols.
  double get _mark => (s / 16).clamp(0.35, 1.0);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = colors.background);
    if (grid) _grid(canvas, size);
    final d = state.doc;
    final sel = state.selection;
    final delta = dragDelta ?? gp(0, 0);

    // Highlighted net (click on a wire): a halo under its wires, pins and junctions.
    if (state.highlightNet != null) {
      final halo = colors.net.withValues(alpha: 0.35);
      for (var i = 0; i < d.wires.length; i++) {
        if (!state.wireHighlighted(i)) continue;
        final w = sel.wires.contains(i) ? d.wires[i].moved(delta) : d.wires[i];
        _polyline(canvas, w.points, halo, 8);
      }
      for (var i = 0; i < d.symbols.length; i++) {
        final sym = sel.symbols.contains(i)
            ? d.symbols[i].moved(delta)
            : d.symbols[i];
        final pins = api.pins(sym);
        for (var k = 0; k < pins.length; k++) {
          if (!state.pinHighlighted(i, k)) continue;
          canvas.drawCircle(
            view.toScreen(pins[k].x, pins[k].y),
            6,
            Paint()..color = halo,
          );
        }
      }
      for (var i = 0; i < d.junctions.length; i++) {
        if (!state.junctionHighlighted(i)) continue;
        var p = d.junctions[i];
        if (sel.junctions.contains(i)) p = p + delta;
        canvas.drawCircle(view.toScreen(p.x, p.y), 8, Paint()..color = halo);
      }
    }

    // Missing connections while the user draws are marked quietly below, not in red.
    final shown = state.shownDiagnostics;
    final wireErr = {
      for (final x in shown)
        if (x.wire != null) x.wire!: x.severity,
    };
    for (var i = 0; i < d.wires.length; i++) {
      final w = sel.wires.contains(i) ? d.wires[i].moved(delta) : d.wires[i];
      final c = sel.wires.contains(i)
          ? colors.selected
          : switch (wireErr[i]) {
              SchematicSeverity.error => colors.error,
              SchematicSeverity.warning => colors.warning,
              null => colors.wire,
            };
      _polyline(canvas, w.points, c, (sel.wires.contains(i) ? 3 : 2) * _mark);
    }
    for (final p in _dots(d)) {
      canvas.drawCircle(
        view.toScreen(p.x, p.y),
        4 * _mark,
        Paint()..color = colors.wire,
      );
    }
    for (var i = 0; i < d.junctions.length; i++) {
      var p = d.junctions[i];
      if (sel.junctions.contains(i)) p = p + delta;
      canvas.drawCircle(
        view.toScreen(p.x, p.y),
        4.5 * _mark,
        Paint()
          ..color = sel.junctions.contains(i) ? colors.selected : colors.wire,
      );
    }

    for (var i = 0; i < d.symbols.length; i++) {
      final selected = sel.symbols.contains(i);
      final sym = selected ? d.symbols[i].moved(delta) : d.symbols[i];
      final diags = state.diagnosticsAt(i).toList();
      final severity = diags.any((x) => x.severity == SchematicSeverity.error)
          ? SchematicSeverity.error
          : diags.isEmpty
          ? null
          : SchematicSeverity.warning;
      final color = selected ? colors.selected : colors.symbol;
      _symbol(canvas, sym, color, 1);
      if (severity != null || selected) {
        final b = _box(sym);
        final c = selected
            ? colors.selected
            : severity == SchematicSeverity.error
            ? colors.error
            : colors.warning;
        final paint = Paint()
          ..color = c
          ..style = PaintingStyle.stroke
          ..strokeWidth = selected ? 2.5 : 2;
        final box = RRect.fromRectAndRadius(b, const Radius.circular(4));
        // A selected symbol gets a tinted box: well visible, the symbol stays readable.
        if (selected) {
          canvas.drawRRect(box, Paint()..color = c.withValues(alpha: 0.12));
        }
        canvas.drawRRect(box, paint);
        if (severity != null) {
          canvas.drawCircle(b.topRight, 6, Paint()..color = c);
          _text(canvas, '!', b.topRight - const Offset(2, 7), Colors.white, 11);
        }
      }
    }

    // Missing connections while drawing: a small neutral ring at the open pin or wire end.
    for (final x in state.diagnostics) {
      final at = x.at;
      if (at == null || !state.isQuiet(x)) continue;
      canvas.drawCircle(
        view.toScreen(at.x, at.y),
        4 * _mark,
        Paint()
          ..color = colors.text
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
    }

    // Diagnostic markers that are not at a symbol (e.g. open wire ends).
    for (final x in shown) {
      final at = x.at;
      if (at == null || x.symbol != null) continue;
      canvas.drawCircle(
        view.toScreen(at.x, at.y),
        6,
        Paint()
          ..color = x.severity == SchematicSeverity.error
              ? colors.error
              : colors.warning
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }

    if (!readOnly) _overlay(canvas);
  }

  void _overlay(Canvas canvas) {
    final cur = state.cursor;
    if (state.tool == SchematicTool.place &&
        state.placeKind != null &&
        cur != null) {
      final ghost = SchematicSymbolDto(
        name: '',
        kind: state.placeKind!,
        x: cur.x,
        y: cur.y,
        rotation: state.ghostRotation,
        mirror: state.ghostMirror,
        params: const [],
        net: state.placeKind == SchematicSymbolKind.netLabel ? 'net' : '',
        pwlT: Float64List(0),
        pwlV: Float64List(0),
        permeability: const [],
        part_: '',
      );
      _symbol(canvas, ghost, colors.selected.withValues(alpha: 0.6), 1);
    }
    final draft = state.wireDraft;
    if (draft.isNotEmpty) {
      _polyline(canvas, draft, colors.selected, 2);
      if (cur != null) {
        _polyline(
          canvas,
          orthogonalRoute(draft.last, cur),
          colors.selected.withValues(alpha: 0.5),
          1.5,
        );
      }
    }
    if ((state.tool == SchematicTool.wire ||
            state.tool == SchematicTool.junction) &&
        cur != null) {
      final c = view.toScreen(cur.x, cur.y);
      final p = Paint()
        ..color = colors.selected
        ..strokeWidth = 1;
      canvas.drawLine(c - const Offset(6, 0), c + const Offset(6, 0), p);
      canvas.drawLine(c - const Offset(0, 6), c + const Offset(0, 6), p);
    }
    final rb = rubberBand;
    if (rb != null) {
      canvas.drawRect(
        rb,
        Paint()..color = colors.selected.withValues(alpha: 0.1),
      );
      canvas.drawRect(
        rb,
        Paint()
          ..color = colors.selected
          ..style = PaintingStyle.stroke,
      );
    }
  }

  void _grid(Canvas canvas, Size size) {
    if (s < 6) return;
    final p = Paint()..color = colors.grid.withValues(alpha: 0.6);
    final (gx0, gy0) = view.toGrid(Offset.zero);
    final (gx1, gy1) = view.toGrid(Offset(size.width, size.height));
    final pts = <Offset>[];
    for (var x = gx0.floor(); x <= gx1.ceil(); x++) {
      for (var y = gy0.floor(); y <= gy1.ceil(); y++) {
        pts.add(view.toScreen(x, y));
      }
    }
    canvas.drawPoints(
      PointMode.points,
      pts,
      p
        ..strokeWidth = 1.5
        ..strokeCap = StrokeCap.round,
    );
  }

  void _polyline(Canvas canvas, List<GridPointDto> pts, Color c, double width) {
    if (pts.length < 2) return;
    final path = Path()
      ..moveTo(
        view.toScreen(pts[0].x, pts[0].y).dx,
        view.toScreen(pts[0].x, pts[0].y).dy,
      );
    for (final p in pts.skip(1)) {
      final o = view.toScreen(p.x, p.y);
      path.lineTo(o.dx, o.dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = c
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeJoin = StrokeJoin.round,
    );
  }

  /// Display dots: a wire end on the inside of another wire (T-joint), or three or more wire
  /// ends and pins at one point.
  Set<GridPointDto> _dots(SchematicDto d) {
    final ends = <GridPointDto, int>{};
    for (final w in d.wires) {
      if (w.points.length < 2) continue;
      for (final p in [w.points.first, w.points.last]) {
        ends[p] = (ends[p] ?? 0) + 1;
      }
    }
    final pins = <GridPointDto, int>{};
    for (final sym in d.symbols) {
      for (final p in api.pins(sym)) {
        pins[p] = (pins[p] ?? 0) + 1;
      }
    }
    final out = <GridPointDto>{};
    for (final e in ends.entries) {
      final p = e.key;
      final tee = d.wires.any((w) => w.contains(p) && !w.hasEnd(p));
      if (tee || e.value + (pins[p] ?? 0) >= 3) out.add(p);
    }
    return out;
  }

  Rect _box(SchematicSymbolDto sym) {
    var l = sym.x.toDouble(), r = l, t = sym.y.toDouble(), b = t;
    for (final p in api.pins(sym)) {
      l = math.min(l, p.x.toDouble());
      r = math.max(r, p.x.toDouble());
      t = math.min(t, p.y.toDouble());
      b = math.max(b, p.y.toDouble());
    }
    const g = 0.8;
    return Rect.fromPoints(
      view.toScreen(l - g, t - g),
      view.toScreen(r + g, b + g),
    );
  }

  void _symbol(
    Canvas canvas,
    SchematicSymbolDto sym,
    Color color,
    double alpha,
  ) {
    final pen = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6 / s
      ..strokeCap = StrokeCap.round;
    final fill = Paint()..color = color;
    canvas.save();
    canvas.translate(
      view.toScreen(sym.x, sym.y).dx,
      view.toScreen(sym.x, sym.y).dy,
    );
    canvas.scale(s);
    canvas.rotate(sym.rotation * math.pi / 180);
    if (sym.mirror) canvas.scale(-1, 1);
    // Leads from each pin of the Rust pin table half-way to the symbol origin (a transformer
    // and the controlled kinds draw their own leads: their pins are on several sides, see
    // [_transformer], [_controlled], [_opAmp], [_lisn] and [_cmChoke]).
    if (!_isTransformer(sym.kind) && !_ownLeads(sym.kind)) {
      for (final p in api.pinOffsets(sym.kind)) {
        canvas.drawLine(
          Offset(p.x.toDouble(), p.y.toDouble()),
          Offset(p.x / 2, p.y / 2),
          pen,
        );
      }
    }
    _body(canvas, sym, pen, fill);
    if (sym.characteristic != null) _nonLinear(canvas, pen);
    canvas.restore();

    // Pins at the positions from Rust.
    for (final p in api.pins(sym)) {
      final o = view.toScreen(p.x, p.y);
      canvas.drawRect(
        Rect.fromCenter(center: o, width: 4 * _mark, height: 4 * _mark),
        fill,
      );
    }
    // Name / net text next to the symbol (upright).
    final label = switch (sym.kind) {
      SchematicSymbolKind.netLabel => sym.net,
      SchematicSymbolKind.ground => '',
      // A MOSFET driven as synchronous rectifier (no gate signal) is marked "SR".
      SchematicSymbolKind.mosfet
          when (sym.param('synchronous_rectifier') ?? 0) != 0 =>
        '${sym.name} (SR)',
      // An amplifier with the single-pole model (finite gain) is marked "A_OL".
      SchematicSymbolKind.opAmp when (sym.param('single_pole') ?? 0) != 0 =>
        '${sym.name} (A_OL)',
      _ => sym.name,
    };
    if (labels && label.isNotEmpty) {
      if (sym.kind == SchematicSymbolKind.netLabel) {
        _text(
          canvas,
          label,
          view.toScreen(sym.x, sym.y) + Offset(0.5 * s, -1.1 * s),
          color,
          12,
        );
      } else {
        _nameLabel(canvas, sym, label, symbolValueText(sym, api), color);
      }
    }
  }

  /// Half the width of a symbol body across its pin axis, in grid units: the circle of a
  /// source (radius 1) and the gate lead of a switch (1.1) are the widest bodies.
  static const _bodyHalfWidth = 1.2;

  /// Gap between a symbol body and its name, in grid units.
  static const _labelGap = 0.3;

  /// The symbol name and below it its main [value] (`1 kΩ`, [symbolValueText]) outside the
  /// body: to the right of a vertical symbol (pins above each other), centred above a
  /// horizontal one (pins side by side), so the text overlaps neither the body nor the wires
  /// that leave the pins.
  void _nameLabel(
    Canvas canvas,
    SchematicSymbolDto sym,
    String label,
    String? value,
    Color color,
  ) {
    final pins = api.pins(sym);
    var l = sym.x.toDouble(), r = l, t = sym.y.toDouble(), b = t;
    for (final p in pins) {
      l = math.min(l, p.x.toDouble());
      r = math.max(r, p.x.toDouble());
      t = math.min(t, p.y.toDouble());
      b = math.max(b, p.y.toDouble());
    }
    final horizontal = r - l > b - t;
    final tp = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(color: color, fontSize: 12),
        children: [
          if (value != null)
            TextSpan(
              text: '\n$value',
              style: TextStyle(color: colors.text, fontSize: 11),
            ),
        ],
      ),
      textAlign: horizontal ? TextAlign.center : TextAlign.left,
      textDirection: TextDirection.ltr,
    )..layout();
    final Offset at;
    if (horizontal) {
      final top = view.toScreen(
        (l + r) / 2,
        math.min(t, sym.y.toDouble()) - _bodyHalfWidth - _labelGap,
      );
      at = Offset(top.dx - tp.width / 2, top.dy - tp.height);
    } else {
      final right = view.toScreen(
        math.max(r, sym.x + _bodyHalfWidth) + _labelGap,
        (t + b) / 2,
      );
      at = Offset(right.dx, right.dy - tp.height / 2);
    }
    tp.paint(canvas, at);
  }

  void _body(Canvas c, SchematicSymbolDto sym, Paint pen, Paint fill) {
    switch (sym.kind) {
      case SchematicSymbolKind.resistor:
        c.drawRect(const Rect.fromLTRB(-0.35, -1, 0.35, 1), pen);
      case SchematicSymbolKind.capacitor:
        c.drawLine(const Offset(0, -1), const Offset(0, -0.2), pen);
        c.drawLine(const Offset(0, 1), const Offset(0, 0.2), pen);
        c.drawLine(const Offset(-0.7, -0.2), const Offset(0.7, -0.2), pen);
        c.drawLine(const Offset(-0.7, 0.2), const Offset(0.7, 0.2), pen);
      case SchematicSymbolKind.inductor:
        for (var k = 0; k < 4; k++) {
          c.drawArc(
            Rect.fromLTWH(-0.25, -1 + k * 0.5, 0.5, 0.5),
            -math.pi / 2,
            math.pi,
            false,
            pen,
          );
        }
      case SchematicSymbolKind.voltageSource:
        c.drawCircle(Offset.zero, 1, pen);
        _plus(c, const Offset(0, -0.5), 0.25, pen);
        _minus(c, sym, const Offset(0, 0.5), 0.25, pen);
      case SchematicSymbolKind.currentSource:
        c.drawCircle(Offset.zero, 1, pen);
        c.drawLine(const Offset(0, -0.6), const Offset(0, 0.6), pen);
        c.drawPath(
          Path()
            ..moveTo(-0.25, 0.3)
            ..lineTo(0, 0.65)
            ..lineTo(0.25, 0.3)
            ..close(),
          fill,
        );
      case SchematicSymbolKind.switch_:
        c.drawLine(const Offset(0, -1), const Offset(0, -0.6), pen);
        c.drawLine(const Offset(0, 1), const Offset(-0.6, -0.4), pen);
        c.drawCircle(const Offset(0, -0.6), 0.08, fill);
        c.drawLine(const Offset(-0.9, 0.2), const Offset(-0.35, 0.2), pen);
      case SchematicSymbolKind.diode:
        _diode(c, Offset.zero, 1, pen, fill);
      case SchematicSymbolKind.thyristor:
        // A diode with a gate at the cathode.
        _diode(c, Offset.zero, 1, pen, fill);
        c.drawLine(const Offset(0, 0.5), const Offset(-0.5, 0.9), pen);
        c.drawLine(const Offset(-0.5, 0.9), const Offset(-1, 0.9), pen);
      case SchematicSymbolKind.mosfet || SchematicSymbolKind.igbt:
        // Gate electrode and its lead, the same for both.
        c.drawLine(const Offset(-0.7, -0.6), const Offset(-0.7, 0.6), pen);
        c.drawLine(const Offset(-0.7, 0), const Offset(-1.1, 0), pen);
        if (sym.kind == SchematicSymbolKind.mosfet) {
          _mosfetChannel(c, pen, fill);
        } else {
          _igbtChannel(c, pen, fill);
        }
        final anti = sym.param(
          sym.kind == SchematicSymbolKind.mosfet ? 'body_diode' : 'diode',
        );
        if ((anti ?? 0) != 0) {
          c.drawLine(const Offset(0, -0.8), const Offset(0.7, -0.8), pen);
          c.drawLine(const Offset(0, 0.8), const Offset(0.7, 0.8), pen);
          // Anode at the source / emitter: the triangle points up.
          c.save();
          c.translate(0.7, 0);
          c.rotate(math.pi);
          _diode(c, Offset.zero, 0.8, pen, fill);
          c.restore();
        }
      case SchematicSymbolKind.transformer ||
          SchematicSymbolKind.transformer3 ||
          SchematicSymbolKind.transformer4:
        _transformer(c, api.pinOffsets(sym.kind), pen, fill);
      case SchematicSymbolKind.vcvs || SchematicSymbolKind.vccs:
        _controlled(c, sym, api.pinOffsets(sym.kind), pen, fill);
      case SchematicSymbolKind.opAmp:
        _opAmp(c, sym, api.pinOffsets(sym.kind), pen);
      case SchematicSymbolKind.lisn:
        _lisn(c, api.pinOffsets(sym.kind), pen);
      case SchematicSymbolKind.cmChoke:
        _cmChoke(c, api.pinOffsets(sym.kind), pen, fill);
      case SchematicSymbolKind.ground:
        c.drawLine(Offset.zero, const Offset(0, 0.5), pen);
        c.drawLine(const Offset(-0.7, 0.5), const Offset(0.7, 0.5), pen);
        c.drawLine(const Offset(-0.45, 0.75), const Offset(0.45, 0.75), pen);
        c.drawLine(const Offset(-0.2, 1.0), const Offset(0.2, 1.0), pen);
      case SchematicSymbolKind.netLabel:
        c.drawPath(
          Path()
            ..moveTo(0, 0)
            ..lineTo(0.3, -0.3)
            ..lineTo(0.3, -0.6),
          pen,
        );
      case SchematicSymbolKind.probe:
        c.drawLine(Offset.zero, const Offset(0.6, -0.6), pen);
        c.drawCircle(const Offset(0.8, -0.8), 0.25, pen);
      case SchematicSymbolKind.thermalResistor:
        // A resistor with the heat flow through it.
        c.drawRect(const Rect.fromLTRB(-0.45, -1, 0.45, 1), pen);
        _wave(c, const Offset(0, 0), 0.7, pen);
      case SchematicSymbolKind.thermalCapacitor:
        // A plate at the thermal net above the body that stores the heat.
        c.drawLine(const Offset(0, -1), const Offset(0, -0.35), pen);
        c.drawLine(const Offset(-0.7, -0.35), const Offset(0.7, -0.35), pen);
        c.drawRect(const Rect.fromLTRB(-0.7, -0.05, 0.7, 0.55), pen);
        c.drawLine(const Offset(0, 0.55), const Offset(0, 1), pen);
      case SchematicSymbolKind.heatSource:
        c.drawCircle(Offset.zero, 1, pen);
        _wave(c, const Offset(0, 0.1), 0.5, pen);
        _arrowHead(c, const Offset(0, -0.75), const Offset(0, -1), fill);
      case SchematicSymbolKind.fixedTemperature:
        _thermometer(c, pen, fill);
        c.drawLine(const Offset(0, -1), const Offset(0, -0.9), pen);
      case SchematicSymbolKind.thermalAmbient:
        c.drawLine(Offset.zero, const Offset(0, 0.5), pen);
        c.drawLine(const Offset(-0.7, 0.5), const Offset(0.7, 0.5), pen);
        for (final x in const [-0.5, 0.0, 0.5]) {
          _wave(c, Offset(x, 0.95), 0.35, pen);
        }
      case SchematicSymbolKind.deviceHeat:
        // The part as a chip whose heat leaves through the pin at the bottom.
        c.drawRect(const Rect.fromLTRB(-0.8, -0.9, 0.8, 0.1), pen);
        c.drawLine(const Offset(0, 1), const Offset(0, 0.1), pen);
        _arrowHead(c, const Offset(0, 0.75), const Offset(0, 1), fill);
        if ((sym.param('at_junction') ?? 0) != 0) {
          c.drawCircle(const Offset(0, -0.4), 0.18, fill);
        } else {
          c.drawLine(const Offset(-0.8, -0.15), const Offset(0.8, -0.15), pen);
        }
    }
  }

  /// A vertical wave of heat centred at [at], [h] from its middle to its ends.
  void _wave(Canvas c, Offset at, double h, Paint pen) {
    final path = Path()..moveTo(at.dx, at.dy - h);
    for (var k = 0; k < 2; k++) {
      final y = at.dy - h + k * h;
      final side = k == 0 ? 0.22 : -0.22;
      path.quadraticBezierTo(at.dx + side, y + h / 2, at.dx, y + h);
    }
    c.drawPath(path, pen);
  }

  /// A thermometer below the pin at the top.
  void _thermometer(Canvas c, Paint pen, Paint fill) {
    c.drawRRect(
      RRect.fromLTRBR(-0.2, -0.9, 0.2, 0.5, const Radius.circular(0.2)),
      pen,
    );
    c.drawCircle(const Offset(0, 0.7), 0.32, fill);
    c.drawLine(const Offset(0, 0.6), const Offset(0, -0.2), pen);
  }

  /// The stroke across a part whose value depends on its current or voltage: a line with a foot, as for
  /// a non-linear resistor (IEC 60617).
  void _nonLinear(Canvas c, Paint pen) => c.drawPath(
    Path()
      ..moveTo(-1.1, 0.7)
      ..lineTo(-0.7, 0.7)
      ..lineTo(0.7, -0.7),
    pen,
  );

  /// "+" centred at [at] in the symbol frame, arms of length [h]; the same at any rotation.
  void _plus(Canvas c, Offset at, double h, Paint pen) {
    c.drawLine(at - Offset(h, 0), at + Offset(h, 0), pen);
    c.drawLine(at - Offset(0, h), at + Offset(0, h), pen);
  }

  /// "−" centred at [at] in the frame of [sym], half its length [h]. Horizontal on screen at
  /// every rotation: turned with the symbol by 90° it would read as "|".
  void _minus(
    Canvas c,
    SchematicSymbolDto sym,
    Offset at,
    double h,
    Paint pen,
  ) {
    final d = sym.rotation % 180 == 0 ? Offset(h, 0) : Offset(0, h);
    c.drawLine(at - d, at + d, pen);
  }

  /// Right of the gate of an n-channel enhancement MOSFET (IEC 60617): the channel in three
  /// pieces (normally off), drain at the top, source at the bottom, the substrate connected
  /// to the source with its arrow pointing to the channel. An arrow away from the channel
  /// would be a p-channel device.
  void _mosfetChannel(Canvas c, Paint pen, Paint fill) {
    const x = -0.45, y = 0.6;
    for (final m in const [-y, 0.0, y]) {
      c.drawLine(Offset(x, m - 0.2), Offset(x, m + 0.2), pen);
    }
    c.drawPath(
      Path()
        ..moveTo(0, -1)
        ..lineTo(0, -y)
        ..lineTo(x, -y)
        ..moveTo(0, 1)
        ..lineTo(0, y)
        ..lineTo(x, y)
        ..moveTo(0, y)
        ..lineTo(0, 0)
        ..lineTo(x, 0),
      pen,
    );
    _arrowHead(c, const Offset(x + 0.03, 0), const Offset(-1, 0), fill);
  }

  /// Right of the gate of an n-channel IGBT: collector at the top and emitter at the bottom
  /// leave the bar at an angle as at a bipolar transistor, the arrow on the emitter points
  /// outwards, in the direction of the current.
  void _igbtChannel(Canvas c, Paint pen, Paint fill) {
    const x = -0.45, y0 = 0.35, y1 = 0.8;
    c.drawLine(const Offset(x, -y1), const Offset(x, y1), pen);
    c.drawPath(
      Path()
        ..moveTo(0, -1)
        ..lineTo(0, -y1)
        ..lineTo(x, -y0)
        ..moveTo(0, 1)
        ..lineTo(0, y1)
        ..lineTo(x, y0),
      pen,
    );
    const d = Offset(-x, y1 - y0);
    _arrowHead(c, const Offset(-0.04, y1 - 0.04), d / d.distance, fill);
  }

  /// Filled arrow head with its tip at [tip], pointing along the unit vector [dir].
  void _arrowHead(Canvas c, Offset tip, Offset dir, Paint fill) {
    final base = tip - dir * 0.3;
    final side = Offset(-dir.dy, dir.dx) * 0.15;
    c.drawPath(
      Path()
        ..moveTo(tip.dx, tip.dy)
        ..lineTo((base + side).dx, (base + side).dy)
        ..lineTo((base - side).dx, (base - side).dy)
        ..close(),
      fill,
    );
  }

  static bool _ownLeads(SchematicSymbolKind k) =>
      k == SchematicSymbolKind.vcvs ||
      k == SchematicSymbolKind.vccs ||
      k == SchematicSymbolKind.opAmp ||
      k == SchematicSymbolKind.lisn ||
      k == SchematicSymbolKind.cmChoke;

  /// Controlled source (VCVS, VCCS) in the symbol frame, from the Rust pin table (output pins
  /// 1, 2 on the vertical axis, control pins 3, 4 on the left): a diamond with "+"/"−" (VCVS)
  /// or an arrow towards pin 2 (VCCS), and the control pins marked "+" and "−" with leads to
  /// the diamond's left corner region.
  void _controlled(
    Canvas c,
    SchematicSymbolDto sym,
    List<SchematicPinDto> pins,
    Paint pen,
    Paint fill,
  ) {
    const r = 1.0;
    // Output leads to the diamond's top and bottom corners.
    for (final p in pins.take(2)) {
      c.drawLine(
        Offset(p.x.toDouble(), p.y.toDouble()),
        Offset(0, p.y.sign * r),
        pen,
      );
    }
    c.drawPath(
      Path()
        ..moveTo(0, -r)
        ..lineTo(r, 0)
        ..lineTo(0, r)
        ..lineTo(-r, 0)
        ..close(),
      pen,
    );
    if (sym.kind == SchematicSymbolKind.vccs) {
      c.drawLine(const Offset(0, -0.55), const Offset(0, 0.55), pen);
      c.drawPath(
        Path()
          ..moveTo(-0.2, 0.25)
          ..lineTo(0, 0.6)
          ..lineTo(0.2, 0.25)
          ..close(),
        fill,
      );
    } else {
      _plus(c, const Offset(0, -0.45), 0.2, pen);
      _minus(c, sym, const Offset(0, 0.45), 0.2, pen);
    }
    // Control pins: short horizontal leads ending in small open terminals, marked + and −.
    for (final (k, p) in pins.skip(2).indexed) {
      final y = p.y.toDouble();
      final end = Offset(p.x + 0.7, y);
      c.drawLine(Offset(p.x.toDouble(), y), end, pen);
      c.drawCircle(end, 0.1, pen);
      final mark = Offset(p.x + 0.45, y + (y < 0 ? 0.3 : -0.3));
      if (k == 0) {
        _plus(c, mark, 0.12, pen);
      } else {
        _minus(c, sym, mark, 0.12, pen);
      }
    }
  }

  /// Ideal operational amplifier in the symbol frame, from the Rust pin table (`out`, `ref`,
  /// `in_plus`, `in_minus`): a triangle pointing to the output, the inputs marked "+" and
  /// "−", a lead from the output reference pin into the triangle.
  void _opAmp(
    Canvas c,
    SchematicSymbolDto sym,
    List<SchematicPinDto> pins,
    Paint pen,
  ) {
    const x0 = -2.0, x1 = 2.0, h = 2.0;
    c.drawPath(
      Path()
        ..moveTo(x0, -h)
        ..lineTo(x1, 0)
        ..lineTo(x0, h)
        ..close(),
      pen,
    );
    final out = pins[0], ref = pins[1];
    c.drawLine(
      Offset(out.x.toDouble(), out.y.toDouble()),
      const Offset(x1, 0),
      pen,
    );
    // The triangle's lower edge at x = ref.x.
    final edge = h * (x1 - ref.x) / (x1 - x0);
    c.drawLine(
      Offset(ref.x.toDouble(), ref.y.toDouble()),
      Offset(ref.x.toDouble(), ref.y.sign * edge),
      pen,
    );
    for (final (k, p) in pins.skip(2).indexed) {
      final y = p.y.toDouble();
      c.drawLine(Offset(p.x.toDouble(), y), Offset(x0, y), pen);
      final mark = Offset(x0 + 0.4, y);
      if (k == 0) {
        _plus(c, mark, 0.15, pen);
      } else {
        _minus(c, sym, mark, 0.15, pen);
      }
    }
  }

  /// Artificial network in the symbol frame, from the Rust pin table (`supply_1`, `supply_2`,
  /// `out_1`, `out_2`, `pe`): a box with an inductor in each line and, between the lines, the
  /// measuring resistors to the reference `pe`.
  void _lisn(Canvas c, List<SchematicPinDto> pins, Paint pen) {
    const half = 2.4, bottom = 3.0;
    c.drawRect(const Rect.fromLTRB(-half, -bottom, half, bottom), pen);
    for (var line = 0; line < 2; line++) {
      final supply = pins[line], out = pins[line + 2];
      final y = supply.y.toDouble();
      c.drawLine(Offset(supply.x.toDouble(), y), Offset(-1, y), pen);
      c.drawLine(Offset(1, y), Offset(out.x.toDouble(), y), pen);
      for (var k = 0; k < 4; k++) {
        c.drawArc(
          Rect.fromLTWH(-1 + k * 0.5, y - 0.25, 0.5, 0.5),
          math.pi,
          math.pi,
          false,
          pen,
        );
      }
      // The measuring resistor from the side of the equipment to the reference.
      final d = -y.sign;
      c.drawLine(Offset(1.6, y), Offset(1.6, y + 0.4 * d), pen);
      c.drawRect(
        Rect.fromPoints(Offset(1.35, y + 0.4 * d), Offset(1.85, y + 1.5 * d)),
        pen,
      );
      c.drawLine(Offset(1.6, y + 1.5 * d), const Offset(1.6, 0), pen);
    }
    final pe = pins[4];
    c.drawPath(
      Path()
        ..moveTo(1.6, 0)
        ..lineTo(0, 0)
        ..lineTo(0, 0.6)
        ..moveTo(0, bottom)
        ..lineTo(pe.x.toDouble(), pe.y.toDouble()),
      pen,
    );
    // The reference inside, drawn as earth: the wire to the pin would cross line 2.
    for (final (y, w) in const [(0.6, 0.5), (0.8, 0.32), (1.0, 0.14)]) {
      c.drawLine(Offset(-w, y), Offset(w, y), pen);
    }
  }

  /// Common-mode choke in the symbol frame, from the Rust pin table (`a1`, `b1`, `a2`, `b2`): a coil
  /// in each line, two core lines between them, dots at the `a` ends. A current that flows the same
  /// way through both lines magnetises the core.
  void _cmChoke(Canvas c, List<SchematicPinDto> pins, Paint pen, Paint fill) {
    for (var line = 0; line < 2; line++) {
      final a = pins[2 * line], b = pins[2 * line + 1];
      final y = a.y / 2, dir = (b.x - a.x).sign.toDouble();
      c.drawPath(
        Path()
          ..moveTo(a.x.toDouble(), a.y.toDouble())
          ..lineTo(-dir, a.y.toDouble())
          ..lineTo(-dir, y)
          ..moveTo(b.x.toDouble(), b.y.toDouble())
          ..lineTo(dir, b.y.toDouble())
          ..lineTo(dir, y),
        pen,
      );
      for (var k = 0; k < 4; k++) {
        c.drawArc(
          Rect.fromLTWH(-1 + k * 0.5, y - 0.25, 0.5, 0.5),
          y < 0 ? 0 : math.pi,
          math.pi,
          false,
          pen,
        );
      }
      c.drawCircle(Offset(-1.4 * dir, y), 0.12, fill);
    }
    c.drawLine(const Offset(-1.1, -0.15), const Offset(1.1, -0.15), pen);
    c.drawLine(const Offset(-1.1, 0.15), const Offset(1.1, 0.15), pen);
  }

  static bool _isTransformer(SchematicSymbolKind k) =>
      k == SchematicSymbolKind.transformer ||
      k == SchematicSymbolKind.transformer3 ||
      k == SchematicSymbolKind.transformer4;

  /// Transformer in the symbol frame, from the Rust pin table (two pins per winding, the first
  /// of each pair is the dotted end `a_k`): the first winding is the coil on the left, the
  /// other windings are coils on the right, a core of two lines between them. A coil sits on
  /// the axis x = ±1 between its two pins; its arcs bulge towards the core, a dot marks the
  /// dotted end.
  void _transformer(
    Canvas c,
    List<SchematicPinDto> pins,
    Paint pen,
    Paint fill,
  ) {
    var top = double.infinity, bottom = -double.infinity;
    for (var k = 0; k + 1 < pins.length; k += 2) {
      final a = pins[k], b = pins[k + 1];
      final left = a.x < 0;
      final cx = left ? -1.0 : 1.0;
      final margin = (b.y - a.y).abs() / 4;
      final y0 = a.y + margin, y1 = b.y - margin;
      top = math.min(top, y0);
      bottom = math.max(bottom, y1);
      // Leads: horizontally from each pin to the coil axis, then along it into the coil.
      c.drawPath(
        Path()
          ..moveTo(a.x.toDouble(), a.y.toDouble())
          ..lineTo(cx, a.y.toDouble())
          ..lineTo(cx, y0)
          ..moveTo(b.x.toDouble(), b.y.toDouble())
          ..lineTo(cx, b.y.toDouble())
          ..lineTo(cx, y1),
        pen,
      );
      // Coil: half circles of 0.5 grid units, bulging towards the core.
      final arcs = math.max(1, ((y1 - y0) / 0.5).round());
      final h = (y1 - y0) / arcs;
      for (var j = 0; j < arcs; j++) {
        c.drawArc(
          Rect.fromLTWH(cx - h / 2, y0 + j * h, h, h),
          left ? -math.pi / 2 : math.pi / 2,
          math.pi,
          false,
          pen,
        );
      }
      // Dot convention: a dot at the dotted end, on the core side of the coil.
      c.drawCircle(Offset(cx * 0.5, y0 + 0.1), 0.1, fill);
    }
    c.drawLine(Offset(-0.12, top - 0.2), Offset(-0.12, bottom + 0.2), pen);
    c.drawLine(Offset(0.12, top - 0.2), Offset(0.12, bottom + 0.2), pen);
  }

  void _diode(Canvas c, Offset o, double size, Paint pen, Paint fill) {
    final h = 0.5 * size;
    c.drawLine(o + Offset(0, -size), o + Offset(0, size), pen);
    c.drawPath(
      Path()
        ..moveTo(o.dx - h, o.dy - h)
        ..lineTo(o.dx + h, o.dy - h)
        ..lineTo(o.dx, o.dy + h)
        ..close(),
      fill,
    );
    c.drawLine(o + Offset(-h, h), o + Offset(h, h), pen);
  }

  void _text(Canvas canvas, String t, Offset at, Color c, double size) {
    final tp = TextPainter(
      text: TextSpan(
        text: t,
        style: TextStyle(color: c, fontSize: size),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, at);
  }

  @override
  bool shouldRepaint(SchematicPainter old) =>
      old.state != state ||
      old.view.origin != view.origin ||
      old.view.scale != view.scale ||
      old.dragDelta != dragDelta ||
      old.rubberBand != rubberBand ||
      old.colors.background != colors.background;
}

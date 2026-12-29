// Editing helpers for the schematic DTOs of jouleon-ffi (`rust/schematic.dart`).
//
// The editor keeps the document as the immutable bridge DTOs; the helpers below make edited
// copies. Pin positions, parameter lists and defaults come from Rust (`SchematicApi`); this file
// holds no pin geometry and no physics, only grid bookkeeping of the drawing (move, select,
// wire segments).
import 'dart:math' as math;
import 'dart:typed_data';

import '../../rust/schematic.dart';

extension GridPointOps on GridPointDto {
  GridPointDto operator +(GridPointDto o) =>
      GridPointDto(x: x + o.x, y: y + o.y);
  GridPointDto operator -(GridPointDto o) =>
      GridPointDto(x: x - o.x, y: y - o.y);
}

/// Grid point (x, y).
GridPointDto gp(int x, int y) => GridPointDto(x: x, y: y);

extension SymbolEdit on SchematicSymbolDto {
  SchematicSymbolDto copyWith({
    String? name,
    int? x,
    int? y,
    int? rotation,
    bool? mirror,
    List<SchematicParamDto>? params,
    String? net,
    String? part,
    List<PermeabilityDto>? permeability,
    String? Function()? device,
    List<double>? pwlT,
    List<double>? pwlV,
  }) => SchematicSymbolDto(
    name: name ?? this.name,
    kind: kind,
    x: x ?? this.x,
    y: y ?? this.y,
    rotation: rotation ?? this.rotation,
    mirror: mirror ?? this.mirror,
    params: params ?? this.params,
    net: net ?? this.net,
    waveform: waveform,
    pwlT: pwlT == null ? this.pwlT : Float64List.fromList(pwlT),
    pwlV: pwlV == null ? this.pwlV : Float64List.fromList(pwlV),
    permeability: permeability ?? this.permeability,
    part_: part ?? part_,
    characteristic: characteristic,
    device: device != null ? device() : this.device,
  );

  /// Position as a grid point.
  GridPointDto get position => gp(x, y);

  /// Moved by [d] grid units.
  SchematicSymbolDto moved(GridPointDto d) => copyWith(x: x + d.x, y: y + d.y);

  /// Rotated 90° clockwise about its position.
  SchematicSymbolDto rotated() => copyWith(rotation: (rotation + 90) % 360);

  /// Mirrored about the vertical axis through its position.
  SchematicSymbolDto mirrored() => copyWith(mirror: !mirror);

  /// Value of parameter [key], `null` if the symbol has none.
  double? param(String key) {
    for (final p in params) {
      if (p.key == key) return p.value;
    }
    return null;
  }

  /// With parameter [key] set to [value] (added if missing).
  SchematicSymbolDto withParam(String key, double value) {
    final out = [
      for (final p in params)
        if (p.key != key) p else SchematicParamDto(key: key, value: value),
    ];
    if (!params.any((p) => p.key == key)) {
      out.add(SchematicParamDto(key: key, value: value));
    }
    return copyWith(params: out);
  }

  /// With the PWL points [t] (s) and [v] (V or A).
  SchematicSymbolDto withPwl(List<double> t, List<double> v) =>
      copyWith(pwlT: t, pwlV: v);
}

extension WireEdit on SchematicWireDto {
  /// Moved by [d] grid units.
  SchematicWireDto moved(GridPointDto d) =>
      SchematicWireDto(points: [for (final p in points) p + d]);

  /// Distance in grid units from [p] (grid units, fractional) to the nearest segment.
  double distanceTo(double px, double py) {
    var best = double.infinity;
    for (var i = 1; i < points.length; i++) {
      best = math.min(best, _segDist(points[i - 1], points[i], px, py));
    }
    return best;
  }

  /// `true` if [p] lies on a segment of the wire (ends included).
  bool contains(GridPointDto p) {
    for (var i = 1; i < points.length; i++) {
      final a = points[i - 1], b = points[i];
      if (a.x == b.x &&
          p.x == a.x &&
          p.y >= math.min(a.y, b.y) &&
          p.y <= math.max(a.y, b.y)) {
        return true;
      }
      if (a.y == b.y &&
          p.y == a.y &&
          p.x >= math.min(a.x, b.x) &&
          p.x <= math.max(a.x, b.x)) {
        return true;
      }
    }
    return false;
  }

  /// `true` if [p] is the first or last point.
  bool hasEnd(GridPointDto p) =>
      points.isNotEmpty && (points.first == p || points.last == p);
}

double _segDist(GridPointDto a, GridPointDto b, double px, double py) {
  final dx = (b.x - a.x).toDouble(), dy = (b.y - a.y).toDouble();
  final len2 = dx * dx + dy * dy;
  var t = len2 == 0 ? 0.0 : ((px - a.x) * dx + (py - a.y) * dy) / len2;
  t = t.clamp(0.0, 1.0);
  final cx = a.x + t * dx, cy = a.y + t * dy;
  return math.sqrt((px - cx) * (px - cx) + (py - cy) * (py - cy));
}

/// Orthogonal route from [a] to [b]: straight if they share a row or column, else
/// horizontal first, then vertical (with one corner).
List<GridPointDto> orthogonalRoute(GridPointDto a, GridPointDto b) {
  if (a == b) return [a];
  if (a.x == b.x || a.y == b.y) return [a, b];
  return [a, gp(b.x, a.y), b];
}

/// [w] with its first and/or last point moved by [delta] and the neighbouring segment
/// re-routed orthogonally (a corner is inserted where needed); the other points stay.
SchematicWireDto stretchWire(
  SchematicWireDto w,
  GridPointDto delta, {
  required bool first,
  required bool last,
}) {
  if (w.points.length < 2 || !(first || last)) return w;
  var pts = [...w.points];
  if (last) {
    final end = pts.last + delta;
    pts.removeLast();
    pts.addAll(orthogonalRoute(pts.last, end).skip(1));
  }
  if (first) {
    final start = pts.first + delta;
    final rest = pts.sublist(1);
    // Route vertically first from the new start, so that the corner lies beside the old
    // second point and the rest of the wire keeps its shape.
    final head = start.x == rest.first.x || start.y == rest.first.y
        ? [start]
        : [start, gp(start.x, rest.first.y)];
    pts = [...head, ...rest];
  }
  return SchematicWireDto(points: simplifyPolyline(pts));
}

/// Removes repeated points and merges collinear neighbours of a polyline.
List<GridPointDto> simplifyPolyline(List<GridPointDto> pts) {
  final out = <GridPointDto>[];
  for (final p in pts) {
    if (out.isNotEmpty && out.last == p) continue;
    if (out.length >= 2) {
      final a = out[out.length - 2], b = out.last;
      final collinear =
          (a.x == b.x && b.x == p.x) || (a.y == b.y && b.y == p.y);
      if (collinear) out.removeLast();
    }
    out.add(p);
  }
  return out;
}

extension SchematicEdit on SchematicDto {
  SchematicDto copyWith({
    String? title,
    List<SchematicSymbolDto>? symbols,
    List<SchematicWireDto>? wires,
    List<GridPointDto>? junctions,
  }) => SchematicDto(
    title: title ?? this.title,
    symbols: symbols ?? this.symbols,
    wires: wires ?? this.wires,
    junctions: junctions ?? this.junctions,
  );
}

/// Selection of the editor: indices into the symbols, wires and junctions of the document.
class Selection {
  const Selection({
    this.symbols = const {},
    this.wires = const {},
    this.junctions = const {},
  });

  final Set<int> symbols;
  final Set<int> wires;
  final Set<int> junctions;

  bool get isEmpty => symbols.isEmpty && wires.isEmpty && junctions.isEmpty;

  /// The one selected symbol, `null` unless exactly one symbol and nothing else is selected.
  int? get single => symbols.length == 1 && wires.isEmpty && junctions.isEmpty
      ? symbols.first
      : null;

  Selection union(Selection o) => Selection(
    symbols: {...symbols, ...o.symbols},
    wires: {...wires, ...o.wires},
    junctions: {...junctions, ...o.junctions},
  );

  Selection toggled(Selection o) {
    Set<int> x(Set<int> a, Set<int> b) => {
      ...a.difference(b),
      ...b.difference(a),
    };
    return Selection(
      symbols: x(symbols, o.symbols),
      wires: x(wires, o.wires),
      junctions: x(junctions, o.junctions),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is Selection &&
      _setEq(symbols, other.symbols) &&
      _setEq(wires, other.wires) &&
      _setEq(junctions, other.junctions);

  @override
  int get hashCode => Object.hash(
    Object.hashAllUnordered(symbols),
    Object.hashAllUnordered(wires),
    Object.hashAllUnordered(junctions),
  );
}

bool _setEq(Set<int> a, Set<int> b) => a.length == b.length && a.containsAll(b);

// The generated DTOs compare lists by identity; the editor needs value equality.

bool _listEq<T>(List<T> a, List<T> b, bool Function(T, T) eq) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!eq(a[i], b[i])) return false;
  }
  return true;
}

/// Value equality of two symbols.
bool sameSymbol(SchematicSymbolDto a, SchematicSymbolDto b) =>
    a.name == b.name &&
    a.kind == b.kind &&
    a.x == b.x &&
    a.y == b.y &&
    a.rotation == b.rotation &&
    a.mirror == b.mirror &&
    a.net == b.net &&
    a.waveform == b.waveform &&
    a.characteristic == b.characteristic &&
    a.device == b.device &&
    _listEq(a.params, b.params, (p, q) => p == q) &&
    _listEq(a.pwlT.toList(), b.pwlT.toList(), (p, q) => p == q) &&
    _listEq(a.pwlV.toList(), b.pwlV.toList(), (p, q) => p == q);

/// Value equality of two schematics.
bool sameDoc(SchematicDto a, SchematicDto b) =>
    a.title == b.title &&
    _listEq(a.symbols, b.symbols, sameSymbol) &&
    _listEq(
      a.wires,
      b.wires,
      (p, q) => _listEq(p.points, q.points, (x, y) => x == y),
    ) &&
    _listEq(a.junctions, b.junctions, (p, q) => p == q);

// Colour map for field images: value → colour, viridis-like (perceptually ordered, readable in
// grey scale and for the common colour-vision deficiencies).
//
// Display mapping only: the values come from Rust unchanged; this file decides their colour.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

/// Anchors of matplotlib's "viridis" at t = 0, 1/8, …, 1 (van der Walt & Smith, 2015, CC0).
const List<Color> viridisAnchors = [
  Color(0xFF440154),
  Color(0xFF482878),
  Color(0xFF3E4989),
  Color(0xFF31688E),
  Color(0xFF26828E),
  Color(0xFF1F9E89),
  Color(0xFF35B779),
  Color(0xFF6DCD59),
  Color(0xFFFDE725),
];

/// Number of entries of [viridisLut].
const int lutSize = 256;

/// 256 ARGB colours, linearly interpolated between [viridisAnchors].
final Int32List viridisLut = () {
  final lut = Int32List(lutSize);
  final n = viridisAnchors.length - 1;
  for (var i = 0; i < lutSize; i++) {
    final t = i / (lutSize - 1) * n;
    final k = math.min(t.floor(), n - 1);
    final f = t - k;
    final c = Color.lerp(viridisAnchors[k], viridisAnchors[k + 1], f)!;
    lut[i] = c.toARGB32();
  }
  return lut;
}();

/// How values are scaled onto the colour map.
enum ColorScale {
  /// Linear between min and max.
  linear,

  /// Logarithmic between max(min, max·1e-6) and max (positive values only; for quantities that
  /// span decades, e.g. a loss density with skin effect).
  log,
}

/// Maps values in [min, max] onto 0 … 1 for the colour map.
class ColorNormalizer {
  ColorNormalizer(double min, double max, {this.scale = ColorScale.linear})
    : lo = scale == ColorScale.log ? _logLo(min, max) : min,
      hi = max;

  /// Lowest value of the map (unit of the values); everything below gets colour 0.
  final double lo;

  /// Highest value of the map (unit of the values); everything above gets colour 1.
  final double hi;
  final ColorScale scale;

  /// Dynamic range of the log scale: six decades below the maximum.
  static const double logRange = 1e-6;

  static double _logLo(double min, double max) {
    if (max <= 0) return min;
    final floor = max * logRange;
    return min > floor ? min : floor;
  }

  /// Position of [v] on the colour map, clamped to 0 … 1. A constant field (hi = lo) maps to
  /// 0.5; non-finite values to 0.
  double operator [](double v) {
    if (!v.isFinite) return 0;
    if (!(hi > lo)) return 0.5;
    final double t;
    if (scale == ColorScale.log && lo > 0) {
      if (v <= lo) return 0;
      t = math.log(v / lo) / math.log(hi / lo);
    } else {
      t = (v - lo) / (hi - lo);
    }
    return t.clamp(0.0, 1.0);
  }

  /// Value (unit of the values) at colour-map position [t] (0 … 1), for legend ticks.
  double valueAt(double t) => scale == ColorScale.log && lo > 0
      ? lo * math.pow(hi / lo, t)
      : lo + t * (hi - lo);
}

/// ARGB colour (unsigned 32 bit) of colour-map position [t] (0 … 1).
int colormapArgb(double t) =>
    viridisLut[(t.clamp(0.0, 1.0) * (lutSize - 1)).round()] & 0xFFFFFFFF;

/// Colour of colour-map position [t] (0 … 1).
Color colormapColor(double t) => Color(colormapArgb(t));

/// One ARGB colour per value.
Int32List valueColors(Float64List values, ColorNormalizer norm) {
  final out = Int32List(values.length);
  for (var i = 0; i < values.length; i++) {
    out[i] = colormapArgb(norm[values[i]]);
  }
  return out;
}

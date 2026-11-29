// Colour mapping of the field image: viridis anchors, linear / log normalisation, clamping.
// Expected colours are the published viridis anchor values, written out by hand.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/field2d/field_controller.dart';
import 'package:jouleon/src/widgets/colormap.dart';
import 'package:jouleon/src/widgets/field_map_view.dart';
import 'package:material_ui/material_ui.dart';

import 'fixtures.dart';

void main() {
  test('ends and middle of the map are the viridis anchors', () {
    expect(colormapArgb(0), 0xFF440154);
    expect(colormapArgb(1), 0xFFFDE725);
    // t = 0.5 lies on anchor 4 (#26828E) up to the 256-entry quantisation (index 128 of
    // 255, i.e. t = 0.502): within one step of 8-bit colour per channel.
    final c = Color(colormapArgb(0.5));
    expect((c.r * 255 - 0x26).abs(), lessThanOrEqualTo(1.5));
    expect((c.g * 255 - 0x82).abs(), lessThanOrEqualTo(1.5));
    expect((c.b * 255 - 0x8E).abs(), lessThanOrEqualTo(1.5));
    expect(colormapArgb(-3), 0xFF440154);
    expect(colormapArgb(7), 0xFFFDE725);
    expect(viridisLut, hasLength(256));
  });

  test('linear normalisation clamps and handles a constant field', () {
    final n = ColorNormalizer(10, 30);
    expect(n[10], 0);
    expect(n[20], 0.5);
    expect(n[30], 1);
    expect(n[0], 0);
    expect(n[99], 1);
    expect(n[double.nan], 0);
    expect(n.valueAt(0.25), 15);
    expect(ColorNormalizer(5, 5)[5], 0.5);
  });

  test('log normalisation spans six decades below the maximum', () {
    final n = ColorNormalizer(0, 1e6, scale: ColorScale.log);
    expect(n.lo, 1); // 1e6 · 1e-6
    expect(n[1], 0);
    expect(n[1e3], closeTo(0.5, 1e-12));
    expect(n[1e6], 1);
    expect(n[0], 0);
    expect(n.valueAt(0.5), closeTo(1e3, 1e-9));
    // A minimum above the floor is kept.
    expect(
      ColorNormalizer(10, 1000, scale: ColorScale.log)[100],
      closeTo(0.5, 1e-12),
    );
  });

  test('every triangle gets the colour of its value, on all three vertices', () {
    final map = gridMap(2); // 8 triangles, values 0 … 7
    final g = FieldMapGeometry(map, ColorScale.linear);
    expect(g.positions, hasLength(8 * 6));
    expect(g.colors, hasLength(8 * 3));
    expect(g.colors[0] & 0xFFFFFFFF, 0xFF440154); // value 0 = min
    expect(g.colors[7 * 3 + 2] & 0xFFFFFFFF, 0xFFFDE725); // value 7 = max
    for (var t = 0; t < 8; t++) {
      expect(g.colors[3 * t], g.colors[3 * t + 1]);
      expect(g.colors[3 * t], g.colors[3 * t + 2]);
      expect(g.colors[3 * t] & 0xFFFFFFFF, colormapArgb(t / 7));
    }
    expect(
      valueColors(
        Float64List.fromList([0, 7]),
        g.norm,
      ).map((c) => c & 0xFFFFFFFF),
      [0xFF440154, 0xFFFDE725],
    );
    // Positions are relative to the centre of the 1 mm square, outlines likewise.
    expect(g.center, const Offset(0.5e-3, 0.5e-3));
    expect(g.positions[0], closeTo(-0.5e-3, 1e-9));
    expect(g.outlines, hasLength(8));
    // The triangle under a point: (0.1 mm, 0.05 mm) lies in the first triangle.
    expect(g.triangleAt(-0.4e-3, -0.45e-3), 0);
    expect(g.triangleAt(1, 1), -1);
  });

  test('log-spaced sweep frequencies include both ends', () {
    final f = logFrequencies(1e3, 1e6, 4);
    expect(f.first, 1e3);
    expect(f.last, 1e6);
    expect(f[1], closeTo(1e4, 1e-6));
    expect(f[2], closeTo(1e5, 1e-5));
    expect(logFrequencies(1e3, 1e6, 1), [1e3]);
  });
}

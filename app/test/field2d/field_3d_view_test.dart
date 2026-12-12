// 3D view of a field map (#308 A5): the body of a planar map extruded along z and of an
// axisymmetric map revolved about the axis with a 90° cut-away, back-face culling, hiding the
// outer regions, and the 2D/3D switch. Expected counts and coordinates follow from the
// hand-built meshes below (no Rust).
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/widgets/colormap.dart';
import 'package:jouleon/src/widgets/field_3d_view.dart';
import 'package:material_ui/material_ui.dart';

import '../support/l10n.dart';
import 'fixtures.dart';

/// n×n grid of squares (side [size] m, origin at 0) with the region of square (i, j) from
/// [region]; two triangles per square, values 0, 1, 2, … per triangle.
FieldMapDto regionGrid(
  int n,
  int Function(int i, int j) region, {
  double size = 1e-3,
}) {
  final xs = <double>[], ys = <double>[];
  for (var j = 0; j <= n; j++) {
    for (var i = 0; i <= n; i++) {
      xs.add(size * i / n);
      ys.add(size * j / n);
    }
  }
  final tri = <int>[], regions = <int>[];
  int v(int i, int j) => j * (n + 1) + i;
  for (var j = 0; j < n; j++) {
    for (var i = 0; i < n; i++) {
      tri.addAll([v(i, j), v(i + 1, j), v(i + 1, j + 1)]);
      tri.addAll([v(i, j), v(i + 1, j + 1), v(i, j + 1)]);
      regions.addAll([region(i, j), region(i, j)]);
    }
  }
  final nt = tri.length ~/ 3;
  return FieldMapDto(
    quantity: FieldQuantityDto.electricField,
    symbol: '|E|',
    unit: 'V/m',
    xs: Float64List.fromList(xs),
    ys: Float64List.fromList(ys),
    triangles: Uint32List.fromList(tri),
    values: Float64List.fromList([for (var t = 0; t < nt; t++) t.toDouble()]),
    regions: Uint32List.fromList(regions),
    min: 0,
    max: nt - 1.0,
    outlines: Float64List(0),
    trianglesSolved: nt,
  );
}

/// Unshaded (face) triangles and their count.
int faces(Field3dBody b) => b.shaded.where((s) => !s).length;

void main() {
  test(
    'planar: two end faces in the field colours, walls along the outer edges',
    () {
      // 2×2 squares, regions 0 (left) and 1 (right): 8 triangles, 8 outer edges, 2 region edges.
      final map = gridMap(2);
      final b = Field3dBody(
        map,
        ColorScale.linear,
        kind: Field3dKind.planar,
        depth: 2e-3,
      );
      // Faces 2·8 + region ribbons (8 outer + 2 inner edges)·2 faces·2 + walls 8 edges·6·2.
      expect(b.triangleCount, 16 + 40 + 96);
      expect(faces(b), 16 + 40);
      // The first 8 triangles are the front face (z = +1 mm) in the colours of the 2D image.
      final want = valueColors(map.values, ColorNormalizer(map.min, map.max));
      for (var t = 0; t < 8; t++) {
        expect(b.colors[t], want[t]);
        expect(b.normals[3 * t + 2], 1);
        for (var k = 0; k < 3; k++) {
          expect(b.xyz[9 * t + 3 * k + 2], 1e-3);
        }
      }
      // Every vertex lies in the box ±0.5 mm × ±0.5 mm × ±1 mm (ribbons stick out by 2 µm).
      var zMin = 0.0, zMax = 0.0;
      for (var i = 0; i < b.xyz.length; i += 3) {
        expect(b.xyz[i].abs(), lessThanOrEqualTo(0.5e-3 + 2.1e-6));
        expect(b.xyz[i + 1].abs(), lessThanOrEqualTo(0.5e-3 + 2.1e-6));
        zMin = math.min(zMin, b.xyz[i + 2]);
        zMax = math.max(zMax, b.xyz[i + 2]);
      }
      // The ribbons lie 0.1 µm (1e-4 of the size) above the faces.
      expect(zMin, closeTo(-1e-3, 1.1e-7));
      expect(zMax, closeTo(1e-3, 1.1e-7));
      // Wall normals point outwards: away from the centre, in the x–y plane.
      for (var t = 0; t < b.triangleCount; t++) {
        if (!b.shaded[t]) continue;
        final nx = b.normals[3 * t], ny = b.normals[3 * t + 1];
        expect(b.normals[3 * t + 2], 0);
        expect(nx * nx + ny * ny, closeTo(1, 1e-6));
        final cx = (b.xyz[9 * t] + b.xyz[9 * t + 3] + b.xyz[9 * t + 6]) / 3;
        final cy = (b.xyz[9 * t + 1] + b.xyz[9 * t + 4] + b.xyz[9 * t + 7]) / 3;
        expect(nx * cx + ny * cy, greaterThan(0));
      }
      expect(b.radius, closeTo(math.sqrt(3) * 1e-3 / math.sqrt(2) * 1, 3e-6));
    },
  );

  test('back faces are dropped and the rest is drawn back to front', () {
    final b = Field3dBody(
      gridMap(2),
      ColorScale.linear,
      kind: Field3dKind.planar,
      depth: 2e-3,
    );
    // From the front only the front face and its ribbons face the camera (walls are edge-on).
    final front = b.frame(0, 0, 1e5, Offset.zero);
    expect(front.triangles, 8 + 20);
    // From the back (yaw = π) the back face, same count.
    expect(b.frame(math.pi, 0, 1e5, Offset.zero).triangles, 8 + 20);
    // From straight above (pitch = π/2) only the top wall (6 pieces · 2 halves · 2 edges) and
    // nothing else.
    expect(b.frame(0, math.pi / 2, 1e5, Offset.zero).triangles, 24);
    // From the starting view: front face, right wall and top wall; the front face is drawn
    // last because it is nearest.
    final f = b.frame(field3dYaw, field3dPitch, 1e5, Offset.zero);
    expect(f.triangles, 8 + 20 + 24 + 24);
    expect(f.colors.length, 3 * f.triangles);
  });

  test(
    'axisymmetric: body of revolution with a 90° cut-away facing the camera',
    () {
      // 2×2 squares r ∈ [0, 1 mm], z ∈ [0, 1 mm]: 8 outer edges, 2 on the axis (no surface).
      final b = Field3dBody(
        gridMap(2),
        ColorScale.linear,
        kind: Field3dKind.axisymmetric,
      );
      // Cut faces 2·8, ribbons (8 + 2)·2·2, surfaces 6 edges·48 steps·2.
      expect(b.triangleCount, 16 + 40 + 576);
      for (var i = 0; i < b.xyz.length; i += 3) {
        final x = b.xyz[i], y = b.xyz[i + 1], z = b.xyz[i + 2];
        // Radius at most 1 mm (+ ribbon half width), height ±0.5 mm about the centre.
        expect(math.sqrt(x * x + z * z), lessThanOrEqualTo(1e-3 + 2.1e-6));
        expect(y.abs(), lessThanOrEqualTo(0.5e-3 + 2.1e-6));
        // Nothing in the cut-away quadrant x > 0, z > 0 (cut faces lie on x = 0 and z = 0).
        expect(x > 1e-6 && z > 1e-6, isFalse, reason: '($x, $z)');
      }
      // Both cut faces face the starting camera: 2·8 face triangles visible.
      final f = b.frame(field3dYaw, field3dPitch, 1e5, Offset.zero);
      var cut = 0;
      for (var t = 0; t < 16; t++) {
        final nx = b.normals[3 * t], nz = b.normals[3 * t + 2];
        final nw =
            math.sin(field3dPitch) * 0 +
            math.cos(field3dPitch) *
                (-math.sin(field3dYaw) * nx + math.cos(field3dYaw) * nz);
        if (nw > 0) cut++;
      }
      expect(cut, 16);
      expect(f.triangles, greaterThan(16));
    },
  );

  test('hiding the surroundings leaves the inner region as a free body', () {
    // 3×3 squares, the middle one is region 1, the rest region 0 (reaches the boundary).
    final map = regionGrid(3, (i, j) => i == 1 && j == 1 ? 1 : 0);
    final b = Field3dBody(
      map,
      ColorScale.linear,
      kind: Field3dKind.planar,
      depth: 1e-3,
      hideOuter: true,
    );
    expect(b.hidden, {0});
    // Faces 2·2, ribbons 4 edges·2·2, walls 4 edges·6·2.
    expect(b.triangleCount, 4 + 16 + 48);
    // A map whose every region reaches the boundary hides nothing.
    final all = Field3dBody(
      gridMap(2),
      ColorScale.linear,
      kind: Field3dKind.planar,
      hideOuter: true,
    );
    expect(all.hidden, isEmpty);
    expect(all.triangleCount, 16 + 40 + 96);
  });

  testWidgets('2D/3D switch, rotation by drag, reset by double tap', (
    tester,
  ) async {
    await tester.pumpWidget(
      l10nApp(
        home: Scaffold(
          body: SizedBox(
            width: 800,
            height: 500,
            child: FieldMapPanel(map: gridMap(4), kind: Field3dKind.planar),
          ),
        ),
      ),
    );
    expect(find.byKey(const Key('field.view')), findsOneWidget);
    expect(find.byKey(const Key('field.view3d')), findsNothing);
    await tester.tap(find.byKey(const Key('field.dim.3d')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('field.view')), findsNothing);
    expect(find.byKey(const Key('field.view3d')), findsOneWidget);
    // Per-length result: extruded by the size of the cross-section (1 mm).
    expect(
      tester.widget<Text>(find.byKey(const Key('field.view3d.info'))).data,
      contains('1 mm'),
    );
    expect(find.byKey(const Key('field.legend.unit')), findsOneWidget);
    Field3dViewState state() =>
        tester.state<Field3dViewState>(find.byKey(const Key('field.view3d')));
    expect(state().yaw, field3dYaw);
    await tester.drag(
      find.byKey(const Key('field.view3d.image')),
      const Offset(100, 0),
    );
    await tester.pumpAndSettle();
    expect(state().yaw, greaterThan(field3dYaw + 0.5));
    await tester.tap(find.byKey(const Key('field.view3d.image')));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.byKey(const Key('field.view3d.image')));
    await tester.pumpAndSettle();
    expect(state().yaw, field3dYaw);
    // Hiding the surroundings rebuilds the body.
    await tester.tap(find.byKey(const Key('field.hideOuter')));
    await tester.pumpAndSettle();
    expect(state().body, isNotNull);
    await tester.tap(find.byKey(const Key('field.dim.2d')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('field.view')), findsOneWidget);
  });

  testWidgets('a model length out of proportion is shortened for the view', (
    tester,
  ) async {
    await tester.pumpWidget(
      l10nApp(
        home: Scaffold(
          body: SizedBox(
            width: 800,
            height: 500,
            child: FieldMapPanel(
              keyPrefix: 'geo',
              map: gridMap(2),
              kind: Field3dKind.planar,
              depth: 1,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('geo.dim.3d')));
    await tester.pumpAndSettle();
    final info = tester
        .widget<Text>(find.byKey(const Key('geo.view3d.info')))
        .data!;
    // 1 m against a 1 mm cross-section: shown as 3 mm.
    expect(info, contains('1 m'));
    expect(info, contains('3 mm'));
  });
}

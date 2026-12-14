// The first field image shows the conductors (B15): fieldMapSupport finds the non-zero part
// of a current-density map, FieldMapView zooms to it, and contour lines are preselected only
// for field quantities. The maps are synthetic test data (fixtures.dart), not field solutions.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/field2d/field_controller.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/widgets/field_map_view.dart';
import 'package:material_ui/material_ui.dart';

import 'fixtures.dart';

/// gridMap(8) on [0, 1 mm]² with values only in the squares i, j in [i0, i0 + 1]: a small
/// "conductor" in air.
FieldMapDto conductorMap(int i0) {
  final g = gridMap(8);
  final values = Float64List(g.values.length);
  for (var j = i0; j <= i0 + 1; j++) {
    for (var i = i0; i <= i0 + 1; i++) {
      final s = j * 8 + i;
      values[2 * s] = 5;
      values[2 * s + 1] = 7;
    }
  }
  return FieldMapDto(
    quantity: g.quantity,
    symbol: g.symbol,
    unit: g.unit,
    xs: g.xs,
    ys: g.ys,
    triangles: g.triangles,
    values: values,
    regions: g.regions,
    min: 0,
    max: 7,
    outlines: g.outlines,
    trianglesSolved: g.trianglesSolved,
  );
}

void main() {
  test('fieldMapSupport is the box of the non-zero triangles', () {
    final r = fieldMapSupport(conductorMap(3))!;
    expect(r.left, closeTo(0.375e-3, 1e-12));
    expect(r.right, closeTo(0.625e-3, 1e-12));
    expect(r.top, closeTo(0.375e-3, 1e-12));
    expect(r.bottom, closeTo(0.625e-3, 1e-12));
    // Non-zero nearly everywhere: nothing to zoom to.
    expect(fieldMapSupport(gridMap(4)), isNull);
  });

  test('contour lines are preselected for field quantities only', () {
    expect(isoLinesByDefault(FieldQuantityDto.currentDensity), isFalse);
    expect(isoLinesByDefault(FieldQuantityDto.lossDensity), isFalse);
    expect(isoLinesByDefault(FieldQuantityDto.fluxDensity), isTrue);
    expect(isoLinesByDefault(FieldQuantityDto.vectorPotential), isTrue);
  });

  Future<FieldMapViewState> pumpView(WidgetTester tester, Rect? focus) async {
    tester.view.physicalSize = const Size(600, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const key = Key('view');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FieldMapView(key: key, map: conductorMap(0), focus: focus),
        ),
      ),
    );
    return tester.state<FieldMapViewState>(find.byKey(key));
  }

  testWidgets(
    'a new map with a focus is zoomed onto it, double click shows all',
    (tester) async {
      final map = conductorMap(0);
      final state = await pumpView(tester, fieldMapSupport(map));
      // Conductor box 0.25 mm of a 1 mm map, margin a third per side: about 1/(0.25·5/3) = 2.4.
      expect(state.zoom, closeTo(2.4, 0.5));
      // The conductor sits at the lower left: the map moves right and up to centre it.
      expect(state.pan.dx, greaterThan(0));
      expect(state.pan.dy, lessThan(0));
      await tester.tap(find.byType(FieldMapView));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.byType(FieldMapView));
      await tester.pumpAndSettle();
      expect(state.zoom, 1);
      expect(state.pan, Offset.zero);
    },
  );

  testWidgets('without a focus the whole map is shown', (tester) async {
    final state = await pumpView(tester, null);
    expect(state.zoom, 1);
    expect(state.pan, Offset.zero);
  });
}

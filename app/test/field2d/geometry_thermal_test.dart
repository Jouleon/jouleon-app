// Thermal (F6) solve of a free-geometry model from the editor (follow-up of #189): heat
// sources q and thermal boundary conditions are written, read back and solved in Rust.
// Needs `cargo build -p jouleon-ffi` first (see test/support/rust_library.dart).
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/field2d/geometry_controller.dart';
import 'package:jouleon/src/features/field2d/geometry_model.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';

import '../support/rust_library.dart';

/// Heated rod: R = 5 mm, λ = 2 W/(m·K), q = 1e6 W/m³, surface at 40 °C.
const rod = GeoModel(
  materials: [GeoMaterial(name: 'm', lambda: 2, q: 1e6)],
  shapes: [
    GeoShape(
      id: 1,
      name: 'rod',
      kind: GeoShapeKind.circle,
      material: 'm',
      radius: 5e-3,
    ),
  ],
  thermalBoundaries: [
    GeoThermalBoundary(
      name: 'skin',
      shape: 'rod',
      kind: GeoThermalKind.fixedTemperature,
      t: 40,
    ),
  ],
);

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  test('q and thermal boundaries survive the JSON round trip', () {
    final (back, notes) = GeoModel.fromJsonText(rod.toJsonText());
    expect(notes, isEmpty);
    expect(back.materials.single.q, 1e6);
    expect(back.thermalBoundaries.single.kind, GeoThermalKind.fixedTemperature);
    expect(back.thermalBoundaries.single.t, 40);
    expect(back.toJsonText(), rod.toJsonText());
    final conv = rod.copyWith(
      thermalBoundaries: [
        const GeoThermalBoundary(name: 'c', shape: 'rod', h: 25, t: 30),
      ],
    );
    final (c, _) = GeoModel.fromJsonText(conv.toJsonText());
    expect(c.thermalBoundaries.single.kind, GeoThermalKind.convection);
    expect(c.thermalBoundaries.single.h, 25);
  });

  test('F6 solve of the editor model matches the closed form', () async {
    expect(customQuantities(CustomSolveKind.thermal), [
      FieldQuantityDto.temperature,
    ]);
    final r = await field2DCustomSolveControlled(
      modelJson: rod.toJsonText(),
      solve: const CustomSolveDto(
        kind: CustomSolveKind.thermal,
        currentPeak: 0,
        quantity: FieldQuantityDto.temperature,
      ),
      maxTriangles: 3000,
      isoLines: 6,
      control: FieldControl(),
    );
    // T(0) = T_s + q·R²/(4λ) = 40 + 1e6·25e-6/8 = 43.125 °C (Incropera §3.5).
    expect(r.maps.nodal.max, closeTo(43.125, 0.05));
  });
}

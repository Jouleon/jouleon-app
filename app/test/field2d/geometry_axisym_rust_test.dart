// Free-geometry solves of v2.9.0 (#279–#281) through the real Rust library, with the model
// written by the editor (GeoModel.toJsonText): an axisymmetric F2 loop, the axisymmetric F4 of
// concentric spheres (#308 A5), the F6 heat flux map of a plane wall with conditions on
// segments, the L(I) table of a non-linear material and a DXF import read back as editor
// shapes.
// Needs `cargo build -p jouleon-ffi` first (see test/support/rust_library.dart).
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/field2d/field_controller.dart';
import 'package:jouleon/src/features/field2d/geometry_controller.dart';
import 'package:jouleon/src/features/field2d/geometry_model.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';

import '../support/rust_library.dart';

/// μ0 in H/m (CODATA 2018).
const mu0 = 1.25663706212e-6;

/// One-turn loop of radius R = 20 mm, wire radius a = 2 mm, in an air box (r ≤ 80 mm,
/// |z| ≤ 80 mm) with A = 0 on the box, as the custom case `field2d/custom-axisym-loop-l`.
GeoModel loop({List<BhPoint>? bh}) => GeoModel(
  axisymmetric: true,
  materials: [
    const GeoMaterial(name: 'air'),
    GeoMaterial(name: 'core', sigma: 5.8e7, bhCurve: bh),
  ],
  shapes: const [
    GeoShape(
      id: 0,
      name: 'box',
      kind: GeoShapeKind.rectangle,
      material: 'air',
      rect: [0, -0.08, 0.08, 0.08],
    ),
    GeoShape(
      id: 1,
      name: 'wire',
      kind: GeoShapeKind.circle,
      material: 'core',
      center: [0.02, 0],
      radius: 0.002,
      segments: 64,
    ),
  ],
  conductors: const [
    GeoConductor(name: 'loop', shapes: ['wire'], turns: 1),
  ],
  dirichletShape: 'box',
  maxElementSize: 0.002,
);

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  const api = FieldApi();

  test('axisymmetric F2: L of a loop against Rosa/Grover, flux map', () async {
    final m = loop();
    // The model survives the editor's JSON round trip.
    expect(GeoModel.fromJsonText(m.toJsonText()).$1.toJson(), m.toJson());
    final s = GeometryState(model: m, quantity: FieldQuantityDto.magneticFlux);
    final r = await api.customSolve(
      m.toJsonText(),
      customSolveDto(s),
      maxTriangles: 3000,
      isoLines: 8,
      control: api.newControl(),
    );
    expect(r.axisymmetric, isTrue);
    expect(r.maps.map.quantity, FieldQuantityDto.magneticFlux);
    expect(r.maps.isoLines, isNotEmpty);
    // L = μ0·R·[(1 + a²/8R²)·ln(8R/a) − 7/4 + a²/24R²] (Rosa & Grover 1912; Grover,
    // Inductance Calculations, 1946). Both deviations of this model lower L: the A = 0 wall
    // at 4R by about 0.9 % (μ0·π·R⁴/(2·D³), crates/jouleon-fem2d/tests/
    // axisymmetric_convergence.rs) and the coarse mesh (h = 2 mm, second order) by about 1 %;
    // measured −1.8 % (v2.9.0). So L must lie in [−3 %, +0.1 %] of the formula.
    const rr = 0.02, a = 0.002;
    final grover =
        mu0 *
        rr *
        ((1 + a * a / (8 * rr * rr)) * math.log(8 * rr / a) -
            1.75 +
            a * a / (24 * rr * rr));
    expect(r.lHPerM.single, inInclusiveRange(0.97 * grover, 1.001 * grover));
  });

  test('axisymmetric F4: whole-body C of concentric spheres (Gauss)', () async {
    // Ball a = 10 mm at 100 V, oil ε_r = 2.2 to b = 20 mm, grounded shell to 22 mm, drawn as
    // half discs (128 chords) in the r–z half plane. C = 4π·ε0·ε_r·a·b/(b − a) = 4.8957 pF
    // from Gauss's law; the inscribed polygons and the 0.8 mm mesh stay inside 0.5 % (the
    // reference case field2d/custom-axisym-spheres-c allows 0.3 % with the same mesh).
    const eps0 = 8.8541878128e-12;
    List<List<double>> halfDisc(double r) => [
      for (var k = 0; k <= 128; k++)
        k == 0 || k == 128
            ? [0.0, r * math.sin(-math.pi / 2 + math.pi * k / 128)]
            : [
                r * math.cos(-math.pi / 2 + math.pi * k / 128),
                r * math.sin(-math.pi / 2 + math.pi * k / 128),
              ],
    ];
    final m = GeoModel(
      axisymmetric: true,
      airBox: false,
      materials: const [
        GeoMaterial(name: 'copper', sigma: 5.8e7),
        GeoMaterial(name: 'oil', epsR: 2.2),
      ],
      shapes: [
        GeoShape(
          id: 0,
          name: 'ball',
          kind: GeoShapeKind.polygon,
          material: 'copper',
          vertices: halfDisc(0.01),
          electrode: GeoElectrode.electrode,
          voltage: 100,
        ),
        GeoShape(
          id: 1,
          name: 'dielectric',
          kind: GeoShapeKind.polygon,
          material: 'oil',
          vertices: halfDisc(0.02),
        ),
        GeoShape(
          id: 2,
          name: 'shell',
          kind: GeoShapeKind.polygon,
          material: 'copper',
          vertices: halfDisc(0.022),
          electrode: GeoElectrode.ground,
        ),
      ],
      maxElementSize: 0.0008,
    );
    final s = GeometryState(
      model: m,
      solveKind: CustomSolveKind.electrostatic,
      quantity: FieldQuantityDto.electricField,
    );
    expect(s.solveAllowed, isTrue);
    final r = await api.customSolve(
      m.toJsonText(),
      customSolveDto(s),
      maxTriangles: 3000,
      isoLines: 4,
      control: api.newControl(),
    );
    expect(r.axisymmetric, isTrue);
    expect(r.electrodeNames, ['ball']);
    const a = 0.01, b = 0.02;
    const c = 4 * math.pi * eps0 * 2.2 * a * b / (b - a);
    expect(r.cFPerM.single, closeTo(c, 0.005 * c));
    expect(r.maps.map.quantity, FieldQuantityDto.electricField);
  });

  test('L(I) of a non-linear loop: low current matches the linear L', () async {
    // A "material" with μ_r = 1 up to 1e6 A/m (B = μ0·H) is linear over the range: its L(I)
    // must equal the linear L of the same loop at every current.
    final bh = [
      for (final h in [0.0, 1e5, 1e6]) (h: h, b: mu0 * h),
    ];
    final m = loop(bh: bh);
    final linear = await api.customSolve(
      loop().toJsonText(),
      customSolveDto(GeometryState(model: loop())),
      maxTriangles: 1000,
      isoLines: 0,
      control: api.newControl(),
    );
    final s = GeometryState(
      model: m,
      solveKind: CustomSolveKind.inductanceCurve,
      curveMax: 2,
      curvePoints: 2,
    );
    final r = await api.customSolve(
      m.toJsonText(),
      customSolveDto(s),
      maxTriangles: 1000,
      isoLines: 0,
      control: api.newControl(),
    );
    final c = r.inductanceCurves.single;
    expect(c.coil, 'loop');
    expect(c.currentA, [1.0, 2.0]);
    for (final l in c.lApparentHPerM) {
      expect(l, closeTo(linear.lHPerM.single, 1e-3 * linear.lHPerM.single));
    }
  });

  test('F6 heat flux of a plane wall with conditions on segments', () async {
    // Wall 5 mm thick, 3 mm high, λ = 2.5 W/(m·K), 80 °C on x = 0 and 20 °C on x = L, the
    // other sides adiabatic: |q| = λ·ΔT/L = 30 kW/m² everywhere (Incropera §3.1), heat flow
    // per unit depth q·h = 90 W/m through each face (leaving at the cold face).
    const l = 5e-3, h = 3e-3, lambda = 2.5;
    const m = GeoModel(
      materials: [GeoMaterial(name: 'wall', lambda: lambda)],
      shapes: [
        GeoShape(
          id: 0,
          name: 'w',
          kind: GeoShapeKind.rectangle,
          material: 'wall',
          rect: [0, 0, l, h],
        ),
      ],
      boundaries: [
        GeoBoundary(
          name: 'hot',
          onSegment: true,
          from: [0, 0],
          to: [0, h],
          kind: GeoBoundaryKind.fixedTemperature,
          t: 80,
        ),
        GeoBoundary(
          name: 'cold',
          onSegment: true,
          from: [l, 0],
          to: [l, h],
          kind: GeoBoundaryKind.fixedTemperature,
          t: 20,
        ),
        GeoBoundary(name: 'rest', shape: 'w', kind: GeoBoundaryKind.neumann),
      ],
      maxElementSize: 0.5e-3,
    );
    final s = GeometryState(
      model: m,
      solveKind: CustomSolveKind.thermal,
      quantity: FieldQuantityDto.heatFluxDensity,
    );
    final r = await api.customSolve(
      m.toJsonText(),
      customSolveDto(s),
      maxTriangles: 5000,
      isoLines: 4,
      control: api.newControl(),
    );
    const q = lambda * 60 / l;
    expect(r.maps.map.quantity, FieldQuantityDto.heatFluxDensity);
    for (final v in r.maps.map.values) {
      expect(v, closeTo(q, 1e-6 * q));
    }
    expect(r.tMaxC, closeTo(80, 1e-9));
    expect(r.tMinC, closeTo(20, 1e-9));
    final heat = {for (final b in r.boundaryHeat) b.name: b.heatW};
    expect(heat['cold'], closeTo(q * h, 1e-6 * q * h));
    expect(heat['hot'], closeTo(-q * h, 1e-6 * q * h));
  });

  test('a DXF circle becomes an editor shape in m', () async {
    const body = '0\nCIRCLE\n8\nwire\n10\n2.5\n20\n-1.0\n30\n0\n40\n0.75\n';
    const text = '0\nSECTION\n2\nENTITIES\n${body}0\nENDSEC\n0\nEOF\n';
    final imp = await api.dxfImport(text, 1e-3);
    final d = imp.shapes.single;
    expect(d.layer, 'wire');
    final s = GeoShape.fromJson(
      jsonDecode(d.geometryJson) as Map,
      id: 0,
      name: 'dxf_wire_1',
    );
    expect(s.kind, GeoShapeKind.circle);
    expect(s.center[0], closeTo(2.5e-3, 1e-15));
    expect(s.center[1], closeTo(-1e-3, 1e-15));
    expect(s.radius, closeTo(0.75e-3, 1e-15));
  });
}

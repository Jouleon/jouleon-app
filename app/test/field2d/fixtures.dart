// Test data for the field page (no Rust): a synthetic field map on a square grid and a fake
// bridge. The values are arbitrary test data, not a field solution.
import 'dart:async';
import 'dart:typed_data';

import 'package:jouleon/src/features/field2d/field_controller.dart';
import 'package:jouleon/src/rust/api.dart';

/// Map on the unit square [0, size]² (m) split into n × n squares of two triangles each
/// (2n² triangles); value of triangle t is t (A/m²), regions: left half 0, right half 1.
FieldMapDto gridMap(int n, {double size = 1e-3}) {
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
      final r = i < n ~/ 2 ? 0 : 1;
      tri.addAll([v(i, j), v(i + 1, j), v(i + 1, j + 1)]);
      tri.addAll([v(i, j), v(i + 1, j + 1), v(i, j + 1)]);
      regions.addAll([r, r]);
    }
  }
  final nt = tri.length ~/ 3;
  return FieldMapDto(
    quantity: FieldQuantityDto.currentDensity,
    symbol: '|J|',
    unit: 'A/m^2',
    xs: Float64List.fromList(xs),
    ys: Float64List.fromList(ys),
    triangles: Uint32List.fromList(tri),
    values: Float64List.fromList([for (var t = 0; t < nt; t++) t.toDouble()]),
    regions: Uint32List.fromList(regions),
    min: 0,
    max: nt - 1.0,
    outlines: Float64List.fromList([
      0,
      0,
      size,
      0,
      size / 2,
      0,
      size / 2,
      size,
    ]),
    trianglesSolved: 4 * nt,
  );
}

/// R_ac sweep with F_R = 1 + f/1 MHz at the given frequencies (test data).
RacSweepDto fakeSweep(List<double> freqs) => RacSweepDto(
  rDcOhmPerM: 0.02,
  points: [
    for (final f in freqs)
      RacPointDto(
        fHz: f,
        rAcOhmPerM: 0.02 * (1 + f / 1e6),
        lAcHPerM: 2e-7,
        fR: 1 + f / 1e6,
        deltaSkinM: 1e-4,
      ),
  ],
);

/// Two straight contour lines across the grid map (test data).
List<IsoLineDto> fakeIsoLines({double size = 1e-3}) => [
  IsoLineDto(
    level: 1,
    segments: Float64List.fromList([0, size / 3, size, size / 3]),
  ),
  IsoLineDto(
    level: 2,
    segments: Float64List.fromList([0, 2 * size / 3, size, 2 * size / 3]),
  ),
];

/// [map] with a nodal field and [fakeIsoLines].
FieldMapsDto fakeMaps(FieldMapDto map) => FieldMapsDto(
  map: map,
  nodal: NodalFieldDto(
    quantity: FieldQuantityDto.vectorPotential,
    unit: 'Wb/m',
    values: Float64List(map.xs.length),
    min: 0,
    max: 3,
  ),
  isoLines: fakeIsoLines(),
);

/// Control whose cancel the test can see; progress set by the test.
class FakeFieldControl implements FieldRunControl {
  bool cancelled = false;

  @override
  FieldProgress progress = FieldProgress(
    fraction: 0.5,
    step: BigInt.zero,
    steps: BigInt.one,
    iteration: BigInt.from(7),
  );

  @override
  void cancel() => cancelled = true;
}

/// Bridge whose results the test controls; records the requests and the controls.
class FakeFieldApi extends FieldApi {
  final mapRequests = <(EddyTemplateDto, double, FieldQuantityDto)>[];
  final sweepRequests = <(EddyTemplateDto, List<double>, int)>[];
  final esRequests = <ElectrostaticTemplateDto>[];
  final controls = <FakeFieldControl>[];
  Completer<FieldMapDto>? pendingMap;
  FieldMapDto map = gridMap(4);

  @override
  FieldRunControl newControl() {
    final c = FakeFieldControl();
    controls.add(c);
    return c;
  }

  @override
  Future<FieldMapsDto> eddyFieldMap(
    EddyTemplateDto template, {
    required double f,
    required FieldQuantityDto quantity,
    required double currentPeak,
    required int refinement,
    required int maxTriangles,
    required int isoLines,
    required FieldRunControl control,
  }) async {
    mapRequests.add((template, f, quantity));
    final m = pendingMap != null ? await pendingMap!.future : map;
    if ((control as FakeFieldControl).cancelled) {
      throw 'cancelled by the caller';
    }
    return fakeMaps(m);
  }

  @override
  Future<RacSweepDto> racSweep(
    EddyTemplateDto template,
    List<double> frequencies,
    int refinement, {
    required FieldRunControl control,
  }) async {
    sweepRequests.add((template, frequencies, refinement));
    return fakeSweep(frequencies);
  }

  @override
  Future<ElectrostaticMapsDto> electrostatic(
    ElectrostaticTemplateDto template, {
    required FieldQuantityDto quantity,
    required double voltage,
    required int refinement,
    required int maxTriangles,
    required int isoLines,
    required FieldRunControl control,
  }) async {
    esRequests.add(template);
    final micro = template.kind == ElectrostaticTemplateKind.microstrip;
    return ElectrostaticMapsDto(
      cFPerM: 1.2e-10,
      epsEff: micro ? 3.3 : null,
      z0Ohm: micro ? 50 : null,
      maps: fakeMaps(map),
    );
  }
}

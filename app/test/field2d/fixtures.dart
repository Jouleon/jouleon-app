// Test data for the field page (no Rust): a synthetic field map on a square grid and a fake
// bridge. The values are arbitrary test data, not a field solution.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:jouleon/src/features/field2d/field_controller.dart';
import 'package:jouleon/src/features/field2d/geometry_files.dart';
import 'package:jouleon/src/features/results/results_providers.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/field_probe.dart';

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

  final thermalRequests = <(ThermalTemplateDto, ThermalSourceDto, int)>[];
  Completer<void>? pendingThermal;

  @override
  Future<ThermalResultDto> thermal(
    ThermalTemplateDto template,
    ThermalSourceDto source, {
    required int refinement,
    required int maxTriangles,
    required int isoLines,
    required FieldRunControl control,
  }) async {
    thermalRequests.add((template, source, refinement));
    if (pendingThermal != null) await pendingThermal!.future;
    if ((control as FakeFieldControl).cancelled) {
      throw 'cancelled by the caller';
    }
    return ThermalResultDto(
      tMaxC: 81.25,
      tMinC: 40.5,
      conductorTC: 80,
      sourceWPerM: 2.5,
      energyBalanceErrorWPerM: 1e-12,
      boundaries: const [
        ThermalBoundaryHeatDto(
          kind: ThermalBoundaryKindDto.fixedTemperature,
          tC: 40,
          heatWPerM: 2,
        ),
        ThermalBoundaryHeatDto(
          kind: ThermalBoundaryKindDto.convection,
          tC: 25,
          h: 10,
          heatWPerM: 0.5,
        ),
      ],
      rOhmPerM: source.kind == ThermalSourceKind.uniform ? null : 5.5e-3,
      maps: fakeMaps(map),
    );
  }

  final transientRequests =
      <(TransientTemplateDto, TransientDriveDto, TransientLimitsDto)>[];
  final transientSources = <FakeTransientSource>[];

  @override
  Future<TransientRunResult> transient(
    TransientTemplateDto template,
    TransientDriveDto drive, {
    required int refinement,
    required TransientLimitsDto limits,
    required FieldRunControl control,
  }) async {
    transientRequests.add((template, drive, limits));
    final src = FakeTransientSource();
    transientSources.add(src);
    return TransientRunResult(
      source: src,
      summary: const FieldTransientSummaryDto(
        steps: 100,
        vertices: 50,
        triangles: 80,
        iEndA: 9.5,
        vEndV: 0.05,
        pEndW: 0.9,
        wMagEndJ: 2e-3,
        wNumEndJ: 1e-6,
      ),
    );
  }

  /// Models sent to [customCheck]; [checkError] makes the check fail with that text.
  final checkRequests = <String>[];
  String? checkError;

  @override
  Future<CustomCheckDto> customCheck(String modelJson) async {
    checkRequests.add(modelJson);
    if (checkError != null) throw checkError!;
    return const CustomCheckDto(
      vertices: 400,
      triangles: 700,
      shapes: [],
      coils: ['Spule'],
      electrodes: ['Innenleiter'],
      planar: true,
    );
  }

  final solveRequests = <(String, CustomSolveDto)>[];

  @override
  Future<CustomSolveResultDto> customSolve(
    String modelJson,
    CustomSolveDto solve, {
    required int maxTriangles,
    required int isoLines,
    required FieldRunControl control,
  }) async {
    solveRequests.add((modelJson, solve));
    final axi =
        (jsonDecode(modelJson) as Map)['model_kind']['kind'] == 'axisymmetric';
    final thermal = solve.kind == CustomSolveKind.thermal;
    return CustomSolveResultDto(
      coilNames: const ['Spule'],
      lHPerM: Float64List.fromList([2.5e-7]),
      electrodeNames: const [],
      cFPerM: Float64List(0),
      axisymmetric: axi,
      inductanceCurves: [
        if (solve.kind == CustomSolveKind.inductanceCurve)
          InductanceCurveDto(
            coil: 'Spule',
            currentA: solve.bhCurrents,
            fluxLinkageWbPerM: Float64List.fromList([
              for (final i in solve.bhCurrents) 1e-6 * i,
            ]),
            lApparentHPerM: Float64List.fromList([
              for (final _ in solve.bhCurrents) 1e-6,
            ]),
            lDifferentialHPerM: Float64List.fromList([
              for (final _ in solve.bhCurrents) 0.5e-6,
            ]),
            newtonIterations: 12,
          ),
      ],
      tMaxC: thermal ? 85.5 : null,
      tMinC: thermal ? 40 : null,
      sourceW: thermal ? 12 : null,
      boundaryHeat: [
        if (thermal) const NamedHeatFlowDto(name: 'Kühlkörper', heatW: 12),
      ],
      maps: fakeMaps(map),
    );
  }

  final customTransientRequests =
      <(String, String?, double, TransientDriveDto)>[];

  @override
  Future<TransientRunResult> customTransient(
    String modelJson, {
    String? coil,
    required double rDc,
    required TransientDriveDto drive,
    required TransientLimitsDto limits,
    required FieldRunControl control,
  }) async {
    customTransientRequests.add((modelJson, coil, rDc, drive));
    final src = FakeTransientSource();
    transientSources.add(src);
    return TransientRunResult(
      source: src,
      summary: const FieldTransientSummaryDto(
        steps: 100,
        vertices: 50,
        triangles: 80,
        iEndA: 4.5,
        vEndV: 0.05,
        pEndW: 0.2,
        wMagEndJ: 1e-3,
        wNumEndJ: 1e-6,
      ),
    );
  }

  /// DXF imports: (text, scale); [dxf] answers them (shape geometry in drawing units × scale).
  final dxfRequests = <(String, double)>[];
  DxfImportDto Function(double scale) dxf = (scale) => DxfImportDto(
    shapes: [
      DxfShapeDto(
        layer: 'CORE',
        geometryJson: jsonEncode({
          'type': 'rectangle',
          'x0': 0.0,
          'y0': 0.0,
          'x1': 10 * scale,
          'y1': 5 * scale,
        }),
      ),
      DxfShapeDto(
        layer: 'CORE',
        geometryJson: jsonEncode({
          'type': 'circle',
          'center': [2 * scale, 2 * scale],
          'radius': scale,
          'segments': 48,
        }),
      ),
    ],
    insunits: 4,
    suggestedScale: 1e-3,
    openChains: 1,
    skipped: const ['TEXT: 2'],
  );

  @override
  Future<DxfImportDto> dxfImport(String text, double scale) async {
    dxfRequests.add((text, scale));
    return dxf(scale);
  }

  final gmshSolveRequests =
      <
        ({
          bool axisymmetric,
          GmshSolveKind kind,
          List<GmshMaterialDto> regions,
          List<GmshBoundarySetupDto> boundaries,
          double current,
          FieldQuantityDto quantity,
        })
      >[];

  @override
  Future<CustomSolveResultDto> gmshSolve(
    String text,
    double scale, {
    required bool axisymmetric,
    required GmshSolveKind kind,
    required List<GmshMaterialDto> regions,
    required List<GmshBoundarySetupDto> boundaries,
    required double currentPeak,
    required FieldQuantityDto quantity,
    required FieldRunControl control,
  }) async {
    gmshSolveRequests.add((
      axisymmetric: axisymmetric,
      kind: kind,
      regions: regions,
      boundaries: boundaries,
      current: currentPeak,
      quantity: quantity,
    ));
    final thermal = kind == GmshSolveKind.thermal;
    return CustomSolveResultDto(
      coilNames: thermal ? const [] : const ['L1'],
      lHPerM: thermal ? Float64List(0) : Float64List.fromList([3e-6]),
      electrodeNames: const [],
      cFPerM: Float64List(0),
      axisymmetric: axisymmetric,
      inductanceCurves: const [],
      tMaxC: thermal ? 60 : null,
      tMinC: thermal ? 25 : null,
      sourceW: thermal ? 3 : null,
      boundaryHeat: [
        if (thermal) const NamedHeatFlowDto(name: 'bottom', heatW: 3),
      ],
      maps: fakeMaps(map),
    );
  }

  final gmshRequests = <(String, double)>[];
  final gmshSolves = <List<GmshRegionSetupDto>>[];

  @override
  Future<GmshPreviewDto> gmshPreview(String text, double scale) async {
    gmshRequests.add((text, scale));
    if (!text.startsWith(r'$MeshFormat')) throw 'msh: line 1: no mesh';
    return GmshPreviewDto(
      version: '4.1',
      vertices: 8,
      triangles: 6,
      regions: const [
        GmshRegionDto(id: 1, name: 'left', triangles: 2),
        GmshRegionDto(id: 2, name: 'gap', triangles: 2),
        GmshRegionDto(id: 3, triangles: 2),
      ],
      boundaries: const [GmshBoundaryDto(tag: 4, name: 'bottom', edges: 3)],
      skippedElements: 0,
      xs: Float64List.fromList([0, 1, 0]),
      ys: Float64List.fromList([0, 0, 1]),
      meshTriangles: Uint32List.fromList([0, 1, 2]),
      meshRegions: Uint32List.fromList([1]),
      outlines: Float64List.fromList([0, 0, 1, 0]),
    );
  }

  @override
  Future<CustomSolveResultDto> gmshElectrostatic(
    String text,
    double scale,
    List<GmshRegionSetupDto> regions, {
    required FieldQuantityDto quantity,
    required FieldRunControl control,
  }) async {
    gmshSolves.add(regions);
    return CustomSolveResultDto(
      coilNames: const [],
      lHPerM: Float64List(0),
      electrodeNames: const ['left'],
      cFPerM: Float64List.fromList([3.5e-11]),
      axisymmetric: false,
      inductanceCurves: const [],
      boundaryHeat: const [],
      maps: fakeMaps(map),
    );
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

  /// Field probe sessions opened by the page (one per shown result and first probe).
  final probeHandles = <FakeProbeHandle>[];

  /// Which open call made each handle: `eddy`, `es`, `custom`, `gmshEs`, `gmsh`.
  final probeOpens = <String>[];

  FakeProbeHandle _probe(String what, FieldProbeKind kind) {
    probeOpens.add(what);
    final h = FakeProbeHandle(kind);
    probeHandles.add(h);
    return h;
  }

  @override
  Future<FieldProbeHandle> probeEddyTemplate(
    EddyTemplateDto template, {
    required double f,
    required double currentPeak,
    required int refinement,
    required FieldRunControl control,
  }) async => _probe('eddy', FieldProbeKind.eddyCurrent);

  @override
  Future<FieldProbeHandle> probeElectrostaticTemplate(
    ElectrostaticTemplateDto template, {
    required double voltage,
    required int refinement,
    required FieldRunControl control,
  }) async => _probe('es', FieldProbeKind.electrostatic);

  @override
  Future<FieldProbeHandle> probeCustom(
    String modelJson,
    CustomSolveDto solve, {
    required FieldRunControl control,
  }) async => _probe(
    'custom',
    solve.kind == CustomSolveKind.electrostatic
        ? FieldProbeKind.electrostatic
        : FieldProbeKind.magnetostatic,
  );

  @override
  Future<FieldProbeHandle> probeGmshElectrostatic(
    String text,
    double scale,
    List<GmshRegionSetupDto> regions, {
    required FieldRunControl control,
  }) async => _probe('gmshEs', FieldProbeKind.electrostatic);

  @override
  Future<FieldProbeHandle> probeGmsh(
    String text,
    double scale, {
    required bool axisymmetric,
    required GmshSolveKind kind,
    required List<GmshMaterialDto> regions,
    required double currentPeak,
    required FieldRunControl control,
  }) async => _probe('gmsh', FieldProbeKind.magnetostatic);
}

/// Waveforms of a fake transient run (test data): four signals, three samples each.
class FakeTransientSource implements WaveformSource {
  bool disposed = false;

  @override
  double get period => 5e-4;

  @override
  int get sampleCount => 3;

  @override
  List<SignalInfo> get signals => const [
    SignalInfo(name: 'i(t)', unit: 'A', kind: SignalKind.portCurrent),
    SignalInfo(name: 'v(t)', unit: 'V', kind: SignalKind.portVoltage),
    SignalInfo(name: 'P(t)', unit: 'W', kind: SignalKind.power),
    SignalInfo(name: 'W_mag(t)', unit: 'J', kind: SignalKind.energy),
  ];

  @override
  DecimatedSeries decimate(int index, double xMin, double xMax, int width) =>
      DecimatedSeries(
        x: Float64List.fromList([0, 2.5e-4, 5e-4]),
        y: Float64List.fromList([0, index + 1.0, index + 0.5]),
        yMin: 0,
        yMax: index + 1.0,
      );

  @override
  void dispose() => disposed = true;
}

/// In-memory geometry files: [files] by path; the next open/save dialog answers [nextPath].
class MemoryGeometryFiles implements GeometryFileSystem {
  final files = <String, String>{};
  String? nextPath;
  final openRequests = <List<String>>[];

  @override
  Future<String?> pickOpen({
    required String label,
    required List<String> extensions,
  }) async {
    openRequests.add(extensions);
    return nextPath;
  }

  @override
  Future<String?> pickSave({required String suggestedName}) async => nextPath;

  @override
  Future<String> read(String path) async => files[path]!;

  @override
  Future<void> write(String path, String contents) async =>
      files[path] = contents;
}

/// Probe session whose values are test data: inside the grid map (x, y ≤ 1 mm) the
/// potential is 1000·x, the field (x, y)·1e3 with |field| 5 (arbitrary numbers); outside it
/// fails like Rust.
class FakeProbeHandle implements FieldProbeHandle {
  FakeProbeHandle(this.kind);

  @override
  final FieldProbeKind kind;

  final points = <(double, double)>[];
  bool disposed = false;

  @override
  Future<FieldProbeDto> probe(double x, double y) async {
    points.add((x, y));
    if (x < 0 || y < 0 || x > 1e-3 || y > 1e-3) {
      throw 'invalid parameter: point ($x, $y) m lies outside the mesh';
    }
    final eddy = kind == FieldProbeKind.eddyCurrent;
    return FieldProbeDto(
      x: x,
      y: y,
      kind: kind,
      region: x < 0.5e-3 ? 0 : 1,
      regionName: x < 0.5e-3 ? null : 'Kern',
      material: x < 0.5e-3 ? null : 'Ferrit',
      potential: 1000 * x,
      potentialIm: eddy ? -2e-6 : null,
      fieldX: 3e-3,
      fieldY: 4e-3,
      fieldXIm: eddy ? 1e-3 : null,
      fieldYIm: eddy ? 0 : null,
      fieldAbs: 5e-3,
    );
  }

  @override
  void dispose() => disposed = true;
}

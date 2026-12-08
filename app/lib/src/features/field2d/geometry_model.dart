// Editable free-geometry model of the "Geometrie" tab and its JSON form, which is the
// `jouleon_fem2d::custom::CustomModel` layout (version 1, lengths in m). This is data editing
// only: Rust builds, checks and solves the model (`field2d_custom_check`,
// `field2d_custom_solve_controlled`, `field2d_custom_transient_controlled`).
//
// The editor covers planar (depth l_z) and axisymmetric (x = r ≥ 0, y = z) models with
// rectangles, circles and polygons, named materials (σ, μ_r, ε_r, λ, q and an optional B-H
// curve), conductors made of one or more shapes (coil, direction, solid or stranded), an
// electrode role per shape, an optional air box, the A = 0 boundary on one shape and a list of
// boundary conditions on a shape or a straight segment (Dirichlet A, Neumann, convection, fixed
// temperature). Everything of a loaded file is kept except an electrode with several shapes,
// which is split into one per shape (the tab says so).
import 'dart:convert';

import '../../units.dart';
import '../../../l10n/l10n.dart';

/// Outline type of a shape.
enum GeoShapeKind { rectangle, circle, polygon }

/// Electrode role of a shape in F4.
enum GeoElectrode {
  /// Not an electrode (dielectric or other material).
  none,

  /// Electrode at its voltage; a row of the capacitance matrix.
  electrode,

  /// Ground electrode, 0 V.
  ground,
}

/// One point of a B-H curve: field strength H in A/m and flux density B in T.
typedef BhPoint = ({double h, double b});

/// A named material; `null` properties take the solver defaults (σ = 0, μ_r = ε_r = 1, no λ,
/// linear).
class GeoMaterial {
  const GeoMaterial({
    required this.name,
    this.sigma,
    this.muR,
    this.epsR,
    this.lambda,
    this.q,
    this.alpha,
    this.rhoC,
    this.bhCurve,
  });

  final String name;

  /// σ in S/m, μ_r and ε_r dimensionless, λ in W/(m·K), heat source density q in W/m³
  /// (F6).
  final double? sigma, muR, epsR, lambda, q;

  /// Temperature coefficient α of the resistivity in 1/K and volumetric heat capacity ρ·c in
  /// J/(m³·K); not edited, kept from a loaded file.
  final double? alpha, rhoC;

  /// B-H curve of a non-linear magnetic material (H in A/m, B in T); `null`: linear with μ_r.
  final List<BhPoint>? bhCurve;

  GeoMaterial copyWith({
    String? name,
    double? Function()? sigma,
    double? Function()? muR,
    double? Function()? epsR,
    double? Function()? lambda,
    double? Function()? q,
    List<BhPoint>? Function()? bhCurve,
  }) => GeoMaterial(
    name: name ?? this.name,
    sigma: sigma != null ? sigma() : this.sigma,
    muR: muR != null ? muR() : this.muR,
    epsR: epsR != null ? epsR() : this.epsR,
    lambda: lambda != null ? lambda() : this.lambda,
    q: q != null ? q() : this.q,
    alpha: alpha,
    rhoC: rhoC,
    bhCurve: bhCurve != null ? bhCurve() : this.bhCurve,
  );

  Map<String, Object?> toJson() => {
    'name': name,
    'sigma': ?sigma,
    'mu_r': ?muR,
    'eps_r': ?epsR,
    'lambda': ?lambda,
    'q': ?q,
    'alpha': ?alpha,
    if (bhCurve case final c? when c.isNotEmpty)
      'bh_curve': [
        for (final p in c) [p.h, p.b],
      ],
    'rho_c': ?rhoC,
  };
}

/// A shape with its outline (m), material and electrode role. [id] is a stable editor id (not
/// saved).
class GeoShape {
  const GeoShape({
    required this.id,
    required this.name,
    required this.kind,
    this.material,
    this.rect = const [0, 0, 1e-3, 1e-3],
    this.center = const [0, 0],
    this.radius = 1e-3,
    this.segments,
    this.vertices = const [
      [0, 0],
      [1e-3, 0],
      [0, 1e-3],
    ],
    this.electrode = GeoElectrode.none,
    this.voltage = 1,
  });

  final int id;
  final String name;
  final GeoShapeKind kind;

  /// Material name; `null`: void (not meshed).
  final String? material;

  /// Rectangle corners x0, y0, x1, y1 in m.
  final List<double> rect;

  /// Circle centre x, y in m and radius in m.
  final List<double> center;
  final double radius;

  /// Polygon segments of a circle (≥ 3); `null`: from the mesh fineness. Kept from a file.
  final int? segments;

  /// Polygon vertices [x, y] in m.
  final List<List<double>> vertices;

  /// Electrode role in F4.
  final GeoElectrode electrode;

  /// Electrode voltage in V.
  final double voltage;

  GeoShape copyWith({
    int? id,
    String? name,
    GeoShapeKind? kind,
    String? Function()? material,
    List<double>? rect,
    List<double>? center,
    double? radius,
    List<List<double>>? vertices,
    GeoElectrode? electrode,
    double? voltage,
  }) => GeoShape(
    id: id ?? this.id,
    name: name ?? this.name,
    kind: kind ?? this.kind,
    material: material != null ? material() : this.material,
    rect: rect ?? this.rect,
    center: center ?? this.center,
    radius: radius ?? this.radius,
    segments: segments,
    vertices: vertices ?? this.vertices,
    electrode: electrode ?? this.electrode,
    voltage: voltage ?? this.voltage,
  );

  /// The outline keys of the JSON shape (`type` and its fields).
  Map<String, Object?> geometryJson() => switch (kind) {
    GeoShapeKind.rectangle => {
      'type': 'rectangle',
      'x0': rect[0],
      'y0': rect[1],
      'x1': rect[2],
      'y1': rect[3],
    },
    GeoShapeKind.circle => {
      'type': 'circle',
      'center': center,
      'radius': radius,
      'segments': ?segments,
    },
    GeoShapeKind.polygon => {'type': 'polygon', 'vertices': vertices},
  };

  Map<String, Object?> toJson() => {
    'name': name,
    'material': material,
    ...geometryJson(),
  };

  /// Reads the outline of a JSON shape ([s] holds `type` and its fields, lengths in m), as in a
  /// model file or a DXF import (`DxfShapeDto.geometryJson`). Throws [FormatException].
  static GeoShape fromJson(
    Map<Object?, Object?> s, {
    required int id,
    required String name,
    String? material,
  }) {
    double num_(Object? v) => _number(v, name);
    List<double> pair(Object? v) {
      if (v is List && v.length == 2) return [num_(v[0]), num_(v[1])];
      throw FormatException(currentL10n.field2dGeoPointExpected(name));
    }

    return switch (s['type']) {
      'rectangle' => GeoShape(
        id: id,
        name: name,
        kind: GeoShapeKind.rectangle,
        material: material,
        rect: [num_(s['x0']), num_(s['y0']), num_(s['x1']), num_(s['y1'])],
      ),
      'circle' => GeoShape(
        id: id,
        name: name,
        kind: GeoShapeKind.circle,
        material: material,
        center: pair(s['center']),
        radius: num_(s['radius']),
        segments: s['segments'] == null ? null : num_(s['segments']).round(),
      ),
      'polygon' => GeoShape(
        id: id,
        name: name,
        kind: GeoShapeKind.polygon,
        material: material,
        vertices: [for (final v in (s['vertices'] as List? ?? [])) pair(v)],
      ),
      _ => throw FormatException(
        currentL10n.field2dGeoUnknownShapeType(name, '${s['type']}'),
      ),
    };
  }
}

double _number(Object? v, String what) {
  if (v is num) return v.toDouble();
  throw FormatException(currentL10n.field2dGeoNotANumber(what));
}

/// A conductor (one series part of a coil) made of one or more shapes (F2, F3, F5).
class GeoConductor {
  const GeoConductor({
    required this.name,
    this.coil,
    this.shapes = const [],
    this.positive = true,
    this.turns,
  });

  /// Unique conductor name.
  final String name;

  /// Coil name (conductors of one coil are in series); `null`: the conductor's own name.
  final String? coil;

  /// Names of the shapes that form the cross-section.
  final List<String> shapes;

  /// Current direction: `true` +z (axisymmetric +φ).
  final bool positive;

  /// `null`: solid (one turn, eddy currents); else stranded with this many turns.
  final double? turns;

  /// Coil this conductor belongs to.
  String get coilName => coil ?? name;

  GeoConductor copyWith({
    String? name,
    String? Function()? coil,
    List<String>? shapes,
    bool? positive,
    double? Function()? turns,
  }) => GeoConductor(
    name: name ?? this.name,
    coil: coil != null ? coil() : this.coil,
    shapes: shapes ?? this.shapes,
    positive: positive ?? this.positive,
    turns: turns != null ? turns() : this.turns,
  );

  Map<String, Object?> toJson() => {
    'name': name,
    'coil': ?coil,
    'shapes': shapes,
    'direction': positive ? 'positive' : 'negative',
    ...turns == null ? {'kind': 'solid'} : {'kind': 'stranded', 'turns': turns},
  };
}

/// Shape name of the automatic air box.
const airBoxName = 'Luftbox';

/// Default name of the A = 0 boundary condition written by the editor.
const outerBoundaryName = 'A0';

/// Kind of a boundary condition.
enum GeoBoundaryKind {
  /// Fixed potential A in Wb/m (F2/F3; only 0 is supported by the solver: flux wall).
  dirichlet,

  /// Natural boundary, zero normal flux (adiabatic in F6); the same as no condition.
  neumann,

  /// Convection to a fluid (F6): h in W/(m²·K), ambient in °C.
  convection,

  /// Fixed temperature in °C (F6), e.g. a heat sink.
  fixedTemperature,
}

/// A named boundary condition on the domain-boundary edges of a shape or on a straight segment
/// of the domain boundary.
class GeoBoundary {
  const GeoBoundary({
    required this.name,
    this.shape = '',
    this.onSegment = false,
    this.from = const [0, 0],
    this.to = const [1e-3, 0],
    this.kind = GeoBoundaryKind.convection,
    this.value = 0,
    this.h = 10,
    this.t = 25,
  });

  /// Unique name of the condition.
  final String name;

  /// Shape whose domain-boundary edges the condition acts on (when not [onSegment]).
  final String shape;

  /// `true`: the condition selects the segment [from] → [to] (points [x, y] in m).
  final bool onSegment;
  final List<double> from, to;
  final GeoBoundaryKind kind;

  /// Dirichlet value A in Wb/m.
  final double value;

  /// Heat transfer coefficient in W/(m²·K) (convection).
  final double h;

  /// Ambient temperature (convection) or fixed temperature in °C.
  final double t;

  GeoBoundary copyWith({
    String? name,
    String? shape,
    bool? onSegment,
    List<double>? from,
    List<double>? to,
    GeoBoundaryKind? kind,
    double? value,
    double? h,
    double? t,
  }) => GeoBoundary(
    name: name ?? this.name,
    shape: shape ?? this.shape,
    onSegment: onSegment ?? this.onSegment,
    from: from ?? this.from,
    to: to ?? this.to,
    kind: kind ?? this.kind,
    value: value ?? this.value,
    h: h ?? this.h,
    t: t ?? this.t,
  );

  Map<String, Object?> toJson() => {
    'name': name,
    'on': onSegment
        ? {
            'segment': {'from': from, 'to': to},
          }
        : {'shape': shape},
    'condition': switch (kind) {
      GeoBoundaryKind.dirichlet => {'type': 'dirichlet', 'value': value},
      GeoBoundaryKind.neumann => {'type': 'neumann'},
      GeoBoundaryKind.convection => {'type': 'convection', 'h': h, 't_amb': t},
      GeoBoundaryKind.fixedTemperature => {'type': 'fixed_temperature', 't': t},
    },
  };
}

/// The whole editable model.
class GeoModel {
  const GeoModel({
    this.axisymmetric = false,
    this.lengthZ = 1,
    this.materials = const [],
    this.shapes = const [],
    this.conductors = const [],
    this.airBox = false,
    this.airMaterial,
    this.airFactor = 3,
    this.dirichletShape,
    this.dirichletName = outerBoundaryName,
    this.boundaries = const [],
    this.fineness = 1,
    this.maxElementSize,
    this.minAngleDeg,
    this.refinements,
  });

  /// `true`: axisymmetric (x = r ≥ 0, y = z, whole-body values); `false`: planar.
  final bool axisymmetric;

  /// Model depth in m (planar).
  final double lengthZ;
  final List<GeoMaterial> materials;
  final List<GeoShape> shapes;

  /// Conductors of the coils (F2, F3, F5).
  final List<GeoConductor> conductors;

  /// Automatic air box around all shapes (side = [airFactor] × larger bounding-box side).
  final bool airBox;
  final String? airMaterial;
  final double airFactor;

  /// Shape whose domain-boundary edges carry A = 0 (F2/F3/F5); with [airBox] the air box.
  final String? dirichletShape;

  /// Name of that A = 0 condition.
  final String dirichletName;

  /// Further boundary conditions, in order.
  final List<GeoBoundary> boundaries;

  /// Mesh fineness (dimensionless, (0, 16]).
  final double fineness;

  /// Largest element edge in m; `null`: the solver default.
  final double? maxElementSize;

  /// Minimum triangle angle in degrees and uniform refinements; kept from a file.
  final double? minAngleDeg;
  final int? refinements;

  GeoModel copyWith({
    bool? axisymmetric,
    double? lengthZ,
    List<GeoMaterial>? materials,
    List<GeoShape>? shapes,
    List<GeoConductor>? conductors,
    bool? airBox,
    String? Function()? airMaterial,
    double? airFactor,
    String? Function()? dirichletShape,
    List<GeoBoundary>? boundaries,
    double? fineness,
    double? Function()? maxElementSize,
  }) => GeoModel(
    axisymmetric: axisymmetric ?? this.axisymmetric,
    lengthZ: lengthZ ?? this.lengthZ,
    materials: materials ?? this.materials,
    shapes: shapes ?? this.shapes,
    conductors: conductors ?? this.conductors,
    airBox: airBox ?? this.airBox,
    airMaterial: airMaterial != null ? airMaterial() : this.airMaterial,
    airFactor: airFactor ?? this.airFactor,
    dirichletShape: dirichletShape != null
        ? dirichletShape()
        : this.dirichletShape,
    dirichletName: dirichletName,
    boundaries: boundaries ?? this.boundaries,
    fineness: fineness ?? this.fineness,
    maxElementSize: maxElementSize != null
        ? maxElementSize()
        : this.maxElementSize,
    minAngleDeg: minAngleDeg,
    refinements: refinements,
  );

  /// Shape that the A = 0 condition selects, or `null` for none.
  String? get dirichletTarget => airBox ? airBoxName : dirichletShape;

  /// The conductors that contain shape [name].
  Iterable<GeoConductor> conductorsOf(String name) =>
      conductors.where((c) => c.shapes.contains(name));

  /// The coil names in order of first appearance.
  List<String> get coilNames =>
      {for (final c in conductors) c.coilName}.toList();

  /// Renames shape [from] to [to] in the conductors, the A = 0 selection and the boundaries.
  GeoModel renameShapeRefs(String from, String to) => copyWith(
    conductors: [
      for (final c in conductors)
        c.shapes.contains(from)
            ? c.copyWith(shapes: [for (final n in c.shapes) n == from ? to : n])
            : c,
    ],
    dirichletShape: dirichletShape == from ? () => to : null,
    boundaries: [
      for (final b in boundaries)
        !b.onSegment && b.shape == from ? b.copyWith(shape: to) : b,
    ],
  );

  /// Removes shape [name] from the conductors (dropping empty ones), the A = 0 selection and
  /// the boundaries on it.
  GeoModel dropShapeRefs(String name) => copyWith(
    conductors: [
      for (final c in conductors)
        if (!c.shapes.contains(name))
          c
        else if (c.shapes.length > 1)
          c.copyWith(shapes: [...c.shapes]..remove(name)),
    ],
    dirichletShape: dirichletShape == name ? () => null : null,
    boundaries: [
      for (final b in boundaries)
        if (b.onSegment || b.shape != name) b,
    ],
  );

  /// The `CustomModel` JSON object.
  Map<String, Object?> toJson() {
    final target = dirichletTarget;
    return {
      'version': 1,
      'model_kind': axisymmetric
          ? {'kind': 'axisymmetric'}
          : {'kind': 'planar', 'length_z': lengthZ},
      'materials': [for (final m in materials) m.toJson()],
      'shapes': [for (final s in shapes) s.toJson()],
      'outer_boundary': airBox
          ? {
              'kind': 'air_box',
              'name': airBoxName,
              'material': airMaterial ?? '',
              'factor': airFactor,
            }
          : {'kind': 'outermost_shape'},
      'boundary_conditions': [
        if (target != null)
          {
            'name': dirichletName,
            'on': {'shape': target},
            'condition': {'type': 'dirichlet', 'value': 0.0},
          },
        for (final b in boundaries) b.toJson(),
      ],
      'conductors': [for (final c in conductors) c.toJson()],
      'electrodes': [
        for (final s in shapes)
          if (s.electrode == GeoElectrode.electrode)
            {
              'name': s.name,
              'shapes': [s.name],
              'voltage': s.voltage,
            }
          else if (s.electrode == GeoElectrode.ground)
            {
              'name': s.name,
              'shapes': [s.name],
              'ground': true,
            },
      ],
      'mesh': {
        'fineness': fineness,
        'max_element_size': ?maxElementSize,
        'min_angle_deg': ?minAngleDeg,
        'refinements': ?refinements,
      },
    };
  }

  /// Pretty JSON text for a file.
  String toJsonText() => const JsonEncoder.withIndent('  ').convert(toJson());

  /// Reads a `CustomModel` JSON text; throws [FormatException] with a message for a text the
  /// editor cannot represent (not JSON, wrong version, bad shapes). The returned list holds
  /// notes on parts that were changed (an electrode with several shapes is split).
  static (GeoModel, List<String>) fromJsonText(String text) {
    final Object? data;
    try {
      data = jsonDecode(text);
    } on FormatException catch (e) {
      throw FormatException(currentL10n.field2dGeoNotJson(e.message));
    }
    if (data is! Map<String, Object?>) {
      throw FormatException(currentL10n.field2dGeoNoModel);
    }
    final notes = <String>[];
    if (data['version'] != 1) {
      throw FormatException(
        currentL10n.field2dGeoUnsupportedVersion('${data['version']}'),
      );
    }
    final kind = data['model_kind'];
    final axisymmetric = kind is Map && kind['kind'] == 'axisymmetric';
    if (kind is! Map || (!axisymmetric && kind['kind'] != 'planar')) {
      throw FormatException(
        currentL10n.field2dGeoUnknownModelKind(
          '${kind is Map ? kind['kind'] : kind}',
        ),
      );
    }
    double? opt(Object? v, String what) => v == null ? null : _number(v, what);
    List<double> point(Object? v, String what) {
      if (v is List && v.length == 2) {
        return [_number(v[0], what), _number(v[1], what)];
      }
      throw FormatException(currentL10n.field2dGeoPointExpected(what));
    }

    final materials = [
      for (final m in (data['materials'] as List? ?? const []))
        if (m is Map)
          GeoMaterial(
            name: '${m['name']}',
            sigma: opt(m['sigma'], 'sigma'),
            muR: opt(m['mu_r'], 'mu_r'),
            epsR: opt(m['eps_r'], 'eps_r'),
            lambda: opt(m['lambda'], 'lambda'),
            q: opt(m['q'], 'q'),
            alpha: opt(m['alpha'], 'alpha'),
            rhoC: opt(m['rho_c'], 'rho_c'),
            bhCurve: m['bh_curve'] == null
                ? null
                : [
                    for (final p in m['bh_curve'] as List)
                      if (point(p, 'bh_curve') case [final h, final b])
                        (h: h, b: b),
                  ],
          ),
    ];
    final shapes = <GeoShape>[];
    for (final (i, s) in (data['shapes'] as List? ?? const []).indexed) {
      if (s is! Map) continue;
      shapes.add(
        GeoShape.fromJson(
          s,
          id: i,
          name: '${s['name']}',
          material: s['material'] as String?,
        ),
      );
    }
    void setRole(String n, GeoShape Function(GeoShape) f) {
      final i = shapes.indexWhere((s) => s.name == n);
      if (i >= 0) shapes[i] = f(shapes[i]);
    }

    final conductors = [
      for (final c in (data['conductors'] as List? ?? const []))
        if (c is Map)
          GeoConductor(
            name: '${c['name']}',
            coil: c['coil'] == null ? null : '${c['coil']}',
            shapes: [for (final n in (c['shapes'] as List? ?? [])) '$n'],
            positive: c['direction'] != 'negative',
            turns: c['kind'] == 'stranded'
                ? _number(c['turns'], 'turns')
                : null,
          ),
    ];
    for (final e in (data['electrodes'] as List? ?? const [])) {
      if (e is! Map) continue;
      final parts = [for (final n in (e['shapes'] as List? ?? [])) '$n'];
      if (parts.length > 1) {
        notes.add(currentL10n.field2dGeoNoteElectrodeSplit('${e['name']}'));
      }
      for (final n in parts) {
        setRole(
          n,
          (s) => e['ground'] == true
              ? s.copyWith(electrode: GeoElectrode.ground)
              : s.copyWith(
                  electrode: GeoElectrode.electrode,
                  voltage: opt(e['voltage'], 'voltage') ?? 0,
                ),
        );
      }
    }
    final outer = data['outer_boundary'];
    final airBox = outer is Map && outer['kind'] == 'air_box';
    // The editor names the air box [airBoxName]; conditions on the old name follow it.
    final boxName = airBox ? '${outer['name']}' : null;
    String? dirichlet;
    var dirichletName = outerBoundaryName;
    final boundaries = <GeoBoundary>[];
    for (final b in (data['boundary_conditions'] as List? ?? const [])) {
      if (b is! Map) continue;
      final name = '${b['name']}';
      final on = b['on'];
      final cond = b['condition'];
      final GeoBoundary sel;
      if (on is Map && on['shape'] != null) {
        final shape = '${on['shape']}';
        sel = GeoBoundary(
          name: name,
          shape: shape == boxName ? airBoxName : shape,
        );
      } else if (on is Map && on['segment'] is Map) {
        final seg = on['segment'] as Map;
        sel = GeoBoundary(
          name: name,
          onSegment: true,
          from: point(seg['from'], name),
          to: point(seg['to'], name),
        );
      } else {
        notes.add(currentL10n.field2dGeoNoteBoundaryDropped(name));
        continue;
      }
      final type = cond is Map ? cond['type'] : null;
      final GeoBoundary bc;
      switch (type) {
        case 'dirichlet':
          final v = _number((cond as Map)['value'], name);
          // The first A = 0 on a shape is the editor's A = 0 selection (on the air box when
          // there is one).
          if (dirichlet == null &&
              v == 0 &&
              !sel.onSegment &&
              (airBox ? sel.shape == airBoxName : true)) {
            dirichlet = sel.shape;
            dirichletName = name;
            continue;
          }
          bc = sel.copyWith(kind: GeoBoundaryKind.dirichlet, value: v);
        case 'neumann':
          bc = sel.copyWith(kind: GeoBoundaryKind.neumann);
        case 'convection':
          final c = cond as Map;
          bc = sel.copyWith(
            kind: GeoBoundaryKind.convection,
            h: _number(c['h'], 'h'),
            t: _number(c['t_amb'], 't_amb'),
          );
        case 'fixed_temperature':
          bc = sel.copyWith(
            kind: GeoBoundaryKind.fixedTemperature,
            t: _number((cond as Map)['t'], 't'),
          );
        default:
          notes.add(currentL10n.field2dGeoNoteBoundaryDropped(name));
          continue;
      }
      boundaries.add(bc);
    }
    final mesh = data['mesh'];
    double? meshNum(String k) =>
        mesh is Map && mesh[k] != null ? _number(mesh[k], k) : null;
    return (
      GeoModel(
        axisymmetric: axisymmetric,
        lengthZ: axisymmetric ? 1 : _number(kind['length_z'], 'length_z'),
        materials: materials,
        shapes: shapes,
        conductors: conductors,
        airBox: airBox,
        airMaterial: airBox ? '${outer['material']}' : null,
        airFactor: airBox ? _number(outer['factor'], 'factor') : 3,
        dirichletShape: airBox ? null : dirichlet,
        dirichletName: dirichletName,
        boundaries: boundaries,
        fineness: meshNum('fineness') ?? 1,
        maxElementSize: meshNum('max_element_size'),
        minAngleDeg: meshNum('min_angle_deg'),
        refinements: meshNum('refinements')?.round(),
      ),
      notes,
    );
  }
}

/// Parses a B-H curve from CSV text: two columns H (A/m) and B (T) per line, separated by `;`,
/// a tab or `,`. With `;` or a tab a decimal comma is accepted; an optional header line (the
/// first line, when it is not two numbers) is skipped, as are empty lines. Throws
/// [FormatException] naming the first bad line. Monotonicity is checked by Rust.
List<BhPoint> parseBhCsv(String text) {
  final out = <BhPoint>[];
  var first = true;
  for (final (i, raw) in const LineSplitter().convert(text).indexed) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    final comma = line.contains(';') || line.contains('\t');
    final cells = line
        .split(
          line.contains(';')
              ? ';'
              : line.contains('\t')
              ? '\t'
              : ',',
        )
        .map((c) => c.trim())
        .where((c) => c.isNotEmpty)
        .toList();
    final h = cells.isEmpty
        ? null
        : parseCsvNumber(cells[0], decimalComma: comma);
    final b = cells.length < 2
        ? null
        : parseCsvNumber(cells[1], decimalComma: comma);
    final isHeader = first;
    first = false;
    if (cells.length != 2 || h == null || b == null) {
      if (isHeader) continue;
      throw FormatException(currentL10n.field2dGeoBhCsvBadLine(i + 1, raw));
    }
    out.add((h: h, b: b));
  }
  if (out.isEmpty) throw FormatException(currentL10n.field2dGeoBhCsvEmpty);
  return out;
}

/// Example model of a new editor: a coax (copper core, PTFE-like dielectric, copper shield)
/// with core and shield as the two conductors of one coil, the core as electrode and the
/// shield as ground for F4, and A = 0 on the shield. Generic example values.
GeoModel exampleGeoModel() => GeoModel(
  materials: [
    GeoMaterial(
      name: currentL10n.field2dGeoExampleCopper,
      sigma: 5.8e7,
      lambda: 400,
    ),
    GeoMaterial(
      name: currentL10n.field2dGeoExampleDielectric,
      epsR: 2.1,
      lambda: 0.25,
    ),
  ],
  shapes: [
    GeoShape(
      id: 0,
      name: currentL10n.field2dGeoExampleInner,
      kind: GeoShapeKind.circle,
      material: currentL10n.field2dGeoExampleCopper,
      radius: 1e-3,
      electrode: GeoElectrode.electrode,
      voltage: 1,
    ),
    GeoShape(
      id: 1,
      name: currentL10n.field2dGeoExampleInsulation,
      kind: GeoShapeKind.circle,
      material: currentL10n.field2dGeoExampleDielectric,
      radius: 3.3e-3,
    ),
    GeoShape(
      id: 2,
      name: currentL10n.field2dGeoExampleShield,
      kind: GeoShapeKind.circle,
      material: currentL10n.field2dGeoExampleCopper,
      radius: 3.8e-3,
      electrode: GeoElectrode.ground,
    ),
  ],
  conductors: [
    GeoConductor(
      name: currentL10n.field2dGeoExampleInner,
      coil: currentL10n.field2dGeoExampleCoil,
      shapes: [currentL10n.field2dGeoExampleInner],
    ),
    GeoConductor(
      name: currentL10n.field2dGeoExampleShield,
      coil: currentL10n.field2dGeoExampleCoil,
      shapes: [currentL10n.field2dGeoExampleShield],
      positive: false,
    ),
  ],
  dirichletShape: currentL10n.field2dGeoExampleShield,
);

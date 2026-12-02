// Editable free-geometry model of the "Geometrie" tab and its JSON form, which is the
// `jouleon_fem2d::custom::CustomModel` layout (version 1, lengths in m). This is data editing
// only: Rust builds, checks and solves the model (`field2d_custom_check`,
// `field2d_custom_solve_controlled`).
//
// The editor covers planar models with rectangles, circles and polygons, named materials
// (σ, μ_r, ε_r, λ), per shape a conductor flag (coil, direction) and an electrode role
// (electrode at a voltage, ground), an optional
// air box and the A = 0 boundary on one shape. On load, a conductor or electrode with several
// shapes is split into one per shape; other boundary conditions than one Dirichlet A = 0 by
// shape are not kept (the tab says so).
import 'dart:convert';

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

/// A named material; `null` properties take the solver defaults (σ = 0, μ_r = ε_r = 1, no λ).
class GeoMaterial {
  const GeoMaterial({
    required this.name,
    this.sigma,
    this.muR,
    this.epsR,
    this.lambda,
    this.q,
  });

  final String name;

  /// σ in S/m, μ_r and ε_r dimensionless, λ in W/(m·K), heat source density q in W/m³
  /// (F6).
  final double? sigma, muR, epsR, lambda, q;

  GeoMaterial copyWith({
    String? name,
    double? Function()? sigma,
    double? Function()? muR,
    double? Function()? epsR,
    double? Function()? lambda,
    double? Function()? q,
  }) => GeoMaterial(
    name: name ?? this.name,
    sigma: sigma != null ? sigma() : this.sigma,
    muR: muR != null ? muR() : this.muR,
    epsR: epsR != null ? epsR() : this.epsR,
    lambda: lambda != null ? lambda() : this.lambda,
    q: q != null ? q() : this.q,
  );

  Map<String, Object?> toJson() => {
    'name': name,
    'sigma': ?sigma,
    'mu_r': ?muR,
    'eps_r': ?epsR,
    'lambda': ?lambda,
    'q': ?q,
  };
}

/// A shape with its outline (m), material and role. [id] is a stable editor id (not saved).
class GeoShape {
  const GeoShape({
    required this.id,
    required this.name,
    required this.kind,
    this.material,
    this.rect = const [0, 0, 1e-3, 1e-3],
    this.center = const [0, 0],
    this.radius = 1e-3,
    this.vertices = const [
      [0, 0],
      [1e-3, 0],
      [0, 1e-3],
    ],
    this.conductor = false,
    this.electrode = GeoElectrode.none,
    this.coil = 'Spule',
    this.positive = true,
    this.turns,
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

  /// Polygon vertices [x, y] in m.
  final List<List<double>> vertices;

  /// Conductor of a coil in F2/F3 (current-carrying).
  final bool conductor;

  /// Electrode role in F4.
  final GeoElectrode electrode;

  /// Coil name and direction of a conductor; [turns] `null`: solid, else stranded N turns.
  final String coil;
  final bool positive;
  final double? turns;

  /// Electrode voltage in V.
  final double voltage;

  GeoShape copyWith({
    String? name,
    GeoShapeKind? kind,
    String? Function()? material,
    List<double>? rect,
    List<double>? center,
    double? radius,
    List<List<double>>? vertices,
    bool? conductor,
    GeoElectrode? electrode,
    String? coil,
    bool? positive,
    double? Function()? turns,
    double? voltage,
  }) => GeoShape(
    id: id,
    name: name ?? this.name,
    kind: kind ?? this.kind,
    material: material != null ? material() : this.material,
    rect: rect ?? this.rect,
    center: center ?? this.center,
    radius: radius ?? this.radius,
    vertices: vertices ?? this.vertices,
    conductor: conductor ?? this.conductor,
    electrode: electrode ?? this.electrode,
    coil: coil ?? this.coil,
    positive: positive ?? this.positive,
    turns: turns != null ? turns() : this.turns,
    voltage: voltage ?? this.voltage,
  );

  Map<String, Object?> toJson() => {
    'name': name,
    'material': material,
    ...switch (kind) {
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
      },
      GeoShapeKind.polygon => {'type': 'polygon', 'vertices': vertices},
    },
  };
}

/// Shape name of the automatic air box.
const airBoxName = 'Luftbox';

/// Name of the A = 0 boundary condition written by the editor.
const outerBoundaryName = 'A0';

/// The whole editable model.
/// Kind of a thermal boundary condition (F6).
enum GeoThermalKind {
  /// Convection to a fluid: h in W/(m²·K), ambient in °C.
  convection,

  /// Fixed temperature in °C (e.g. a heat sink).
  fixedTemperature,
}

/// A thermal boundary condition (F6) on the domain-boundary edges of a shape.
class GeoThermalBoundary {
  const GeoThermalBoundary({
    required this.name,
    required this.shape,
    this.kind = GeoThermalKind.convection,
    this.h = 10,
    this.t = 25,
  });

  /// Unique name of the condition.
  final String name;

  /// Shape whose domain-boundary edges the condition acts on.
  final String shape;
  final GeoThermalKind kind;

  /// Heat transfer coefficient in W/(m²·K) (convection).
  final double h;

  /// Ambient temperature (convection) or fixed temperature in °C.
  final double t;

  GeoThermalBoundary copyWith({
    String? name,
    String? shape,
    GeoThermalKind? kind,
    double? h,
    double? t,
  }) => GeoThermalBoundary(
    name: name ?? this.name,
    shape: shape ?? this.shape,
    kind: kind ?? this.kind,
    h: h ?? this.h,
    t: t ?? this.t,
  );

  Map<String, Object?> toJson() => {
    'name': name,
    'on': {'shape': shape},
    'condition': switch (kind) {
      GeoThermalKind.convection => {'type': 'convection', 'h': h, 't_amb': t},
      GeoThermalKind.fixedTemperature => {'type': 'fixed_temperature', 't': t},
    },
  };
}

class GeoModel {
  const GeoModel({
    this.lengthZ = 1,
    this.materials = const [],
    this.shapes = const [],
    this.airBox = false,
    this.airMaterial,
    this.airFactor = 3,
    this.dirichletShape,
    this.fineness = 1,
    this.thermalBoundaries = const [],
  });

  /// Thermal boundary conditions (F6), in order.
  final List<GeoThermalBoundary> thermalBoundaries;

  /// Model depth in m.
  final double lengthZ;
  final List<GeoMaterial> materials;
  final List<GeoShape> shapes;

  /// Automatic air box around all shapes (side = [airFactor] × larger bounding-box side).
  final bool airBox;
  final String? airMaterial;
  final double airFactor;

  /// Shape whose domain-boundary edges carry A = 0 (F2/F3); with [airBox] the air box.
  final String? dirichletShape;

  /// Mesh fineness (dimensionless, (0, 16]).
  final double fineness;

  GeoModel copyWith({
    double? lengthZ,
    List<GeoMaterial>? materials,
    List<GeoShape>? shapes,
    bool? airBox,
    String? Function()? airMaterial,
    double? airFactor,
    String? Function()? dirichletShape,
    double? fineness,
    List<GeoThermalBoundary>? thermalBoundaries,
  }) => GeoModel(
    lengthZ: lengthZ ?? this.lengthZ,
    materials: materials ?? this.materials,
    shapes: shapes ?? this.shapes,
    airBox: airBox ?? this.airBox,
    airMaterial: airMaterial != null ? airMaterial() : this.airMaterial,
    airFactor: airFactor ?? this.airFactor,
    dirichletShape: dirichletShape != null
        ? dirichletShape()
        : this.dirichletShape,
    fineness: fineness ?? this.fineness,
    thermalBoundaries: thermalBoundaries ?? this.thermalBoundaries,
  );

  /// Shape that the A = 0 condition selects, or `null` for none.
  String? get dirichletTarget => airBox ? airBoxName : dirichletShape;

  /// The `CustomModel` JSON object.
  Map<String, Object?> toJson() {
    final target = dirichletTarget;
    return {
      'version': 1,
      'model_kind': {'kind': 'planar', 'length_z': lengthZ},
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
            'name': outerBoundaryName,
            'on': {'shape': target},
            'condition': {'type': 'dirichlet', 'value': 0.0},
          },
        for (final b in thermalBoundaries) b.toJson(),
      ],
      'conductors': [
        for (final s in shapes)
          if (s.conductor)
            {
              'name': s.name,
              'coil': s.coil,
              'shapes': [s.name],
              'direction': s.positive ? 'positive' : 'negative',
              ...s.turns == null
                  ? {'kind': 'solid'}
                  : {'kind': 'stranded', 'turns': s.turns},
            },
      ],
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
      'mesh': {'fineness': fineness},
    };
  }

  /// Pretty JSON text for a file.
  String toJsonText() => const JsonEncoder.withIndent('  ').convert(toJson());

  /// Reads a `CustomModel` JSON text; throws [FormatException] with a German message for a
  /// text the editor cannot represent (not JSON, wrong version, axisymmetric, bad shapes).
  /// The returned list holds notes on parts that were not kept.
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
    if (kind is! Map || kind['kind'] != 'planar') {
      throw FormatException(currentL10n.field2dGeoPlanarOnly);
    }
    double num_(Object? v, String what) {
      if (v is num) return v.toDouble();
      throw FormatException(currentL10n.field2dGeoNotANumber(what));
    }

    double? opt(Object? v, String what) => v == null ? null : num_(v, what);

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
          ),
    ];
    final shapes = <GeoShape>[];
    for (final (i, s) in (data['shapes'] as List? ?? const []).indexed) {
      if (s is! Map) continue;
      final name = '${s['name']}';
      final material = s['material'] as String?;
      List<double> pair(Object? v) {
        if (v is List && v.length == 2) {
          return [num_(v[0], name), num_(v[1], name)];
        }
        throw FormatException(currentL10n.field2dGeoPointExpected(name));
      }

      shapes.add(switch (s['type']) {
        'rectangle' => GeoShape(
          id: i,
          name: name,
          kind: GeoShapeKind.rectangle,
          material: material,
          rect: [
            num_(s['x0'], name),
            num_(s['y0'], name),
            num_(s['x1'], name),
            num_(s['y1'], name),
          ],
        ),
        'circle' => GeoShape(
          id: i,
          name: name,
          kind: GeoShapeKind.circle,
          material: material,
          center: pair(s['center']),
          radius: num_(s['radius'], name),
        ),
        'polygon' => GeoShape(
          id: i,
          name: name,
          kind: GeoShapeKind.polygon,
          material: material,
          vertices: [for (final v in (s['vertices'] as List? ?? [])) pair(v)],
        ),
        _ => throw FormatException(
          currentL10n.field2dGeoUnknownShapeType(name, '${s['type']}'),
        ),
      });
    }
    GeoShape? byName(String n) {
      for (final s in shapes) {
        if (s.name == n) return s;
      }
      return null;
    }

    void setRole(String n, GeoShape Function(GeoShape) f) {
      final i = shapes.indexWhere((s) => s.name == n);
      if (i >= 0) shapes[i] = f(shapes[i]);
    }

    for (final c in (data['conductors'] as List? ?? const [])) {
      if (c is! Map) continue;
      final parts = [for (final n in (c['shapes'] as List? ?? [])) '$n'];
      if (parts.length > 1) {
        notes.add(currentL10n.field2dGeoNoteConductorSplit('${c['name']}'));
      }
      for (final n in parts) {
        if (byName(n) == null) continue;
        setRole(
          n,
          (s) => s.copyWith(
            conductor: true,
            coil: '${c['coil'] ?? c['name']}',
            positive: c['direction'] != 'negative',
            turns: () =>
                c['kind'] == 'stranded' ? num_(c['turns'], 'turns') : null,
          ),
        );
      }
    }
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
    String? dirichlet;
    final thermal = <GeoThermalBoundary>[];
    for (final b in (data['boundary_conditions'] as List? ?? const [])) {
      final on = b is Map ? b['on'] : null;
      final cond = b is Map ? b['condition'] : null;
      if (on is Map && on['shape'] is String && cond is Map) {
        final name = '${b['name']}', shape = on['shape'] as String;
        if (cond['type'] == 'convection') {
          thermal.add(
            GeoThermalBoundary(
              name: name,
              shape: shape,
              h: num_(cond['h'], 'h'),
              t: num_(cond['t_amb'], 't_amb'),
            ),
          );
          continue;
        }
        if (cond['type'] == 'fixed_temperature') {
          thermal.add(
            GeoThermalBoundary(
              name: name,
              shape: shape,
              kind: GeoThermalKind.fixedTemperature,
              t: num_(cond['t'], 't'),
            ),
          );
          continue;
        }
      }
      if (dirichlet == null &&
          on is Map &&
          on['shape'] is String &&
          cond is Map &&
          cond['type'] == 'dirichlet' &&
          cond['value'] == 0) {
        dirichlet = on['shape'] as String;
      } else {
        notes.add(
          currentL10n.field2dGeoNoteBoundaryDropped(
            '${b is Map ? b['name'] : b}',
          ),
        );
      }
    }
    final mesh = data['mesh'];
    return (
      GeoModel(
        lengthZ: num_(kind['length_z'], 'length_z'),
        materials: materials,
        shapes: shapes,
        airBox: airBox,
        airMaterial: airBox ? '${outer['material']}' : null,
        airFactor: airBox ? num_(outer['factor'], 'factor') : 3,
        dirichletShape: airBox ? null : dirichlet,
        thermalBoundaries: thermal,
        fineness: mesh is Map && mesh['fineness'] is num
            ? (mesh['fineness'] as num).toDouble()
            : 1,
      ),
      notes,
    );
  }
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
      coil: currentL10n.field2dGeoExampleCoil,
      radius: 1e-3,
      conductor: true,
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
      coil: currentL10n.field2dGeoExampleCoil,
      radius: 3.8e-3,
      conductor: true,
      positive: false,
      electrode: GeoElectrode.ground,
    ),
  ],
  dirichletShape: currentL10n.field2dGeoExampleShield,
);

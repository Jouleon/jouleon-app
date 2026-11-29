// The field templates of the "Feld 2D" page: their inputs (SI units, default values) and the
// mapping of the entered values onto the template DTOs of jouleon-ffi. The defaults are
// generic example geometries, not real parts. No physics here: every result is computed by
// jouleon-fem2d in Rust.
import '../../rust/api.dart';

/// A template of the page.
enum FieldTemplate {
  roundWire,
  tube,
  twoWire,
  foilWinding,
  busbar,
  coax,
  microstrip,
}

/// One numeric input of a template.
class FieldParam {
  const FieldParam(
    this.key,
    this.label,
    this.unit,
    this.defaultValue, {
    this.prefix = true,
    this.integer = false,
  });

  /// Name of the DTO field, e.g. `radius`.
  final String key;

  /// German label with symbol.
  final String label;

  /// SI unit shown next to the field (empty for dimensionless).
  final String unit;

  /// Default value in [unit].
  final double defaultValue;

  /// Whether the input text uses SI prefixes.
  final bool prefix;

  /// Whether only whole numbers ≥ 1 are valid.
  final bool integer;
}

/// Display data and inputs of a [FieldTemplate].
class FieldTemplateInfo {
  const FieldTemplateInfo(
    this.template,
    this.label,
    this.description,
    this.params, {
    required this.eddy,
  });

  final FieldTemplate template;
  final String label;
  final String description;

  /// Inputs in display order, including the material and the mesh fineness.
  final List<FieldParam> params;

  /// `true`: eddy-current template (field map of |J| / loss density, R_ac(f) sweep);
  /// `false`: electrostatic (capacitance, |E| / φ).
  final bool eddy;

  /// Default value of every input.
  Map<String, double> get defaults => {
    for (final p in params) p.key: p.defaultValue,
  };
}

const _sigma = FieldParam('sigma', 'σ (Leitfähigkeit)', 'S/m', 5.8e7);
const _muR = FieldParam('mu_r', 'μ_r (Leiter)', '', 1, prefix: false);
const _fineness = FieldParam(
  'fineness',
  'Netzfeinheit (1 = Standard)',
  '',
  1,
  prefix: false,
);

/// All templates of the page, in picker order.
const List<FieldTemplateInfo> fieldTemplates = [
  FieldTemplateInfo(
    FieldTemplate.roundWire,
    'Runddraht',
    'Massiver Runddraht mit koaxialem Rückleiter (Skineffekt).',
    [
      FieldParam('radius', 'r (Drahtradius)', 'm', 0.5e-3),
      FieldParam('r_return', 'r_Rück (Rückleiter)', 'm', 5e-3),
      _sigma,
      _muR,
      _fineness,
    ],
    eddy: true,
  ),
  FieldTemplateInfo(
    FieldTemplate.tube,
    'Rohrleiter',
    'Rohr mit koaxialem Rückleiter.',
    [
      FieldParam('r_inner', 'r_i (Innenradius)', 'm', 1e-3),
      FieldParam('r_outer', 'r_a (Außenradius)', 'm', 2e-3),
      FieldParam('r_return', 'r_Rück (Rückleiter)', 'm', 1e-2),
      _sigma,
      _muR,
      _fineness,
    ],
    eddy: true,
  ),
  FieldTemplateInfo(
    FieldTemplate.twoWire,
    'Doppelleitung',
    'Zwei parallele Runddrähte, Hin- und Rückleiter (Proximity-Effekt).',
    [
      FieldParam('radius', 'r (Drahtradius)', 'm', 0.5e-3),
      FieldParam('distance', 'd (Mittenabstand)', 'm', 2e-3),
      _sigma,
      _muR,
      _fineness,
    ],
    eddy: true,
  ),
  FieldTemplateInfo(
    FieldTemplate.foilWinding,
    'Folienwicklung',
    'Foliestapel im Kernfenster mit idealem Kern (Dowells 1D-Modell). '
        'Kann als Feldrechnung in die Drossel übernommen werden.',
    [
      FieldParam('layers', 'm (Lagen)', '', 4, prefix: false, integer: true),
      FieldParam('thickness', 'd (Foliendicke)', 'm', 0.1e-3),
      FieldParam('gap', 'g (Isolation zwischen Lagen)', 'm', 20e-6),
      FieldParam('width', 'b (Folienbreite = Fensterhöhe)', 'm', 10e-3),
      _sigma,
      _muR,
      _fineness,
    ],
    eddy: true,
  ),
  FieldTemplateInfo(
    FieldTemplate.busbar,
    'Stromschiene',
    'Rechteckige Schiene mit koaxialem Rückleiter.',
    [
      FieldParam('width', 'b (Breite)', 'm', 10e-3),
      FieldParam('thickness', 'd (Dicke)', 'm', 2e-3),
      FieldParam('r_return', 'r_Rück (Rückleiter)', 'm', 30e-3),
      _sigma,
      _muR,
      _fineness,
    ],
    eddy: true,
  ),
  FieldTemplateInfo(
    FieldTemplate.coax,
    'Koaxialleitung',
    'Koaxialleitung, Innenleiter auf Potential, Außenleiter geerdet '
        '(Kapazitätsbelag, elektrisches Feld).',
    [
      FieldParam('r_inner', 'r_i (Innenleiter)', 'm', 1e-3),
      FieldParam('r_outer', 'r_a (Außenleiter innen)', 'm', 3.5e-3),
      FieldParam('eps_r', 'ε_r (Dielektrikum)', '', 2.1, prefix: false),
      _fineness,
    ],
    eddy: false,
  ),
  FieldTemplateInfo(
    FieldTemplate.microstrip,
    'Mikrostreifen',
    'Streifen ohne Dicke auf einem Substrat über Masse (C\', ε_eff, Z0). '
        'Ein Feldbild bietet jouleon-fem2d für diese Vorlage noch nicht.',
    [
      FieldParam('width', 'w (Streifenbreite)', 'm', 3e-3),
      FieldParam('height', 'h (Substratdicke)', 'm', 1.6e-3),
      FieldParam('eps_r', 'ε_r (Substrat)', '', 4.4, prefix: false),
      _fineness,
    ],
    eddy: false,
  ),
];

/// Info of [t].
FieldTemplateInfo templateInfo(FieldTemplate t) =>
    fieldTemplates.firstWhere((i) => i.template == t);

/// The eddy-current DTO of [t] with the values [v] (keys of its [FieldParam]s, SI units).
EddyTemplateDto eddyTemplateDto(FieldTemplate t, Map<String, double> v) {
  final kind = switch (t) {
    FieldTemplate.roundWire => EddyTemplateKind.roundWire,
    FieldTemplate.tube => EddyTemplateKind.tube,
    FieldTemplate.twoWire => EddyTemplateKind.twoWire,
    FieldTemplate.foilWinding => EddyTemplateKind.foilWinding,
    FieldTemplate.busbar => EddyTemplateKind.busbar,
    FieldTemplate.coax || FieldTemplate.microstrip => throw ArgumentError(
      '$t is not an eddy template',
    ),
  };
  return EddyTemplateDto(
    kind: kind,
    radius: v['radius'],
    rReturn: v['r_return'],
    rInner: v['r_inner'],
    rOuter: v['r_outer'],
    distance: v['distance'],
    layers: v['layers']?.round(),
    thickness: v['thickness'],
    gap: v['gap'],
    width: v['width'],
    sigma: v['sigma']!,
    muR: v['mu_r']!,
    fineness: v['fineness']!,
  );
}

/// The electrostatic DTO of [t] with the values [v].
ElectrostaticTemplateDto electrostaticTemplateDto(
  FieldTemplate t,
  Map<String, double> v,
) => ElectrostaticTemplateDto(
  kind: switch (t) {
    FieldTemplate.coax => ElectrostaticTemplateKind.coax,
    FieldTemplate.microstrip => ElectrostaticTemplateKind.microstrip,
    _ => throw ArgumentError('$t is not an electrostatic template'),
  },
  rInner: v['r_inner'],
  rOuter: v['r_outer'],
  width: v['width'],
  height: v['height'],
  epsR: v['eps_r']!,
  fineness: v['fineness']!,
);

/// The foil winding of the values [v] as the inductor's field-solver model.
FoilWindingDto foilWindingDto(Map<String, double> v) => FoilWindingDto(
  layers: v['layers']!.round(),
  thickness: v['thickness']!,
  gap: v['gap']!,
  width: v['width']!,
  sigma: v['sigma']!,
  muR: v['mu_r']!,
  fineness: v['fineness']!,
);

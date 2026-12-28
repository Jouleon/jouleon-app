// The field templates of the "Field 2D" page: their inputs (SI units, default values) and the
// mapping of the entered values onto the template DTOs of jouleon-ffi. The defaults are
// generic example geometries, not real parts. No physics here: every result is computed by
// jouleon-fem2d in Rust.
import '../../../l10n/l10n.dart';
import '../../rust/api.dart';

/// A template of the page.
enum FieldTemplate {
  roundWire,
  tube,
  twoWire,
  foilWinding,
  busbar,
  busbarPair,
  coax,
  microstrip,
}

/// Identifies the label text of a [FieldParam]; resolve with [fieldParamLabel].
enum FieldParamLabel {
  wireRadius,
  rReturn,
  sigma,
  muR,
  fineness,
  tubeInner,
  tubeOuter,
  distance,
  layers,
  foilThickness,
  foilGap,
  foilWidth,
  barGap,
  busbarWidth,
  busbarThickness,
  coaxInner,
  coaxOuter,
  epsRDielectric,
  stripWidth,
  substrateHeight,
  epsRSubstrate,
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

  /// Label with symbol, resolved by [fieldParamLabel].
  final FieldParamLabel label;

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
  const FieldTemplateInfo(this.template, this.params, {required this.eddy});

  final FieldTemplate template;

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

const _sigma = FieldParam('sigma', FieldParamLabel.sigma, 'S/m', 5.8e7);
const _muR = FieldParam('mu_r', FieldParamLabel.muR, '', 1, prefix: false);
const _fineness = FieldParam(
  'fineness',
  FieldParamLabel.fineness,
  '',
  1,
  prefix: false,
);

/// All templates of the page, in picker order.
const List<FieldTemplateInfo> fieldTemplates = [
  FieldTemplateInfo(FieldTemplate.roundWire, [
    FieldParam('radius', FieldParamLabel.wireRadius, 'm', 0.5e-3),
    FieldParam('r_return', FieldParamLabel.rReturn, 'm', 5e-3),
    _sigma,
    _muR,
    _fineness,
  ], eddy: true),
  FieldTemplateInfo(FieldTemplate.tube, [
    FieldParam('r_inner', FieldParamLabel.tubeInner, 'm', 1e-3),
    FieldParam('r_outer', FieldParamLabel.tubeOuter, 'm', 2e-3),
    FieldParam('r_return', FieldParamLabel.rReturn, 'm', 1e-2),
    _sigma,
    _muR,
    _fineness,
  ], eddy: true),
  FieldTemplateInfo(FieldTemplate.twoWire, [
    FieldParam('radius', FieldParamLabel.wireRadius, 'm', 0.5e-3),
    FieldParam('distance', FieldParamLabel.distance, 'm', 2e-3),
    _sigma,
    _muR,
    _fineness,
  ], eddy: true),
  FieldTemplateInfo(FieldTemplate.foilWinding, [
    FieldParam(
      'layers',
      FieldParamLabel.layers,
      '',
      4,
      prefix: false,
      integer: true,
    ),
    FieldParam('thickness', FieldParamLabel.foilThickness, 'm', 0.1e-3),
    FieldParam('gap', FieldParamLabel.foilGap, 'm', 20e-6),
    FieldParam('width', FieldParamLabel.foilWidth, 'm', 10e-3),
    _sigma,
    _muR,
    _fineness,
  ], eddy: true),
  FieldTemplateInfo(FieldTemplate.busbar, [
    FieldParam('width', FieldParamLabel.busbarWidth, 'm', 10e-3),
    FieldParam('thickness', FieldParamLabel.busbarThickness, 'm', 2e-3),
    FieldParam('r_return', FieldParamLabel.rReturn, 'm', 30e-3),
    _sigma,
    _muR,
    _fineness,
  ], eddy: true),
  FieldTemplateInfo(FieldTemplate.busbarPair, [
    FieldParam('width', FieldParamLabel.busbarWidth, 'm', 20e-3),
    FieldParam('thickness', FieldParamLabel.busbarThickness, 'm', 2e-3),
    FieldParam('gap', FieldParamLabel.barGap, 'm', 1e-3),
    _sigma,
    _muR,
    _fineness,
  ], eddy: true),
  FieldTemplateInfo(FieldTemplate.coax, [
    FieldParam('r_inner', FieldParamLabel.coaxInner, 'm', 1e-3),
    FieldParam('r_outer', FieldParamLabel.coaxOuter, 'm', 3.5e-3),
    FieldParam('eps_r', FieldParamLabel.epsRDielectric, '', 2.1, prefix: false),
    _fineness,
  ], eddy: false),
  FieldTemplateInfo(FieldTemplate.microstrip, [
    FieldParam('width', FieldParamLabel.stripWidth, 'm', 3e-3),
    FieldParam('height', FieldParamLabel.substrateHeight, 'm', 1.6e-3),
    FieldParam('eps_r', FieldParamLabel.epsRSubstrate, '', 4.4, prefix: false),
    _fineness,
  ], eddy: false),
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
    FieldTemplate.busbarPair => EddyTemplateKind.busbarPair,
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

/// Name of [t] in the template picker.
String fieldTemplateLabel(AppLocalizations l, FieldTemplate t) => switch (t) {
  FieldTemplate.roundWire => l.field2dTemplateRoundWireLabel,
  FieldTemplate.tube => l.field2dTemplateTubeLabel,
  FieldTemplate.twoWire => l.field2dTemplateTwoWireLabel,
  FieldTemplate.foilWinding => l.field2dTemplateFoilWindingLabel,
  FieldTemplate.busbar => l.field2dTemplateBusbarLabel,
  FieldTemplate.busbarPair => l.field2dTemplateBusbarPairLabel,
  FieldTemplate.coax => l.field2dTemplateCoaxLabel,
  FieldTemplate.microstrip => l.field2dTemplateMicrostripLabel,
};

/// One-sentence description of [t].
String fieldTemplateDescription(AppLocalizations l, FieldTemplate t) =>
    switch (t) {
      FieldTemplate.roundWire => l.field2dTemplateRoundWireDescription,
      FieldTemplate.tube => l.field2dTemplateTubeDescription,
      FieldTemplate.twoWire => l.field2dTemplateTwoWireDescription,
      FieldTemplate.foilWinding => l.field2dTemplateFoilWindingDescription,
      FieldTemplate.busbar => l.field2dTemplateBusbarDescription,
      FieldTemplate.busbarPair => l.field2dTemplateBusbarPairDescription,
      FieldTemplate.coax => l.field2dTemplateCoaxDescription,
      FieldTemplate.microstrip => l.field2dTemplateMicrostripDescription,
    };

/// Label of an input in the interface language.
String fieldParamLabel(AppLocalizations l, FieldParamLabel id) => switch (id) {
  FieldParamLabel.wireRadius => l.field2dParamWireRadius,
  FieldParamLabel.rReturn => l.field2dParamRReturn,
  FieldParamLabel.sigma => l.field2dParamSigma,
  FieldParamLabel.muR => l.field2dParamMuR,
  FieldParamLabel.fineness => l.field2dParamFineness,
  FieldParamLabel.tubeInner => l.field2dParamTubeInner,
  FieldParamLabel.tubeOuter => l.field2dParamTubeOuter,
  FieldParamLabel.distance => l.field2dParamDistance,
  FieldParamLabel.layers => l.field2dParamLayers,
  FieldParamLabel.foilThickness => l.field2dParamFoilThickness,
  FieldParamLabel.foilGap => l.field2dParamFoilGap,
  FieldParamLabel.foilWidth => l.field2dParamFoilWidth,
  FieldParamLabel.barGap => l.field2dParamBarGap,
  FieldParamLabel.busbarWidth => l.field2dParamBusbarWidth,
  FieldParamLabel.busbarThickness => l.field2dParamBusbarThickness,
  FieldParamLabel.coaxInner => l.field2dParamCoaxInner,
  FieldParamLabel.coaxOuter => l.field2dParamCoaxOuter,
  FieldParamLabel.epsRDielectric => l.field2dParamEpsRDielectric,
  FieldParamLabel.stripWidth => l.field2dParamStripWidth,
  FieldParamLabel.substrateHeight => l.field2dParamSubstrateHeight,
  FieldParamLabel.epsRSubstrate => l.field2dParamEpsRSubstrate,
};

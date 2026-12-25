// Tooltip texts of the project inputs: meaning, unit and valid range (German and English),
// and the bounds that the fields check while typing.
//
// The ranges are those that Rust checks (doc comments of `jouleon-ffi/src/api.rs` and
// `jouleon-io`). The same entry gives the tooltip text and the check of the field, so the two
// cannot differ; Rust checks again on "Calculate" (also the ranges that depend on another
// input, such as V_out < V_in, which the field does not check).

import '../../../l10n/l10n.dart';
import '../../units.dart';

/// Valid range of a number input: lower and upper bound (each open or closed, infinite when
/// absent) and whether only integers are valid. A simple UI check of sign, positivity and
/// upper bound, not physics.
class FieldBounds {
  const FieldBounds({
    this.min = double.negativeInfinity,
    this.minInclusive = true,
    this.max = double.infinity,
    this.maxInclusive = true,
    this.integer = false,
  });

  /// `> 0`.
  static const positive = FieldBounds(min: 0, minInclusive: false);

  /// `≥ 0`.
  static const nonNegative = FieldBounds(min: 0);

  /// Any finite number.
  static const finite = FieldBounds();

  /// `0 … 1`.
  static const unitInterval = FieldBounds(min: 0, max: 1);

  /// `−1 … 1`.
  static const signedUnit = FieldBounds(min: -1, max: 1);

  /// An integer ≥ 1.
  static const count = FieldBounds(min: 1, integer: true);

  final double min, max;
  final bool minInclusive, maxInclusive, integer;

  /// Whether [v] is inside the range (and finite).
  bool accepts(double v) =>
      v.isFinite &&
      (v > min || (minInclusive && v == min)) &&
      (v < max || (maxInclusive && v == max)) &&
      (!integer || v == v.roundToDouble());

  /// The range as text, e.g. `> 0`, `≥ 0`, `0 … 1`; `null` for any finite number.
  String? get text {
    String n(double v) => formatSiAny(v, '').replaceFirst('-', '−');
    final lo = min.isFinite, hi = max.isFinite;
    if (lo && hi) {
      return '${minInclusive ? '' : '> '}${n(min)} … '
          '${maxInclusive ? '' : '< '}${n(max)}';
    }
    if (lo) return '${minInclusive ? '≥' : '>'} ${n(min)}';
    if (hi) return '${maxInclusive ? '≤' : '<'} ${n(max)}';
    return null;
  }
}

/// Meaning, SI unit and valid range (text and bounds) of one input.
typedef FieldHelp = ({
  String meaning,
  String unit,
  String range,
  FieldBounds bounds,
});

/// One help entry: the range text is the text of [bounds] unless [range] words it
/// differently (e.g. "0 < V_out < V_in", "> 0 or empty").
FieldHelp _h(
  String meaning,
  String unit,
  FieldBounds bounds, {
  String? range,
}) => (
  meaning: meaning,
  unit: unit,
  bounds: bounds,
  range: range ?? bounds.text ?? currentL10n.helpFieldRangeFinite,
);

/// The help of each input for the translations passed in; units and numeric ranges are
/// language-neutral literals, words come from the ARB files.
final Map<String, FieldHelp Function(AppLocalizations)> _help = {
  'buck.vIn': (l) => _h(l.helpFieldBuckVInMeaning, 'V', FieldBounds.positive),
  'buck.vOut': (l) => _h(
    l.helpFieldBuckVOutMeaning,
    'V',
    FieldBounds.positive,
    range: '0 < V_out < V_in',
  ),
  'buck.iOut': (l) =>
      _h(l.helpFieldBuckIOutMeaning, 'A', FieldBounds.nonNegative),
  'buck.iRipple': (l) => _h(
    l.helpFieldBuckIRippleMeaning,
    'A',
    FieldBounds.nonNegative,
    range: l.helpFieldRangeRipple,
  ),
  'buck.l': (l) => _h(l.helpFieldBuckLMeaning, 'H', FieldBounds.positive),
  'buck.fSw': (l) => _h(l.helpFieldBuckFSwMeaning, 'Hz', FieldBounds.positive),
  'halfBridge.vDc': (l) =>
      _h(l.helpFieldHalfBridgeVDcMeaning, 'V', FieldBounds.positive),
  'halfBridge.vOut': (l) => _h(
    l.helpFieldHalfBridgeVOutMeaning,
    'V',
    FieldBounds.positive,
    range: '0 < V_out < V_dc',
  ),
  'halfBridge.iLAvg': (l) => _h(
    l.helpFieldHalfBridgeILAvgMeaning,
    'A',
    FieldBounds.finite,
    range: l.helpFieldRangeAnySign,
  ),
  'halfBridge.iRipple': (l) =>
      _h(l.helpFieldHalfBridgeIRippleMeaning, 'A', FieldBounds.nonNegative),
  'halfBridge.fSw': (l) =>
      _h(l.helpFieldHalfBridgeFSwMeaning, 'Hz', FieldBounds.positive),
  'b6.vDc': (l) => _h(l.helpFieldB6VDcMeaning, 'V', FieldBounds.positive),
  'b6.iPeak': (l) =>
      _h(l.helpFieldB6IPeakMeaning, 'A', FieldBounds.nonNegative),
  'b6.m': (l) => _h(
    l.helpFieldB6MMeaning,
    l.helpFieldUnitDimensionless,
    FieldBounds.unitInterval,
  ),
  'b6.cosPhi': (l) => _h(
    l.helpFieldB6CosPhiMeaning,
    l.helpFieldUnitDimensionless,
    FieldBounds.signedUnit,
  ),
  'b6.fSw': (l) => _h(l.helpFieldB6FSwMeaning, 'Hz', FieldBounds.nonNegative),
  'thermal.tAmbient': (l) => _h(
    l.helpFieldThermalTAmbientMeaning,
    '°C',
    FieldBounds.finite,
    range: l.helpFieldRangeFinite,
  ),
  'thermal.rSinkAmbient': (l) =>
      _h(l.helpFieldThermalRSinkAmbientMeaning, 'K/W', FieldBounds.positive),
  'thermal.rTh': (l) =>
      _h(l.helpFieldThermalRThMeaning, 'K/W', FieldBounds.nonNegative),
  'inductor.l': (l) => _h(
    l.helpFieldInductorLMeaning,
    'H',
    FieldBounds.positive,
    range: l.helpFieldRangePositiveOrEmpty,
  ),
  'inductor.vE': (l) =>
      _h(l.helpFieldInductorVEMeaning, 'm³', FieldBounds.nonNegative),
  'inductor.aE': (l) =>
      _h(l.helpFieldInductorAEMeaning, 'm²', FieldBounds.positive),
  'inductor.turns': (l) => _h(
    l.helpFieldInductorTurnsMeaning,
    l.helpFieldUnitCount,
    FieldBounds.count,
    range: l.helpFieldRangeInteger,
  ),
  'inductor.rDc20': (l) =>
      _h(l.helpFieldInductorRDc20Meaning, 'Ω', FieldBounds.nonNegative),
  'inductor.rTh': (l) =>
      _h(l.helpFieldInductorRThMeaning, 'K/W', FieldBounds.nonNegative),
  'inductor.cTh': (l) => _h(
    l.helpFieldInductorCThMeaning,
    'J/K',
    FieldBounds.finite,
    range: l.helpFieldRangeFiniteOrEmpty,
  ),
  'inductor.alphaT': (l) => _h(
    l.helpFieldInductorAlphaTMeaning,
    '1/K',
    FieldBounds.finite,
    range: l.helpFieldRangeFiniteOrEmpty,
  ),
  'inductor.core.k': (l) =>
      _h(l.helpFieldInductorCoreKMeaning, 'W/m³', FieldBounds.positive),
  'inductor.core.alpha': (l) => _h(
    l.helpFieldInductorCoreAlphaMeaning,
    l.helpFieldUnitDimensionless,
    FieldBounds.positive,
  ),
  'inductor.core.beta': (l) => _h(
    l.helpFieldInductorCoreBetaMeaning,
    l.helpFieldUnitDimensionless,
    FieldBounds.positive,
  ),
  'sim.cOut': (l) => _h(
    l.helpFieldSimCOutMeaning,
    'F',
    FieldBounds.positive,
    range: l.helpFieldRangePositiveOrEmpty,
  ),
  'sim.esr': (l) => _h(
    l.helpFieldSimEsrMeaning,
    'Ω',
    FieldBounds.nonNegative,
    range: l.helpFieldRangeNonNegativeOrEmpty,
  ),
  'sim.fOut': (l) => _h(
    l.helpFieldSimFOutMeaning,
    'Hz',
    FieldBounds.positive,
    range: l.helpFieldRangePositiveRequired,
  ),
  'sim.relTol': (l) => _h(
    l.helpFieldSimRelTolMeaning,
    l.helpFieldUnitDimensionless,
    FieldBounds.positive,
    range: l.helpFieldRangePositiveOrDefault,
  ),
  'sim.ssTol': (l) => _h(
    l.helpFieldSimSsTolMeaning,
    l.helpFieldUnitDimensionless,
    FieldBounds.positive,
    range: l.helpFieldRangePositiveOrDefault,
  ),
  'sim.hMax': (l) => _h(
    l.helpFieldSimHMaxMeaning,
    's',
    FieldBounds.positive,
    range: l.helpFieldRangePositiveOrDefault,
  ),
  'sim.tStop': (l) => _h(
    l.helpFieldSimTStopMeaning,
    's',
    FieldBounds.positive,
    range: l.helpFieldRangePositiveOrDefault,
  ),
  'sim.maxPeriods': (l) => _h(
    l.helpFieldSimMaxPeriodsMeaning,
    l.helpFieldUnitCount,
    FieldBounds.count,
    range: l.helpFieldRangeIntegerOrDefault,
  ),
};

/// Help of input [key] (`buck.fSw`, `thermal.rTh.0`, …) in the current language; `null` if
/// none is known.
FieldHelp? fieldHelp(String key) {
  final h = _help[key] ?? _help[key.replaceFirst(RegExp(r'\.\d+$'), '')];
  // Indexed fields (`thermal.rTh.3`) share one text.
  return h?.call(currentL10n);
}

/// Valid range of input [key] (bounds and text); `null` if none is known.
FieldBounds? fieldBounds(String key) => fieldHelp(key)?.bounds;

/// Tooltip text of input [key]: meaning, unit and valid range; `null` if unknown.
String? fieldTooltip(String key) => switch (fieldHelp(key)) {
  null => null,
  // The unit the field is typed in (an area in mm², see `inputUnit`).
  final h => currentL10n.helpFieldTooltip(
    h.meaning,
    inputUnit(h.unit),
    h.range,
  ),
};

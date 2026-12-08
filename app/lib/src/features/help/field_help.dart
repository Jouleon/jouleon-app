// Tooltip texts of the project inputs: meaning, unit and valid range (German and English).
//
// The ranges are those that Rust checks (doc comments of `jouleon-ffi/src/api.rs` and
// `jouleon-io`); they are shown, not enforced, here.

import '../../../l10n/l10n.dart';

/// Meaning, SI unit and valid range of one input.
typedef FieldHelp = ({String meaning, String unit, String range});

/// The help of each input for the translations passed in; units and numeric ranges are
/// language-neutral literals, words come from the ARB files.
final Map<String, FieldHelp Function(AppLocalizations)> _help = {
  'buck.vIn': (l) =>
      (meaning: l.helpFieldBuckVInMeaning, unit: 'V', range: '> 0'),
  'buck.vOut': (l) => (
    meaning: l.helpFieldBuckVOutMeaning,
    unit: 'V',
    range: '0 < V_out < V_in',
  ),
  'buck.iOut': (l) =>
      (meaning: l.helpFieldBuckIOutMeaning, unit: 'A', range: '≥ 0'),
  'buck.iRipple': (l) => (
    meaning: l.helpFieldBuckIRippleMeaning,
    unit: 'A',
    range: l.helpFieldRangeRipple,
  ),
  'buck.l': (l) => (meaning: l.helpFieldBuckLMeaning, unit: 'H', range: '> 0'),
  'buck.fSw': (l) =>
      (meaning: l.helpFieldBuckFSwMeaning, unit: 'Hz', range: '> 0'),
  'halfBridge.vDc': (l) =>
      (meaning: l.helpFieldHalfBridgeVDcMeaning, unit: 'V', range: '> 0'),
  'halfBridge.vOut': (l) => (
    meaning: l.helpFieldHalfBridgeVOutMeaning,
    unit: 'V',
    range: '0 < V_out < V_dc',
  ),
  'halfBridge.iLAvg': (l) => (
    meaning: l.helpFieldHalfBridgeILAvgMeaning,
    unit: 'A',
    range: l.helpFieldRangeAnySign,
  ),
  'halfBridge.iRipple': (l) =>
      (meaning: l.helpFieldHalfBridgeIRippleMeaning, unit: 'A', range: '≥ 0'),
  'halfBridge.fSw': (l) =>
      (meaning: l.helpFieldHalfBridgeFSwMeaning, unit: 'Hz', range: '> 0'),
  'b6.vDc': (l) => (meaning: l.helpFieldB6VDcMeaning, unit: 'V', range: '> 0'),
  'b6.iPeak': (l) =>
      (meaning: l.helpFieldB6IPeakMeaning, unit: 'A', range: '≥ 0'),
  'b6.m': (l) => (
    meaning: l.helpFieldB6MMeaning,
    unit: l.helpFieldUnitDimensionless,
    range: '0 … 1',
  ),
  'b6.cosPhi': (l) => (
    meaning: l.helpFieldB6CosPhiMeaning,
    unit: l.helpFieldUnitDimensionless,
    range: '−1 … 1',
  ),
  'b6.fSw': (l) => (meaning: l.helpFieldB6FSwMeaning, unit: 'Hz', range: '≥ 0'),
  'thermal.tAmbient': (l) => (
    meaning: l.helpFieldThermalTAmbientMeaning,
    unit: '°C',
    range: l.helpFieldRangeFinite,
  ),
  'thermal.rSinkAmbient': (l) => (
    meaning: l.helpFieldThermalRSinkAmbientMeaning,
    unit: 'K/W',
    range: '> 0',
  ),
  'thermal.rTh': (l) =>
      (meaning: l.helpFieldThermalRThMeaning, unit: 'K/W', range: '≥ 0'),
  'inductor.l': (l) => (
    meaning: l.helpFieldInductorLMeaning,
    unit: 'H',
    range: l.helpFieldRangePositiveOrEmpty,
  ),
  'inductor.vE': (l) =>
      (meaning: l.helpFieldInductorVEMeaning, unit: 'm³', range: '≥ 0'),
  'inductor.aE': (l) =>
      (meaning: l.helpFieldInductorAEMeaning, unit: 'm²', range: '> 0'),
  'inductor.turns': (l) => (
    meaning: l.helpFieldInductorTurnsMeaning,
    unit: l.helpFieldUnitCount,
    range: l.helpFieldRangeInteger,
  ),
  'inductor.rDc20': (l) =>
      (meaning: l.helpFieldInductorRDc20Meaning, unit: 'Ω', range: '≥ 0'),
  'inductor.rTh': (l) =>
      (meaning: l.helpFieldInductorRThMeaning, unit: 'K/W', range: '≥ 0'),
  'inductor.cTh': (l) => (
    meaning: l.helpFieldInductorCThMeaning,
    unit: 'J/K',
    range: l.helpFieldRangeFiniteOrEmpty,
  ),
  'inductor.alphaT': (l) => (
    meaning: l.helpFieldInductorAlphaTMeaning,
    unit: '1/K',
    range: l.helpFieldRangeFiniteOrEmpty,
  ),
  'inductor.core.k': (l) =>
      (meaning: l.helpFieldInductorCoreKMeaning, unit: 'W/m³', range: '> 0'),
  'inductor.core.alpha': (l) => (
    meaning: l.helpFieldInductorCoreAlphaMeaning,
    unit: l.helpFieldUnitDimensionless,
    range: '> 0',
  ),
  'inductor.core.beta': (l) => (
    meaning: l.helpFieldInductorCoreBetaMeaning,
    unit: l.helpFieldUnitDimensionless,
    range: '> 0',
  ),
  'sim.cOut': (l) => (
    meaning: l.helpFieldSimCOutMeaning,
    unit: 'F',
    range: l.helpFieldRangePositiveRequired,
  ),
  'sim.fOut': (l) => (
    meaning: l.helpFieldSimFOutMeaning,
    unit: 'Hz',
    range: l.helpFieldRangePositiveRequired,
  ),
  'sim.relTol': (l) => (
    meaning: l.helpFieldSimRelTolMeaning,
    unit: l.helpFieldUnitDimensionless,
    range: l.helpFieldRangePositiveOrDefault,
  ),
  'sim.ssTol': (l) => (
    meaning: l.helpFieldSimSsTolMeaning,
    unit: l.helpFieldUnitDimensionless,
    range: l.helpFieldRangePositiveOrDefault,
  ),
  'sim.hMax': (l) => (
    meaning: l.helpFieldSimHMaxMeaning,
    unit: 's',
    range: l.helpFieldRangePositiveOrDefault,
  ),
  'sim.tStop': (l) => (
    meaning: l.helpFieldSimTStopMeaning,
    unit: 's',
    range: l.helpFieldRangePositiveOrDefault,
  ),
  'sim.maxPeriods': (l) => (
    meaning: l.helpFieldSimMaxPeriodsMeaning,
    unit: l.helpFieldUnitCount,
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

/// Tooltip text of input [key]: meaning, unit and valid range; `null` if unknown.
String? fieldTooltip(String key) => switch (fieldHelp(key)) {
  null => null,
  final h => currentL10n.helpFieldTooltip(h.meaning, h.unit, h.range),
};

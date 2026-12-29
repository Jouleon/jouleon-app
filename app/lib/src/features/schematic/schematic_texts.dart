// Localized names of symbol kinds, source time functions, analyses and symbol parameters of the
// schematic editor. The parameter keys and their SI units come from Rust
// (`schematic_param_defs`); this file only names them.
import '../../rust/schematic.dart';
import '../../units.dart';
import '../../../l10n/l10n.dart';
import 'schematic_api.dart';
import 'schematic_model.dart';

String kindName(SchematicSymbolKind k) => switch (k) {
  SchematicSymbolKind.resistor => currentL10n.schematicKindResistor,
  SchematicSymbolKind.capacitor => currentL10n.schematicKindCapacitor,
  SchematicSymbolKind.inductor => currentL10n.schematicKindInductor,
  SchematicSymbolKind.voltageSource => currentL10n.schematicKindVoltageSource,
  SchematicSymbolKind.currentSource => currentL10n.schematicKindCurrentSource,
  SchematicSymbolKind.switch_ => currentL10n.schematicKindSwitch,
  SchematicSymbolKind.diode => currentL10n.schematicKindDiode,
  SchematicSymbolKind.mosfet => currentL10n.schematicKindMosfet,
  SchematicSymbolKind.igbt => currentL10n.schematicKindIgbt,
  SchematicSymbolKind.thyristor => currentL10n.schematicKindThyristor,
  SchematicSymbolKind.transformer => currentL10n.schematicKindTransformer,
  SchematicSymbolKind.transformer3 => currentL10n.schematicKindTransformer3,
  SchematicSymbolKind.transformer4 => currentL10n.schematicKindTransformer4,
  SchematicSymbolKind.vcvs => currentL10n.schematicKindVcvs,
  SchematicSymbolKind.vccs => currentL10n.schematicKindVccs,
  SchematicSymbolKind.opAmp => currentL10n.schematicKindOpAmp,
  SchematicSymbolKind.lisn => currentL10n.schematicKindLisn,
  SchematicSymbolKind.cmChoke => currentL10n.schematicKindCmChoke,
  SchematicSymbolKind.ground => currentL10n.schematicKindGround,
  SchematicSymbolKind.netLabel => currentL10n.schematicKindNetLabel,
  SchematicSymbolKind.probe => currentL10n.schematicKindProbe,
  SchematicSymbolKind.thermalResistor =>
    currentL10n.schematicKindThermalResistor,
  SchematicSymbolKind.thermalCapacitor =>
    currentL10n.schematicKindThermalCapacitor,
  SchematicSymbolKind.heatSource => currentL10n.schematicKindHeatSource,
  SchematicSymbolKind.fixedTemperature =>
    currentL10n.schematicKindFixedTemperature,
  SchematicSymbolKind.thermalAmbient => currentL10n.schematicKindThermalAmbient,
  SchematicSymbolKind.deviceHeat => currentL10n.schematicKindDeviceHeat,
};

/// `true` for the symbols of a thermal network.
bool isThermalKind(SchematicSymbolKind k) => switch (k) {
  SchematicSymbolKind.thermalResistor ||
  SchematicSymbolKind.thermalCapacitor ||
  SchematicSymbolKind.heatSource ||
  SchematicSymbolKind.fixedTemperature ||
  SchematicSymbolKind.thermalAmbient ||
  SchematicSymbolKind.deviceHeat => true,
  _ => false,
};

/// Short symbol shown as secondary text under the written-out name of a controlled source
/// (`VCVS`, `VCCS`) or of the artificial network (`LISN`); `null` for the other kinds.
String? kindSymbol(SchematicSymbolKind k) => switch (k) {
  SchematicSymbolKind.vcvs => 'VCVS',
  SchematicSymbolKind.vccs => 'VCCS',
  SchematicSymbolKind.lisn => 'LISN',
  _ => null,
};

/// Key of a symbol kind for widget keys (`schematic.palette.<key>`).
String kindKey(SchematicSymbolKind k) =>
    k == SchematicSymbolKind.switch_ ? 'switch' : k.name;

String waveformName(SourceWaveformKind w) => switch (w) {
  SourceWaveformKind.dc => currentL10n.schematicWaveformDc,
  SourceWaveformKind.step => currentL10n.schematicWaveformStep,
  SourceWaveformKind.pulse => currentL10n.schematicWaveformPulse,
  SourceWaveformKind.sine => currentL10n.schematicWaveformSine,
  SourceWaveformKind.pwl => currentL10n.schematicWaveformPwl,
};

String analysisName(SchematicAnalysis a) => switch (a) {
  SchematicAnalysis.transient => currentL10n.schematicAnalysisTransient,
  SchematicAnalysis.periodicShooting => currentL10n.schematicAnalysisShooting,
  SchematicAnalysis.periodicBruteForce =>
    currentL10n.schematicAnalysisBruteForce,
};

final RegExp _windingKey = RegExp(r'^w(\d)_(turns|r|l_leak|i0)$');

/// Label of parameter [key] (keys of `schematic_param_defs`).
String paramLabel(String key, {SchematicSymbolKind? kind}) {
  if (key == 'core' && kind == SchematicSymbolKind.cmChoke) {
    return currentL10n.schematicParamChokeCore;
  }
  if (key == 'width' && kind == SchematicSymbolKind.thyristor) {
    return currentL10n.schematicParamGatePulse;
  }
  final w = _windingKey.firstMatch(key);
  if (w != null) {
    final k = int.parse(w.group(1)!);
    return switch (w.group(2)) {
      'turns' => currentL10n.schematicParamWindingTurns(k),
      'r' => currentL10n.schematicParamWindingResistance(k),
      'l_leak' => currentL10n.schematicParamWindingLeakage(k),
      _ => currentL10n.schematicParamWindingCurrent(k),
    };
  }
  return _paramLabel(key);
}

String _paramLabel(String key) => switch (key) {
  'l_m' => 'L_m',
  'core' => currentL10n.schematicParamCore,
  'core_k' => 'k',
  'core_alpha' => 'α',
  'core_beta' => 'β',
  'core_a_e' => 'A_e',
  'core_v_e' => 'V_e',
  'core_turns' => currentL10n.schematicParamCoreTurns,
  'core_b_sat' => 'B_sat',
  'l_leak' => currentL10n.schematicParamLeakage,
  'r' => 'R',
  'c' => 'C',
  'l' => 'L',
  'v0' => currentL10n.schematicParamV0,
  'i0' => currentL10n.schematicParamI0,
  'value' => currentL10n.schematicParamValue,
  'v1' => currentL10n.schematicParamV1,
  't0' => currentL10n.schematicParamT0,
  'v_low' => currentL10n.schematicParamVLow,
  'v_high' => currentL10n.schematicParamVHigh,
  'delay' => currentL10n.schematicParamDelay,
  'width' => currentL10n.schematicParamWidth,
  'period' => currentL10n.schematicParamPeriod,
  'offset' => currentL10n.schematicParamOffset,
  'amplitude' => currentL10n.schematicParamAmplitude,
  'f' => currentL10n.schematicParamFrequency,
  'phase' => currentL10n.schematicParamPhase,
  'r_on' => 'R_on',
  'r_off' => 'R_off',
  'v_f0' => currentL10n.schematicParamVf0,
  'v_ce0' => 'V_CE0',
  'v_t0' => 'V_T0',
  't_q' => currentL10n.schematicParamTurnOffTime,
  'f_line' => currentL10n.schematicParamLineFrequency,
  'natural' => currentL10n.schematicParamNaturalFiring,
  'alpha' => currentL10n.schematicParamFiringAngle,
  'f_sw' => currentL10n.schematicParamFsw,
  'duty' => currentL10n.schematicParamDuty,
  't_dead' => currentL10n.schematicParamDeadTime,
  'complementary' => currentL10n.schematicParamComplementary,
  'sine' => currentL10n.schematicParamSinePwm,
  'sine_amplitude' => currentL10n.schematicParamSineAmplitude,
  'sine_f_m' => currentL10n.schematicParamSineFrequency,
  'sine_angle' => currentL10n.schematicParamSineAngle,
  'body_diode' => currentL10n.schematicParamBodyDiode,
  'body_r_on' => currentL10n.schematicParamBodyRon,
  'body_v_f0' => currentL10n.schematicParamBodyVf0,
  'synchronous_rectifier' => currentL10n.schematicParamSynchronousRectifier,
  'diode' => currentL10n.schematicParamFreewheelDiode,
  'diode_r_on' => currentL10n.schematicParamDiodeRon,
  'diode_v_f0' => currentL10n.schematicParamDiodeVf0,
  'gain' => currentL10n.schematicParamGain,
  'gm' => currentL10n.schematicParamGm,
  'single_pole' => currentL10n.schematicParamSinglePole,
  'a_ol' => 'A_OL',
  'gbw' => 'GBW',
  'r_out' => 'R_out',
  'c_supply' => currentL10n.schematicParamLisnCSupply,
  'c_couple' => currentL10n.schematicParamLisnCCouple,
  'r_measure' => currentL10n.schematicParamLisnRMeasure,
  'r_bleed' => currentL10n.schematicParamLisnRBleed,
  'esr' => currentL10n.schematicParamEsr,
  'esl' => currentL10n.schematicParamEsl,
  'c_par' => currentL10n.schematicParamCPar,
  'c_case' => currentL10n.schematicParamCCase,
  'c_winding' => currentL10n.schematicParamCWinding,
  'r_par' => currentL10n.schematicParamRPar,
  'r_th' => 'R_th',
  'c_th' => 'C_th',
  'p' => currentL10n.schematicParamHeat,
  't' => currentL10n.schematicParamTemperature,
  'at_junction' => currentL10n.schematicParamAtJunction,
  _ => key,
};

/// The parameters of a thyristor that it takes from the one it follows.
const followedKeys = {'f_line', 'alpha', 'width'};

/// The parameters that only the EMC analysis uses (`jouleon_io::schematic::Parasitics`); 0 means
/// not given.
const parasiticKeys = {'esr', 'esl', 'c_par', 'r_par', 'c_case', 'c_winding'};

/// Key of the parameter that is the main value of [s] in the drawing (`r` of a resistor,
/// `value` of a DC source, `l_m` of a transformer), `null` for a symbol without one (ground,
/// net label, probe, amplifier, a PWL source, a semiconductor with a library part).
String? mainParamKey(SchematicSymbolDto s) => switch (s.kind) {
  SchematicSymbolKind.resistor => 'r',
  SchematicSymbolKind.capacitor => 'c',
  SchematicSymbolKind.inductor => 'l',
  SchematicSymbolKind.voltageSource ||
  SchematicSymbolKind.currentSource => switch (s.waveform) {
    null || SourceWaveformKind.dc => 'value',
    SourceWaveformKind.step => 'v1',
    SourceWaveformKind.pulse => 'v_high',
    SourceWaveformKind.sine => 'amplitude',
    SourceWaveformKind.pwl => null,
  },
  SchematicSymbolKind.transformer ||
  SchematicSymbolKind.transformer3 ||
  SchematicSymbolKind.transformer4 ||
  SchematicSymbolKind.cmChoke => 'l_m',
  SchematicSymbolKind.vcvs => 'gain',
  SchematicSymbolKind.vccs => 'gm',
  SchematicSymbolKind.lisn => 'l',
  SchematicSymbolKind.thermalResistor => 'r_th',
  SchematicSymbolKind.thermalCapacitor => 'c_th',
  SchematicSymbolKind.heatSource => 'p',
  SchematicSymbolKind.fixedTemperature => 't',
  // The ideal switch elements: their on-resistance; a library part replaces it.
  SchematicSymbolKind.switch_ ||
  SchematicSymbolKind.diode ||
  SchematicSymbolKind.mosfet ||
  SchematicSymbolKind.igbt ||
  SchematicSymbolKind.thyristor => s.part_.isEmpty ? 'r_on' : null,
  _ => null,
};

/// The main value of [s] as drawn next to its name (`1 kΩ`, `10 µH`, `48 V`, `×10`), with
/// the unit of the parameter from Rust (`schematic_param_defs`); `null` if the symbol has
/// none ([mainParamKey]).
String? symbolValueText(SchematicSymbolDto s, SchematicApi api) {
  if (s.kind == SchematicSymbolKind.deviceHeat) return s.device;
  final key = mainParamKey(s);
  if (key == null) return null;
  final v = s.param(key);
  if (v == null) return null;
  final unit = api
      .paramDefs(s.kind, s.waveform)
      .where((d) => d.key == key)
      .firstOrNull
      ?.unit;
  if (unit == null) return null;
  final text = formatSiAny(v, unit, digits: 3);
  // A gain has no unit: "×10" reads as a factor.
  return unit.isEmpty ? '×$text' : text;
}

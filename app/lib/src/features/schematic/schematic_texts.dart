// Localized names of symbol kinds, source time functions, analyses and symbol parameters of the
// schematic editor. The parameter keys and their SI units come from Rust
// (`schematic_param_defs`); this file only names them.
import '../../rust/schematic.dart';
import '../../../l10n/l10n.dart';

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
  SchematicSymbolKind.ground => currentL10n.schematicKindGround,
  SchematicSymbolKind.netLabel => currentL10n.schematicKindNetLabel,
  SchematicSymbolKind.probe => currentL10n.schematicKindProbe,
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

/// Label of parameter [key] (keys of `schematic_param_defs`).
String paramLabel(String key) => switch (key) {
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
  'diode' => currentL10n.schematicParamFreewheelDiode,
  'diode_r_on' => currentL10n.schematicParamDiodeRon,
  'diode_v_f0' => currentL10n.schematicParamDiodeVf0,
  _ => key,
};

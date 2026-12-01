// German names of symbol kinds, source time functions, analyses and symbol parameters of the
// schematic editor. The parameter keys and their SI units come from Rust
// (`schematic_param_defs`); this file only names them.
import '../../rust/schematic.dart';

String kindName(SchematicSymbolKind k) => switch (k) {
  SchematicSymbolKind.resistor => 'Widerstand',
  SchematicSymbolKind.capacitor => 'Kondensator',
  SchematicSymbolKind.inductor => 'Induktivität',
  SchematicSymbolKind.voltageSource => 'Spannungsquelle',
  SchematicSymbolKind.currentSource => 'Stromquelle',
  SchematicSymbolKind.switch_ => 'Schalter',
  SchematicSymbolKind.diode => 'Diode',
  SchematicSymbolKind.mosfet => 'MOSFET',
  SchematicSymbolKind.igbt => 'IGBT',
  SchematicSymbolKind.ground => 'Masse',
  SchematicSymbolKind.netLabel => 'Netzname',
  SchematicSymbolKind.probe => 'Messpunkt',
};

/// Key of a symbol kind for widget keys (`schematic.palette.<key>`).
String kindKey(SchematicSymbolKind k) =>
    k == SchematicSymbolKind.switch_ ? 'switch' : k.name;

String waveformName(SourceWaveformKind w) => switch (w) {
  SourceWaveformKind.dc => 'Gleichwert',
  SourceWaveformKind.step => 'Sprung',
  SourceWaveformKind.pulse => 'Puls',
  SourceWaveformKind.sine => 'Sinus',
  SourceWaveformKind.pwl => 'Stückweise linear',
};

String analysisName(SchematicAnalysis a) => switch (a) {
  SchematicAnalysis.transient => 'Transient',
  SchematicAnalysis.periodicShooting => 'Eingeschwungen (Shooting)',
  SchematicAnalysis.periodicBruteForce =>
    'Eingeschwungen (Periode für Periode)',
};

/// German label of parameter [key] (keys of `schematic_param_defs`).
String paramLabel(String key) => switch (key) {
  'r' => 'R',
  'c' => 'C',
  'l' => 'L',
  'v0' => 'Anfangswert v0',
  'i0' => 'Anfangsstrom i0',
  'value' => 'Wert',
  'v1' => 'Endwert v1',
  't0' => 'Sprungzeit t0',
  'v_low' => 'Low-Wert',
  'v_high' => 'High-Wert',
  'delay' => 'Verzögerung',
  'width' => 'Pulsbreite',
  'period' => 'Periode',
  'offset' => 'Offset',
  'amplitude' => 'Amplitude',
  'f' => 'Frequenz',
  'phase' => 'Phase',
  'r_on' => 'R_on',
  'r_off' => 'R_off',
  'v_f0' => 'Schwellspannung V_F0',
  'v_ce0' => 'V_CE0',
  'f_sw' => 'Schaltfrequenz',
  'duty' => 'Tastgrad',
  't_dead' => 'Totzeit',
  'complementary' => 'invertiert (Low-Side)',
  'sine' => 'Sinus-PWM',
  'sine_amplitude' => 'Modulationsamplitude',
  'sine_f_m' => 'Modulationsfrequenz',
  'sine_angle' => 'Modulationswinkel',
  'body_diode' => 'Bodydiode',
  'body_r_on' => 'Bodydiode R_on',
  'body_v_f0' => 'Bodydiode V_F0',
  'diode' => 'Freilaufdiode',
  'diode_r_on' => 'Diode R_on',
  'diode_v_f0' => 'Diode V_F0',
  _ => key,
};

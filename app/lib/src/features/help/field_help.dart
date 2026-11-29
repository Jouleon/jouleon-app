// Tooltip texts of the project inputs: meaning, unit and valid range (German).
//
// The ranges are those that Rust checks (doc comments of `jouleon-ffi/src/api.rs` and
// `jouleon-io`); they are shown, not enforced, here.

/// Meaning, SI unit and valid range of one input.
typedef FieldHelp = ({String meaning, String unit, String range});

const Map<String, FieldHelp> _help = {
  'buck.vIn': (meaning: 'Eingangsspannung', unit: 'V', range: '> 0'),
  'buck.vOut': (
    meaning: 'Ausgangsspannung',
    unit: 'V',
    range: '0 < V_out < V_in',
  ),
  'buck.iOut': (
    meaning: 'Ausgangsstrom (Gleichanteil des Drosselstroms)',
    unit: 'A',
    range: '≥ 0',
  ),
  'buck.iRipple': (
    meaning: 'Rippelstrom der Drossel, Spitze-Spitze',
    unit: 'A',
    range: '≥ 0; ΔI_L/2 > I_out bedeutet Lückbetrieb',
  ),
  'buck.l': (
    meaning: 'Ausgangsinduktivität; ΔI_L wird daraus berechnet',
    unit: 'H',
    range: '> 0',
  ),
  'buck.fSw': (meaning: 'Schaltfrequenz', unit: 'Hz', range: '> 0'),
  'halfBridge.vDc': (meaning: 'Zwischenkreisspannung', unit: 'V', range: '> 0'),
  'halfBridge.vOut': (
    meaning: 'Spannung der Drosselseite',
    unit: 'V',
    range: '0 < V_out < V_dc',
  ),
  'halfBridge.iLAvg': (
    meaning:
        'Mittlerer Drosselstrom (positiv: Tiefsetzer, negativ: Hochsetzer)',
    unit: 'A',
    range: 'beliebiges Vorzeichen',
  ),
  'halfBridge.iRipple': (
    meaning: 'Rippelstrom der Drossel, Spitze-Spitze',
    unit: 'A',
    range: '≥ 0',
  ),
  'halfBridge.fSw': (meaning: 'Schaltfrequenz', unit: 'Hz', range: '> 0'),
  'b6.vDc': (meaning: 'Zwischenkreisspannung', unit: 'V', range: '> 0'),
  'b6.iPeak': (
    meaning: 'Scheitelwert des sinusförmigen Phasenstroms',
    unit: 'A',
    range: '≥ 0',
  ),
  'b6.m': (meaning: 'Modulationsgrad', unit: 'dimensionslos', range: '0 … 1'),
  'b6.cosPhi': (
    meaning: 'Leistungsfaktor cos φ',
    unit: 'dimensionslos',
    range: '−1 … 1',
  ),
  'b6.fSw': (meaning: 'Schaltfrequenz', unit: 'Hz', range: '≥ 0'),
  'thermal.tAmbient': (
    meaning: 'Umgebungstemperatur',
    unit: '°C',
    range: 'endlich',
  ),
  'thermal.rSinkAmbient': (
    meaning: 'Wärmewiderstand Kühlkörper → Umgebung',
    unit: 'K/W',
    range: '> 0',
  ),
  'thermal.rTh': (
    meaning:
        'Wärmewiderstand Gehäuse → Umgebung (je Bauteil) bzw. '
        'Gehäuse → Kühlkörper (gemeinsamer Kühlkörper)',
    unit: 'K/W',
    range: '≥ 0',
  ),
  'inductor.l': (
    meaning: 'Induktivität der Drossel (nur Information)',
    unit: 'H',
    range: '> 0 oder leer',
  ),
  'inductor.vE': (
    meaning: 'Effektives Kernvolumen V_e',
    unit: 'm³',
    range: '≥ 0',
  ),
  'inductor.aE': (
    meaning: 'Effektiver Kernquerschnitt A_e',
    unit: 'm²',
    range: '> 0',
  ),
  'inductor.turns': (
    meaning: 'Windungszahl N',
    unit: 'Anzahl',
    range: 'ganzzahlig ≥ 1',
  ),
  'inductor.rDc20': (
    meaning: 'Gleichstromwiderstand der Wicklung bei 20 °C',
    unit: 'Ω',
    range: '≥ 0',
  ),
  'inductor.rTh': (
    meaning: 'Wärmewiderstand Wicklung → Bezugsknoten',
    unit: 'K/W',
    range: '≥ 0',
  ),
  'inductor.alphaT': (
    meaning:
        'Temperaturkoeffizient des Wicklungswiderstands bei 20 °C '
        '(leer: Kupfer, 0.00393 1/K)',
    unit: '1/K',
    range: 'endlich oder leer',
  ),
  'inductor.core.k': (
    meaning: 'Steinmetz-Koeffizient k (P_v = k·f^α·B̂^β, f in Hz, B̂ in T)',
    unit: 'W/m³',
    range: '> 0',
  ),
  'inductor.core.alpha': (
    meaning: 'Steinmetz-Frequenzexponent α',
    unit: 'dimensionslos',
    range: '> 0',
  ),
  'inductor.core.beta': (
    meaning: 'Steinmetz-Flussdichteexponent β',
    unit: 'dimensionslos',
    range: '> 0',
  ),
  'sim.cOut': (
    meaning:
        'Ausgangskondensator (Buck, Halbbrücke; Modi Schaltzyklus und '
        'Eingeschwungen)',
    unit: 'F',
    range: '> 0, dort erforderlich',
  ),
  'sim.fOut': (
    meaning:
        'Grundfrequenz des Ausgangs (B6; Modi Schaltzyklus und Eingeschwungen)',
    unit: 'Hz',
    range: '> 0, dort erforderlich',
  ),
  'sim.relTol': (
    meaning: 'Relative Fehlertoleranz der Zeitintegration',
    unit: 'dimensionslos',
    range: '> 0 oder leer (Standard)',
  ),
  'sim.ssTol': (
    meaning: 'Toleranz für den eingeschwungenen Zustand (skaliertes Residuum)',
    unit: 'dimensionslos',
    range: '> 0 oder leer (Standard)',
  ),
  'sim.hMax': (
    meaning: 'Größte Integrationsschrittweite',
    unit: 's',
    range: '> 0 oder leer (Standard)',
  ),
  'sim.tStop': (
    meaning: 'Simulierte Zeit (Modus Schaltzyklus)',
    unit: 's',
    range: '> 0 oder leer (Standard)',
  ),
  'sim.maxPeriods': (
    meaning: 'Höchstzahl simulierter Perioden (Modus Schaltzyklus)',
    unit: 'Anzahl',
    range: 'ganzzahlig ≥ 1 oder leer (Standard)',
  ),
};

/// Help of input [key] (`buck.fSw`, `thermal.rTh.0`, …); `null` if none is known.
FieldHelp? fieldHelp(String key) {
  final h = _help[key];
  if (h != null) return h;
  // Indexed fields (`thermal.rTh.3`) share one text.
  final base = key.replaceFirst(RegExp(r'\.\d+$'), '');
  return _help[base];
}

/// Tooltip text of input [key]: meaning, unit and valid range; `null` if unknown.
String? fieldTooltip(String key) => switch (fieldHelp(key)) {
  null => null,
  final h => '${h.meaning}\nEinheit: ${h.unit}\nGültiger Bereich: ${h.range}',
};

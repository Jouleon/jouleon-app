// Display texts for the English error and warning texts that Rust returns.
//
// Rust writes English. While the interface is English the text is shown as Rust wrote it
// (`localizedError`, `localizedWarning`, `localizedDiagnostic`); while it is German these
// functions use the German translation below (`germanError` and friends).
//
// Translation only: the meaning stays Rust's. Known message forms are translated; the
// technical detail (field names, values) is kept as Rust wrote it, so nothing is lost. A text
// of unknown form is shown behind a German lead-in instead of on its own.
import '../l10n/l10n.dart';
import 'units.dart';

/// Pattern → German text of a known Rust message (whole message or its detail).
typedef _Rule = (RegExp, String Function(Match));

String _g(Match m, int i) => m.group(i) ?? '';

/// German name of a study as Rust names it in its messages (`buck`, `half bridge`, …).
String _studyName(String s) => switch (s) {
  'buck' => 'Buck',
  'half bridge' || 'half-bridge' => 'Halbbrücke',
  'boost' => 'Boost',
  'flyback' => 'Flyback',
  'push-pull' => 'Push-Pull',
  'full bridge' || 'full-bridge' => 'Vollbrücke',
  _ => s,
};

/// Display name of a simulation input of Rust's `simulation.<name>`.
String _simulationInput(String name) => switch (name) {
  'c_out' => 'C_out',
  'f_out' => 'f_out',
  _ => 'simulation.$name',
};

/// Detail phrases of `jouleon-io` / `jouleon-core` validation (after the category prefix).
final List<_Rule> _detailRules = [
  (
    RegExp(r'''^the characteristic must be 0 at 0, got (.+)$'''),
    (m) => 'Die Kennlinie muss bei 0 den Wert 0 haben (Wert: ${_g(m, 1)})',
  ),
  (
    RegExp(
      r'''^(?:characteristic|incremental values|apparent values): the current or voltage must start at 0 or above and increase strictly, .+ \(at most (\d+) points\)$''',
    ),
    (m) =>
        'Strom oder Spannung der Tabelle müssen bei 0 oder darüber beginnen und streng steigen (höchstens ${_g(m, 1)} Punkte)',
  ),
  (
    RegExp(
      r'''^the (?:incremental|apparent) inductance or capacitance must be > 0 everywhere$''',
    ),
    (m) => 'Induktivität oder Kapazität müssen überall größer als 0 sein',
  ),
  (
    RegExp(
      r'''^the apparent inductance or capacitance falls faster than 1/x: .+$''',
    ),
    (m) => 'Die Werte fallen schneller als 1/x, der Fluss oder die Ladung würde also abnehmen. Sind es differentielle Werte?',
  ),
  (
    RegExp(
      r'''^the saturated inductance \((.+) H\) must be below the inductance without bias \((.+) H\)$''',
    ),
    (m) =>
        'Die Restinduktivität (${_g(m, 1)} H) muss kleiner als die Induktivität ohne Strom (${_g(m, 2)} H) sein',
  ),
  (
    RegExp(
      r'''^the drop of the inductance at the saturation current must be > 0 and leave more than the saturated inductance, got (.+)$''',
    ),
    (m) =>
        'Der Abfall der Induktivität beim Sättigungsstrom muss größer als 0 sein und mehr als die Restinduktivität übrig lassen (Wert: ${_g(m, 1)})',
  ),
  (
    RegExp(
      r'''^a characteristic needs 2 to (\d+) points with one flux or charge each$''',
    ),
    (m) => 'Eine Kennlinie braucht 2 bis ${_g(m, 1)} Punkte',
  ),
  (
    RegExp(r'''^the points of a characteristic must be finite$'''),
    (m) => 'Die Punkte der Kennlinie müssen endlich sein',
  ),
  (
    RegExp(
      r'''^current \(or voltage\) and flux \(or charge\) of a characteristic must both increase .+$''',
    ),
    (m) => 'Strom (oder Spannung) und Fluss (oder Ladung) der Kennlinie müssen beide steigen',
  ),
  (
    RegExp(r'''^the points of a characteristic lie too close together$'''),
    (m) => 'Die Punkte der Kennlinie liegen zu dicht beieinander',
  ),
  (
    RegExp(
      r'''^the (saturation current|drop of the inductance|saturated inductance|core|start temperature) is missing$''',
    ),
    (m) => switch (m.group(1)) {
      'saturation current' => 'Der Sättigungsstrom fehlt',
      'drop of the inductance' => 'Der Abfall der Induktivität fehlt',
      'saturated inductance' => 'Die Induktivität in Sättigung fehlt',
      'core' => 'Der Kern fehlt',
      _ => 'Die Starttemperatur fehlt',
    },
  ),
  (
    RegExp(
      r'''^(.+): the SPICE subset has no saturating inductor and no voltage-dependent capacitor; .+$''',
    ),
    (m) =>
        '${_g(m, 1)}: Der SPICE-Export kennt keine sättigende Spule und keinen spannungsabhängigen Kondensator. Geben Sie dem Bauteil für den Export einen festen Wert',
  ),
  (
    RegExp(
      r'''^the name "(.+)" belongs to the shared heat sink of the thermal setup: .+$''',
    ),
    (m) =>
        'Der Name „${_g(m, 1)}“ gehört dem gemeinsamen Kühlkörper des Projekts. Geben Sie dem Netz oder der Sonde im Wärmenetz einen anderen Namen',
  ),
  (
    RegExp(r'''^update_interval = (\S+) s is too short: .+$'''),
    (m) =>
        'Der Abstand der Nachführung von ${_g(m, 1)} s ist zu kurz für diesen Lauf',
  ),
  (
    RegExp(
      r'''^junction temperatures over time need the transient analysis$''',
    ),
    (m) => 'Der Temperaturverlauf braucht die Analyse „Transient“',
  ),
  (
    RegExp(
      r'''^load profile: it calculates the junction temperatures: remove the fixed junction temperature of the study$''',
    ),
    (m) => 'Das Lastprofil berechnet die Sperrschichttemperaturen selbst. Stellen Sie die Sperrschichttemperatur auf „Gekoppelt“',
  ),
  (
    RegExp(
      r'''^load profile: an own circuit has no parameter (\S+): use the parameters of its symbols$''',
    ),
    (m) =>
        'Eine eigene Schaltung hat keinen Parameter ${_g(m, 1)}. Nehmen Sie die Parameter ihrer Symbole',
  ),
  (
    RegExp(
      r'''^load profile: (\S+): the thermal network does not change with time$''',
    ),
    (m) => '${_g(m, 1)}: Das Wärmenetz ändert sich im Lastprofil nicht',
  ),
  (
    RegExp(r'''^load profile: it needs a semiconductor with a library part$'''),
    (m) => 'Das Lastprofil braucht einen Halbleiter mit einem Bauteil aus der Bibliothek',
  ),
  (
    RegExp(
      r'''^load profile: a channel cannot change the model of a semiconductor$''',
    ),
    (m) => 'Eine Spalte des Lastprofils kann das Modell eines Halbleiters nicht ändern',
  ),
  (
    RegExp(
      r'''^more than (\d+) simulations: the load profile has too many different operating points.*$''',
    ),
    (m) =>
        'Das Lastprofil hat zu viele verschiedene Arbeitspunkte (mehr als ${_g(m, 1)} Simulationen)',
  ),
  (
    RegExp(
      r'^simulation\.(\w+) \((.+?)\) is required for the (.+?) study in the '
      r'switching / shooting modes$',
    ),
    (m) =>
        '${_simulationInput(_g(m, 1))} (${_g(m, 2)}) ist für die Studie '
        '${_studyName(_g(m, 3))} in den Modi 2 und 3 („Schaltzyklus“ und '
        '„Eingeschwungen“) Pflicht',
  ),
  (
    RegExp(
      r'^(buck|half-bridge|half bridge|boost|flyback|push-pull|DAB) operating point: '
      r'(.+)$',
      dotAll: true,
    ),
    (m) => 'Arbeitspunkt ${_studyName(_g(m, 1))}: ${_detail(_g(m, 2))}',
  ),
  (
    RegExp(r'^need (.+?), got (.+)$'),
    (m) => 'nötig ist ${_g(m, 1)} (Wert: ${_g(m, 2)})',
  ),
  (
    RegExp(
      r'^loop gain: the frequencies must be below half the sampling frequency, (\S+) Hz$',
    ),
    (m) =>
        'Die Schleifenverstärkung geht nur bis unter die halbe Abtastfrequenz (${formatSi(double.parse(_g(m, 1)), 'Hz')}). Bitte die höchste Frequenz kleiner wählen',
  ),
  (
    RegExp(
      r'^frequency_response needs 0 < f_min < f_max, got (\S+) and (\S+) Hz$',
    ),
    (m) =>
        'Die Frequenzen müssen größer als 0 sein, und die niedrigste muss '
        'unter der höchsten liegen (${_g(m, 1)} und ${_g(m, 2)} Hz)',
  ),
  (
    RegExp(r'^frequency_response needs 2 to (\d+) points, got (\d+)$'),
    (m) => 'Es müssen 2 bis ${_g(m, 1)} Frequenzen sein (Wert: ${_g(m, 2)})',
  ),
  (
    RegExp(r'^frequency_response: the loop gain needs an amplitude > 0'),
    (m) =>
        'Das Testsignal der Schleifenverstärkung muss größer als 0 sein, und '
        'die Einschwingzeit darf nicht negativ sein',
  ),
  (
    RegExp(r'^frequency_response needs at least one output signal$'),
    (m) => 'Wähle mindestens ein Signal',
  ),
  (
    RegExp(r'^frequency_response: choose at least one switch$'),
    (m) => 'Wähle mindestens einen Schalter',
  ),
  (
    RegExp(r'^frequency_response: (.+) is not a switch with a gate signal$'),
    (m) =>
        '${_g(m, 1)} ist kein Schalter mit Ansteuerung. Wähle die Schalter '
        'für den Frequenzgang neu',
  ),
  (
    RegExp(r'^frequency_response: (.+) is not a voltage or current source$'),
    (m) => '${_g(m, 1)} ist keine Spannungs- oder Stromquelle',
  ),
  (
    RegExp(r'^the output impedance needs two nets'),
    (m) =>
        'Die Ausgangsimpedanz braucht zwei Netze: v(Netz) oder v(Netz, Netz)',
  ),
  (
    RegExp(
      r'^(.+): the frequency response needs sources that repeat',
      dotAll: true,
    ),
    (m) =>
        '${_g(m, 1)}: Der Frequenzgang braucht Quellen, die sich wiederholen '
        '(Gleich-, Sinus- oder Pulsquelle), weil er zu einem periodischen '
        'Zustand gehört',
  ),
  (
    RegExp(r'^the loop gain needs a controller'),
    (m) => 'Die Schleifenverstärkung braucht einen Regler',
  ),
  (
    RegExp(r'^the loop gain has at most (\d+) frequencies$'),
    (m) => 'Die Schleifenverstärkung hat höchstens ${_g(m, 1)} Frequenzen',
  ),
  (
    RegExp(r'^the controller has no output "(.*)" with a duty cycle'),
    (m) =>
        'Der Regler hat keine Stellgröße „${_g(m, 1)}“ mit Tastgrad, '
        'Frequenz, Phasenverschiebung oder Schwelle',
  ),
  (
    RegExp(r'^the loop gain has fixed junction temperatures'),
    (m) =>
        'Die Schleifenverstärkung rechnet mit festen Sperrschichttemperaturen: '
        'Der Regler darf keine messen',
  ),
  (
    RegExp(
      r'^(.+: )?the firing angle follows "(.*)", which is not a thyristor',
    ),
    (m) =>
        '${m.group(1) ?? ''}Der Zündwinkel kommt von „${_g(m, 2)}“, das ist '
        'kein Thyristor mit eigenem Zündwinkel',
  ),
  (
    RegExp(r'^(.+: )?firing needs f_line > 0 Hz'),
    (m) =>
        '${m.group(1) ?? ''}Der Thyristor braucht eine Netzfrequenz über 0 Hz, '
        'endliche Winkel und eine Pulsbreite zwischen 0° und 360°',
  ),
  (
    RegExp(r'^(.+?) must be below (.+)$'),
    (m) => '${_g(m, 1)} muss kleiner als ${_g(m, 2)} sein',
  ),
  (
    RegExp(r'^(.+?) must be above (.+)$'),
    (m) => '${_g(m, 1)} muss größer als ${_g(m, 2)} sein',
  ),
  (
    RegExp(r'^(.+?) must be finite and (.+?), got (.+)$'),
    (m) =>
        '${_g(m, 1)} muss endlich und ${_range(_g(m, 2))} sein '
        '(Wert: ${_g(m, 3)})',
  ),
  (
    RegExp(r'^(.+?) must be finite, got (.+)$'),
    (m) => '${_g(m, 1)} muss endlich sein (Wert: ${_g(m, 2)})',
  ),
  (
    RegExp(r'^(.+?) must be (.+?), got (.+)$'),
    (m) => '${_g(m, 1)} muss ${_range(_g(m, 2))} sein (Wert: ${_g(m, 3)})',
  ),
  (
    RegExp(r'^(.+?) must be (.+)$'),
    (m) => '${_g(m, 1)} muss ${_range(_g(m, 2))} sein',
  ),
  (RegExp(r'^(.+?) is not finite$'), (m) => '${_g(m, 1)} ist nicht endlich'),
  (
    RegExp(r'^(.+?) = (\S+) is not a finite number$'),
    (m) => '${_g(m, 1)} = ${_g(m, 2)} ist keine endliche Zahl',
  ),
  (RegExp(r'^(.+?) is required$'), (m) => '${_g(m, 1)} fehlt'),
  (
    RegExp(r'^(.+?) refers to unknown part "?([^"]*)"?$'),
    (m) => '${_g(m, 1)} verweist auf das unbekannte Bauteil „${_g(m, 2)}“',
  ),
  (
    RegExp(r'^unknown component: (.+)$'),
    (m) => 'Bauteil „${_g(m, 1)}“ ist nicht in der Bibliothek',
  ),
  (
    RegExp(
      r'^buck operating point needs i_ripple \(A\) or inductance l \(H\)$',
    ),
    (m) => 'der Buck-Arbeitspunkt braucht ΔI_L oder L',
  ),
  (
    RegExp(
      r'^the inductor needs a ripple current i_ripple > 0 A '
      r'\(it fixes the inductance\)$',
    ),
    (m) => 'die Drossel braucht ΔI_L > 0 A (daraus folgt die Induktivität)',
  ),
  (
    RegExp(r'^simulation\.esr = (\S+) Ω must not be negative$'),
    (m) =>
        'der ESR des Ausgangskondensators ist negativ (${_comma(_g(m, 1))} Ω)',
  ),
  (
    RegExp(r'^the sweep needs at least one frequency$'),
    (m) => 'der Sweep braucht mindestens eine Frequenz',
  ),
];

/// Losses of `jouleon_io::plecs`.
String _plecsLaw(String s) => switch (s) {
  'turn-on loss' => 'Einschaltenergie',
  'turn-off loss' => 'Ausschaltenergie',
  'conduction loss' => 'Durchlassspannung',
  'conduction loss with the gate off' => 'Body-Diode',
  _ => s,
};

/// Values of the operating point in the messages of `jouleon_io::plecs`, with their unit.
(String, String) _plecsAxis(String s) => switch (s) {
  'i' || 'the current' => ('Der Strom', ' A'),
  'v' || 'the voltage' => ('Die Spannung', ' V'),
  'T' => ('Die Sperrschichttemperatur', ' °C'),
  'first value' => ('Der 1. Wert', ''),
  'second value' => ('Der 2. Wert', ''),
  'third value' => ('Der 3. Wert', ''),
  _ => (s, ''),
};

/// A number of a Rust message with the German decimal comma.
String _comma(String s) =>
    double.tryParse(s) == null ? s : s.replaceAll('.', ',');

/// Messages of `jouleon_io::plecs`, after `PLECS file: `.
final List<_Rule> _plecsRules = [
  (
    RegExp(
      r'^(.+?): (?:table "(.+)": )?(i|v|T|first value|second value|third value) = '
      r'(\S+) is outside the data of the file, (\S+) to (\S+)$',
    ),
    (m) {
      final (name, unit) = _plecsAxis(_g(m, 3));
      final table = m.group(2) == null ? '' : ' der Tabelle „${_g(m, 2)}“';
      return '${_plecsLaw(_g(m, 1))}: $name$table (${_comma(_g(m, 4))}$unit) liegt '
          'außerhalb der Daten der Datei '
          '(${_comma(_g(m, 5))} bis ${_comma(_g(m, 6))}$unit).';
    },
  ),
  (
    RegExp(r'^(.+) = (\S+) is outside the range of the file, (\S+) to (\S+)$'),
    (m) {
      final (lo, hi) = (_comma(_g(m, 3)), _comma(_g(m, 4)));
      final range = switch ((lo, hi)) {
        ('-', '-') => '',
        ('-', _) => ' (höchstens $hi)',
        (_, '-') => ' (mindestens $lo)',
        _ => ' ($lo bis $hi)',
      };
      return '${_g(m, 1)} = ${_comma(_g(m, 2))} liegt außerhalb des Bereichs '
          'der Datei$range.';
    },
  ),
  (
    RegExp(r'^the junction temperature must be finite$'),
    (m) => 'Die Sperrschichttemperatur muss eine endliche Zahl sein.',
  ),
  (
    RegExp(r'^has no voltage rating: enter it$'),
    (m) => 'Die Datei nennt keine Sperrspannung. Bitte V_DS,max eintragen.',
  ),
  (
    RegExp(r'^has no on-state voltage above 25 °C at these conditions$'),
    (m) =>
        'Die Datei enthält für diesen Arbeitspunkt keine Durchlassspannung '
        'über 25 °C.',
  ),
  (
    RegExp(r'^has no (turn-on loss|turn-off loss|conduction loss)$'),
    (m) => 'In der Datei fehlt: ${_plecsLaw(_g(m, 1))}.',
  ),
  (
    RegExp(r'^larger than (\d+) bytes$'),
    (m) => 'Die Datei ist zu groß (höchstens ${_g(m, 1)} Byte).',
  ),
  (
    RegExp(r'^(the current|the voltage) must be finite and > 0$'),
    (m) => '${_plecsAxis(_g(m, 1)).$1} muss größer als 0 sein.',
  ),
  (
    RegExp(r'^the record needs the name of the person who checked it$'),
    (m) => 'Bitte eintragen, wer die Werte geprüft hat.',
  ),
  (
    RegExp(r'^not a thermal description'),
    (m) => 'Die Datei ist kein thermisches Modell im PLECS-Format.',
  ),
  (
    RegExp(r'^not readable as XML'),
    (m) => 'Die Datei ist keine lesbare XML-Datei.',
  ),
  (
    RegExp(r'^has no thermal chain$'),
    (m) =>
        'Die Datei enthält keinen Wärmewiderstand. So lässt sich das Bauteil '
        'nicht speichern.',
  ),
];

String _plecsDetail(String s) {
  for (final (re, f) in _plecsRules) {
    final m = re.firstMatch(s);
    if (m != null) return f(m);
  }
  return 'PLECS-Datei: $s';
}

/// "in [a, b]" / "> 0" / "≥ 0" stay mathematical; only the words are translated.
String _range(String r) => r
    .replaceAll(' or ', ' oder ')
    .replaceAll(' and ', ' und ')
    .replaceAll('positive', 'positiv')
    .replaceAll('finite', 'endlich')
    .replaceAll(' with ', ' mit ')
    .replaceAll(RegExp(r'^in '), 'in ');

String _detail(String d) {
  for (final (re, f) in _detailRules) {
    final m = re.firstMatch(d);
    if (m != null) return f(m);
  }
  return d;
}

/// Name of an input of the switching edges as the page and the dialog show it.
String _switchingInput(String s) =>
    switch (s.replaceFirst(RegExp(r'^diode\.'), '')) {
      'v_bus' => 'Busspannung',
      'i_load' => 'Laststrom',
      'l_loop' => 'Streuinduktivität der Schleife',
      'r_loop' => 'Widerstand der Schleife',
      'l_stray' => 'Streuinduktivität je MOSFET',
      'r_g_on' => 'Gate-Widerstand ein',
      'r_g_off' => 'Gate-Widerstand aus',
      'r_g_int' => 'Interner Gate-Widerstand',
      't_before' => 'Fenster davor',
      't_after' => 'Fenster danach',
      't_dead' => 'Zusätzliche Totzeit',
      't_j' => 'Sperrschichttemperatur',
      'v_ds_max' => 'V_DS,max',
      'r_ds_on_25' => 'R_DS(on)',
      'r_ds_on at t_j' => 'R_DS(on) bei dieser Temperatur',
      'v_gs_on' => 'V_GS von R_DS(on)',
      'v_f0' => 'V_F0',
      'v_f0 at t_j' => 'V_F0 bei dieser Temperatur',
      'r_f' => 'r_F',
      'r_f at t_j' => 'r_F bei dieser Temperatur',
      'i_f' => 'I_F',
      'di_dt' => 'di/dt',
      'q_rr' => 'Q_rr',
      'i_rm' => 'I_rrm',
      'l_d' => 'Drain',
      'l_s' => 'Source',
      'l_g' => 'Gate-Kreis',
      'lambda' => 'Kanallängenmodulation',
      'dibl' => 'Abfall von V_th je Volt V_DS',
      final o => o,
    };

/// `tested MOSFET` and `other MOSFET` of the double pulse; other names are the user's.
String _switchingDevice(String s) => switch (s) {
  'tested MOSFET' => 'Geprüfter MOSFET',
  'other MOSFET' => 'Anderer MOSFET',
  _ => s,
};

/// Fields of a detailed MOSFET in the messages of `jouleon_library::DetailedMosfet`.
String _deviceField(String s) => switch (s) {
  'v_ds_max' => 'V_DS,max',
  'transfer' => 'Übertragungskennlinie',
  'capacitances' => 'Kapazitäten',
  'body.recovery' => 'Sperrverzögerung',
  'package' => 'Gehäuse',
  'model' => 'Bauteilwerte',
  _ => s,
};

/// Notes and errors of the real switching edges (`jouleon_io::detail` and
/// `jouleon_core::circuit::detailed`).
final List<_Rule> _switchingRules = [
  // Descriptions of the built-in real parts, with the limits of their values.
  (
    RegExp(
      r'^GeneSiC (\d+) V, ([\d.]+) mΩ \((\d+) V\) SiC MOSFET, (\S+)\. For 25 °C: without '
      r'reverse recovery, switching loss at 175 °C about (\d+) % too low$',
    ),
    (m) =>
        'SiC-MOSFET von GeneSiC, ${_g(m, 1)} V, ${_g(m, 2).replaceFirst('.', ',')} mΩ (bei ${_g(m, 3)} V), '
        '${_g(m, 4)}. Gilt für 25 °C: ohne Sperrverzögerung; bei 175 °C sind die '
        'Schaltverluste etwa ${_g(m, 5)} % zu niedrig.',
  ),
  (
    RegExp(
      r'^GeneSiC (\d+) V, ([\d.]+) mΩ \((\d+) V\) SiC MOSFET, (\S+)\. For 25 °C and small gate '
      r'resistors: switching loss up to (\d+) % too low at (\d+) Ω and about (\d+) % at 175 °C$',
    ),
    (m) =>
        'SiC-MOSFET von GeneSiC, ${_g(m, 1)} V, ${_g(m, 2).replaceFirst('.', ',')} mΩ (bei ${_g(m, 3)} V), '
        '${_g(m, 4)}. Gilt für 25 °C und kleine Gate-Widerstände: Bei ${_g(m, 6)} Ω sind die '
        'Schaltverluste bis zu ${_g(m, 5)} % zu niedrig, bei 175 °C etwa ${_g(m, 7)} %.',
  ),
  (
    RegExp(
      r'^(.+): the peak voltage of (\S+) V is above the rating of (\S+) V$',
    ),
    (m) =>
        '${_switchingDevice(_g(m, 1))}: Die Spannungsspitze von ${_g(m, 2)} V liegt über der '
        'zulässigen Spannung von ${_g(m, 3)} V.',
  ),
  (
    RegExp(r'^(.+) turns on at the instant at which (.+) turns off: without'),
    (m) =>
        '${_g(m, 1)} schaltet genau dann ein, wenn ${_g(m, 2)} ausschaltet. Ohne '
        'Totzeit können reale MOSFETs die Versorgung kurzschließen.',
  ),
  (
    RegExp(
      r'^other MOSFET: its gate voltage rises to (\S+) V at the turn-on, above the '
      r'threshold voltage of (\S+) V',
    ),
    (m) =>
        'Anderer MOSFET: Seine Gate-Spannung steigt beim Einschalten auf '
        '${_comma(_g(m, 1))} V, über die Schwellspannung von '
        '${_comma(_g(m, 2))} V. Er schaltet kurz mit ein.',
  ),
  (
    RegExp(r'^the run ends (\S+) s after the edge'),
    (m) =>
        'Die Simulation endet ${_seconds(_g(m, 1))} nach der Flanke. Das Fenster '
        'ist deshalb kürzer als eingestellt.',
  ),
  (
    RegExp(r'^(.+): a drawn diode has no capacitance'),
    (m) =>
        '${_g(m, 1)}: Eine gezeichnete Diode hat hier keine Kapazität und keine '
        'Sperrverzögerung. Mit einer realen Diode ist der Einschaltverlust '
        'größer.',
  ),
  (
    RegExp(r'^(.+): blocks a negative voltage in the ideal run'),
    (m) =>
        '${_g(m, 1)}: Der ideale Schalter sperrt hier eine negative Spannung. Ein '
        'realer MOSFET leitet rückwärts.',
  ),
  (
    RegExp(r'^the device cannot carry (\S+) A at v_gs = (\S+) V'),
    (m) =>
        'Der MOSFET kann ${_comma(_g(m, 1))} A bei einer Gate-Spannung von '
        '${_comma(_g(m, 2))} V nicht führen.',
  ),
  (
    RegExp(r'^no stray inductance is given'),
    (m) =>
        'Es ist keine Streuinduktivität angegeben. Überschwingen und '
        'Nachschwingen kommen nur von den Gehäusen.',
  ),
  (
    RegExp(
      r'^double pulse: (.+) not reached within t_window = (\S+) s after the gate '
      r'command',
    ),
    (m) =>
        'Doppelpuls: Die Flanke endet nicht innerhalb von ${_seconds(_g(m, 2))}. '
        'Der Gate-Treiber ist zu schwach für dieses Bauteil.',
  ),
  (
    RegExp(
      r'^double pulse: the (tested|freewheeling) device does not block v_bus = '
      r'(\S+) V at v_off = (\S+) V',
    ),
    (m) =>
        'Doppelpuls: Der ${_g(m, 1) == 'tested' ? 'geprüfte' : 'andere'} MOSFET '
        'sperrt ${_comma(_g(m, 2))} V bei einer Gate-Spannung von '
        '${_comma(_g(m, 3))} V nicht.',
  ),
  (
    RegExp(
      r'^double pulse: the tested device cannot carry i_load = (\S+) A in the on '
      r'state at v_gs = (\S+) V',
    ),
    (m) =>
        'Doppelpuls: Der MOSFET kann ${_comma(_g(m, 1))} A bei einer '
        'Gate-Spannung von ${_comma(_g(m, 2))} V nicht führen.',
  ),
  (
    RegExp(r'^(?:double pulse|gate drive|package): (.+)$', dotAll: true),
    (m) => _switchingDetail(_g(m, 1)),
  ),
  (
    RegExp(r'^v_on must be > v_off'),
    (m) =>
        'Die Gate-Spannung im eingeschalteten Zustand muss größer sein als im '
        'ausgeschalteten.',
  ),
  (
    RegExp(r'^(.+): external plus internal gate resistance must be > 0 Ω$'),
    (m) =>
        '${_g(m, 1)}: Interner und äußerer Gate-Widerstand dürfen nicht beide 0 '
        'sein.',
  ),
  (
    RegExp(
      r'^(.+): ideal switches, ideal diodes and transformers in the detailed',
    ),
    (m) =>
        '${_g(m, 1)}: Transformatoren und IGBTs lassen sich noch nicht genauer '
        'ansehen.',
  ),
  (
    RegExp(r'^transfer points must rise in V_GS and in I_D$'),
    (m) =>
        'V_GS und I_D müssen beim zweiten Punkt größer sein als beim ersten.',
  ),
  (
    RegExp(r'^q_rr = (\S+) C must be larger than i_rm²/\(2·di_dt\) = (\S+) C'),
    (m) =>
        'Q_rr passt nicht zu I_rrm und di/dt: Es muss größer sein als '
        '${_si(_g(m, 2), 'C')}. Prüfen Sie auch die Einheit von di/dt (A/s).',
  ),
  (
    RegExp(
      r'^v_ds must be >= 0 V, C_rss <= C_oss and < C_iss \(at v_ds = (\S+) V\)$',
    ),
    (m) =>
        'C_rss darf nicht größer sein als C_oss und muss kleiner sein als C_iss '
        '(bei V_DS = ${_comma(_g(m, 1))} V).',
  ),
  (
    RegExp(r'^\S+: voltages must be strictly increasing$'),
    (m) => 'Die Spannungen müssen von Zeile zu Zeile steigen.',
  ),
  (
    RegExp(r'^v_gs_on = (\S+) V must be above the threshold voltage (\S+) V'),
    (m) =>
        'Die Gate-Spannung von R_DS(on) (${_comma(_g(m, 1))} V) muss über der '
        'Schwellspannung liegen (${_comma(_g(m, 2))} V).',
  ),
  (
    RegExp(r'^alpha must be in \[1, 2\], got (\S+)$'),
    (m) => 'Der Exponent der Kennlinie muss zwischen 1 und 2 liegen.',
  ),
  (
    RegExp(
      r'^(.+?)(?: \(\S+\))? must be finite(?: and (>=?) (\S+))?(?: \S+)?(?:, got .+)?$',
    ),
    (m) => _g(m, 2).isEmpty
        ? '${_switchingInput(_g(m, 1))} muss eine Zahl sein.'
        : '${_switchingInput(_g(m, 1))} muss ${_g(m, 2) == '>' ? 'größer als' : 'mindestens'} '
              '${_g(m, 3)} sein.',
  ),
];

String _si(String s, String unit) => switch (double.tryParse(s)) {
  final x? => formatSi(x, unit),
  null => '$s $unit',
};

String _seconds(String s) => _si(s, 's');

String _switchingDetail(String s) => _switchingText(s) ?? s;

/// German text of a message of the real switching edges; `null` for another one.
String? _switchingText(String s) {
  for (final (re, f) in _switchingRules) {
    final m = re.firstMatch(s);
    if (m != null) return f(m);
  }
  return null;
}

/// Messages of the EMC analysis (`jouleon_io::emc`, `jouleon_core::emc`).
final List<_Rule> _emcRules = [
  (
    RegExp(r'^emc\.filter\.converter: needs the names of two nets$'),
    (m) => 'Wählen Sie zwei verschiedene Netze am Wandler.',
  ),
  (
    RegExp(r'^the schematic has no net "(.*)"$'),
    (m) =>
        'Der Schaltplan hat kein Netz „${_g(m, 1)}“. Wählen Sie die Netze am Wandler neu.',
  ),
  (
    RegExp(r'^the artificial network is not connected$'),
    (m) => 'Die Netznachbildung ist nicht angeschlossen.',
  ),
  (
    RegExp(
      r'^there is no filter between the artificial network and the nets (.+) and (.+)$',
    ),
    (m) =>
        'Zwischen der Netznachbildung und den Netzen ${_g(m, 1)} und ${_g(m, 2)} ist kein Filter.',
  ),
  (
    RegExp(
      r'^the comparison with the switching losses needs (real edges|a limit)',
    ),
    (m) => _g(m, 1) == 'a limit'
        ? 'Der Vergleich mit den Schaltverlusten braucht einen Grenzwert.'
        : 'Der Vergleich mit den Schaltverlusten braucht reale Flanken.',
  ),
  (
    RegExp(
      r'^the drawn capacitors to the reference \((\S+) nF per line\) already '
      r'take the largest allowed capacitance of (\S+) nF$',
    ),
    (m) =>
        'Die gezeichneten Kondensatoren zum Bezug haben schon ${formatSi(1e-9 * double.parse(_g(m, 1)), 'F')} je Leitung, erlaubt sind ${formatSi(1e-9 * double.parse(_g(m, 2)), 'F')}. Für das Filter bleibt nichts übrig.',
  ),
  (
    RegExp(r'^c_y_max = \S+ F must be finite and > 0$'),
    (m) => 'C_Y je Leitung muss größer als 0 sein.',
  ),
  (
    RegExp(
      r'^(?:invalid parameter: )?leakage_ratio must be between 0 and 1, got ',
    ),
    (m) => 'Der Streuanteil der Drossel muss zwischen 0 und 1 liegen.',
  ),
  (
    RegExp(r'^unknown choke material "(.*)"$'),
    (m) => 'Diese Version kennt das Kernmaterial „${_g(m, 1)}“ nicht.',
  ),
  (
    RegExp(r'^no filter was calculated$'),
    (m) => 'Es wurde kein Filter berechnet.',
  ),
  (
    RegExp(
      r'^(?:.*: )?insertion loss at (\S+) Hz: no signal passes the filter$',
    ),
    (m) =>
        'Bei ${formatSi(double.parse(_g(m, 1)), 'Hz')} kommt kein Signal durch das Filter. Prüfen Sie, ob beide Leitungen verbunden sind.',
  ),
  (
    RegExp(
      r'^(?:invalid parameter: )?filter: the two lines are the same node$',
    ),
    (m) => 'Beide Leitungen des Filters liegen auf demselben Netz.',
  ),
  (
    RegExp(r'^(?:invalid parameter: )?filter: a line is the reference'),
    (m) => 'Eine Leitung des Filters ist zugleich der Bezug. Gleichtakt und Gegentakt gibt es dann nicht.',
  ),
  (
    RegExp(r'^no datasheet values for the IGBT (.+)$'),
    (m) => 'Für den IGBT ${_g(m, 1)} fehlen Werte für reale Flanken.',
  ),
  (
    RegExp(r'^(.+): the chosen IGBT has no diode, but a diode is drawn at it$'),
    (m) =>
        'Am IGBT ${_g(m, 1)} ist eine Diode gezeichnet, der gewählte IGBT hat aber keine.',
  ),
  (
    RegExp(r'^passives: "(.*)" has two entries$'),
    (m) => 'Für „${_g(m, 1)}“ gibt es zwei Einträge mit Verlustdaten.',
  ),
  (
    RegExp(r'^(?:.+: )?(.+): the run has no current of this part$'),
    (m) => 'Die Simulation enthält keinen Strom von ${_g(m, 1)}.',
  ),
  (
    RegExp(r'^nothing in the circuit has a gate$'),
    (m) => 'In der Schaltung hat kein Bauteil ein Gate.',
  ),
  (
    RegExp(
      r'^(.+): the switching frequency cannot change next to a source with a period',
    ),
    (m) =>
        '${_g(m, 1)}: Die Schaltfrequenz lässt sich neben einer Quelle mit eigener Periode nicht ändern.',
  ),
  (
    RegExp(r'^(\d+) points, at most (\d+)$'),
    (m) => '${_g(m, 1)} Rechnungen sind zu viele, höchstens ${_g(m, 2)}.',
  ),
  (
    RegExp(r'^the limits cover no line of the (?:calculated )?spectrum$'),
    (m) => 'Keine Spektrallinie liegt im Bereich der Grenzwerte.',
  ),
  (
    RegExp(r'^the filter assistant needs a limit$'),
    (m) => 'Der Filter-Assistent braucht einen Grenzwert.',
  ),
  (
    RegExp(
      r'^the calculated levels already keep (\S+) dB from the limits: no filter needed$',
    ),
    (m) =>
        'Die berechneten Pegel haben schon ${formatFixedDecimals(double.parse(_g(m, 1)), 1)} dB Abstand zum Grenzwert. Für diese Reserve braucht es kein Filter.',
  ),
  (
    RegExp(
      r'^the losses heat a device above (\S+) °C with the thermal resistance of (\S+) K/W$',
    ),
    (m) =>
        'Mit R_th = ${_si(_g(m, 2), 'K/W')} erwärmen die Verluste einen Halbleiter über ${_g(m, 1)} °C. Geben Sie einen kleineren Wert ein.',
  ),
  (
    RegExp(r'^passives: no part named "(.*)"$'),
    (m) =>
        'Für „${_g(m, 1)}“ gibt es Verlustdaten, aber kein Bauteil im Schaltplan. Entfernen Sie die Daten.',
  ),
  (
    RegExp(r'^passives: the data of "(.*)" are for another kind of part$'),
    (m) =>
        'Die Verlustdaten von „${_g(m, 1)}“ gehören zu einem anderen Bauteiltyp. Entfernen Sie sie.',
  ),
  (
    RegExp(r'the thermal reference of a passive part is the ambient$'),
    (m) =>
        'Der Wärmewiderstand einer Spule gilt hier immer gegen die Umgebung.',
  ),
  (
    RegExp(r'^the schematic already has an artificial network$'),
    (m) => 'Der Schaltplan hat schon eine Netznachbildung.',
  ),
  (
    RegExp(r'^the schematic has no artificial network'),
    (m) => 'Der Schaltplan hat keine Netznachbildung. Setzen Sie eine zwischen Versorgung und Wandler.',
  ),
  (
    RegExp(r'^the schematic has several artificial networks \((.+)\)'),
    (m) =>
        'Der Schaltplan hat mehrere Netznachbildungen (${_g(m, 1)}), die EMV-Rechnung braucht genau eine.',
  ),
  (
    RegExp(r'^the circuit has no DC voltage source'),
    (m) => 'Die Schaltung hat keine Gleichspannungsquelle als Versorgung.',
  ),
  (
    RegExp(r'^the circuit has several DC voltage sources \((.+)\)'),
    (m) =>
        'Die Schaltung hat mehrere Gleichspannungsquellen (${_g(m, 1)}). Wählen Sie die Versorgung.',
  ),
  (
    RegExp(r'^(.+): both pins must be connected$'),
    (m) => '${_g(m, 1)}: Beide Pins müssen verbunden sein.',
  ),
  (
    RegExp(
      r'^(?:not implemented yet: )?(.+): the EMC analysis of a gate with sine PWM',
    ),
    (m) =>
        '${_g(m, 1)}: Die EMV-Rechnung kann noch keine Sinus-PWM. Dafür fehlt ein Modell des Messempfängers.',
  ),
  (
    RegExp(
      r'^(?:not implemented yet: )?the disturbance voltage of a circuit whose waveforms '
      r'repeat with (\S+) Hz: below (\S+) Hz',
    ),
    (m) =>
        'Die Schaltung wiederholt sich mit ${formatSi(double.parse(_g(m, 1)), 'Hz')}. Unter '
        '${formatSi(double.parse(_g(m, 2)), 'Hz')} liegen mehrere Spektrallinien in der Bandbreite '
        'des Messempfängers; das kann die EMV-Rechnung noch nicht (z. B. Wechselrichter mit '
        'Sinus-PWM, Netzgleichrichter).',
  ),
  (
    RegExp(r'^(.+): the EMC analysis needs sources that repeat'),
    (m) =>
        '${_g(m, 1)}: Die EMV-Rechnung braucht Quellen, die sich wiederholen (Gleichwert, Sinus oder Puls).',
  ),
  (
    RegExp(r'^nothing in the circuit switches: the EMC analysis'),
    (m) => 'In der Schaltung schaltet nichts. Die EMV-Rechnung braucht ein Gate-Signal oder eine periodische Quelle.',
  ),
  (
    RegExp(
      r'^(?:invalid parameter: )?conducted emission: no pause of (\S+) s between',
    ),
    (m) =>
        'Zwischen zwei Schaltflanken gibt es keine Pause von ${formatSi(double.parse(_g(m, 1)), 's')}; die Auswertung kann nirgends beginnen.',
  ),
  (
    RegExp(
      r'^"(.*)" is not a disturbance voltage in dBµV, dBmV or dBm \(at 50 Ω\)$',
    ),
    (m) =>
        '„${_g(m, 1)}“ ist keine Störspannung in dBµV, dBmV oder dBm (an 50 Ω).',
  ),
  (
    RegExp(r'^"(.*)" is not a current in dBµA or dBmA$'),
    (m) => '„${_g(m, 1)}“ ist kein Strom in dBµA oder dBmA.',
  ),
  (
    RegExp(r'^"(.*)" is not a field strength in dBµV/m$'),
    (m) => '„${_g(m, 1)}“ ist keine Feldstärke in dBµV/m.',
  ),
  (
    RegExp(r'^the file has no value between (\d+) MHz and (\d+) MHz$'),
    (m) =>
        'Die Datei hat keinen Wert zwischen ${_g(m, 1)} MHz und ${_g(m, 2)} MHz.',
  ),
  (
    RegExp(r'^(?:emc\.radiated: )?source "(.*)": the name exists twice$'),
    (m) => 'Den Namen „${_g(m, 1)}“ gibt es schon.',
  ),
  (
    RegExp(r'^(?:emc\.radiated: )?source \d+ needs a name$'),
    (m) => 'Das Kabel oder die Schleife braucht einen Namen.',
  ),
  (
    RegExp(
      r'source "(.*)": .*(cable length|height of the (?:cable|loop)): must be >= (\S+) and <= (\S+) m, got',
    ),
    (m) =>
        '„${_g(m, 1)}“: ${_g(m, 2) == 'cable length' ? 'Die Länge' : 'Die Höhe'} muss zwischen ${formatSi(double.parse(_g(m, 3)), 'm')} und ${formatSi(double.parse(_g(m, 4)), 'm')} liegen.',
  ),
  (
    RegExp(r'source "(.*)": .*the area of the loop must be finite and > 0'),
    (m) => '„${_g(m, 1)}“: Die Fläche muss größer als 0 sein.',
  ),
  (
    RegExp(r'source "(.*)": .*a loop of \S+ m² is '),
    (m) =>
        '„${_g(m, 1)}“: Die Schleife ist für diese Abschätzung zu groß. Sie muss klein gegen den Antennenabstand und die Wellenlänge sein.',
  ),
  (
    RegExp(r'^the loop is too large for every antenna distance$'),
    (m) => 'Die Schleife ist für jeden Antennenabstand zu groß. Sie muss klein gegen den Abstand sein.',
  ),
  (
    RegExp(r'^the file has more than (\d+) points$'),
    (m) => 'Die Datei hat mehr als ${_g(m, 1)} Punkte.',
  ),
  (
    RegExp(r'^the transfer impedance of the probe must be finite$'),
    (m) => 'Die Transferimpedanz der Stromzange muss eine Zahl sein.',
  ),
  (
    RegExp(
      r'^a current from the schematic needs real switching edges: choose the devices$',
    ),
    (m) => 'Ein Strom aus dem Schaltplan braucht reale Schaltflanken. Wählen Sie oben auf dieser Seite die Schalter aus.',
  ),
  (
    RegExp(
      r'source "(.*)": the supply cable of the schematic needs a height of at least (\S+) m$',
    ),
    (m) =>
        '„${_g(m, 1)}“: Das Versorgungskabel aus dem Schaltplan braucht mindestens ${formatSi(double.parse(_g(m, 2)), 'm')} Höhe.',
  ),
  (
    RegExp(r'source "(.*)": the schematic has one supply cable only$'),
    (m) =>
        '„${_g(m, 1)}“: Der Schaltplan hat nur ein Versorgungskabel, und ein anderes Kabel nutzt dessen Strom schon.',
  ),
  (
    RegExp(
      r'current from the circuit: (.*): no element of this name whose current is calculated',
    ),
    (m) =>
        'Den Strom von „${_g(m, 1)}“ gibt es in der Rechnung nicht. Wählen Sie ein anderes Bauteil.',
  ),
  (
    RegExp(
      r'currents up to 300 MHz of a circuit whose waveforms repeat with (\S+) Hz, less than (\S+) Hz',
    ),
    (m) =>
        'Die Schaltung wiederholt sich erst mit ${formatSi(double.parse(_g(m, 1)), 'Hz')}. Ein Strom bis 300 MHz ist erst ab ${formatSi(double.parse(_g(m, 2)), 'Hz')} möglich. Rechnen Sie einen Arbeitspunkt mit festem Tastgrad.',
  ),
  (
    RegExp(
      r'currents up to 300 MHz with the source (.*), which is not constant',
    ),
    (m) =>
        'Ein Strom bis 300 MHz ist nur mit konstanten Quellen möglich, „${_g(m, 1)}“ ist nicht konstant.',
  ),
  (
    RegExp(r'currents up to 300 MHz of a circuit without switches and diodes'),
    (m) => 'Ohne Schalter und Dioden gibt es keinen Strom über 30 MHz.',
  ),
  (
    RegExp(r'^(?:emc\.radiated: )?the limit "(.*)" exists twice$'),
    (m) => 'Den Grenzwert „${_g(m, 1)}“ gibt es zweimal.',
  ),
  (
    RegExp(r'^unknown limit "(.*)"$'),
    (m) =>
        'Diese Version kennt den Grenzwert „${_g(m, 1)}“ nicht. Entfernen Sie ihn.',
  ),
  (
    RegExp(
      r'(?:conducted emission|current from the circuit): (\d+) settling periods of \S+ s need at least',
    ),
    (m) =>
        '${_g(m, 1)} Einschwingperioden brauchen zu viele Zeitschritte. Wählen Sie weniger.',
  ),
  (
    RegExp(r'is above the quasi-peak limit at (\S+) Hz'),
    (m) =>
        'Der Mittelwert-Grenzwert liegt bei ${formatSi(double.parse(_g(m, 1)), 'Hz')} über dem Quasi-Spitzen-Grenzwert. Sind die Spalten vertauscht?',
  ),
  (
    RegExp(r'limit line: the frequencies must ascend and span a range$'),
    (m) =>
        'Die Grenzwerttabelle braucht mindestens zwei ansteigende Frequenzen.',
  ),
  (
    RegExp(r'^the lines have different numbers of values \((\d+) and (\d+)\)$'),
    (m) =>
        'Die Zeilen der Datei haben verschieden viele Werte (${_g(m, 1)} und ${_g(m, 2)}).',
  ),
  (
    RegExp(r'^the frequencies must be > 0 Hz and ascend$'),
    (m) => 'Die Frequenzen müssen größer als 0 Hz sein und ansteigen.',
  ),
  (
    RegExp(r'^no line with a frequency and a level was found$'),
    (m) => 'Die Datei enthält keine Zeile mit Frequenz und Pegel.',
  ),
  (
    RegExp(r'^a limit table has a frequency and one or two limits$'),
    (m) => 'Eine Grenzwerttabelle hat eine Spalte mit der Frequenz und eine oder zwei mit Grenzwerten.',
  ),
  (
    RegExp(r'^emc\.settle_periods = \S+ must be (\d+) to (\d+)$'),
    (m) =>
        'Die Zahl der Einschwingperioden muss zwischen ${_g(m, 1)} und ${_g(m, 2)} liegen.',
  ),
  (
    RegExp(r'^emc\.edges\.(t_dead|l_stray) = \S+ must be finite and >= 0$'),
    (m) =>
        '${_g(m, 1) == 't_dead' ? 'Totzeit' : 'Streuinduktivität'}: Der Wert darf nicht negativ sein.',
  ),
];

/// Whole messages and category prefixes (`IoError`, `jouleon_core::Error`, field solver).
final List<_Rule> _rules = [
  (
    RegExp(
      r'^the heat sources would cool the thermal network to (\S+) °C in the steady state, below absolute zero$',
    ),
    (m) =>
        'Die Wärmequellen entziehen dem Wärmenetz mehr Wärme, als ihm zufließen kann: Der Endzustand läge '
        'bei ${_comma(_g(m, 1))} °C, unter dem absoluten Nullpunkt.',
  ),
  (
    RegExp(
      r'^(?:invalid parameter: )?the heat sources cool node \d+ below absolute zero \(.+\)$',
    ),
    (m) =>
        'Die Wärmequellen entziehen dem Wärmenetz mehr Wärme, als ihm zufließen kann: Eine Temperatur '
        'fällt unter den absoluten Nullpunkt.',
  ),
  (RegExp(r'^cancelled by the caller$'), (m) => 'Abgebrochen.'),
  ..._emcRules,
  (
    RegExp(r'^(?:invalid parameter: )?PLECS file: (.*)$', dotAll: true),
    (m) => _plecsDetail(_g(m, 1)),
  ),
  (
    RegExp(
      r'^(?:duplicate part id: (.+)|id (.+) is already used by the built-in library)$',
    ),
    (m) => 'Die ID „${m.group(1) ?? _g(m, 2)}“ gibt es schon.',
  ),
  (
    RegExp(
      r'^.+: invalid value in diode\.recovery_free: a diode without recovery has no recovery energy$',
    ),
    (_) =>
        'Das Datenblatt nennt ein E_rec, die Diode hat also eine Recovery. Den Haken '
        '„Antiparalleldiode ohne Recovery“ wegnehmen.',
  ),
  (
    RegExp(
      r'^(?:invalid parameter: )?.+: invalid value in (v_ds_max|transfer|capacitances|'
      r'body\.recovery|package|model): (?:invalid parameter: )?(.*)$',
      dotAll: true,
    ),
    (m) => _g(m, 1) == 'v_ds_max'
        ? 'V_DS,max muss größer als 0 sein.'
        : '${_deviceField(_g(m, 1))}: ${_switchingDetail(_g(m, 2))}',
  ),
  (
    RegExp(r'^((?:double pulse|gate drive|package): .+)$', dotAll: true),
    (m) => _switchingDetail(_g(m, 1)),
  ),
  (
    RegExp(
      r'^(?:not implemented yet: )?(.+: ideal switches, ideal diodes and transf.+)$',
    ),
    (m) => _switchingDetail(_g(m, 1)),
  ),
  (
    RegExp(
      r'^(?:detail window: )?((?:t_before|t_after|t_dead|l_stray|t_j) must be '
      r'finite.+|the device cannot carry .+)$',
    ),
    (m) => _switchingDetail(_g(m, 1)),
  ),
  (
    RegExp(
      r'^(?:invalid parameter: )?.*: field (description|source\.(?:title|'
      r'manufacturer|revision|page)) is empty$',
    ),
    (m) =>
        '${switch (_g(m, 1)) {
          'source.title' => 'Titel des Datenblatts',
          'source.manufacturer' => 'Hersteller',
          'source.revision' => 'Revision oder Datum des Datenblatts',
          'source.page' => 'Seiten des Datenblatts',
          _ => 'Beschreibung',
        }}: Bitte ausfüllen.',
  ),
  (
    RegExp(r'^(?:invalid parameter: )?.*: the description of an example part'),
    (m) => 'Die Beschreibung eines Beispielteils muss das Wort „example“ enthalten.',
  ),
  (
    RegExp(r'^(?:invalid parameter: )?.*: field id is empty$'),
    (m) => 'Bitte eine ID eintragen.',
  ),
  (
    RegExp(
      r'^(?:invalid parameter: )?(.*): example parts must not claim a datasheet',
    ),
    (m) =>
        'Die ID „${_g(m, 1)}“ geht nicht: „example-“ ist für Beispielteile '
        'reserviert.',
  ),
  (
    RegExp(
      r'^file too large: (\d+) bytes, at most \d+ bytes \((\d+) MiB\) are read',
    ),
    (m) =>
        'Die Datei ist zu groß (${_g(m, 1)} Byte); Jouleon liest höchstens '
        '${_g(m, 2)} MiB.',
  ),
  (
    RegExp(
      r'^project format version (\d+) is newer than this Jouleon supports '
      r'\(up to (\d+)\)',
    ),
    (m) =>
        'Die Datei hat das Format ${_g(m, 1)}; diese Jouleon-Version öffnet '
        'höchstens Format ${_g(m, 2)}. Bitte Jouleon aktualisieren.',
  ),
  (
    RegExp(
      r'^unsupported project format version (\d+) \(supported: (\d+) to (\d+)\)',
    ),
    (m) =>
        'Formatversion ${_g(m, 1)} wird nicht unterstützt '
        '(unterstützt: ${_g(m, 2)} bis ${_g(m, 3)}).',
  ),
  (
    RegExp(r'^invalid project file: (.*)$', dotAll: true),
    (m) => 'Die Datei ist keine gültige Jouleon-Projektdatei (${_g(m, 1)}).',
  ),
  (
    RegExp(r'^invalid project: (.*)$', dotAll: true),
    (m) => 'Ungültige Eingabe: ${_detail(_g(m, 1))}.',
  ),
  (
    RegExp(r'^not supported: (.*)$', dotAll: true),
    (m) => 'Nicht unterstützt: ${_detail(_g(m, 1))}.',
  ),
  (
    RegExp(r'^calculation failed: (.*)$', dotAll: true),
    (m) => 'Berechnung fehlgeschlagen: ${_inner(_g(m, 1))}',
  ),
  (
    RegExp(r'^singular system matrix'),
    (m) => 'Das Gleichungssystem ist singulär (offener Knoten?).',
  ),
  (
    RegExp(r'^invalid parameter: (.*)$', dotAll: true),
    (m) => 'Ungültiger Parameter: ${_detail(_g(m, 1))}.',
  ),
  (
    RegExp(r'^non-finite value: (.*)$', dotAll: true),
    (m) => 'Die Rechnung lieferte einen ungültigen Wert (${_g(m, 1)}).',
  ),
];

String _inner(String s) {
  for (final (re, f) in _rules) {
    final m = re.firstMatch(s);
    if (m != null) return f(m);
  }
  final d = _detail(s);
  return d.endsWith('.') ? d : '$d.';
}

/// Text of an error thrown by a bridge call (a Rust `String` error) or by Dart I/O, without the
/// wrapper of the exception class.
String errorText(Object error) {
  var s = error.toString().trim();
  // Wrappers of Dart exceptions: keep the message only.
  for (final p in [
    'Exception: ',
    'AnyhowException(',
    'FileSystemException: ',
  ]) {
    if (s.startsWith(p)) {
      s = s.substring(p.length);
      if (p.endsWith('(') && s.endsWith(')')) s = s.substring(0, s.length - 1);
    }
  }
  return s;
}

/// Display text of an error from a bridge call in the interface language: German while the
/// interface is German ([germanError]), otherwise the English text as Rust wrote it.
String localizedError(Object error) =>
    isGerman ? germanError(error) : errorText(error);

/// [text] (a [localizedError] text) without a leading "calculation failed: " /
/// "Berechnung fehlgeschlagen: ", for the places whose own text already says that the
/// calculation failed (`resultsCalculationFailed`, `plotStatusFailed`, …), so that it is not
/// shown twice.
String withoutCalculationFailed(String text) {
  final m = RegExp(
    r'^(?:calculation failed|Berechnung fehlgeschlagen):\s*',
    caseSensitive: false,
  ).firstMatch(text);
  return m == null ? text : text.substring(m.end);
}

/// German text of an error thrown by a bridge call (a Rust `String` error) or by Dart I/O.
String germanError(Object error) {
  final text = errorText(error);
  final controller = RegExp(
    r'^controller(?:, line (\d+))?: (.+)$',
    dotAll: true,
  ).firstMatch(text);
  if (controller != null) {
    final line = controller.group(1);
    return 'Regler${line == null ? '' : ', Zeile $line'}: '
        '${_controllerDetail(_g(controller, 2))}';
  }
  final s = _germanSymbolLabels(text);
  for (final (re, f) in _rules) {
    final m = re.firstMatch(s);
    if (m != null) return f(m);
  }
  final d = _detail(s);
  if (d != s) return d.endsWith('.') ? d : '$d.';
  return 'Meldung des Rechenkerns: $s';
}

/// Text of a fault in a controller (`ControllerIssueDto.message`) in the interface language.
String localizedControllerError(String message) =>
    isGerman ? _controllerDetail(message) : message;

/// Messages of `jouleon_io::controller`. The names of the script language stay as they are, and
/// so does a syntax error in the script (Rhai's text).
String _controllerDetail(String message) {
  final at = RegExp(
    r'^(.+) \(at t = (\S+) s\)$',
    dotAll: true,
  ).firstMatch(message);
  if (at != null) {
    final t = double.tryParse(_g(at, 2));
    return '${_controllerDetail(_g(at, 1))} '
        '(bei t = ${t == null ? '${_g(at, 2)} s' : formatSi(t, 's')})';
  }
  for (final (re, f) in _controllerRules) {
    final m = re.firstMatch(message);
    if (m != null) return f(m);
  }
  return message;
}

String _controllerKind(String s) => switch (s) {
  'input' => 'Messwert',
  'output' => 'Stellgröße',
  'comparator' => 'Komparator',
  'parameter' => 'Parameter',
  _ => s,
};

final List<_Rule> _controllerRules = [
  (
    RegExp(r'^(input|output|comparator|parameter) "(.*)": a name has letters'),
    (m) =>
        '${_controllerKind(_g(m, 1))} „${_g(m, 2)}“: Ein Name besteht aus '
        'Buchstaben ohne Umlaute, Ziffern und _ und beginnt mit einem Buchstaben',
  ),
  (
    RegExp(r'^(input|output|comparator|parameter) "(.*)": this name is taken'),
    (m) =>
        '${_controllerKind(_g(m, 1))} „${_g(m, 2)}“: Diesen Namen benutzt '
        'Jouleon selbst',
  ),
  (
    RegExp(r'^(input|output|comparator|parameter) "(.*)" exists twice$'),
    (m) => '${_controllerKind(_g(m, 1))} „${_g(m, 2)}“ ist doppelt vorhanden',
  ),
  (
    RegExp(r'^t_sample = (\S+) s must'),
    (m) => 'Die Abtastzeit muss größer als 0 sein (Wert: ${_g(m, 1)} s)',
  ),
  (
    RegExp(r'^t_offset = (\S+) s must be in \[0, t_sample\)$'),
    (m) =>
        'Die erste Abtastung muss vor dem Ende der ersten Abtastzeit liegen '
        '(Wert: ${_g(m, 1)} s)',
  ),
  (
    RegExp(r'^t_offset = (\S+) s must be finite and at least 0$'),
    (m) =>
        'Der Zeitpunkt der ersten Abtastung darf nicht negativ sein '
        '(Wert: ${_g(m, 1)} s)',
  ),
  (
    RegExp(r'^t_delay = (\S+) s must be in \[0, (\d+)·t_sample\]$'),
    (m) =>
        'Die Rechenverzögerung darf höchstens ${_g(m, 2)} Abtastzeiten lang '
        'sein (Wert: ${_g(m, 1)} s)',
  ),
  (
    RegExp(r'^(\S+) is set twice$'),
    (m) => 'Der Schalter ${_g(m, 1)} gehört zu mehr als einer Stellgröße',
  ),
  (
    RegExp(r'^(\S+) has no gate signal$'),
    (m) => '${_g(m, 1)} hat keine Ansteuerung',
  ),
  (
    RegExp(r'^(\S+) has sine modulation, its duty is not free$'),
    (m) => '${_g(m, 1)} hat eine Sinusmodulation, sein Tastgrad ist nicht frei',
  ),
  (
    RegExp(r'^a controller only runs in the transient analysis'),
    (m) =>
        'Ein Regler läuft nur in der Transientenanalyse: Wähle die '
        'Transiente, oder schalte den Regler aus',
  ),
  (
    RegExp(r'^the script runs too long'),
    (m) => 'Das Skript läuft zu lange (Endlosschleife?)',
  ),
  (
    RegExp(r'^the state \(this\) is too large$'),
    (m) => 'Der Speicher des Reglers (this) ist zu groß',
  ),
  (
    RegExp(r'^a value is too large \(at most (\d+) entries in one expression'),
    (m) =>
        'Ein Wert ist zu groß (höchstens ${_g(m, 1)} Einträge in einem '
        'Ausdruck). Fülle einen großen Speicher in mehreren Schritten',
  ),
  (
    RegExp(r'^this expression is too long or nested too deep'),
    (m) =>
        'Dieser Ausdruck ist zu lang oder zu tief verschachtelt. Teile ihn '
        'auf, und schreibe eine lange Kette von else if als switch',
  ),
  (
    RegExp(r'^zeros needs a number from 0 to (\d+)$'),
    (m) => 'zeros braucht eine Zahl von 0 bis ${_g(m, 1)}',
  ),
  (
    RegExp(r'^an array or map cannot be made a text'),
    (m) =>
        'Eine Liste oder Map lässt sich nicht in Text umwandeln. Nimm ihre '
        'Werte einzeln',
  ),
  (
    RegExp(r'^a value is too large$'),
    (m) => 'Ein Wert ist zu groß (höchstens 1000 Einträge)',
  ),
  (
    RegExp(r'^arrays and maps are nested too deep$'),
    (m) => 'Listen und Maps sind zu tief verschachtelt',
  ),
  (
    RegExp(r'^a variable can hold numbers, texts, arrays and maps only$'),
    (m) => 'Eine Variable kann nur Zahlen, Texte, Listen und Maps enthalten',
  ),
  (
    RegExp(r'^index (\S+) is not in an array of (\d+) values$'),
    (m) =>
        'Die Stelle ${_g(m, 1)} gibt es nicht in einer Liste mit '
        '${_g(m, 2)} Werten',
  ),
  (
    RegExp(r'^t_delay = (\S+) s must be finite and at least 0$'),
    (m) =>
        'Die Rechenverzögerung darf nicht negativ sein (Wert: ${_g(m, 1)} s)',
  ),
  (
    RegExp(r'^the script has (\d+) bytes, at most (\d+) are allowed$'),
    (m) => 'Das Skript ist zu lang (${_g(m, 1)} Bytes, höchstens ${_g(m, 2)})',
  ),
  (
    RegExp(r'^more than (\d+) entries of kind (\w+)$'),
    (m) =>
        'Mehr als ${_g(m, 1)} Einträge der Art '
        '„${_controllerKind(_g(m, 2))}“',
  ),
  (
    RegExp(r'^output (\S+): initial duty (\S+) is not in 0 to 1$'),
    (m) =>
        'Stellgröße ${_g(m, 1)}: Der Startwert ${_g(m, 2)} liegt nicht '
        'zwischen 0 und 1',
  ),
  (
    RegExp(r'^output (\S+): choose at least one switch$'),
    (m) => 'Stellgröße ${_g(m, 1)}: Wähle mindestens einen Schalter',
  ),
  (
    RegExp(r'^output (\S+): (.+?) is not a switch whose gate can be set'),
    (m) =>
        'Stellgröße ${_g(m, 1)}: ${_g(m, 2)} lässt sich nicht '
        'stellen (kein Schalter, idealer Synchrongleichrichter oder '
        'Sinusmodulation)',
  ),
  (
    RegExp(r'^no output: the controller has to set'),
    (m) => 'Der Regler muss mindestens einen Schalter stellen',
  ),
  (
    RegExp(
      r'^(input|comparator) (\S+): there is no net label or probe "(.*)"$',
    ),
    (m) =>
        '${_controllerKind(_g(m, 1))} ${_g(m, 2)}: Es gibt keinen Netznamen '
        'und keine Sonde „${_g(m, 3)}“',
  ),
  (
    RegExp(r'^(input|comparator) (\S+): there is no element "(.*)"$'),
    (m) =>
        '${_controllerKind(_g(m, 1))} ${_g(m, 2)}: Es gibt kein Bauelement '
        '„${_g(m, 3)}“',
  ),
  (
    RegExp(
      r'^(input|comparator) (\S+): there is no semiconductor "(.*)" with a library part',
    ),
    (m) =>
        '${_controllerKind(_g(m, 1))} ${_g(m, 2)}: Es gibt keinen Halbleiter '
        '„${_g(m, 3)}“ mit einem Bauteil der Bibliothek. Eine '
        'Sperrschichttemperatur braucht ihn',
  ),
  (
    RegExp(r'^(input|comparator) (\S+): "(.*)" is no signal; write'),
    (m) =>
        '${_controllerKind(_g(m, 1))} ${_g(m, 2)}: „${_g(m, 3)}“ ist kein '
        'Signal. Schreibe v(Netz), v(Netz, Netz), i(Bauelement) oder '
        't(Halbleiter)',
  ),
  (
    RegExp(r'^output (\S+): the frequency limits (\S+) and (\S+) Hz need'),
    (m) =>
        'Stellgröße ${_g(m, 1)}: Die Frequenzgrenzen müssen größer als 0 sein, '
        'und die untere darf nicht über der oberen liegen '
        '(${_g(m, 2)} und ${_g(m, 3)} Hz)',
  ),
  (
    RegExp(
      r'^output (\S+): the upper frequency limit (\S+) Hz has more than (\S+) switching periods',
    ),
    (m) =>
        'Stellgröße ${_g(m, 1)}: Die obere Frequenzgrenze ${_g(m, 2)} Hz ist '
        'zu hoch, sie hat mehr als ${_g(m, 3)} Schaltperioden je Abtastzeit',
  ),
  (
    RegExp(
      r'^output (\S+): the limits (\S+) and (\S+) periods of the phase shift',
    ),
    (m) =>
        'Stellgröße ${_g(m, 1)}: Die Grenzen der Phasenverschiebung müssen '
        'zwischen -1 und 1 Perioden liegen, und die untere darf nicht über der '
        'oberen liegen (${_g(m, 2)} und ${_g(m, 3)})',
  ),
  (
    RegExp(r'^output (\S+): the initial value (.+) is not in (\S+) to (\S+)$'),
    (m) =>
        'Stellgröße ${_g(m, 1)}: Der Startwert ${_g(m, 2)} liegt nicht '
        'zwischen ${_g(m, 3)} und ${_g(m, 4)}',
  ),
  (
    RegExp(r'^output (\S+): a threshold sets no switch$'),
    (m) => 'Stellgröße ${_g(m, 1)}: Eine Schwelle stellt keinen Schalter',
  ),
  (
    RegExp(r'^comparator (\S+): the (slope|threshold) (\S+) is not finite$'),
    (m) =>
        'Komparator ${_g(m, 1)}: Die '
        '${_g(m, 2) == 'slope' ? 'Steigung' : 'Schwelle'} ist keine endliche '
        'Zahl',
  ),
  (
    RegExp(r'^comparator (\S+): there is no output "(.*)" of the kind level$'),
    (m) =>
        'Komparator ${_g(m, 1)}: Es gibt keine Stellgröße „${_g(m, 2)}“ der '
        'Art Schwelle',
  ),
  (
    RegExp(r'^t_comparator = (\S+) s must'),
    (m) =>
        'Die Verzögerung von Komparator und Treiber darf nicht negativ sein '
        '(Wert: ${_g(m, 1)} s)',
  ),
  (
    RegExp(r'^the script needs the function control'),
    (m) =>
        'Dem Skript fehlt die Funktion control(m, p) mit den Messwerten und '
        'den Parametern',
  ),
  (
    RegExp(r'^the function init has one argument'),
    (m) => 'Die Funktion init hat genau ein Argument: init(p)',
  ),
  (
    RegExp(r'^a function does not see code outside it'),
    (m) =>
        'Eine Funktion sieht keinen Code außerhalb von ihr. Schreibe ihn in '
        'init(p) oder control(m, p)',
  ),
  (
    RegExp(r'^there is no value "(.*)"$'),
    (m) => 'Den Wert „${_g(m, 1)}“ gibt es nicht',
  ),
  (
    RegExp(r'^clamp: the lower limit (\S+) is above the upper limit (\S+)$'),
    (m) =>
        'clamp: Die untere Grenze ${_g(m, 1)} liegt über der oberen '
        '${_g(m, 2)}',
  ),
  (RegExp(r'^clamp needs three numbers$'), (m) => 'clamp braucht drei Zahlen'),
  (
    RegExp(r'^init\(p\) must return a map, e\.g\. (.+)$'),
    (m) => 'init(p) muss eine Map zurückgeben, z. B. ${_g(m, 1)}',
  ),
  (
    RegExp(r'^control\(m, p\) must return a map with (.+), e\.g\. (.+)$'),
    (m) =>
        'control(m, p) muss eine Map mit ${_g(m, 1)} zurückgeben, z. B. '
        '${_g(m, 2)}',
  ),
  (
    RegExp(r'^control\(m, p\) returned no number "(.*)"$'),
    (m) => 'control(m, p) gab keine Zahl „${_g(m, 1)}“ zurück',
  ),
  (
    RegExp(r'^control\(m, p\) returns more than (\d+) extra signals$'),
    (m) => 'control(m, p) gibt mehr als ${_g(m, 1)} zusätzliche Signale zurück',
  ),
  (
    RegExp(r'^control\(m, p\) must return "(.*)" at every sample'),
    (m) =>
        'control(m, p) muss „${_g(m, 1)}“ bei jeder Abtastung zurückgeben, '
        'nicht nur manchmal',
  ),
  (
    RegExp(r'^"(.*)" is not a finite number$'),
    (m) => '„${_g(m, 1)}“ ist keine endliche Zahl',
  ),
];

/// Display text of a model-validity warning of a loss balance in the interface language
/// ([germanWarning] in German, Rust's English text otherwise).
String localizedWarning(String w) =>
    permeabilityDropWarning(w) ?? (isGerman ? germanWarning(w) : w);

/// Text of the designer's permeability-drop warning (`DesignWarning::PermeabilityDrop` via
/// `jouleon_io::design_warning_message`) in the interface language; `null` for another text.
String? permeabilityDropWarning(String w) {
  final m = RegExp(
    r'^the permeability at the peak current has dropped to (\S+) % of its initial value',
  ).firstMatch(w);
  if (m == null) return null;
  final x = double.tryParse(_g(m, 1));
  return currentL10n.magneticsPermeabilityDropWarning(
    x == null ? '${_g(m, 1)} %' : '${formatFixedDecimals(x, 0)} %',
  );
}

/// German text of the warnings about a turn-on energy that does not fit the freewheeling device
/// (`turn_on_message` of `jouleon-io`), `null` for any other text.
String? _turnOnWarning(String w) {
  final m = RegExp(
    r'^the turn-on loss of a MOSFET (is|may be) too (high|low): ',
  ).firstMatch(w);
  if (m == null) return null;
  return switch ((_g(m, 1), _g(m, 2))) {
    ('is', 'high') =>
      'Die Einschaltverluste eines MOSFETs sind zu hoch: Sein E_on enthält die Recovery einer '
          'Body-Diode, die Freilaufdiode dieser Schaltung hat aber keine. Abhilfe: ein Bauteil '
          'verwenden, das auch das E_on mit einer Diode ohne Recovery hat (mit neuer ID neu importieren).',
    ('is', _) =>
      'Die Einschaltverluste eines MOSFETs sind zu niedrig: Sein E_on wurde ohne Recovery '
          'gemessen, die Freilaufdiode dieser Schaltung hat aber eine. Abhilfe: ein Bauteil '
          'verwenden, das auch das E_on mit einer Body-Diode hat (mit neuer ID neu importieren).',
    (_, 'high') =>
      'Die Einschaltverluste eines MOSFETs sind vielleicht zu hoch: Sein E_on kann eine Recovery '
          'enthalten, die die Freilaufdiode dieser Schaltung nicht hat. Die Daten der Bauteile '
          'sagen es nicht.',
    _ =>
      'Die Einschaltverluste eines MOSFETs sind vielleicht zu niedrig: Sein E_on enthält keine '
          'Recovery, und die Daten der Freilaufdiode sagen nicht, ob sie eine hat.',
  };
}

/// German text of a model-validity warning of a loss balance (`LossBalance.warnings`,
/// `jouleon_io::loss_warning_message`). Numbers are reformatted for display only.
String germanWarning(String w) {
  if (permeabilityDropWarning(w) case final p?) return p;
  if (_switchingText(w) case final s?) return s;
  if (_turnOnWarning(w) case final s?) return s;
  final fit = RegExp(
    r'^core loss outside the Steinmetz fit range: (frequency|peak flux density|core '
    r'temperature) (\S+) (Hz|T|°C) is outside \[(\S+), (\S+)\] (?:Hz|T|°C)',
  ).firstMatch(w);
  if (fit != null) {
    final unit = _g(fit, 3);
    String v(String s) {
      final x = double.tryParse(s);
      if (x == null) return s == '-' ? 'offen' : s;
      return unit == '°C' ? formatCelsius(x) : formatSi(x, unit);
    }

    final name = switch (_g(fit, 1)) {
      'frequency' => 'Frequenz',
      'peak flux density' => 'Spitzenflussdichte B̂',
      _ => 'Kerntemperatur',
    };
    return 'Kernverluste außerhalb des Steinmetz-Fitbereichs: $name '
        '${v(_g(fit, 2))} liegt außerhalb [${v(_g(fit, 4))}, ${v(_g(fit, 5))}]; '
        'der Wert ist extrapoliert.';
  }
  final dcm = RegExp(
    r'^buck beyond the CCM boundary: half ripple (\S+) A > i_out (\S+) A',
  ).firstMatch(w);
  if (dcm != null) {
    String a(String s) => switch (double.tryParse(s)) {
      final x? => formatSi(x, 'A'),
      null => '$s A',
    };
    return 'Buck jenseits der Lückgrenze: ΔI_L/2 = ${a(_g(dcm, 1))} > '
        'I_out = ${a(_g(dcm, 2))}. Das analytische Modell nimmt erzwungenen '
        'kontinuierlichen Betrieb (CCM) an; für den Lückbetrieb die Simulation '
        '„Schaltzyklus“ oder „Eingeschwungen“ verwenden.';
  }
  String tesla(String s) => switch (double.tryParse(s)) {
    final x? => formatSi(x, 'T'),
    null => '$s T',
  };
  final dc = RegExp(
    r'^core loss ignores DC bias: DC flux density (?:\|B_dc\| = )?(\S+) T exceeds half the AC '
    r'swing '
    r'\((\S+) T peak-to-peak\)',
  ).firstMatch(w);
  if (dc != null) {
    return 'Kernverluste ohne DC-Vormagnetisierung: Gleichanteil der Flussdichte '
        '${tesla(_g(dc, 1))} ist größer als der halbe Wechselhub '
        '(ΔB = ${tesla(_g(dc, 2))} Spitze-Spitze); die Steinmetz-Kernverluste sind '
        'vermutlich zu niedrig.';
  }
  final sat = RegExp(
    r'^core saturates: peak flux density (\S+) T exceeds the saturation flux density '
    r'(\S+) T',
  ).firstMatch(w);
  if (sat != null) {
    return 'Kern geht in Sättigung: Spitzenflussdichte ${tesla(_g(sat, 1))} liegt über '
        'der Sättigungsflussdichte ${tesla(_g(sat, 2))}; Induktivität und Verluste '
        'sind nicht gültig.';
  }
  String celsius(String s) => switch (double.tryParse(s)) {
    final x? => formatCelsius(x),
    null => '$s °C',
  };
  final tj = RegExp(
    r'^junction temperature (\S+) °C exceeds the maximum junction temperature '
    r'T_j,max = (\S+) °C',
  ).firstMatch(w);
  if (tj != null) {
    return 'Sperrschichttemperatur ${celsius(_g(tj, 1))} liegt über der maximalen '
        'Sperrschichttemperatur T_j,max = ${celsius(_g(tj, 2))} des Bauteils; das Bauteil '
        'arbeitet außerhalb seiner Grenzwerte, die Verlustmodelle sind extrapoliert.';
  }
  final table = RegExp(
    r'^core temperature (\S+) °C is outside the B_sat\(T\) table of the material '
    r'\((\S+) … (\S+) °C\)',
  ).firstMatch(w);
  if (table != null) {
    return 'Kerntemperatur ${celsius(_g(table, 1))} liegt außerhalb der B_sat(T)-Tabelle '
        'des Materials (${celsius(_g(table, 2))} … ${celsius(_g(table, 3))}); B_sat wird '
        'auf dem Randwert gehalten.';
  }
  final rise = RegExp(
    r'^temperature rise (\S+) K exceeds (\S+) K, the range of McLyman',
  ).firstMatch(w);
  if (rise != null) {
    String k(String s) => switch (double.tryParse(s)) {
      final x? => formatSi(x, 'K'),
      null => '$s K',
    };
    return 'Temperaturerhöhung ${k(_g(rise, 1))} liegt über ${k(_g(rise, 2))}, dem '
        'Gültigkeitsbereich des Oberflächenmodells nach McLyman; die Temperatur ist '
        'extrapoliert.';
  }
  return 'Hinweis des Rechenkerns: $w';
}

/// All warnings of a balance in the interface language, without duplicates, in Rust's order:
/// the balance's own and those of its inductor.
List<String> localizedBalanceWarnings(
  List<String> balance,
  List<String>? inductor,
) => isGerman
    ? balanceWarnings(balance, inductor)
    : _unique([...balance, ...?inductor]);

List<String> _unique(List<String> all) {
  final seen = <String>{};
  return [
    for (final w in all)
      if (seen.add(w)) w,
  ];
}

/// All warnings of a balance in German, without duplicates, in Rust's order: the balance's
/// own and those of its inductor.
List<String> balanceWarnings(List<String> balance, List<String>? inductor) {
  final seen = <String>{};
  return [
    for (final w in [...balance, ...?inductor])
      if (seen.add(w)) germanWarning(w),
  ];
}

/// Message rules of the schematic checks (`jouleon_io::schematic::Schematic::validate`).
final List<_Rule> _schematicRules = [
  (
    RegExp(r'^wire (\d+): needs at least 2 points$'),
    (m) => 'Leitung ${_g(m, 1)}: braucht mindestens 2 Punkte',
  ),
  (
    RegExp(r'^wire (\d+): segment (.+) is neither horizontal nor vertical$'),
    (m) =>
        'Leitung ${_g(m, 1)}: Abschnitt ${_g(m, 2)} ist weder waagrecht noch senkrecht',
  ),
  (
    RegExp(r'^wire (\d+): open end at (.+)$'),
    (m) => 'Leitung ${_g(m, 1)}: offenes Ende bei ${_g(m, 2)}',
  ),
  (
    RegExp(r'^junction at (.+) is on no wire or pin$'),
    (m) =>
        'Verbindungspunkt bei ${_g(m, 1)} liegt auf keiner Leitung und keinem Pin',
  ),
  (
    RegExp(r'^the schematic has no ground symbol'),
    (m) => 'Der Schaltplan hat kein Massesymbol (oder Netzname „0“ / „gnd“)',
  ),
  (
    RegExp(r'^(.+): net label without a name$'),
    (m) => '${_g(m, 1)}: Netzname fehlt',
  ),
  (
    RegExp(r'^(.+): net label "(.*)" is on the ground net$'),
    (m) => '${_g(m, 1)}: Netzname „${_g(m, 2)}“ liegt auf dem Massenetz',
  ),
  (
    RegExp(
      r'^(.+): net labels "(.*)" and "(.*)" are on one net; it is called "(.*)"$',
    ),
    (m) =>
        '${_g(m, 1)}: Netznamen „${_g(m, 2)}“ und „${_g(m, 3)}“ liegen auf einem Netz; '
        'es heißt „${_g(m, 4)}“',
  ),
  (
    RegExp(r'^(.+): net "(.*)" connects no part$'),
    (m) => '${_g(m, 1)}: Netz „${_g(m, 2)}“ verbindet kein Bauteil',
  ),
  (
    RegExp(r'^(.+): the ground symbol connects no part$'),
    (m) => '${_g(m, 1)}: das Massesymbol verbindet kein Bauteil',
  ),
  (
    RegExp(r'^(.+): probe without a name$'),
    (m) => '${_g(m, 1)}: Messpunkt ohne Namen',
  ),
  (
    RegExp(r'^(.+): probe name is also used by symbol (.+)$'),
    (m) =>
        '${_g(m, 1)}: der Messpunktname ist schon an Symbol ${_g(m, 2)} vergeben',
  ),
  (
    RegExp(r'^(.+): the probe is on no net of the circuit$'),
    (m) => '${_g(m, 1)}: der Messpunkt liegt auf keinem Netz der Schaltung',
  ),
  (RegExp(r'^(.+): needs a name$'), (m) => '${_g(m, 1)}: braucht einen Namen'),
  (
    RegExp(r'^(.+): element name "(.*)" is also used by (.+)$'),
    (m) =>
        '${_g(m, 1)}: der Name „${_g(m, 2)}“ ist auch an ${_g(m, 3)} vergeben',
  ),
  (
    RegExp(r'^(.+): both pins are on the same net \(the (.+) is shorted\)$'),
    (m) =>
        '${_g(m, 1)}: beide Pins liegen auf einem Netz (Bauteil kurzgeschlossen)',
  ),
  (
    RegExp(
      r'^(.+): pin (\S+) is not connected to any other part( \(allowed.*\))?$',
    ),
    (m) =>
        '${_g(m, 1)}: Pin ${_g(m, 2)} ist mit keinem anderen Bauteil verbunden'
        '${_g(m, 3).isEmpty ? '' : ' (bei einer Spannungsquelle erlaubt)'}',
  ),
  (
    RegExp(r'^(.+): closes a loop of voltage sources \(with (.+)\)'),
    (m) =>
        '${_g(m, 1)}: bildet mit ${_g(m, 2)} eine Masche aus Spannungsquellen '
        '(parallele oder kurzgeschlossene Quellen)',
  ),
  (
    RegExp(r'^(.+): this part of the circuit has no path to ground$'),
    (m) =>
        '${_g(m, 1)}: dieser Teil der Schaltung hat keine Verbindung zur Masse',
  ),
  (
    RegExp(r'^(.+): parameter (\S+) is missing$'),
    (m) => '${_g(m, 1)}: Parameter ${_g(m, 2)} fehlt',
  ),
  (
    RegExp(
      r'''^(.+): this thermal net already has another given temperature$''',
    ),
    (m) =>
        '${_g(m, 1)}: Dieses Wärmenetz hat schon eine andere vorgegebene Temperatur',
  ),
  (
    RegExp(r'''^(.+): a thermal net has no ground: use the ambient symbol$'''),
    (m) =>
        '${_g(m, 1)}: Ein Wärmenetz hat keine Masse. Nehmen Sie das Symbol „Umgebung (Wärme)“',
  ),
  (
    RegExp(
      r'''^(.+): this net connects a thermal part with the circuit; .+$''',
    ),
    (m) =>
        '${_g(m, 1)}: Dieses Netz verbindet ein Wärmesymbol mit der Schaltung. Wärme kommt nur über das Symbol eines Halbleiters ins Wärmenetz',
  ),
  (
    RegExp(r'''^(.+): pin (\S+) is not connected to any other thermal part$'''),
    (m) =>
        '${_g(m, 1)}: Pin ${_g(m, 2)} ist mit keinem anderen Wärmesymbol verbunden',
  ),
  (
    RegExp(
      r'''^(.+): another net of the thermal network has the name "(.+)"$''',
    ),
    (m) =>
        '${_g(m, 1)}: Ein anderes Netz des Wärmenetzes heißt schon „${_g(m, 2)}“',
  ),
  (
    RegExp(
      r'''^(.+): this thermal net has a given temperature, so the part has no effect$''',
    ),
    (m) =>
        '${_g(m, 1)}: Dieses Wärmenetz hat eine vorgegebene Temperatur, das Symbol hat hier keine Wirkung',
  ),
  (
    RegExp(r'''^(.+): pin \S+ is open and counts as connected to ambient$'''),
    (m) =>
        '${_g(m, 1)}: Der zweite Pin ist offen und zählt als mit der Umgebung verbunden',
  ),
  (
    RegExp(
      r'''^(.+): a heat capacity stores heat against the surroundings: .+$''',
    ),
    (m) =>
        '${_g(m, 1)}: Eine Wärmekapazität speichert Wärme gegen die Umgebung. Verbinden Sie einen ihrer Pins mit „Umgebung (Wärme)“ oder einer festen Temperatur',
  ),
  (
    RegExp(r'''^(.+): both pins are on the same thermal net$'''),
    (m) => '${_g(m, 1)}: Beide Pins liegen auf demselben Wärmenetz',
  ),
  (
    RegExp(r'''^(.+): the circuit has no semiconductor "(.*)"$'''),
    (m) => _g(m, 2).isEmpty
        ? '${_g(m, 1)}: Wählen Sie den Halbleiter'
        : '${_g(m, 1)}: Die Schaltung hat keinen Halbleiter „${_g(m, 2)}“',
  ),
  (
    RegExp(
      r'''^(.+): (.+) needs a library part: its losses come from the data sheet$''',
    ),
    (m) =>
        '${_g(m, 1)}: ${_g(m, 2)} braucht ein Bauteil aus der Bibliothek, denn die Verluste kommen aus dem Datenblatt',
  ),
  (
    RegExp(r'''^(.+): (.+) is already used by (.+)$'''),
    (m) => '${_g(m, 1)}: ${_g(m, 2)} wird schon von ${_g(m, 3)} verwendet',
  ),
  (
    RegExp(r'''^(.+): a junction cannot sit at a given temperature: .+$'''),
    (m) =>
        '${_g(m, 1)}: Eine Sperrschicht kann nicht an einer vorgegebenen Temperatur liegen. Zeichnen Sie ihren Wärmewiderstand',
  ),
  (
    RegExp(
      r'''^(.+): the diode has a junction of its own: add a symbol for (.+)$''',
    ),
    (m) =>
        '${_g(m, 1)}: Die Diode hat eine eigene Sperrschicht. Ergänzen Sie ein Symbol für ${_g(m, 2)}',
  ),
  (
    RegExp(
      r'''^(.+): this part of the thermal network has no path to ambient or a fixed temperature$''',
    ),
    (m) =>
        '${_g(m, 1)}: Dieser Teil des Wärmenetzes hat keinen Weg zur Umgebung oder zu einer festen Temperatur',
  ),
  (
    RegExp(
      r'''^(.+): the drawn (inductance|capacitance) is (.+), but its characteristic starts at (.+); the simulation uses the characteristic$''',
    ),
    (m) =>
        '${_g(m, 1)}: ${_g(m, 2) == 'inductance' ? 'Die gezeichnete Induktivität' : 'Die gezeichnete Kapazität'} ist ${_g(m, 3)}, die Kennlinie beginnt aber bei ${_g(m, 4)}. Die Simulation rechnet mit der Kennlinie',
  ),
  (
    RegExp(r'^(.+?): (.+ must .+)$'),
    (m) => '${_g(m, 1)}: ${_detail(_g(m, 2))}',
  ),
];

/// Symbol labels of Rust's messages for an unnamed symbol: `<kind> at (x, y)`
/// (`jouleon_io::schematic::Symbol::label`, the kind in snake case with spaces).
final RegExp _symbolAt = RegExp(
  r'\b(resistor|capacitor|inductor|voltage source|current source|switch|diode|mosfet|igbt|thyristor|'
  r'transformer|vcvs|vccs|op amp|lisn|cm choke|ground|net label|probe|thermal resistor|thermal capacitor|'
  r'heat source|fixed temperature|thermal ambient|device heat) at (\(-?\d+, -?\d+\))',
);

/// [message] with every `<kind> at (x, y)` symbol label in German (`Masse bei (19, 15)`).
String _germanSymbolLabels(String message) =>
    message.replaceAllMapped(_symbolAt, (m) {
      final kind = switch (_g(m, 1)) {
        'resistor' => 'Widerstand',
        'capacitor' => 'Kondensator',
        'inductor' => 'Induktivität',
        'voltage source' => 'Spannungsquelle',
        'current source' => 'Stromquelle',
        'switch' => 'Schalter',
        'diode' => 'Diode',
        'mosfet' => 'MOSFET',
        'igbt' => 'IGBT',
        'thyristor' => 'Thyristor',
        'transformer' => 'Transformator',
        'vcvs' => 'VCVS',
        'vccs' => 'VCCS',
        'op amp' => 'OPV',
        'lisn' => 'Netznachbildung',
        'cm choke' => 'Gleichtaktdrossel',
        'ground' => 'Masse',
        'net label' => 'Netzname',
        'thermal resistor' => 'Wärmewiderstand',
        'thermal capacitor' => 'Wärmekapazität',
        'heat source' => 'Wärmequelle',
        'fixed temperature' => 'Feste Temperatur',
        'thermal ambient' => 'Umgebung',
        'device heat' => 'Verluste eines Halbleiters',
        _ => 'Messpunkt',
      };
      return '$kind bei ${_g(m, 2)}';
    });

/// Display text of a schematic diagnostic in the interface language ([germanDiagnostic] in
/// German, Rust's English text otherwise).
/// Schematic diagnostics that only say that the drawing is not connected yet: an open pin, an
/// open wire end, a loose junction, a net label or probe on nothing, no ground or no path to
/// ground (`jouleon-io` `schematic::netlist`, English message forms).
final List<RegExp> _openConnectionForms = [
  RegExp(r': pin \S+ is not connected to any other part'),
  RegExp(r'^wire \d+: open end at '),
  RegExp(r'^junction at .+ is on no wire or pin$'),
  RegExp(r'^the schematic has no ground symbol'),
  RegExp(r': this part of the circuit has no path to ground$'),
  RegExp(r': net ".*" connects no part$'),
  RegExp(r': the ground symbol connects no part$'),
  RegExp(r': the probe is on no net of the circuit$'),
  RegExp(r': pin \S+ is not connected to any other thermal part$'),
  RegExp(r': pin \S+ is open and counts as connected to ambient$'),
  RegExp(
    r': this part of the thermal network has no path to ambient or a fixed',
  ),
];

/// `true` if the schematic diagnostic [message] (`SchematicDiagnosticDto.message`) is about
/// a connection that is still missing. The editor shows these quietly while the user draws
/// and in full when the user simulates.
bool isOpenConnectionDiagnostic(String message) =>
    _openConnectionForms.any((re) => re.hasMatch(message));

String localizedDiagnostic(String message) =>
    isGerman ? germanDiagnostic(message) : message;

/// German text of a schematic diagnostic (`SchematicDiagnosticDto.message`); an unknown form
/// is shown as Rust wrote it.
String germanDiagnostic(String text) {
  final message = _germanSymbolLabels(text);
  for (final (re, f) in _schematicRules) {
    final m = re.firstMatch(message);
    if (m != null) return f(m);
  }
  return message;
}

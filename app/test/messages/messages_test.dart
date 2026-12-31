// German display texts of Rust errors and warnings (translation only, no Rust needed).
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:jouleon/src/messages.dart';

void main() {
  test('inductor without a ripple current, negative ESR', () {
    expect(
      germanError(
        'the inductor needs a ripple current i_ripple > 0 A (it fixes the inductance)',
      ),
      'die Drossel braucht ΔI_L > 0 A (daraus folgt die Induktivität).',
    );
    expect(
      germanError('simulation.esr = -0.005 Ω must not be negative'),
      'der ESR des Ausgangskondensators ist negativ (-0,005 Ω).',
    );
  });

  test('heat sources that cool below absolute zero', () {
    expect(
      germanError(
        'the heat sources would cool the thermal network to -375 °C in the steady state, below absolute zero',
      ),
      contains('läge bei -375 °C, unter dem absoluten Nullpunkt'),
    );
    expect(
      germanError(
        'invalid parameter: the heat sources cool node 1 below absolute zero (-280.5 °C at 3 s)',
      ),
      contains('unter den absoluten Nullpunkt'),
    );
  });

  test('turn-on energy that does not fit the freewheeling device', () {
    for (final (en, de) in [
      ('is too high: its E_on contains', 'sind zu hoch: '),
      ('is too low: its E_on was measured', 'sind zu niedrig: '),
      ('may be too high: its E_on may', 'sind vielleicht zu hoch: '),
      ('may be too low: its E_on contains', 'sind vielleicht zu niedrig: '),
    ]) {
      expect(
        germanWarning('the turn-on loss of a MOSFET $en …'),
        startsWith('Die Einschaltverluste eines MOSFETs $de'),
      );
    }
  });

  test('E_rec of a diode without recovery', () {
    expect(
      germanError(
        'my-igbt: invalid value in diode.recovery_free: a diode without recovery has no recovery energy',
      ),
      startsWith('Das Datenblatt nennt ein E_rec'),
    );
  });

  test('known error forms are translated, the detail is kept', () {
    expect(germanError('cancelled by the caller'), 'Abgebrochen.');
    expect(
      germanError('invalid project: v_out must be finite and > 0, got -1'),
      'Ungültige Eingabe: v_out muss endlich und > 0 sein (Wert: -1).',
    );
    expect(
      germanError(
        'project format version 9 is newer than this Jouleon supports (up to 6); '
        'update Jouleon to open it',
      ),
      startsWith('Die Datei hat das Format 9'),
    );
    expect(
      germanError(
        'calculation failed: singular system matrix (floating node?)',
      ),
      'Berechnung fehlgeschlagen: Das Gleichungssystem ist singulär '
      '(offener Knoten?).',
    );
  });

  test('messages of the EMC filter are translated', () {
    setActiveLanguageCode('de');
    addTearDown(() => setActiveLanguageCode('en'));
    for (final (en, de) in [
      (
        'the schematic has no net "bus"',
        'Der Schaltplan hat kein Netz „bus“. Wählen Sie die Netze am Wandler neu.',
      ),
      (
        'the drawn capacitors to the reference (4.700 nF per line) already take the largest '
            'allowed capacitance of 0.500 nF',
        'Die gezeichneten Kondensatoren zum Bezug haben schon 4,7 nF je Leitung, erlaubt sind '
            '500 pF. Für das Filter bleibt nichts übrig.',
      ),
      (
        'invalid parameter: leakage_ratio must be between 0 and 1, got 2',
        'Der Streuanteil der Drossel muss zwischen 0 und 1 liegen.',
      ),
      (
        'no datasheet values for the IGBT Q1',
        'Für den IGBT Q1 fehlen Werte für reale Flanken.',
      ),
      (
        'Q1: the chosen IGBT has no diode, but a diode is drawn at it',
        'Am IGBT Q1 ist eine Diode gezeichnet, der gewählte IGBT hat aber keine.',
      ),
      (
        'invalid parameter: insertion loss at 1000 Hz: no signal passes the filter',
        'Bei 1 kHz kommt kein Signal durch das Filter. Prüfen Sie, ob beide Leitungen '
            'verbunden sind.',
      ),
      (
        'passives: "C1" has two entries',
        'Für „C1“ gibt es zwei Einträge mit Verlustdaten.',
      ),
      (
        'C1: the run has no current of this part',
        'Die Simulation enthält keinen Strom von C1.',
      ),
      (
        'the comparison with the switching losses needs a limit',
        'Der Vergleich mit den Schaltverlusten braucht einen Grenzwert.',
      ),
      (
        'the calculated levels already keep 12.3 dB from the limits: no filter needed',
        'Die berechneten Pegel haben schon 12,3 dB Abstand zum Grenzwert. Für diese Reserve '
            'braucht es kein Filter.',
      ),
      (
        'the losses heat a device above 400 °C with the thermal resistance of 30 K/W',
        'Mit R_th = 30 K/W erwärmen die Verluste einen Halbleiter über 400 °C. Geben Sie einen '
            'kleineren Wert ein.',
      ),
      (
        'passives: no part named "C9"',
        'Für „C9“ gibt es Verlustdaten, aber kein Bauteil im Schaltplan. Entfernen Sie die '
            'Daten.',
      ),
    ]) {
      expect(germanError(en), de);
    }
  });

  test('messages of the PLECS import are translated with units', () {
    const file = 'PLECS file: ';
    expect(
      germanError(
        '${file}turn-on loss: i = 500 is outside the data of the file, 0 to 100',
      ),
      'Einschaltenergie: Der Strom (500 A) liegt außerhalb der Daten der Datei '
      '(0 bis 100 A).',
    );
    expect(
      germanError(
        '${file}turn-on loss: table "EonVsRg(Vds=400)": first value = 1000 is '
        'outside the data of the file, 3 to 12',
      ),
      'Einschaltenergie: Der 1. Wert der Tabelle „EonVsRg(Vds=400)“ (1000) '
      'liegt außerhalb der Daten der Datei (3 bis 12).',
    );
    expect(
      germanError('${file}the voltage must be finite and > 0'),
      'Die Spannung muss größer als 0 sein.',
    );
    // A note about a missing value, and a variable without a lower limit.
    expect(
      germanError(
        'invalid parameter: ${file}conduction loss with the gate off: i = -7.5 '
        'is outside the data of the file, -50 to -0.5',
      ),
      'Body-Diode: Der Strom (-7,5 A) liegt außerhalb der Daten der Datei '
      '(-50 bis -0,5 A).',
    );
    expect(
      germanError(
        '${file}Vgon = 25.5 is outside the range of the file, - to 20',
      ),
      'Vgon = 25,5 liegt außerhalb des Bereichs der Datei (höchstens 20).',
    );
    expect(
      germanError('${file}has no turn-on loss'),
      'In der Datei fehlt: Einschaltenergie.',
    );
    expect(germanError(': field id is empty'), 'Bitte eine ID eintragen.');
    expect(germanError('${file}something new'), 'PLECS-Datei: something new');
    expect(germanError('duplicate part id: a'), 'Die ID „a“ gibt es schon.');
  });

  test('the required simulation input of modes 2 and 3 is translated', () {
    expect(
      germanError(
        'invalid project: simulation.c_out (F) is required for the buck study in the '
        'switching / shooting modes',
      ),
      'Ungültige Eingabe: C_out (F) ist für die Studie Buck in den Modi 2 und 3 '
      '(„Schaltzyklus“ und „Eingeschwungen“) Pflicht.',
    );
  });

  test('operating-point prefixes of the topologies are translated', () {
    expect(
      germanError(
        'invalid parameter: flyback operating point: v_in (V) = -5 must be > 0',
      ),
      'Ungültiger Parameter: Arbeitspunkt Flyback: v_in (V) = -5 muss > 0 sein.',
    );
    expect(
      germanError(
        'invalid parameter: half-bridge operating point: need 0 < v_out < v_dc, got '
        'v_out = 50 V, v_dc = 48 V',
      ),
      'Ungültiger Parameter: Arbeitspunkt Halbbrücke: nötig ist 0 < v_out < v_dc '
      '(Wert: v_out = 50 V, v_dc = 48 V).',
    );
    expect(
      germanError(
        'invalid parameter: buck operating point: v_in = NaN must be finite',
      ),
      'Ungültiger Parameter: Arbeitspunkt Buck: v_in = NaN muss endlich sein.',
    );
  });

  test('symbol labels of unnamed symbols are translated', () {
    expect(
      germanDiagnostic(
        'ground at (19, 15): the ground symbol connects no part',
      ),
      'Masse bei (19, 15): das Massesymbol verbindet kein Bauteil',
    );
    expect(
      germanDiagnostic(
        'V1: closes a loop of voltage sources (with voltage source at (3, -4))',
      ),
      startsWith('V1: bildet mit Spannungsquelle bei (3, -4) eine Masche'),
    );
    // "open end at" is not a symbol label.
    expect(
      germanDiagnostic('wire 3: open end at (10, 20)'),
      'Leitung 3: offenes Ende bei (10, 20)',
    );
  });

  test('a "calculation failed" prefix is removed once in both languages', () {
    expect(
      withoutCalculationFailed(
        'Berechnung fehlgeschlagen: Ungültiger Parameter: x.',
      ),
      'Ungültiger Parameter: x.',
    );
    expect(
      withoutCalculationFailed('calculation failed: invalid parameter: x'),
      'invalid parameter: x',
    );
    expect(withoutCalculationFailed('Abgebrochen.'), 'Abgebrochen.');
  });

  test('an unknown error keeps a German lead-in', () {
    expect(
      germanError('mesh exploded'),
      startsWith('Meldung des Rechenkerns: '),
    );
    expect(germanError('mesh exploded'), contains('mesh exploded'));
  });

  test('warnings of the loss balance are translated', () {
    expect(
      germanWarning(
        'core loss outside the Steinmetz fit range: frequency 500000 Hz is '
        'outside [25000, 200000] Hz; the Steinmetz value is extrapolated',
      ),
      'Kernverluste außerhalb des Steinmetz-Fitbereichs: Frequenz 500 kHz liegt '
      'außerhalb [25 kHz, 200 kHz]; der Wert ist extrapoliert.',
    );
    expect(
      germanWarning(
        'buck beyond the CCM boundary: half ripple 3 A > i_out 1 A; the analytic '
        'model assumes forced CCM (synchronous buck), use a switching or shooting '
        'simulation for DCM',
      ),
      startsWith('Buck jenseits der Lückgrenze: ΔI_L/2 = 3 A > I_out = 1 A.'),
    );
    expect(
      germanWarning(
        'core loss ignores DC bias: DC flux density |B_dc| = 0.6 T exceeds half the AC '
        'swing (0.09 T peak-to-peak); the Steinmetz core loss is likely '
        'underestimated',
      ),
      'Kernverluste ohne DC-Vormagnetisierung: Gleichanteil der Flussdichte '
      '600 mT ist größer als der halbe Wechselhub (ΔB = 90 mT Spitze-Spitze); '
      'die Steinmetz-Kernverluste sind vermutlich zu niedrig.',
    );
    expect(
      germanWarning(
        'core saturates: peak flux density 0.5 T exceeds the saturation flux '
        'density 0.4 T; the inductance and losses are not valid',
      ),
      startsWith(
        'Kern geht in Sättigung: Spitzenflussdichte 500 mT liegt über '
        'der Sättigungsflussdichte 400 mT;',
      ),
    );
    expect(
      germanWarning(
        'junction temperature 177.9 °C exceeds the maximum junction temperature '
        'T_j,max = 175 °C of the part; the device is outside its ratings and the '
        'loss models are extrapolated',
      ),
      allOf(
        startsWith('Sperrschichttemperatur '),
        contains('T_j,max = '),
        isNot(contains('Hinweis des Rechenkerns')),
      ),
    );
    expect(
      germanWarning(
        'core temperature 130.0 °C is outside the B_sat(T) table of the material '
        '(25 … 100 °C); B_sat is held at the end value',
      ),
      startsWith('Kerntemperatur '),
    );
    expect(
      germanWarning(
        'temperature rise 72.5 K exceeds 50 K, the range of McLyman\'s surface '
        'model; the temperature is extrapolated',
      ),
      startsWith('Temperaturerhöhung '),
    );
    expect(balanceWarnings(['a', 'b'], ['b']), hasLength(2));
  });

  test('notes and errors of the real switching edges are German', () {
    expect(
      germanWarning(
        'M1: the peak voltage of 1310 V is above the rating of 1200 V',
      ),
      'M1: Die Spannungsspitze von 1310 V liegt über der zulässigen Spannung '
      'von 1200 V.',
    );
    expect(
      germanWarning(
        'HS turns on at the instant at which LS turns off: without a dead time '
        'real MOSFETs can short the bus',
      ),
      startsWith('HS schaltet genau dann ein, wenn LS ausschaltet.'),
    );
    expect(
      germanWarning('no stray inductance is given'),
      startsWith('Es ist keine Streuinduktivität angegeben.'),
    );
    // The limits of the built-in Navitas parts (`builtin_detailed_mosfets()`); that the texts are
    // the current ones is checked in `test/switching/switching_rust_test.dart`.
    expect(
      germanWarning(
        'GeneSiC 1200 V, 40 mΩ (15 V) SiC MOSFET, TO-247-4. For 25 °C: without '
        'reverse recovery, switching loss at 175 °C about 40 % too low',
      ),
      'SiC-MOSFET von GeneSiC, 1200 V, 40 mΩ (bei 15 V), TO-247-4. Gilt für '
      '25 °C: ohne Sperrverzögerung; bei 175 °C sind die Schaltverluste etwa '
      '40 % zu niedrig.',
    );
    expect(
      germanWarning(
        'GeneSiC 650 V, 20.5 mΩ (18 V) SiC MOSFET, TO-247-4. For 25 °C and small '
        'gate resistors: switching loss up to 50 % too low at 8 Ω and about 40 % '
        'at 175 °C',
      ),
      'SiC-MOSFET von GeneSiC, 650 V, 20,5 mΩ (bei 18 V), TO-247-4. Gilt für '
      '25 °C und kleine Gate-Widerstände: Bei 8 Ω sind die Schaltverluste bis '
      'zu 50 % zu niedrig, bei 175 °C etwa 40 %.',
    );
    const german = {
      'other MOSFET: the peak voltage of 1310 V is above the rating of 1200 V':
          'Anderer MOSFET: Die Spannungsspitze',
      'other MOSFET: its gate voltage rises to 6.2 V at the turn-on, above the '
              'threshold voltage of 5.0 V: parasitic turn-on':
          'Anderer MOSFET: Seine Gate-Spannung steigt beim Einschalten auf 6,2 V',
      'the run ends 1.000e-7 s after the edge: the window is shorter than asked for':
          'Die Simulation endet 100 ns nach der Flanke.',
      'D1, D2: a drawn diode has no capacitance and no reverse recovery here; a '
              'real one makes the turn-on loss larger':
          'D1, D2: Eine gezeichnete Diode',
      'S2: blocks a negative voltage in the ideal run; a real MOSFET conducts in '
              'reverse there':
          'S2: Der ideale Schalter sperrt hier',
    };
    const errors = {
      'part: field source.title is empty':
          'Titel des Datenblatts: Bitte ausfüllen.',
      'part: invalid value in v_ds_max: must be finite and > 0 V, got 0':
          'V_DS,max muss größer als 0 sein.',
      'the device cannot carry 3000 A at v_gs = 15 V': 'Der MOSFET kann 3000 A bei einer Gate-Spannung von 15 V nicht führen.',
      'part: invalid value in body.recovery: invalid parameter: q_rr = 1e-9 C must '
              'be larger than i_rm²/(2·di_dt) = 0.000000036 C':
          'Sperrverzögerung: Q_rr passt nicht zu I_rrm und di/dt: Es muss größer '
          'sein als 36 nC.',
      'double pulse: l_loop must be finite and > 0':
          'Streuinduktivität der Schleife muss größer als 0 sein.',
      'part: invalid value in model: invalid parameter: r_ds_on_25 must be finite '
              'and > 0 Ω':
          'Bauteilwerte: R_DS(on) muss größer als 0 sein.',
      'detail window: t_dead must be finite and >= 0 s':
          'Zusätzliche Totzeit muss mindestens 0 sein.',
      'example-x: the description of an example part must say it is an example':
          'Die Beschreibung eines Beispielteils',
    };
    for (final MapEntry(key: text, value: want) in german.entries) {
      expect(germanWarning(text), startsWith(want), reason: text);
    }
    for (final MapEntry(key: text, value: want) in errors.entries) {
      expect(germanError(text), startsWith(want), reason: text);
    }
  });

  test('messages of the EMC analysis', () {
    for (final MapEntry(key: text, value: want) in {
      '"I [dBµA]" is not a disturbance voltage in dBµV, dBmV or dBm (at 50 Ω)':
          '„I [dBµA]“ ist keine Störspannung',
      'unknown limit "cispr99"': 'Diese Version kennt den Grenzwert „cispr99“',
      'invalid parameter: conducted emission: 50 settling periods of 0.0001 s need at '
              'least 3060000 time steps, more than 3000000: use fewer settling periods':
          '50 Einschwingperioden brauchen zu viele Zeitschritte.',
      'invalid parameter: current from the circuit: 10 settling periods of 0.00005 s need at '
              'least 3300000 time steps, more than 3000000: use fewer settling periods':
          '10 Einschwingperioden brauchen zu viele Zeitschritte.',
      'a current from the schematic needs real switching edges: choose the devices':
          'Ein Strom aus dem Schaltplan braucht reale Schaltflanken.',
      'emc.radiated: source "DC input": the supply cable of the schematic needs a height of at least 0.0068 m': '„DC input“: Das Versorgungskabel aus dem Schaltplan braucht mindestens 6',
      'emc.radiated: source "Second": the schematic has one supply cable only':
          '„Second“: Der Schaltplan hat nur ein Versorgungskabel',
      'invalid parameter: current from the circuit: Q1: no element of this name whose current is '
              'calculated (a device with real edges has none)':
          'Den Strom von „Q1“ gibt es in der Rechnung nicht.',
      'not supported: currents up to 300 MHz of a circuit whose waveforms repeat with 50.0000 Hz, less than '
              '9000 Hz: calculate one operating point with a constant duty cycle':
          'Die Schaltung wiederholt sich erst mit 50 Hz.',
      'not supported: currents up to 300 MHz with the source V1, which is not constant':
          'Ein Strom bis 300 MHz ist nur mit konstanten Quellen möglich, „V1“',
      'own-x: invalid value in average: is above the quasi-peak limit at 150000 Hz': 'Der Mittelwert-Grenzwert liegt bei 150 kHz über dem Quasi-Spitzen-Grenzwert.',
      'own-x: invalid value in quasi_peak: invalid parameter: limit line: the frequencies '
              'must ascend and span a range':
          'Die Grenzwerttabelle braucht mindestens zwei ansteigende Frequenzen.',
    }.entries) {
      expect(germanError(text), startsWith(want), reason: text);
    }
  });

  test('messages of own circuits with temperatures and characteristics', () {
    for (final MapEntry(key: text, value: want) in {
      'the saturation current is missing': 'Der Sättigungsstrom fehlt',
      'the core is missing': 'Der Kern fehlt',
      'the start temperature is missing': 'Die Starttemperatur fehlt',
      'not supported: L1: the SPICE subset has no saturating inductor and no voltage-dependent '
              'capacitor; give the part a constant value for the export':
          'L1: Der SPICE-Export kennt keine sättigende Spule',
      'the name "sink" belongs to the shared heat sink of the thermal setup: give the net or '
              'probe in the thermal network another name':
          'Der Name „sink“ gehört dem gemeinsamen Kühlkörper',
      'invalid parameter: update_interval = 1e-12 s is too short: more than 20000000 updates '
              'in the run':
          'Der Abstand der Nachführung von 1e-12 s ist zu kurz',
    }.entries) {
      expect(germanError(text), contains(want), reason: text);
      expect(germanError(text), isNot(contains('missing')), reason: text);
    }
    expect(
      germanDiagnostic(
        'Ct: this thermal net has a given temperature, so the part has no effect',
      ),
      contains('keine Wirkung'),
    );
    expect(
      germanDiagnostic(
        'P1: another net of the thermal network has the name "P1"',
      ),
      contains('heißt schon „P1“'),
    );
    const open = 'C1: pin ref is open and counts as connected to ambient';
    expect(germanDiagnostic(open), contains('mit der Umgebung verbunden'));
    expect(isOpenConnectionDiagnostic(open), isTrue);
    expect(
      germanDiagnostic(
        'C1: a heat capacity stores heat against the surroundings: connect one of its pins to '
        'ambient or to a fixed temperature',
      ),
      contains('speichert Wärme gegen die Umgebung'),
    );
  });
}

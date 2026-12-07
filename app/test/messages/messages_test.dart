// German display texts of Rust errors and warnings (translation only, no Rust needed).
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/messages.dart';

void main() {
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
}

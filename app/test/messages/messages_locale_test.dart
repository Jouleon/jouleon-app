// Rust texts per interface language (V23-APP-01): German is translated, English shows Rust's
// text directly (only the exception wrapper is removed).
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:jouleon/src/messages.dart';

void main() {
  const rust = 'invalid project: v_out must be finite and > 0, got -1';
  const warning =
      'core saturates: peak flux density 0.45 T exceeds the saturation flux density 0.35 T';
  const diagnostic = 'wire 3: open end at (10, 20)';

  group('German', () {
    setUp(() => setActiveLanguageCode('de'));

    test('controller errors are translated, with their line', () {
      expect(
        localizedError(
          'controller, line 7: there is no value "x" (at t = 1.000000e-3 s)',
        ),
        'Regler, Zeile 7: Den Wert „x“ gibt es nicht (bei t = 1 ms)',
      );
      expect(
        localizedControllerError('output duty: choose at least one switch'),
        'Stellgröße duty: Wähle mindestens einen Schalter',
      );
      // Rhai's own text stays.
      expect(localizedControllerError("Expecting ';'"), "Expecting ';'");
      for (final (message, german) in [
        (
          'a value is too large (at most 1000 entries in one expression); '
              'fill a large memory in several steps',
          'in mehreren Schritten',
        ),
        (
          'this expression is too long or nested too deep; split it up, and '
              'write a long chain of else if as a switch',
          'als switch',
        ),
        ('zeros needs a number from 0 to 999', 'von 0 bis 999'),
        (
          'an array or map cannot be made a text; take its values',
          'nicht in Text umwandeln',
        ),
      ]) {
        expect(localizedControllerError(message), contains(german));
      }
    });

    test('errors, warnings and diagnostics are translated', () {
      expect(
        localizedError(rust),
        'Ungültige Eingabe: v_out muss endlich und > 0 sein (Wert: -1).',
      );
      expect(localizedError(rust), germanError(rust));
      expect(localizedWarning(warning), startsWith('Kern geht in Sättigung'));
      // SI prefixes are the same in both languages.
      expect(localizedWarning(warning), contains('450 mT'));
      expect(localizedDiagnostic(diagnostic), startsWith('Leitung 3:'));
      expect(localizedBalanceWarnings([warning, warning], null), hasLength(1));
    });
  });

  group('English', () {
    setUp(() => setActiveLanguageCode('en'));

    test('Rust text is shown as it is', () {
      expect(localizedError(rust), rust);
      expect(
        localizedError('cancelled by the caller'),
        'cancelled by the caller',
      );
      expect(localizedWarning(warning), warning);
      expect(localizedDiagnostic(diagnostic), diagnostic);
    });

    test('only the wrapper of a Dart exception is removed', () {
      expect(localizedError(Exception('boom')), 'boom');
      expect(localizedError('AnyhowException(no such file)'), 'no such file');
      expect(localizedError('mesh exploded'), 'mesh exploded');
    });

    test('balance warnings are de-duplicated in Rust order', () {
      expect(localizedBalanceWarnings([warning, 'a'], [warning, 'b']), [
        warning,
        'a',
        'b',
      ]);
    });
  });
}

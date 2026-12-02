// Number formatting and input per interface language (V23-APP-01): decimal comma only in
// German, SI prefixes and unit symbols unchanged, a decimal point accepted everywhere.
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:jouleon/src/units.dart';

void main() {
  group('English', () {
    setUp(() => setActiveLanguageCode('en'));

    test('decimal point in every formatter', () {
      expect(formatSi(1.23456, 'W'), '1.235 W');
      expect(formatSi(4.7e-6, 'F'), '4.7 µF');
      expect(formatSi(2e5, 'Hz'), '200 kHz');
      expect(formatCelsius(85.26), '85.3 °C');
      expect(formatScientific(3.1234e-10), '3.12e-10');
      expect(formatSiAny(0.9, '', digits: 3), '0.9');
      expect(formatSiAny(1.5, '1/K', digits: 3), '1.5 1/K');
      expect(formatSiInput(4.7e-6), '4.7µ');
      expect(formatSiInput(0.9, prefix: false), '0.9');
    });

    test('input accepts a point and rejects a comma', () {
      expect(parseSi('0.5'), 0.5);
      expect(parseSi('4.7µ'), closeTo(4.7e-6, 1e-18));
      expect(parseSi('1,5'), isNull);
      expect(parseSi('1,000'), isNull);
    });
  });

  group('German', () {
    setUp(() => setActiveLanguageCode('de'));

    test('decimal comma in every formatter, prefixes unchanged', () {
      expect(formatSi(1.23456, 'W'), '1,235 W');
      expect(formatSi(4.7e-6, 'F'), '4,7 µF');
      expect(formatSi(2e5, 'Hz'), '200 kHz');
      expect(formatSi(0.85, 'W'), '850 mW');
      expect(formatSi(-3e-6, 'A'), '-3 µA');
      expect(formatCelsius(85.26), '85,3 °C');
      expect(formatScientific(3.1234e-10), '3,12e-10');
      expect(formatSiAny(0.9, '', digits: 3), '0,9');
      expect(formatSiAny(1.5, 'm^2', digits: 3), '1,5 m²');
      expect(formatSiInput(4.7e-6), '4,7µ');
      expect(formatSiInput(0.9, prefix: false), '0,9');
    });

    test('input accepts a point and a comma', () {
      expect(parseSi('0,5'), 0.5);
      expect(parseSi('0.5'), 0.5);
      expect(parseSi('4,7µ'), closeTo(4.7e-6, 1e-18));
      expect(parseSi('4.7µ'), closeTo(4.7e-6, 1e-18));
    });
  });

  test('formatSiInput text is read back exactly in both languages', () {
    for (final code in ['en', 'de']) {
      setActiveLanguageCode(code);
      for (final v in [4.7e-6, 200e3, 0.1, 1e-15, 48.0, 33.3e-9, -2.5, 1e-3]) {
        expect(parseSi(formatSiInput(v)), v, reason: '$code $v');
      }
      expect(parseSi(formatSiInput(0.9, prefix: false)), 0.9);
    }
  });
}

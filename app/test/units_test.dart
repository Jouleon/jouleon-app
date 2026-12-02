import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:jouleon/src/units.dart';

void main() {
  group('parseSi', () {
    test('plain numbers and decimal comma (German)', () {
      setActiveLanguageCode('de');
      expect(parseSi('48'), 48);
      expect(parseSi(' 0,5 '), 0.5);
      expect(parseSi('-2.5'), -2.5);
      expect(parseSi('2e5'), 2e5);
    });

    test('SI prefixes', () {
      expect(parseSi('200k'), closeTo(200e3, 1e-9));
      expect(parseSi('4.7µ'), closeTo(4.7e-6, 1e-18));
      expect(parseSi('4.7u'), closeTo(4.7e-6, 1e-18));
      expect(parseSi('10m'), closeTo(10e-3, 1e-15));
      expect(parseSi('1.5M'), closeTo(1.5e6, 1e-6));
      expect(parseSi('100 n'), closeTo(100e-9, 1e-21));
    });

    test('rejects garbage', () {
      expect(parseSi(''), isNull);
      expect(parseSi('abc'), isNull);
      expect(parseSi('12x'), isNull);
      expect(parseSi('1.2.3'), isNull);
    });
  });

  group('formatSi', () {
    test('engineering prefixes', () {
      expect(formatSi(0.85, 'W'), '850 mW');
      expect(formatSi(2e5, 'Hz'), '200 kHz');
      expect(formatSi(1.23456, 'W'), '1.235 W');
      expect(formatSi(0, 'W'), '0 W');
      expect(formatSi(-3e-6, 'A'), '-3 µA');
    });

    test('celsius', () {
      expect(formatCelsius(85.26), '85.3 °C');
    });
  });
}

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

  group('formatSiScaled', () {
    test('one prefix for a column, chosen from its largest value', () {
      setActiveLanguageCode('en');
      final scale = siScaleFor([0.4998, 7.526, 0.0123, double.nan]);
      expect(scale.prefix, '');
      expect(formatSiScaled(7.526, 'W', scale), '7.526 W');
      expect(formatSiScaled(0.4998, 'W', scale), '0.4998 W');
      expect(formatSiScaled(0.0123, 'W', scale), '0.0123 W');
      expect(formatSiScaled(0, 'W', scale), '0 W');
      final milli = siScaleFor([0.5, 0.02]);
      expect(milli.prefix, 'm');
      expect(formatSiScaled(0.02, 'W', milli), '20 mW');
      expect(formatSiScaled(0.5, 'W', milli), '500 mW');
      expect(siScaleFor([0, 0]).prefix, '');
      setActiveLanguageCode('de');
      expect(formatSiScaled(0.4998, 'W', scale), '0,4998 W');
    });
  });

  group('parseSiPairs', () {
    test('pairs with SI prefixes, decimal comma in German', () {
      setActiveLanguageCode('de');
      expect(parseSiPairs('0, 0; 1m, 5; 2,5m, 5'), [
        (0.0, 0.0),
        (1e-3, 5.0),
        (2.5e-3, 5.0),
      ]);
      expect(parseSiPairs('0 0\n1m 5'), [(0.0, 0.0), (1e-3, 5.0)]);
      expect(parseSiPairs(''), isEmpty);
      // A German comma without a space is a decimal comma: not a pair.
      expect(parseSiPairs('1,5'), isNull);
      expect(parseSiPairs('0, 0; 1m'), isNull);
      expect(parseSiPairs('0, x'), isNull);
      final pairs = [(0.0, 0.0), (1.5e-3, 4.7)];
      expect(parseSiPairs(formatSiPairs(pairs)), pairs);
      setActiveLanguageCode('en');
      expect(parseSiPairs('1m,5'), [(1e-3, 5.0)]);
      expect(parseSiPairs(formatSiPairs(pairs)), pairs);
      setActiveLanguageCode('de');
    });
  });
}

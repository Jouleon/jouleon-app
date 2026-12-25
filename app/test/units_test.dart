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
    test('roundSignificant gives the number that formatSi shows', () {
      expect(roundSignificant(4.2402437e-4), 4.24e-4);
      expect(roundSignificant(7.3246e-6), 7.325e-6);
      expect(roundSignificant(7.3242e-6), 7.324e-6);
      expect(roundSignificant(7.3242e-6, up: true), 7.325e-6);
      expect(roundSignificant(9.9991e-6, up: true), 1e-5);
      expect(roundSignificant(-7.3242e-6, up: true), -7.325e-6);
      // Rounding noise of a round value is no reason to go one step up.
      expect(roundSignificant(1.1250000000000001e-5, up: true), 1.125e-5);
      expect(roundSignificant(0, up: true), 0);
      expect(roundSignificant(double.infinity), double.infinity);
    });

    test('engineering prefixes', () {
      expect(formatSi(0.85, 'W'), '850 mW');
      expect(formatSi(2e5, 'Hz'), '200 kHz');
      expect(formatSi(1.23456, 'W'), '1.235 W');
      expect(formatSi(0, 'W'), '0 W');
      expect(formatSi(-3e-6, 'A'), '-3 µA');
    });

    test('areas and volumes in mm² and mm³, never with a prefix', () {
      // A_e of a 27 x 14 x 11 mm toroid: 68.98 mm² = 68.98e-6 m², not "68.98 µm²".
      expect(formatSi(68.98e-6, 'm²'), '68.98 mm²');
      expect(formatSi(4.1e-6, 'm³'), '4100 mm³');
      expect(formatSi(2.5, 'm²'), '2.5 m²');
      // Units that only contain m² keep their prefixes.
      expect(formatSi(3e6, 'A/m²'), '3 MA/m²');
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

  group('lengths in mm', () {
    test('a length field shows and reads mm, the value stays in m', () {
      setActiveLanguageCode('en');
      expect(inputUnit('m'), 'mm');
      expect(inputUnit('Hz'), 'Hz');
      expect(formatInput(0.5e-3, 'm'), '0.5');
      expect(formatInput(20e-6, 'm'), '0.02');
      expect(formatInput(1.6e-3, 'm'), '1.6');
      expect(formatInput(0.03, 'm'), '30');
      expect(parseInput('1', 'm'), 1e-3);
      expect(parseInput('1.5', 'm'), 1.5e-3);
      expect(parseInput('-3.8', 'm'), -3.8e-3);
      // No SI prefix on a mm field ("1m" would be ambiguous).
      expect(parseInput('1m', 'm'), isNull);
      // Other units keep their SI prefixes.
      expect(formatInput(200e3, 'Hz'), '200k');
      expect(parseInput('200k', 'Hz'), 200e3);
      for (final v in [0.5e-3, 1.6e-3, 20e-6, 0.1e-3, 12.7e-3, 1e-9, 2.5]) {
        expect(parseInput(formatInput(v, 'm'), 'm'), v, reason: '$v');
      }
      setActiveLanguageCode('de');
      expect(formatInput(0.5e-3, 'm'), '0,5');
      expect(parseInput('0,5', 'm'), 0.5e-3);
      for (final v in [0.5e-3, 1.6e-3, 20e-6, 12.7e-3]) {
        expect(parseInput(formatInput(v, 'm'), 'm'), v, reason: '$v');
      }
    });
  });

  group('areas in mm², volumes in mm³', () {
    test('an area field shows and reads mm², a volume field mm³', () {
      setActiveLanguageCode('en');
      expect(inputUnit('m²'), 'mm²');
      expect(inputUnit('m³'), 'mm³');
      // W/m³ is no volume: it keeps its unit and prefixes.
      expect(inputUnit('W/m³'), 'W/m³');
      expect(formatInput(132e3, 'W/m³'), '132k');
      // A_e of a 27 x 14 x 11 mm toroid: 68.98 mm² = 68.98e-6 m², not "68.98µ" m².
      expect(formatInput(68.98e-6, 'm²'), '68.98');
      expect(parseInput('68.98', 'm²'), 68.98e-6);
      expect(formatInput(4100e-9, 'm³'), '4100');
      expect(parseInput('4100', 'm³'), 4100e-9);
      expect(parseInput('4100', 'm³'), 4.1e-6);
      expect(formatInput(83e-6, 'm²'), '83');
      expect(formatInput(6.142e-6, 'm³'), '6142');
      expect(formatInput(1.5, 'm²'), '1500000');
      // No SI prefix on these fields.
      expect(parseInput('68.98µ', 'm²'), isNull);
      expect(parseInput('4k', 'm³'), isNull);
      for (final v in [68.98e-6, 50e-6, 83e-6, 1e-12, 0.1, 2.5, 1.234567e-7]) {
        expect(parseInput(formatInput(v, 'm²'), 'm²'), v, reason: '$v m²');
        expect(parseInput(formatInput(v, 'm³'), 'm³'), v, reason: '$v m³');
      }
      setActiveLanguageCode('de');
      expect(formatInput(68.98e-6, 'm²'), '68,98');
      expect(parseInput('68,98', 'm²'), 68.98e-6);
      expect(formatInput(6.142e-6, 'm³'), '6142');
      expect(parseInput('4,1e3', 'm³'), 4.1e-6);
      for (final v in [68.98e-6, 6.142e-6, 3e-6]) {
        expect(parseInput(formatInput(v, 'm²'), 'm²'), v, reason: '$v m²');
        expect(parseInput(formatInput(v, 'm³'), 'm³'), v, reason: '$v m³');
      }
    });
  });
}

import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:jouleon/src/units.dart';

void main() {
  tearDown(() => setActiveLanguageCode('de'));

  group('formatSiInput uses the SI prefix where its text is short', () {
    test('values that are not products of a mantissa and a power of ten', () {
      setActiveLanguageCode('en');
      final cases = <double, String>{
        5e-6: '5µ',
        1e-5: '10µ',
        2e-5: '20µ',
        1e-4: '100µ',
        1e-7: '100n',
        2.2e-9: '2.2n',
        1e-6: '1µ',
        4.7e-6: '4.7µ',
        47e-6: '47µ',
        3.3e-12: '3.3p',
        0.1: '100m',
        0.3: '300m',
        200e3: '200k',
        1.5e6: '1.5M',
        2.5e9: '2.5G',
        48.0: '48',
        -5e-6: '-5µ',
      };
      cases.forEach((v, text) {
        expect(formatSiInput(v), text, reason: '$v');
        expect(parseSi(text), v, reason: text);
      });
    });

    test('German writes a decimal comma', () {
      setActiveLanguageCode('de');
      expect(formatSiInput(2.2e-9), '2,2n');
      expect(parseSi('2,2n'), 2.2e-9);
    });

    test('very small values keep the plain form', () {
      setActiveLanguageCode('en');
      expect(formatSiInput(1e-15), '1e-15');
      expect(parseSi('1e-15'), 1e-15);
    });
  });

  test('parse(format(v)) == v for many values, both languages', () {
    final rnd = Random(42);
    final values = <double>[];
    for (var exp = -14; exp <= 11; exp++) {
      for (final m in [
        1,
        1.5,
        2,
        2.2,
        3.3,
        4.7,
        5,
        6.8,
        9.99,
        12.5,
        47,
        100,
        333,
      ]) {
        values.add(double.parse('${m}e$exp'));
      }
    }
    for (var i = 0; i < 2000; i++) {
      values.add(
        pow(10, rnd.nextDouble() * 26 - 14) *
            (rnd.nextBool() ? 1 : -1).toDouble(),
      );
    }
    for (final code in ['en', 'de']) {
      setActiveLanguageCode(code);
      for (final v in values) {
        expect(
          parseSi(formatSiInput(v)),
          v,
          reason: '$code $v -> ${formatSiInput(v)}',
        );
      }
    }
  });

  test('prefixed text with its own exponent', () {
    expect(parseSi('2e3k'), 2e6);
    expect(parseSi('.5µ'), 5e-7);
    expect(parseSi('5.µ'), 5e-6);
  });
}

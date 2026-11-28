import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/units.dart';

void main() {
  test('formatSiInput uses SI prefixes', () {
    expect(formatSiInput(200e3), '200k');
    expect(formatSiInput(4.7e-6), '4.7µ');
    expect(formatSiInput(48), '48');
    expect(formatSiInput(0.12), '120m');
    expect(formatSiInput(0), '0');
    expect(formatSiInput(0.9, prefix: false), '0.9');
    expect(formatSiInput(-40, prefix: false), '-40');
  });

  test('formatSiInput is read back exactly by parseSi', () {
    for (final v in [
      200e3,
      4.7e-6,
      1 / 3,
      2.2e-9,
      1e-15,
      123456789.123,
      -0.001,
      6.02e23,
      0.1 + 0.2,
    ]) {
      expect(parseSi(formatSiInput(v)), v, reason: '$v');
      expect(parseSi(formatSiInput(v, prefix: false)), v, reason: '$v');
    }
  });
}

// Display unit handling: parsing of user input with SI prefixes and formatting of SI values.
//
// This is the only place in the app that converts between SI base units and display text.
// No physics here: values are scaled by powers of ten only.

const Map<String, double> _prefixFactor = {
  'p': 1e-12,
  'n': 1e-9,
  'u': 1e-6,
  'µ': 1e-6,
  'μ': 1e-6, // Greek mu (U+03BC), often typed instead of the micro sign.
  'm': 1e-3,
  '': 1.0,
  'k': 1e3,
  'M': 1e6,
  'G': 1e9,
};

final RegExp _siNumber = RegExp(
  r'^([+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?)\s*([pnuµμmkMG]?)$',
);

/// Parses a number with an optional SI prefix, e.g. `200k`, `4.7µ`, `10m`, `2e5`, `0,5`.
///
/// Returns the value in the SI base unit, or `null` if [text] is not a number.
/// A comma is accepted as decimal separator. `m` is milli, `M` is mega.
double? parseSi(String text) {
  final t = text.trim().replaceAll(',', '.');
  final match = _siNumber.firstMatch(t);
  if (match == null) return null;
  final mantissa = double.tryParse(match.group(1)!);
  if (mantissa == null) return null;
  return mantissa * _prefixFactor[match.group(2)!]!;
}

const List<(double, String)> _prefixes = [
  (1e9, 'G'),
  (1e6, 'M'),
  (1e3, 'k'),
  (1.0, ''),
  (1e-3, 'm'),
  (1e-6, 'µ'),
  (1e-9, 'n'),
  (1e-12, 'p'),
];

/// Formats an SI [value] in [unit] with an engineering prefix and [digits] significant digits,
/// e.g. `formatSi(0.85, 'W')` gives `850 mW`, `formatSi(2e5, 'Hz')` gives `200 kHz`.
String formatSi(double value, String unit, {int digits = 4}) {
  if (value.isNaN || value.isInfinite) return '$value $unit';
  if (value == 0) return '0 $unit';
  final mag = value.abs();
  final (factor, prefix) = _prefixes.firstWhere(
    (p) => mag >= p.$1 * (1 - 5e-13),
    orElse: () => _prefixes.last,
  );
  final scaled = value / factor;
  return '${_significant(scaled, digits)} $prefix$unit';
}

/// Formats a temperature in °C with one decimal, e.g. `85.3 °C`.
String formatCelsius(double tCelsius) => '${tCelsius.toStringAsFixed(1)} °C';

String _significant(double v, int digits) {
  // Number of digits before the decimal point of |v| (v is in [1, 1000) after scaling).
  final intDigits = v.abs() < 1 ? 1 : v.abs().floor().toString().length;
  final decimals = (digits - intDigits).clamp(0, digits);
  var s = v.toStringAsFixed(decimals);
  if (s.contains('.')) {
    s = s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  }
  return s;
}

/// Formats an SI [value] as editable input text that [parseSi] reads back to exactly the same
/// double, e.g. `200k`, `4.7µ`, `48`, `1e-15`. No unit and no space.
///
/// With [prefix] `false` (dimensionless numbers, temperatures in °C) no SI prefix is used,
/// e.g. `0.9` instead of `900m`.
String formatSiInput(double value, {bool prefix = true}) {
  if (!value.isFinite || value == 0) return _plain(value);
  if (prefix) {
    final mag = value.abs();
    final (factor, p) = _prefixes.firstWhere(
      (q) => mag >= q.$1 * (1 - 5e-13),
      orElse: () => _prefixes.last,
    );
    // Round off the noise of the division, then keep the text only if it is lossless.
    final scaled = double.parse((value / factor).toStringAsPrecision(15));
    final candidate = '${_plain(scaled)}$p';
    if (parseSi(candidate) == value) return candidate;
  }
  return _plain(value);
}

/// Shortest round-trip text of [v] without a trailing `.0`.
String _plain(double v) {
  final s = v.toString();
  return s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
}

/// Dimensionless small number in scientific notation with 3 significant digits, e.g.
/// `3.12e-10` (solver residuals).
String formatScientific(double v) => v.toStringAsExponential(2);

/// Display form of an SI unit symbol from Rust: `^2` / `^3` as superscripts, e.g. `A/m^2` →
/// `A/m²`, `W/m^3` → `W/m³`.
String displayUnit(String unit) =>
    unit.replaceAll('^2', '²').replaceAll('^3', '³');

/// `true` if values in [unit] take an SI prefix in display and input: not for °C, for
/// dimensionless values (empty unit) or reciprocal units such as `1/K`.
bool unitTakesPrefix(String unit) =>
    unit.isNotEmpty && unit != '°C' && !unit.startsWith('1/');

/// Formats a value of any SI [unit] from Rust (e.g. a datasheet value): with an engineering
/// prefix where the unit takes one ([unitTakesPrefix]), otherwise as a plain number with
/// [digits] significant digits.
String formatSiAny(double value, String unit, {int digits = 4}) {
  if (unitTakesPrefix(unit)) {
    return formatSi(value, displayUnit(unit), digits: digits);
  }
  var text = value.isFinite ? value.toStringAsPrecision(digits) : '$value';
  if (text.contains('.') && !text.contains('e')) {
    text = text
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
  }
  return unit.isEmpty ? text : '$text ${displayUnit(unit)}';
}

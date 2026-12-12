// Display unit handling: parsing of user input with SI prefixes and formatting of SI values.
//
// This is the only place in the app that converts between SI base units and display text.
// No physics here: values are scaled by powers of ten only.
//
// Number text follows the interface language (`l10n/l10n.dart`, `activeLanguageCode`): German
// writes a decimal comma (`1,235 W`), English a decimal point (`1.235 W`). SI prefixes and unit
// symbols are the same in both. Input accepts a point in every language and a comma only in
// German (in English `1,5` is rejected, because a comma may be a thousands separator there).
import '../l10n/l10n.dart';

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
/// A decimal point is accepted in every language; a decimal comma only while the interface is
/// German. `m` is milli, `M` is mega.
double? parseSi(String text) => _parse(text, comma: isGerman);

/// Parses a number cell of a data file (CSV): a decimal point always, a decimal comma only
/// with [decimalComma] (a file whose columns are separated by `;` or a tab), whatever the
/// interface language; SI prefixes as in [parseSi]. `null` if [text] is not a number.
double? parseCsvNumber(String text, {required bool decimalComma}) =>
    _parse(text, comma: decimalComma);

double? _parse(String text, {required bool comma}) {
  final trimmed = text.trim();
  final t = comma ? trimmed.replaceAll(',', '.') : trimmed;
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

/// Formats a rough run-time estimate: `< 1 s`, `45 s`, `3 min`, `1 h 20 min` (rounded to
/// whole seconds below a minute, to whole minutes above).
String formatDurationApprox(Duration d) {
  final s = d.inMilliseconds / 1000;
  if (s < 1) return '< 1 s';
  if (s < 60) return '${s.round()} s';
  final min = (s / 60).round();
  if (min < 60) return '$min min';
  final h = min ~/ 60;
  final rest = min % 60;
  return rest == 0 ? '$h h' : '$h h $rest min';
}

/// Formats a lifetime given in s for reading: seconds, minutes, hours, days or years with
/// three significant digits (`45 s`, `12 min`, `3,5 h`, `210 Tage` / `210 days`,
/// `12,3 Jahre` / `12.3 years`). A year is 365.25 days.
String formatLifetime(double seconds) {
  if (!seconds.isFinite) return '∞';
  const minute = 60.0, hour = 3600.0, day = 86400.0, year = 365.25 * 86400.0;
  final (value, unit) = seconds < minute
      ? (seconds, 's')
      : seconds < hour
      ? (seconds / minute, 'min')
      : seconds < day
      ? (seconds / hour, 'h')
      : seconds < year
      ? (seconds / day, isGerman ? 'Tage' : 'days')
      : (seconds / year, isGerman ? 'Jahre' : 'years');
  return '${_decimal(_significant(value, 3))} $unit';
}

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
  return '${_decimal(_significant(scaled, digits))} $prefix$unit';
}

/// Formats a complex SI value (a peak phasor) as `re ± j·|im|` in [unit], both parts with an
/// engineering prefix ([formatSi]), e.g. `1.2 mT + j·300 µT`.
String formatSiComplex(double re, double im, String unit, {int digits = 4}) =>
    '${formatSi(re, unit, digits: digits)} ${im < 0 ? '−' : '+'} '
    'j·${formatSi(im.abs(), unit, digits: digits)}';

/// Writes the decimal separator of the interface language into [text] (digits with `.`).
String _decimal(String text) => isGerman ? text.replaceAll('.', ',') : text;

/// Formats a temperature in °C with one decimal, e.g. `85.3 °C`.
String formatCelsius(double tCelsius) =>
    '${_decimal(tCelsius.toStringAsFixed(1))} °C';

/// Formats [value] with exactly [decimals] decimals and the decimal separator of the interface
/// language, e.g. `formatFixedDecimals(25, 1)` gives `25,0` in German and `25.0` in English.
String formatFixedDecimals(double value, int decimals) =>
    _decimal(value.toStringAsFixed(decimals));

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
/// double, e.g. `200k`, `4.7µ`, `48`, `1e-15` (`4,7µ` in German). No unit and no space.
///
/// With [prefix] `false` (dimensionless numbers, temperatures in °C) no SI prefix is used,
/// e.g. `0.9` instead of `900m`.
String formatSiInput(double value, {bool prefix = true}) =>
    _decimal(_inputText(value, prefix: prefix));

/// [formatSiInput] with a decimal point.
String _inputText(double value, {required bool prefix}) {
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
    if (_parse(candidate, comma: false) == value) return candidate;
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
String formatScientific(double v) => _decimal(v.toStringAsExponential(2));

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
  text = _decimal(text);
  return unit.isEmpty ? text : '$text ${displayUnit(unit)}';
}

/// Machine-readable number for data export (CSV): shortest round-trip text with a decimal
/// point in every language, e.g. `1.5e-7`; empty for NaN (a gap).
String formatCsvNumber(double v) => v.isFinite ? v.toString() : '';

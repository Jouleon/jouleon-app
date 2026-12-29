// Display unit handling: parsing of user input with SI prefixes and formatting of SI values.
//
// This is the only place in the app that converts between SI base units and display text.
// No physics here: values are scaled by powers of ten only.
//
// Number text follows the interface language (`l10n/l10n.dart`, `activeLanguageCode`): German
// writes a decimal comma (`1,235 W`), English a decimal point (`1.235 W`). SI prefixes and unit
// symbols are the same in both. Input accepts a point in every language and a comma only in
// German (in English `1,5` is rejected, because a comma may be a thousands separator there).
import 'dart:math' as math;

import '../l10n/l10n.dart';

/// Decimal exponent of each SI prefix accepted in input.
const Map<String, int> _prefixExponent = {
  'p': -12,
  'n': -9,
  'u': -6,
  'µ': -6,
  'μ': -6, // Greek mu (U+03BC), often typed instead of the micro sign.
  'm': -3,
  '': 0,
  'k': 3,
  'M': 6,
  'G': 9,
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
  final mantissa = match.group(1)!;
  final prefixExponent = _prefixExponent[match.group(2)!]!;
  if (prefixExponent == 0) return double.tryParse(mantissa);
  // Shift the decimal exponent instead of multiplying by the prefix factor: `5µ` is read as
  // the decimal 5e-6 and rounded once, so it gives exactly the double of `5e-6` (the product
  // `5 * 1e-6` is one ulp off).
  final e = mantissa.indexOf(RegExp('[eE]'));
  final significand = e < 0 ? mantissa : mantissa.substring(0, e);
  final exponent = e < 0 ? 0 : int.tryParse(mantissa.substring(e + 1));
  if (exponent == null) return null;
  return double.tryParse('${significand}e${exponent + prefixExponent}');
}

/// Decimal shift from the SI unit to the millimetre unit an input field shows: lengths in
/// mm (10³), areas in mm² (10⁶), volumes in mm³ (10⁹). Other units are typed as they are.
const Map<String, (String, int)> _mmInput = {
  'm': ('mm', 3),
  'm²': ('mm²', 6),
  'm³': ('mm³', 9),
};

/// The unit an input field for values in the SI [unit] shows and reads: lengths (`m`) are
/// typed in millimetres (`1.5` for 1.5 mm instead of `1.5m` m), areas (`m²`) in mm² and
/// volumes (`m³`) in mm³ (a prefix would apply to the metre before squaring: `68.98µ` m²
/// would read as µm²), every other unit as it is. The value behind the field stays in the
/// SI unit.
String inputUnit(String unit) => _mmInput[unit]?.$1 ?? unit;

/// Editable text of the SI [value] (in [unit]) in the field's [inputUnit], which
/// [parseInput] reads back to exactly [value]: `1.5` for 1.5e-3 m, `68.98` for
/// 68.98e-6 m², `200k` for 200 kHz. [prefix] as in [formatSiInput]; a length, area or
/// volume in mm, mm² or mm³ takes no prefix.
String formatInput(double value, String unit, {bool prefix = true}) {
  final mm = _mmInput[unit];
  if (mm == null) return formatSiInput(value, prefix: prefix);
  final shift = mm.$2;
  if (!value.isFinite || value == 0) return _decimal(_plain(value));
  final text = _shiftDecimal(value, shift);
  if (text.length <= 14 && _parseShifted(text, shift) == value) {
    return _decimal(text);
  }
  return _decimal(_plain(value * math.pow(10, shift)));
}

/// Reads field text in the [inputUnit] of [unit] as an SI value: a length in mm (`1,5` →
/// 0.0015 m), an area in mm² (`68,98` → 68.98e-6 m²), a volume in mm³ (no SI prefix for
/// these), any other unit with [parseSi]. `null` if it is not a number.
double? parseInput(String text, String unit) {
  final mm = _mmInput[unit];
  if (mm == null) return parseSi(text);
  final t = text.trim();
  return _parseShifted(isGerman ? t.replaceAll(',', '.') : t, mm.$2);
}

/// [text] (decimal point) times 10^-[shift], rounded once like [parseSi]: the decimal
/// exponent is shifted instead of dividing, so `1.5` in mm gives exactly the double of
/// `1.5e-3` and `68.98` in mm² exactly the double of `68.98e-6`.
double? _parseShifted(String text, int shift) {
  final match = RegExp(r'^[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?$')
      .firstMatch(text);
  if (match == null) return null;
  final e = text.indexOf(RegExp('[eE]'));
  final significand = e < 0 ? text : text.substring(0, e);
  final exponent = e < 0 ? 0 : int.tryParse(text.substring(e + 1));
  if (exponent == null) return null;
  return double.tryParse('${significand}e${exponent - shift}');
}

/// Parses a list of number pairs such as the points of a piecewise-linear source:
/// `0, 0; 1m, 5; 2m, 5` (pairs separated by `;` or a line break, the two numbers of a pair by
/// a comma followed by a space, or by spaces; each number as [parseInput] reads it in
/// [unit], so SI prefixes, or millimetres for lengths, areas and volumes). Without spaces
/// `1m,5` is read only in English, because a German comma is the decimal comma (`0,5m, 2`
/// is 0.5 ms and 2). Returns `null` if any pair is not two numbers; an empty text is an
/// empty list.
List<(double, double)>? parseSiPairs(String text, {String unit = ''}) {
  final out = <(double, double)>[];
  for (final raw in text.split(RegExp(r'[;\n]'))) {
    final pair = raw.trim();
    if (pair.isEmpty) continue;
    var parts = pair.split(RegExp(r'\s*,\s+|\s+'));
    if (parts.length == 1 && !isGerman) parts = pair.split(',');
    if (parts.length != 2) return null;
    final a = parseInput(parts[0], unit), b = parseInput(parts[1], unit);
    if (a == null || b == null || !a.isFinite || !b.isFinite) return null;
    out.add((a, b));
  }
  return out;
}

/// Writes number pairs as [parseSiPairs] reads them back exactly: `0, 0; 1m, 5`
/// ([formatInput] in [unit] for each number, so lengths in mm).
String formatSiPairs(Iterable<(double, double)> pairs, {String unit = ''}) => [
  for (final (a, b) in pairs)
    '${formatInput(a, unit)}, ${formatInput(b, unit)}',
].join('; ');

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

/// [value] rounded to [digits] significant digits, the number that [formatSi] shows: to the
/// nearest one, or with [up] to the next larger magnitude (a value that already has these
/// digits stays, up to rounding noise of 1e-9).
double roundSignificant(double value, {int digits = 4, bool up = false}) {
  if (!value.isFinite || value == 0) return value;
  final text = value.toStringAsExponential(digits - 1);
  final nearest = double.parse(text);
  if (!up || nearest.abs() >= value.abs() * (1 - 1e-9)) return nearest;
  // One more in the last digit: the mantissa as an integer, so no binary rounding.
  final [mantissa, exponent] = text.split('e');
  final last = int.parse(mantissa.replaceAll('.', ''));
  final next = last + (value < 0 ? -1 : 1);
  return double.parse('${next}e${int.parse(exponent) - (digits - 1)}');
}

/// Formats an SI [value] in [unit] with an engineering prefix and [digits] significant digits,
/// e.g. `formatSi(0.85, 'W')` gives `850 mW`, `formatSi(2e5, 'Hz')` gives `200 kHz`.
///
/// Areas (`m²`) and volumes (`m³`) take no prefix, because a prefix would apply to the
/// metre before squaring (68.98e-6 m² is 68.98 mm², not 68.98 µm²): below 1 m² or 1 m³ they
/// are written in mm² or mm³, e.g. `formatSi(68.98e-6, 'm²')` gives `68.98 mm²`.
String formatSi(double value, String unit, {int digits = 4}) {
  if (value.isNaN || value.isInfinite) return '$value $unit';
  if (value == 0) return '0 $unit';
  if (unit == 'm²' || unit == 'm³') {
    final square = unit == 'm²';
    if (value.abs() >= 1) {
      return '${_decimal(_significant(value, digits))} $unit';
    }
    final mm = value * (square ? 1e6 : 1e9);
    return '${_decimal(_significant(mm, digits))} ${square ? 'mm²' : 'mm³'}';
  }
  final mag = value.abs();
  final (factor, prefix) = _prefixes.firstWhere(
    (p) => mag >= p.$1 * (1 - 5e-13),
    orElse: () => _prefixes.last,
  );
  final scaled = value / factor;
  return '${_decimal(_significant(scaled, digits))} $prefix$unit';
}

/// One SI prefix for a group of values (a table column): [factor] is the prefix's power of
/// ten, [prefix] its symbol (`m`, `k`, empty for none).
typedef SiScale = ({double factor, String prefix});

/// The prefix that [formatSi] would choose for the largest magnitude of [values] (NaN and
/// infinite values are ignored); no prefix if every value is zero. Write the group with
/// [formatSiScaled], so a column reads `7.526 W` and `0.4998 W`, not `7.526 W` and
/// `499.8 mW`.
SiScale siScaleFor(Iterable<double> values) {
  var mag = 0.0;
  for (final v in values) {
    if (v.isFinite && v.abs() > mag) mag = v.abs();
  }
  if (mag == 0) return (factor: 1.0, prefix: '');
  final (factor, prefix) = _prefixes.firstWhere(
    (p) => mag >= p.$1 * (1 - 5e-13),
    orElse: () => _prefixes.last,
  );
  return (factor: factor, prefix: prefix);
}

/// Formats an SI [value] in [unit] with the prefix of [scale] ([siScaleFor] of its group)
/// and [digits] significant digits, at most [digits] + 2 decimals (a value far below the
/// group's largest one may read `0`), e.g. `formatSiScaled(0.4998, 'W', (factor: 1,
/// prefix: ''))` gives `0.4998 W`.
String formatSiScaled(
  double value,
  String unit,
  SiScale scale, {
  int digits = 4,
}) {
  if (value.isNaN || value.isInfinite) return '$value $unit';
  if (value == 0) return '0 ${scale.prefix}$unit';
  final scaled = value / scale.factor;
  final mag = scaled.abs();
  // Decimals for [digits] significant digits of this value, not of the largest one.
  final lead = mag >= 1 ? mag.floor().toString().length : 0;
  final below = mag >= 1 ? 0 : -(math.log(mag) / math.ln10).floor() - 1;
  final decimals = (digits - lead + below).clamp(0, digits + 2);
  var text = scaled.toStringAsFixed(decimals);
  if (text.contains('.')) {
    text = text
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
  }
  if (text == '-0') text = '0';
  return '${_decimal(text)} ${scale.prefix}$unit';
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
  final mag = value.abs();
  if (prefix && mag >= 1e-12 * (1 - 5e-13)) {
    final (_, p) = _prefixes.firstWhere(
      (q) => mag >= q.$1 * (1 - 5e-13),
      orElse: () => _prefixes.last,
    );
    if (p.isNotEmpty) {
      // Move the decimal point of the shortest round-trip digits of [value]: no arithmetic,
      // so the text holds exactly the decimal that [_parse] reads back to [value].
      final shift = _prefixExponent[p]!;
      final scaled = _shiftDecimal(value, -shift);
      final candidate = '$scaled$p';
      if (scaled.length <= 12 && _parse(candidate, comma: false) == value) {
        return candidate;
      }
    }
  }
  return _plain(value);
}

/// Plain decimal text (no exponent) of [v] times 10^[shift], built from the shortest
/// round-trip digits of [v] by moving the decimal point, e.g. `_shiftDecimal(5e-6, 6)` gives
/// `5`, `_shiftDecimal(4.7e-6, 6)` gives `4.7`.
String _shiftDecimal(double v, int shift) {
  final negative = v < 0;
  var s = v.abs().toString();
  var exponent = 0;
  final e = s.indexOf('e');
  if (e >= 0) {
    exponent = int.parse(s.substring(e + 1));
    s = s.substring(0, e);
  }
  final dot = s.indexOf('.');
  final intPart = dot < 0 ? s : s.substring(0, dot);
  final fracPart = dot < 0 ? '' : s.substring(dot + 1);
  // value = 0.<digits> without the point, times 10^pointPos.
  var digits = intPart + fracPart;
  var pointPos = intPart.length + exponent + shift;
  final lead = digits.length - digits.replaceFirst(RegExp('^0+'), '').length;
  digits = digits.substring(lead);
  pointPos -= lead;
  digits = digits.replaceFirst(RegExp(r'0+$'), '');
  if (digits.isEmpty) return '0';
  String text;
  if (pointPos <= 0) {
    text = '0.${'0' * -pointPos}$digits';
  } else if (pointPos >= digits.length) {
    text = digits + '0' * (pointPos - digits.length);
  } else {
    text = '${digits.substring(0, pointPos)}.${digits.substring(pointPos)}';
  }
  return negative ? '-$text' : text;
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

/// `true` if values in [unit] take an SI prefix in display and input: not for °C and °, for
/// dimensionless values (empty unit) or reciprocal units such as `1/K`.
bool unitTakesPrefix(String unit) =>
    unit.isNotEmpty && unit != '°C' && unit != '°' && !unit.startsWith('1/');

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

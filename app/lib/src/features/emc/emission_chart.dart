// Chart of the EMC view: levels in dBµV over a logarithmic frequency axis with limit lines and
// measured curves. It is the plot of the app ([LinePlot]) over x = log10(f / Hz); the levels come
// from Rust unchanged.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../rust/emc.dart';
import '../../units.dart';
import '../../widgets/line_plot.dart';

double _log(double f) => math.log(f) / math.ln10;
double _exp(double x) => math.pow(10, x).toDouble();

/// Levels below this are drawn on the lower edge: no receiver shows them, and the gaps between
/// the harmonics would squeeze the rest of the chart.
const lowestLevel = 0.0;

/// Frequency range in Hz that the chart shows at least: the one of the built-in limits.
const (double, double) emissionRange = (150e3, 30e6);

/// `62.3 dBµV`.
String formatLevel(double level, {int decimals = 1}) =>
    '${formatFixedDecimals(level, decimals)} dBµV';

/// Grid lines at 1, 2 and 5 of every decade, at the decades alone where space is short, and in
/// even steps of the frequency in a small section. `lo`, `hi` and the result are log10(f / Hz).
List<double> logTicks(double lo, double hi, int target) {
  if (!(hi > lo)) return const [];
  if (hi - lo < 0.7) {
    return [
      for (final f in niceTicks(_exp(lo), _exp(hi), target))
        if (f > 0) _log(f),
    ];
  }
  for (final steps in const [
    [1, 2, 5],
    [1, 3],
    [1],
  ]) {
    final t = [
      for (var k = lo.floor(); k <= hi.ceil(); k++)
        for (final m in steps)
          if (k + _log(m.toDouble()) case final x when x >= lo && x <= hi) x,
    ];
    if (t.length <= target + 1 || steps.length == 1) return t;
  }
  return const [];
}

/// The samples of a calculated or measured curve.
PlotDecimator levelSamples(List<double> f, List<double> level) {
  final x = Float64List.fromList([for (final v in f) _log(v)]);
  final y = Float64List.fromList([
    for (final v in level) v.isFinite ? math.max(v, lowestLevel) : lowestLevel,
  ]);
  return (lo, hi, _) => samplesInRange(x, y, lo, hi);
}

/// The samples of any curve over the frequency [f] in Hz.
PlotDecimator curveSamples(List<double> f, List<double> values) {
  final x = Float64List.fromList([for (final v in f) _log(v)]);
  final y = Float64List.fromList(values);
  return (lo, hi, _) => samplesInRange(x, y, lo, hi);
}

/// The samples of a limit: straight lines over log f, cut to the view, with points in between so
/// that the cursor reads the limit at its place.
PlotDecimator limitSamples(EmissionCurveDto limit) => (lo, hi, _) {
  final x = <double>[], y = <double>[];
  for (var i = 0; i + 1 < limit.f.length; i++) {
    final a = _log(limit.f[i]), b = _log(limit.f[i + 1]);
    final from = math.max(a, lo), to = math.min(b, hi);
    if (from > to) continue;
    final n = a == b ? 1 : math.max(1, ((to - from) / (hi - lo) * 200).ceil());
    for (var k = 0; k <= n; k++) {
      final at = from + (to - from) * k / n;
      final t = a == b ? k / n : (at - a) / (b - a);
      x.add(at);
      y.add(limit.level[i] + (limit.level[i + 1] - limit.level[i]) * t);
    }
  }
  return (
    x: Float64List.fromList(x),
    y: Float64List.fromList(y),
    yMin: y.isEmpty ? double.nan : y.reduce(math.min),
    yMax: y.isEmpty ? double.nan : y.reduce(math.max),
  );
};

/// Name of the limit [id]: the built-in ones ("…, group 1, class A") in the language of the app, an
/// own one as the user wrote it.
String limitName(String id, String name) => id.startsWith('own-') || !isGerman
    ? name
    : name
          .replaceFirst(
            'UN Regulation No. 10, electronic sub-assembly',
            'UN-Regelung Nr. 10, elektrische Unterbaugruppe',
          )
          .replaceFirst(', group ', ', Gruppe ')
          .replaceFirst(', class ', ', Klasse ');

/// Name of a measured curve in the legend; a column without a title is `column 2` in Rust.
String measuredName(AppLocalizations l, String name) =>
    l.emcMeasuredCurve(switch (RegExp(r'^column (\d+)$').firstMatch(name)) {
      final m? => l.emcMeasuredColumn(m.group(1)!),
      null => name,
    });

String traceName(AppLocalizations l, EmissionTrace t) => switch (t) {
  EmissionTrace.line1 => l.emcTraceLine1,
  EmissionTrace.line2 => l.emcTraceLine2,
  EmissionTrace.common => l.emcTraceCommon,
  EmissionTrace.differential => l.emcTraceDifferential,
};

/// Colour of a calculated curve out of [palette] ([plotColorsOf]); the measured ones and the limits
/// have others.
Color traceColor(List<Color> palette, EmissionTrace t) => switch (t) {
  EmissionTrace.line1 => palette[0],
  EmissionTrace.line2 => palette[5],
  EmissionTrace.common => palette[2],
  EmissionTrace.differential => palette[3],
};

/// Detector of the measuring receiver. They differ only for low repetition frequencies
/// ([EmissionResultDto.quasiPeak]).
enum EmissionDetector { peak, quasiPeak, average }

/// Levels of [r] in dBµV for [t], read with [detector].
Float64List traceLevels(
  EmissionResultDto r,
  EmissionTrace t, [
  EmissionDetector detector = EmissionDetector.peak,
]) {
  final reading = switch (detector) {
    EmissionDetector.peak => null,
    EmissionDetector.quasiPeak => r.quasiPeak,
    EmissionDetector.average => r.average,
  };
  return switch (t) {
    EmissionTrace.line1 => reading?.line1 ?? r.line1,
    EmissionTrace.line2 => reading?.line2 ?? r.line2,
    EmissionTrace.common => reading?.common ?? r.common,
    EmissionTrace.differential => reading?.differential ?? r.differential,
  };
}

/// Curves over a logarithmic frequency axis from the first to the last of [f] (Hz); with [yLog] the
/// values, all above 0, have a logarithmic axis too.
LinePlot logFrequencyPlot({
  Key? key,
  required List<double> f,
  required List<(String name, Color color, List<double> y)> curves,
  required String Function(double) yFormat,
  bool yLog = false,
}) => LinePlot(
  key: key,
  series: [
    for (final (name, color, y) in curves)
      PlotSeries(
        label: name,
        color: color,
        decimate: curveSamples(f, yLog ? [for (final v in y) _log(v)] : y),
      ),
  ],
  xStart: _log(f.first),
  xEnd: _log(f.last),
  xFormat: (x) => formatSi(_exp(x), 'Hz', digits: 3),
  yFormat: yLog ? (y) => yFormat(_exp(y)) : yFormat,
  xTicks: logTicks,
  showStatus: false,
  autofocus: false,
);

const _limitColors = [4, 1, 7, 9];
const _measuredColors = [10, 6, 11, 8];

class EmissionChart extends StatelessWidget {
  const EmissionChart({
    super.key,
    this.result,
    this.before,
    this.traces = const {},
    this.detector = EmissionDetector.peak,
    this.limits = const [],
    this.measured = const [],
  });

  final EmissionResultDto? result;

  /// A calculation to compare with: the circuit without its filter.
  final EmissionResultDto? before;
  final Set<EmissionTrace> traces;
  final EmissionDetector detector;
  final List<EmissionLimitDto> limits;
  final List<EmissionCurveDto> measured;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final r = result;
    final b = before;
    final ends = [
      emissionRange.$1,
      emissionRange.$2,
      for (final f in [b?.f, r?.f, ...measured.map((m) => m.f)])
        if (f != null && f.isNotEmpty) ...[f.first, f.last],
    ];
    final palette = plotColorsOf(Theme.of(context));
    Color color(List<int> of, int k) => palette[of[k % of.length]];
    final lines = [
      for (final x in limits) ...[
        if (x.quasiPeak case final c?)
          (l.emcLimitQuasiPeak(limitName(x.id, x.name)), c),
        if (x.average case final c?)
          (l.emcLimitAverage(limitName(x.id, x.name)), c),
      ],
    ];
    return LinePlot(
      key: const Key('emc.chart'),
      series: [
        if (b != null)
          for (final t in EmissionTrace.values)
            if (traces.contains(t))
              PlotSeries(
                label: l.emcBeforeCurve(traceName(l, t)),
                color: traceColor(palette, t).withValues(alpha: 0.35),
                decimate: levelSamples(b.f, traceLevels(b, t, detector)),
              ),
        if (r != null)
          for (final t in EmissionTrace.values)
            if (traces.contains(t))
              PlotSeries(
                label: traceName(l, t),
                color: traceColor(palette, t),
                decimate: levelSamples(r.f, traceLevels(r, t, detector)),
              ),
        for (final (k, m) in measured.indexed)
          PlotSeries(
            label: measuredName(l, m.name),
            color: color(_measuredColors, k),
            decimate: levelSamples(m.f, m.level),
          ),
        for (final (k, (name, c)) in lines.indexed)
          PlotSeries(
            label: name,
            color: color(_limitColors, k),
            dashed: true,
            decimate: limitSamples(c),
          ),
      ],
      xStart: _log(ends.reduce(math.min)),
      xEnd: _log(ends.reduce(math.max)),
      xFormat: (x) => formatSi(_exp(x), 'Hz', digits: 3),
      yFormat: (y) => y <= lowestLevel
          ? '≤ ${formatLevel(lowestLevel, decimals: 0)}'
          : formatLevel(y),
      xTicks: logTicks,
      showStatus: false,
      autofocus: false,
    );
  }
}

/// Text of a note of the calculation in the language of [l].
String emissionNoteText(AppLocalizations l, EmissionNoteDto n) {
  final parts = n.parts.join(', ');
  final value = n.value ?? 0;
  return switch (n.kind) {
    'ideal_edges' => l.emcNoteIdealEdges,
    'no_case_capacitance' => l.emcNoteNoCase,
    'no_winding_capacitance' => l.emcNoteNoWinding(parts),
    'no_interwinding_capacitance' => l.emcNoteNoInterwinding(parts),
    'constant_permeability' => l.emcNoteConstantPermeability(parts),
    'permeability_range' => l.emcNotePermeabilityRange(parts),
    'permeability_fit' => l.emcNotePermeabilityFit(
      parts,
      '${formatFixedDecimals(100 * value, 0)} %',
    ),
    'saturation_unknown' => l.emcNoteSaturationUnknown(parts),
    'near_saturation' => l.emcNoteNearSaturation(
      parts,
      formatSi(value, 'T', digits: 3),
      formatSi(n.limit ?? 0, 'T', digits: 3),
    ),
    'saturation' => l.emcNoteSaturation(
      parts,
      formatSi(value, 'T', digits: 3),
      formatSi(n.limit ?? 0, 'T', digits: 3),
    ),
    'temperature_not_settled' => l.emcNoteTemperature(
      formatFixedDecimals(value, 1),
    ),
    'no_series_inductance' => l.emcNoteNoEsl(parts),
    'series_inductance_ignored' => l.emcNoteEslIgnored(parts),
    'no_loop_inductance' => l.emcNoteNoLoop,
    'ideal_diodes' => l.emcNoteIdealDiodes(parts),
    'other_network' => l.emcNoteOtherNetwork(
      limitName('', parts),
      formatSi(value, 'H', digits: 3),
    ),
    'not_settled' => l.emcNoteNotSettled(formatFixedDecimals(value, 1)),
    'controller_ignored' => l.emcNoteController,
    'linearized_parts' => l.emcNoteLinearized(parts),
    _ => n.text,
  };
}

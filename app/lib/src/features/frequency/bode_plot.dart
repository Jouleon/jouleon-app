// The two charts of the Bode view: magnitude and phase over a logarithmic frequency axis.
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../rust/frequency.dart';
import '../../units.dart';
import '../../widgets/line_plot.dart';
import '../emc/emission_chart.dart' show curveSamples, logTicks;

double _log(double x) => math.log(x) / math.ln10;
double _exp(double x) => math.pow(10, x).toDouble();

String formatDecibel(double v) => '${formatFixedDecimals(v, 1)} dB';
String formatDegrees(double v) => '${formatFixedDecimals(v, 1)}°';

/// Magnitude and phase of [run]. An impedance is drawn in Ω over a logarithmic axis, every other
/// quantity in dB; the lines at 0 dB and −180° belong to a loop gain.
class BodePlot extends StatelessWidget {
  const BodePlot({super.key, required this.run, this.height = 260});

  final FrequencyRunDto run;

  /// Height of each chart in logical pixels.
  final double height;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final style = theme.textTheme.labelLarge;
    final palette = plotColorsOf(theme);
    final ohm = run.curves.every((c) => c.unit == 'Ω');
    final loop = run.margins != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l.frequencyMagnitude, style: style),
        SizedBox(
          height: height,
          child: _plot(
            palette: palette,
            key: const Key('frequency.magnitude'),
            values: (c) => ohm ? [for (final v in c.db) v / 20] : c.db.toList(),
            format: ohm
                ? (y) => formatSi(_exp(y), 'Ω', digits: 3)
                : formatDecibel,
            reference: loop ? 0 : null,
            yTicks: ohm ? logTicks : null,
          ),
        ),
        const SizedBox(height: 8),
        Text(l.frequencyPhase, style: style),
        SizedBox(
          height: height,
          child: _plot(
            palette: palette,
            key: const Key('frequency.phase'),
            values: (c) => c.phase.toList(),
            format: formatDegrees,
            reference: loop ? -180 : null,
          ),
        ),
      ],
    );
  }

  LinePlot _plot({
    required Key key,
    required List<Color> palette,
    required List<double> Function(FrequencyCurveDto) values,
    required String Function(double) format,
    double? reference,
    PlotTicks? yTicks,
  }) => LinePlot(
    key: key,
    series: [
      for (final (k, c) in run.curves.indexed)
        PlotSeries(
          label: curveLabel(c),
          color: palette[k % palette.length],
          // A magnitude of 0 has no place on this axis: a gap.
          decimate: curveSamples(run.f, [
            for (final v in values(c)) v.isFinite ? v : double.nan,
          ]),
        ),
      if (reference != null)
        PlotSeries(
          label: format(reference),
          color: palette[10],
          dashed: true,
          decimate: curveSamples(
            [run.f.first, run.f.last],
            [reference, reference],
          ),
        ),
    ],
    xStart: _log(run.f.first),
    xEnd: _log(run.f.last),
    xFormat: (x) => formatSi(_exp(x), 'Hz', digits: 3),
    yFormat: format,
    xTicks: logTicks,
    showStatus: false,
    autofocus: false,
  );
}

/// `v(out)`, with the unit that 0 dB stands for if there is one: `i(L1) (0 dB = 1 A)`.
String curveLabel(FrequencyCurveDto c) => switch (c.unit) {
  '1' || '' || 'Ω' => c.name,
  final u => '${c.name} (0 dB = 1 $u)',
};

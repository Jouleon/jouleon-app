// The view "Spectrum" of the plot screen: harmonics and distortion of the shown signals. The numbers,
// the levels in dB included, come from Rust (`plot_spectrum`); no physics here.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../rust/spectrum.dart';
import '../../units.dart';
import '../../widgets/line_plot.dart';
import 'plot_export.dart' show csvCell;
import 'plot_format.dart';

/// Spectrum of one shown signal, or why there is none.
typedef SignalSpectrum = ({
  String label,
  String unit,
  Color color,
  SpectrumDto? spectrum,
  String? error,
});

/// Largest number of orders that the input takes.
const maxSpectrumOrders = 2000;

/// How far below the highest line of a chart a level is still shown, in dB.
const _levelRange = 120.0;

/// CSV text of [spectra]: comment lines with the definitions and the distortion, then one line per
/// order with value and level of every signal.
String spectrumCsv(List<SignalSpectrum> spectra) {
  final all = [
    for (final s in spectra)
      if (s.spectrum case final r?) (s, r),
  ];
  final out = StringBuffer('# Jouleon spectrum export\n');
  if (all.isEmpty) return out.toString();
  final f = all.first.$2;
  String n(double? v) => v == null ? '' : formatCsvNumber(v);
  String unit(SignalSpectrum s, [String prefix = '']) =>
      '$prefix${plotAxisUnit(s.unit)}'.trim();
  out
    ..writeln(
      '# fundamental ${n(f.f1)} Hz, ${f.periods} periods from ${n(f.start)} s to ${n(f.end)} s',
    )
    ..writeln(
      '# RMS values; THD_F = harmonics / fundamental, THD_R = harmonics / RMS of the whole signal, mean included',
    );
  for (final (s, r) in all) {
    out.writeln(
      '# ${s.label}: mean ${n(r.mean)}, rms ${n(r.rms)} ${unit(s)}, '
      'THD_F ${n(r.thdF)}, THD_R ${n(r.thdR)}',
    );
  }
  out.writeln(
    [
      'order',
      'f (Hz)',
      for (final (s, _) in all) ...[
        csvCell('${s.label} (${unit(s)})'),
        csvCell('${s.label} (${unit(s, 'dB')})'),
      ],
    ].join(','),
  );
  for (var k = 0; k < f.f.length; k++) {
    out.writeln(
      [
        '${k + 1}',
        n(f.f[k]),
        for (final (_, r) in all) ...[n(r.values[k]), n(r.levels[k])],
      ].join(','),
    );
  }
  return out.toString();
}

class SpectrumView extends StatelessWidget {
  const SpectrumView({
    super.key,
    required this.spectra,
    required this.decibel,
    required this.exportKey,
  });

  final List<SignalSpectrum> spectra;

  /// Levels in dB instead of a linear axis.
  final bool decibel;

  /// The part that is exported as an image.
  final GlobalKey exportKey;

  Widget _chart(String unit, List<SignalSpectrum> of) {
    final shown = [
      for (final s in of)
        if (s.spectrum case final r?) (s, r),
    ];
    if (shown.isEmpty) return const SizedBox.shrink();
    final f1 = shown.first.$2.f1;
    final last = shown.first.$2.f.length;
    // The lines of several signals stand side by side.
    final gap = math.min(0.12, 0.6 / shown.length);
    final highest = [
      for (final (_, r) in shown)
        for (final v in r.levels)
          if (v.isFinite) v,
    ].fold(double.negativeInfinity, math.max);
    final floor = highest.isFinite ? highest - _levelRange : -_levelRange;
    PlotDecimator samples(SpectrumDto r, int k) {
      final offset = (k - (shown.length - 1) / 2) * gap * f1;
      final x = Float64List.fromList([for (final f in r.f) f + offset]);
      final y = decibel
          ? Float64List.fromList([
              for (final v in r.levels) v.isFinite ? math.max(v, floor) : floor,
            ])
          : r.values;
      return (lo, hi, _) {
        final s = samplesInRange(x, y, lo, hi);
        final base = decibel ? floor : 0.0;
        // The foot of the lines belongs to the chart.
        return (
          x: s.x,
          y: s.y,
          yMin: base,
          yMax: s.yMax.isFinite ? math.max(s.yMax, base) : base,
        );
      };
    }

    int order(double x) => (x / f1).round();
    final axis = plotAxisUnit(unit);
    return LinePlot(
      key: Key('plot.spectrum.$unit'),
      series: [
        for (final (k, (s, r)) in shown.indexed)
          PlotSeries(
            label: s.label,
            color: s.color,
            stemsFrom: decibel ? floor : 0,
            decimate: samples(r, k),
          ),
      ],
      xStart: 0,
      xEnd: (last + 1) * f1,
      xFormat: (x) => formatSi(order(x) * f1, 'Hz'),
      yFormat: decibel
          ? (y) => '${formatFixedDecimals(y, 1)} dB$axis'
          : (y) => plotValue(y, unit),
      // Grid lines at orders only.
      xTicks: (lo, hi, target) {
        var step = 1;
        while ((hi - lo) / f1 / step > target + 1) {
          // 1, 2, 5, 10, 20, …
          step = '$step'.startsWith('2') ? step ~/ 2 * 5 : step * 2;
        }
        return [
          for (var h = (lo / f1 / step).ceil() * step; h * f1 <= hi; h += step)
            h * f1,
        ];
      },
      showStatus: false,
      autofocus: false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final units = <String>{for (final s in spectra) s.unit};
    final first = spectra.map((s) => s.spectrum).nonNulls.firstOrNull;
    final errors = {for (final s in spectra) ?s.error};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final e in errors)
          Text(
            e,
            key: const Key('plot.spectrum.error'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
        Expanded(
          child: RepaintBoundary(
            key: exportKey,
            child: ColoredBox(
              color: theme.colorScheme.surface,
              child: Column(
                children: [
                  for (final u in units)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: _chart(u, [
                          for (final s in spectra)
                            if (s.unit == u) s,
                        ]),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        if (first != null)
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 200),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l.plotSpectrumWindow(
                      formatSi(first.f1, 'Hz'),
                      first.periods,
                      formatSi(first.start, 's'),
                      formatSi(first.end, 's'),
                    ),
                    key: const Key('plot.spectrum.window'),
                    style: theme.textTheme.bodySmall,
                  ),
                  plotTable(
                    context,
                    key: const Key('plot.spectrum.table'),
                    heads: [
                      l.plotColSignal,
                      l.plotColMean,
                      l.plotColRms,
                      l.plotColFundamental,
                      'THD_F',
                      'THD_R',
                    ],
                    rows: [
                      for (final s in spectra)
                        if (s.spectrum case final r?)
                          [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 10,
                                  height: 10,
                                  color: s.color,
                                ),
                                const SizedBox(width: 6),
                                Text(s.label),
                              ],
                            ),
                            Text(plotValue(r.mean, s.unit)),
                            Text(plotValue(r.rms, s.unit)),
                            Text(plotValue(r.values.firstOrNull, s.unit)),
                            Text(
                              plotPercent(r.thdF),
                              key: Key('plot.spectrum.${s.label}.thdF'),
                            ),
                            Text(plotPercent(r.thdR)),
                          ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(l.plotThdDefinition, style: theme.textTheme.bodySmall),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

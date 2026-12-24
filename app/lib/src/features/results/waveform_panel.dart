// One-period waveforms of a switching / shooting run: signal picker plus the shared
// [LinePlot]. The samples are decimated in Rust per view (`PeriodicWaveforms.decimate`);
// Dart only maps them to the plot. No physics here.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../rust/api.dart';
import '../../widgets/line_plot.dart';
import '../switching/pick_edge.dart';
import 'results_providers.dart';
import '../../../l10n/l10n.dart';

/// Maps decimated Rust samples onto the plot's sample record (no copy, no change).
PlotSamples plotSamplesOf(DecimatedSeries d) =>
    (x: d.x, y: d.y, yMin: d.yMin, yMax: d.yMax);

/// One plot series per signal index in [selected] (in that order), each decimated from
/// [source].
List<PlotSeries> waveformSeries(WaveformSource source, List<int> selected) => [
  for (final i in selected)
    PlotSeries(
      label: source.signals[i].name,
      decimate: (xMin, xMax, width) =>
          plotSamplesOf(source.decimate(i, xMin, xMax, width)),
    ),
];

/// Signal shown first: the inductor current `I(L)` if the circuit has one, else signal 0.
int defaultSignal(List<SignalInfo> signals) {
  final k = signals.indexWhere((s) => s.name == 'I(L)');
  return k < 0 ? 0 : k;
}

/// Signal chips and the plot of the selected signals. Signals of one unit are shown together;
/// picking a signal of another unit starts a new selection.
class WaveformPanel extends ConsumerStatefulWidget {
  const WaveformPanel({super.key, required this.source, this.initialSelection});

  final WaveformSource source;

  /// Signals shown first (indices of [WaveformSource.signals], one unit); `null` for
  /// [defaultSignal].
  final List<int>? initialSelection;

  @override
  ConsumerState<WaveformPanel> createState() => _WaveformPanelState();
}

class _WaveformPanelState extends ConsumerState<WaveformPanel> {
  /// A tap on the plot opens the closest switching edge.
  bool _pickEdge = false;

  late List<int> _selected = widget.source.signals.isEmpty
      ? []
      : widget.initialSelection ?? [defaultSignal(widget.source.signals)];

  void _toggle(int i) {
    final signals = widget.source.signals;
    setState(() {
      if (_selected.contains(i)) {
        if (_selected.length > 1) _selected = [..._selected]..remove(i);
      } else if (_selected.isNotEmpty &&
          signals[_selected.first].unit != signals[i].unit) {
        _selected = [i];
      } else {
        _selected = [..._selected, i];
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final src = widget.source;
    final signals = src.signals;
    final edges = edgesOf(src);
    if (signals.isEmpty) return Text(context.l10n.resultsWaveformNoSignals);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          key: const Key('waveform.picker'),
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final (i, s) in signals.indexed)
              FilterChip(
                key: Key('waveform.signal.${s.name}'),
                label: Text(s.name),
                selected: _selected.contains(i),
                onSelected: (_) => _toggle(i),
              ),
            if (edges != null)
              PickEdgeChip(
                selected: _pickEdge,
                onSelected: (v) => setState(() => _pickEdge = v),
              ),
          ],
        ),
        if (edges != null && _pickEdge)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              context.l10n.plotHintEdge,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        const SizedBox(height: 8),
        SizedBox(
          height: 320,
          child: LinePlot(
            key: const Key('waveform.plot'),
            series: waveformSeries(src, _selected),
            xStart: 0,
            xEnd: src.period,
            xUnit: 's',
            yUnit: signals[_selected.first].unit,
            sampleCount: src.sampleCount,
            autofocus: false,
            onTap: edges != null && _pickEdge
                ? (x, _, {required secondary}) =>
                      lookAtEdge(context, ref, edges, x)
                : null,
          ),
        ),
      ],
    );
  }
}

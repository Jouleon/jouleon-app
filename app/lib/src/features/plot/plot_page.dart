import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../rust/api.dart';
import '../../widgets/line_plot.dart';

/// Number of samples of the demo waveform (acceptance criterion of P0-APP-02).
const demoSampleCount = 100000;

/// Synthetic demo waveform held in Rust (x in s, y in V); see `Waveform.demo` in jouleon-ffi.
final demoWaveformProvider = Provider<Waveform>((ref) {
  final w = Waveform.demo(n: demoSampleCount);
  ref.onDispose(w.dispose);
  return w;
});

/// Phase 0 plot prototype: 100 000 samples, decimated in Rust per view.
class PlotPage extends ConsumerWidget {
  const PlotPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final w = ref.watch(demoWaveformProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Plot-Prototyp · Demo-Signal')),
      body: Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(left: 72, bottom: 8),
              child: Text(
                'Ziehen: verschieben · Mausrad: zoomen · Doppelklick oder 0: alles zeigen',
              ),
            ),
            Expanded(
              child: LinePlot(
                key: const Key('plot.demo'),
                xStart: w.xStart,
                xEnd: w.xEnd,
                xUnit: 's',
                yUnit: 'V',
                sampleCount: w.len,
                decimate: (xMin, xMax, width) {
                  final d = w.decimate(xMin: xMin, xMax: xMax, width: width);
                  return (x: d.x, y: d.y, yMin: d.yMin, yMax: d.yMax);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// Data of the plot screen: a set of sampled signals on one time base, held in Rust. Every
// number (decimation, cursor values, statistics, computed signals) comes from jouleon-ffi; Dart
// only forwards the calls. No physics here.
import '../../rust/api.dart';

/// Signals of one run as the plot screen sees them. Implemented by the Rust-backed waveform
/// sources of the results, the schematic editor, the 2D field transient and the demo.
abstract interface class PlotDataSource {
  /// First and last x (s).
  double get xStart;
  double get xEnd;

  /// Number of time points per signal.
  int get sampleCount;

  /// The signals; their index is the one the other calls take.
  List<SignalInfo> get signals;

  /// Samples of signal [index] for `[xMin, xMax]` (s) at [width] pixel columns.
  DecimatedSeries decimate(int index, double xMin, double xMax, int width);

  /// Values of signal [index] at the cursors and statistics over the cursors or the view
  /// (`SignalReadout` of jouleon-ffi).
  SignalReadout readout(
    int index,
    double? xA,
    double? xB,
    double xMin,
    double xMax,
  );

  /// Every sample of signal [index] in `[xMin, xMax]` (s), for export.
  DecimatedSeries samplesIn(int index, double xMin, double xMax);

  /// Signal computed from [expr] over [signals] (e.g. `V(out) - V(out_n)`); throws the Rust
  /// error text for an invalid expression.
  ComputedSignal computeSignal(String expr);
}

/// The synthetic demo waveform (`Waveform.demo`), one signal `V(demo)` in V.
class DemoPlotSource implements PlotDataSource {
  DemoPlotSource(this._w);

  final Waveform _w;

  static const _name = 'V(demo)';

  @override
  double get xStart => _w.xStart;

  @override
  double get xEnd => _w.xEnd;

  @override
  int get sampleCount => _w.len;

  @override
  List<SignalInfo> get signals => const [
    SignalInfo(name: _name, unit: 'V', kind: SignalKind.nodeVoltage),
  ];

  @override
  DecimatedSeries decimate(int index, double xMin, double xMax, int width) =>
      _w.decimate(xMin: xMin, xMax: xMax, width: width);

  @override
  SignalReadout readout(
    int index,
    double? xA,
    double? xB,
    double xMin,
    double xMax,
  ) => _w.readout(xA: xA, xB: xB, xMin: xMin, xMax: xMax);

  @override
  DecimatedSeries samplesIn(int index, double xMin, double xMax) =>
      _w.samplesIn(xMin: xMin, xMax: xMax);

  @override
  ComputedSignal computeSignal(String expr) =>
      _w.computeSignal(expr: expr, name: _name, unit: 'V');
}

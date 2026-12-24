// Runs whose switching edges can be looked at closer.
import '../../rust/api.dart';
import '../../rust/detail.dart';

/// Signals of a run with ideal switches, held in Rust with its circuit.
abstract interface class SwitchingEdgeSource {
  /// End of the run in s.
  double get xEnd;

  /// The edge closest to [t] (s); `null` if the run has no edge of a MOSFET.
  SwitchEdgeDto? edgeNear(double t);

  /// Edge [index] of the run; `null` if there is none.
  SwitchEdgeDto? edgeAt(int index);

  /// Calculates the window around an edge with real devices.
  Future<EdgeDetailDto> lookCloser(
    EdgeDetailSettingsDto settings,
    RunControl control,
  );
}

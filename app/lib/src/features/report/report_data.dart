// Input of the PDF report: everything the report shows, as Rust returned it.
import '../../rust/api.dart';
import '../results/results_format.dart';

/// Marker text for generic example parts (AGENTS.md rule 9: their values are not from a real
/// datasheet).
const examplePartMarker = 'Beispielteil – kein echtes Datenblatt';

/// Whether [libraryId] names a generic example part (`example-*`) of the built-in library.
bool isExamplePart(String libraryId) => libraryId.startsWith('example-');

/// A finished sweep for the report: the swept parameter and the points from `project_sweep`.
class ReportSweep {
  const ReportSweep({required this.param, required this.points});

  /// Swept parameter (label, SI unit, value format).
  final SweepParamInfo param;

  /// Points as Rust returned them, ascending in [SweepPoint.value]; a failed point has no
  /// balance.
  final List<SweepPoint> points;
}

/// Everything one report shows. No value here is computed in Dart.
class ReportData {
  const ReportData({
    required this.project,
    required this.balance,
    required this.version,
    required this.date,
    required this.components,
    this.sweep,
  });

  /// Project with its inputs (SI units, temperatures in °C).
  final ProjectDto project;

  /// Loss balance of [project] at its operating point (`project_evaluate`).
  final LossBalance balance;

  /// Jouleon version (`coreVersion()`).
  final String version;

  /// Creation time of the report (local time).
  final DateTime date;

  /// Components of the built-in library (`listComponents()`), for the parts table.
  final List<ComponentInfo> components;

  /// Last sweep of [project], or null if none was run.
  final ReportSweep? sweep;
}

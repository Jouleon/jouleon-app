// Input of the PDF report: everything the report shows, as Rust returned it.
import '../../rust/api.dart';
import '../../rust/schematic.dart';
import '../results/results_format.dart';
import '../../../l10n/l10n.dart';

/// Marker text (in the current language) for generic example parts (AGENTS.md rule 9: their values are not from a real
/// datasheet).
String get examplePartMarker => currentL10n.reportExamplePartMarker;

/// Whether [libraryId] names a generic example part (`example-*`) of the built-in library.
bool isExamplePart(String libraryId) => libraryId.startsWith('example-');

/// A prefix that the source text brings itself (`Rev 23/Aug`, `Revision 2.1`); the report puts
/// its own in front. Only before white space or a digit, so `Review copy` stays whole.
final _revisionPrefix = RegExp(
  r'^rev(ision)?(\.\s*|:\s*|\s+|(?=\d))(?=\S)',
  caseSensitive: false,
);

/// The same for pages, English and German (`p. 1`, `pp. 5-7`, `page 3`, `S. 4`, `Seite 4`).
final _pagePrefix = RegExp(
  r'^(pp?|pages?|s|seiten?)(\.\s*|\s+|(?=\d))(?=\d)',
  caseSensitive: false,
);

/// Citation of the datasheet a real library part's values come from (AGENTS.md rule 9), e.g.
/// `Datenblatt: Infineon, IKW40N120H3, Rev. 2.2, S. 5–7, https://…`.
String datasheetCitation(DatasheetSourceDto d) =>
    currentL10n.reportDatasheetCitation(
      [
        '${d.manufacturer}, ${d.title}',
        if (d.documentNumber case final n?) n,
        currentL10n.reportDatasheetRevision(
          d.revision.trim().replaceFirst(_revisionPrefix, ''),
        ),
        currentL10n.reportDatasheetPage(
          d.page.trim().replaceFirst(_pagePrefix, ''),
        ),
        if (d.url case final u?) u,
      ].join(', '),
    );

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
    this.mode = SimulationModeDto.analytic,
    this.sweep,
  });

  /// Project with its inputs (SI units, temperatures in °C).
  final ProjectDto project;

  /// Loss balance of [project] at its operating point, calculated in [mode].
  final LossBalance balance;

  /// Simulation mode that [balance] comes from.
  final SimulationModeDto mode;

  /// Jouleon version (`coreVersion()`).
  final String version;

  /// Creation time of the report (local time).
  final DateTime date;

  /// Components of the built-in library (`listComponents()`), for the parts table.
  final List<ComponentInfo> components;

  /// Last sweep of [project], or null if none was run.
  final ReportSweep? sweep;
}

/// A finished sweep of an own-circuit project for the report (`project_circuit_sweep`).
class CircuitReportSweep {
  const CircuitReportSweep({
    required this.label,
    required this.unit,
    required this.result,
  });

  /// Display name of the swept parameter, e.g. `RL.r` or `Ambient temperature T_amb`.
  final String label;

  /// SI unit of the parameter (`°C` for temperatures, empty if dimensionless).
  final String unit;

  /// The points as Rust returned them.
  final CircuitSweepRunDto result;
}

/// Everything the report of an own-circuit project (topology `circuit`) shows. No value here
/// is computed in Dart.
class CircuitReportData {
  const CircuitReportData({
    required this.project,
    required this.devices,
    required this.elementPower,
    required this.pSourcesW,
    required this.windowStart,
    required this.windowEnd,
    required this.version,
    required this.date,
    required this.components,
    this.tAmbient,
    this.tSink,
    this.thermalIterations = 0,
    this.sweep,
  });

  /// Project with its schematic, analysis settings, parts and thermal setup.
  final ProjectDto project;

  /// Losses and junction temperature per device with a library part (`project_circuit_simulate`).
  final List<CircuitDeviceDto> devices;

  /// Average power per element over the window, in W.
  final List<SchematicElementPower> elementPower;

  /// Power delivered by the independent sources over the window in W.
  final double pSourcesW;

  /// Averaging window in s.
  final double windowStart;
  final double windowEnd;

  /// Ambient temperature in °C of the thermal coupling; null without coupling.
  final double? tAmbient;

  /// Heat-sink temperature in °C; null without a shared heat sink.
  final double? tSink;

  /// Fixed-point iterations of the electro-thermal coupling, count.
  final int thermalIterations;

  /// Jouleon version (`coreVersion()`).
  final String version;

  /// Creation time of the report (local time).
  final DateTime date;

  /// Built-in library and the project's embedded components, for the parts table.
  final List<ComponentInfo> components;

  /// Last sweep of the project, or null if none was run.
  final CircuitReportSweep? sweep;
}

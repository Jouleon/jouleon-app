// Input of the PDF report: everything the report shows, as Rust returned it.
import '../../rust/api.dart';
import '../../rust/passive_loss.dart';
import '../../rust/schematic.dart';
import '../results/results_format.dart';
import '../../../l10n/l10n.dart';

/// Marker text (in the current language) for generic example parts (AGENTS.md rule 9: their values are not from a real
/// datasheet).
String get examplePartMarker => currentL10n.reportExamplePartMarker;

/// Whether [libraryId] names a generic example part (`example-*`) of the built-in library.
bool isExamplePart(String libraryId) => libraryId.startsWith('example-');

/// A revision that brings its own prefix (`Rev 23/Aug`, `Revision 2.1`): printed as it is, the
/// report adds none. `Review copy` is no such text.
final _ownRevisionPrefix = RegExp(
  r'^rev(ision)?(?![a-z])',
  caseSensitive: false,
);

/// The same for pages and figures, English and German (`p. 1 ratings; p. 3 R_th`, `pp. 5-7`,
/// `S. 4`, `Seite 4`, `Fig. 7`, `Tabelle 2`).
final _ownPagePrefix = RegExp(
  r'^(pp?|pages?|s|seiten?|fig|figures?|abb|abbildung|bild|tab|tables?|tabelle)(\.\s*|\s+|(?=\d))(?=\d)',
  caseSensitive: false,
);

/// Citation of the datasheet a real library part's values come from (AGENTS.md rule 9), e.g.
/// `Datenblatt: Infineon, IKW40N120H3, Rev. 2.2, S. 5–7, https://…`.
String datasheetCitation(DatasheetSourceDto d) =>
    currentL10n.reportDatasheetCitation(
      [
        '${d.manufacturer}, ${d.title}',
        if (d.documentNumber case final n?) n,
        _ownRevisionPrefix.hasMatch(d.revision.trim())
            ? d.revision.trim()
            : currentL10n.reportDatasheetRevision(d.revision.trim()),
        _ownPagePrefix.hasMatch(d.page.trim())
            ? d.page.trim()
            : currentL10n.reportDatasheetPage(d.page.trim()),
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
    this.esr,
    this.cOut,
    this.sweep,
  });

  /// Project with its inputs (SI units, temperatures in °C).
  final ProjectDto project;

  /// Loss balance of [project] at its operating point, calculated in [mode].
  final LossBalance balance;

  /// Simulation mode that [balance] comes from.
  final SimulationModeDto mode;

  /// Series resistance in Ω and capacitance in F of the output capacitor in [balance]
  /// (simulation settings of the file); null: not given.
  final double? esr, cOut;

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
    this.thermalNodes = const [],
    this.thermalIterations = 0,
    this.sweep,
    this.passives = const [],
    this.pPassivesOutsideW = 0,
  });

  /// Losses of the inductors, chokes and capacitors with loss data.
  final List<PassiveLossDto> passives;

  /// Part of these losses in W that [pSourcesW] does not contain.
  final double pPassivesOutsideW;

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

  /// Temperatures of the thermal network drawn in the schematic.
  final List<ThermalNodeDto> thermalNodes;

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

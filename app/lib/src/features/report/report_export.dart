import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../platform_android.dart';
import '../../rust/api.dart';
import '../../save_file.dart';
import '../project/circuit_parts.dart'
    show circuitSweepTargets, sweepTargetLabel;
import '../schematic/schematic_api.dart';
import '../sweep/sweep_model.dart';
import '../schematic/schematic_run.dart' show projectCircuitRunProvider;
import '../results/results_format.dart';
import '../results/results_providers.dart';
import '../results/simulation_run.dart';
import 'report_data.dart';
import 'report_pdf.dart';
import '../../messages.dart';
import '../project/project_controller.dart'
    show projectAsStored, projectProvider;
import '../../../l10n/l10n.dart';

/// Side effects of the report export (bridge, clock, save dialog, file); tests override
/// [reportApiProvider].
class ReportApi {
  const ReportApi();

  /// Jouleon version from Rust (`coreVersion`).
  String version() => coreVersion();

  /// Components of the built-in library (`listComponents`).
  List<ComponentInfo> components() => listComponents();

  /// The components embedded in [project] (`projectComponents`).
  List<ComponentInfo> embedded(ProjectDto project) =>
      projectComponents(project: project);

  /// Current local time, the report date.
  DateTime now() => DateTime.now();

  /// Native save dialog for a PDF; null if cancelled.
  Future<String?> pickSavePath(String suggestedName) async => Platform.isAndroid
      ? AndroidPlatform.createDocument(suggestedName, 'application/pdf')
      : (await getSaveLocation(
          suggestedName: suggestedName,
          acceptedTypeGroups: const [
            XTypeGroup(label: 'PDF', extensions: ['pdf']),
          ],
        ))?.path;

  /// Builds the PDF of [data] (see [buildReportPdf]).
  Future<Uint8List> build(ReportData data) => buildReportPdf(data);

  /// Builds the PDF of an own-circuit project (see [buildCircuitReportPdf]).
  Future<Uint8List> buildCircuit(CircuitReportData data) =>
      buildCircuitReportPdf(data);

  /// Whether there is a file at [path].
  Future<bool> exists(String path) => File(path).exists();

  /// Writes [bytes] to [path].
  Future<void> write(String path, Uint8List bytes) => writeFile(path, bytes);
}

/// The side effects of the report export.
final reportApiProvider = Provider<ReportApi>((ref) => const ReportApi());

/// Whether [a] and [b] are the same inputs apart from the sweep section (the sweep panel edits
/// that section after the calculation; it does not change the balance). Compared as the
/// project file Rust writes (the DTOs compare nested lists by identity).
bool sameInputsButSweep(ProjectDto a, ProjectDto b, SimulationDto simulation) {
  String json(ProjectDto p) => projectFileToJson(
    file: ProjectFileDto(
      project: ProjectDto(
        name: p.name,
        parts: p.parts,
        thermal: p.thermal,
        study: p.study,
        componentsJson: p.componentsJson,
        loadProfile: p.loadProfile,
        optimizer: p.optimizer,
        transformer: p.transformer,
      ),
      simulation: simulation,
    ),
  );
  if (identical(a, b)) return true;
  try {
    return json(a) == json(b);
  } catch (_) {
    return false;
  }
}

/// Collects the report of [project]: its loss balance in the mode of [simulation] (`null`:
/// analytic) and, if the last sweep belongs to these
/// inputs, that sweep. All numbers come from the results providers (Rust).
Future<ReportData> collectReportData(
  WidgetRef ref,
  ProjectDto project, [
  SimulationDto? simulation,
]) async {
  final api = ref.read(reportApiProvider);
  final LossBalance balance;
  if (simulation == null || simulation.mode == SimulationModeDto.analytic) {
    balance = await ref.read(
      lossBalanceProvider(balanceRequest(project, simulation)).future,
    );
  } else {
    // The run that the results show; the report never shows analytic numbers for it.
    final file = ProjectFileDto(project: project, simulation: simulation);
    final run = ref.read(simulationRunProvider(file)).run;
    if (run == null) throw StateError(currentL10n.shellReportEmpty);
    balance = run.balance;
  }
  ReportSweep? sweep;
  final req = ref.read(lastSweepRequestProvider);
  // The sweep section is not an input of the balance: a sweep set up after the calculation
  // still belongs to these inputs. The ESR changes the losses of every point.
  if (req != null &&
      req.esr == simulation?.esr &&
      sameInputsButSweep(
        req.project,
        project,
        ref.read(projectProvider).simulation,
      )) {
    try {
      final points = await ref.read(sweepProvider(req).future);
      final param = sweepParamsFor(project.study.topology)
          .firstWhere((p) => p.param == req.param);
      sweep = ReportSweep(param: param, points: points);
    } catch (_) {
      // A failed sweep is shown on screen; the report is still useful without it.
    }
  }
  return ReportData(
    // As stored: with L given, the ripple is the one Rust computes from L.
    project: projectAsStored(project),
    balance: balance,
    mode: simulation?.mode ?? SimulationModeDto.analytic,
    esr: simulation?.esr,
    cOut: simulation?.cOut,
    version: api.version(),
    date: api.now(),
    components: api.components(),
    sweep: sweep,
  );
}

/// Collects the report of the own-circuit [project] from the last run of its results pane
/// (`projectCircuitRunProvider`) and its last sweep, if that sweep belongs to the project's
/// sweep settings. Throws [StateError] when no finished run is there.
CircuitReportData collectCircuitReportData(WidgetRef ref, ProjectDto project) {
  final api = ref.read(reportApiProvider);
  final st = ref.read(projectCircuitRunProvider);
  final run = st.result;
  if (run == null) {
    throw StateError(currentL10n.reportCircuitNotCalculated);
  }
  final x = st.project;
  CircuitReportSweep? sweep;
  final c = project.study.circuit;
  final r = ref.read(projectSweepRunProvider).result;
  if (c != null &&
      r != null &&
      project.sweep != null &&
      sameAxes(r.sweep, project.sweep!)) {
    if (circuitSweepRunOf(r.out, r.sweep) case final s?) {
      final target = (symbol: s.symbol, parameter: s.parameter);
      var unit = '';
      try {
        unit = circuitSweepTargets(
          ref.read(schematicApiProvider),
          c,
        ).firstWhere((t) => t.$1 == target).$2;
      } catch (_) {
        // Unknown target: the report shows the value without a unit.
      }
      sweep = CircuitReportSweep(
        label: sweepTargetLabel(target),
        unit: unit,
        result: s,
      );
    }
  }
  List<ComponentInfo> embedded;
  try {
    embedded = api.embedded(project);
  } catch (_) {
    embedded = const [];
  }
  return CircuitReportData(
    project: project,
    devices: x?.devices ?? const [],
    elementPower: run.elementPower,
    pSourcesW: x?.pSourcesW ?? 0,
    windowStart: run.windowStart,
    windowEnd: run.windowEnd,
    tAmbient: x?.tAmbient,
    tSink: x?.tSink,
    thermalNodes: x?.thermalNodes ?? const [],
    thermalIterations: x?.thermalIterations ?? 0,
    version: api.version(),
    date: api.now(),
    components: [...api.components(), ...embedded],
    sweep: sweep,
    passives: x?.passives ?? const [],
    pPassivesOutsideW: x?.pPassivesOutsideW ?? 0,
  );
}

/// File name suggested for the report of [projectName], e.g. `Mein Buck – Bericht.pdf` (German) or `Mein Buck – Report.pdf`.
String suggestedReportName(String projectName) {
  final base = projectName.trim().replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
  return currentL10n.reportFileName(base.isEmpty ? 'Jouleon' : base);
}

/// Button "Export report as PDF…": builds the report of [project] and saves it through
/// the native save dialog.
class ReportExportButton extends ConsumerStatefulWidget {
  const ReportExportButton({super.key, required this.project, this.simulation})
    : circuit = false;

  /// The button of an own-circuit project: reports its last run and sweep
  /// ([collectCircuitReportData]).
  const ReportExportButton.circuit({super.key, required this.project})
    : circuit = true,
      simulation = null;

  final ProjectDto project;

  /// Simulation section of the calculated file, `null`: analytic.
  final SimulationDto? simulation;
  final bool circuit;

  @override
  ConsumerState<ReportExportButton> createState() => _ReportExportButtonState();
}

class _ReportExportButtonState extends ConsumerState<ReportExportButton> {
  bool _busy = false;

  Future<void> _export() async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final api = ref.read(reportApiProvider);
    setState(() => _busy = true);
    try {
      final bytes = widget.circuit
          ? await api.buildCircuit(
              collectCircuitReportData(ref, widget.project),
            )
          : await api.build(
              await collectReportData(ref, widget.project, widget.simulation),
            );
      final picked = await api.pickSavePath(
        suggestedReportName(widget.project.name),
      );
      if (picked == null || !mounted) return;
      final path = await withFileExtension(
        context,
        picked,
        'pdf',
        exists: api.exists,
      );
      if (path == null) return;
      await api.write(path, bytes);
      messenger?.showSnackBar(
        SnackBar(
          content: Text(currentL10n.reportExportSaved(displayPath(path))),
        ),
      );
    } catch (e) {
      messenger?.showSnackBar(
        SnackBar(
          content: Text(currentL10n.reportExportFailed(localizedError(e))),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    key: const Key('report.export'),
    onPressed: _busy ? null : _export,
    icon: _busy
        ? const SizedBox.square(
            dimension: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : const Icon(Icons.picture_as_pdf_outlined),
    label: Text(context.l10n.reportExportButton),
  );
}

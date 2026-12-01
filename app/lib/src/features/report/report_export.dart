import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../platform_android.dart';
import '../../rust/api.dart';
import '../results/results_format.dart';
import '../results/results_providers.dart';
import 'report_data.dart';
import 'report_pdf.dart';
import '../../messages.dart';
import '../project/project_controller.dart' show projectAsStored;

/// Side effects of the report export (bridge, clock, save dialog, file); tests override
/// [reportApiProvider].
class ReportApi {
  const ReportApi();

  /// Jouleon version from Rust (`coreVersion`).
  String version() => coreVersion();

  /// Components of the built-in library (`listComponents`).
  List<ComponentInfo> components() => listComponents();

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

  /// Writes [bytes] to [path].
  Future<void> write(String path, Uint8List bytes) => isContentUri(path)
      ? AndroidPlatform.write(path, bytes)
      : File(path).writeAsBytes(bytes, flush: true);
}

/// The side effects of the report export.
final reportApiProvider = Provider<ReportApi>((ref) => const ReportApi());

/// Collects the report of [project]: its loss balance and, if the last sweep belongs to these
/// inputs, that sweep. All numbers come from the results providers (Rust).
Future<ReportData> collectReportData(WidgetRef ref, ProjectDto project) async {
  final api = ref.read(reportApiProvider);
  final balance = await ref.read(lossBalanceProvider(project).future);
  ReportSweep? sweep;
  final req = ref.read(lastSweepRequestProvider);
  if (req != null && req.project == project) {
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
    version: api.version(),
    date: api.now(),
    components: api.components(),
    sweep: sweep,
  );
}

/// File name suggested for the report of [projectName], e.g. `Mein Buck – Bericht.pdf`.
String suggestedReportName(String projectName) {
  final base = projectName.trim().replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
  return '${base.isEmpty ? 'Jouleon' : base} – Bericht.pdf';
}

/// Button "Bericht als PDF exportieren…": builds the report of [project] and saves it through
/// the native save dialog.
class ReportExportButton extends ConsumerStatefulWidget {
  const ReportExportButton({super.key, required this.project});

  final ProjectDto project;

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
      final data = await collectReportData(ref, widget.project);
      final bytes = await api.build(data);
      var path = await api.pickSavePath(
        suggestedReportName(widget.project.name),
      );
      if (path == null) return;
      if (!isContentUri(path) && !path.toLowerCase().endsWith('.pdf')) {
        path = '$path.pdf';
      }
      await api.write(path, bytes);
      messenger?.showSnackBar(
        SnackBar(content: Text('Bericht gespeichert: ${displayPath(path)}')),
      );
    } catch (e) {
      messenger?.showSnackBar(
        SnackBar(content: Text('Bericht nicht exportiert: ${germanError(e)}')),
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
    label: const Text('Bericht als PDF exportieren…'),
  );
}

// Crash report of the previous run (Android) and reporting a problem: sharing the log and
// opening a pre-filled GitHub issue.
//
// A crash that ends the process (native crash in the Rust core, llama.cpp or the engine, an
// ANR, a kill for lack of memory, an uncaught Kotlin exception) never reaches the Dart error
// handlers. CrashReports.kt reads what Android recorded about it on the next start; [checkPreviousExit]
// writes it to the log and shows it. Nothing is sent automatically: the user shares the log
// or opens the issue in the browser and checks it before submitting.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import 'error_log.dart';
import 'platform_android.dart';
import 'web/browser_file.dart' show openInNewTab;

/// Repository that collects bug reports (owner/name on github.com).
const issueRepository = 'jouleon/jouleon';

/// Issue form in `.github/ISSUE_TEMPLATE/` that [issueUrl] fills in.
const issueTemplate = 'bug_report.yml';

/// Longest issue URL [issueUrl] builds, in characters (GitHub rejects much longer ones).
const maxIssueUrlLength = 7500;

/// Longest issue URL on Windows, in characters: the system passes an address on to the browser
/// only up to INTERNET_MAX_URL_LENGTH (2083, wininet.h) and drops the rest, which is the text.
const maxIssueUrlLengthWindows = 2000;

/// The abnormal end of the previous app process, as CrashReports.kt reports it.
class PreviousExit {
  PreviousExit({
    required this.reason,
    this.description,
    this.time,
    this.status,
    this.importance,
    this.pssKb,
    this.rssKb,
    this.trace,
    this.javaCrash,
    this.logcat,
    this.device,
    this.sdkInt,
  });

  /// Reads the map of the `previousExit` channel call; `null` for `null`.
  static PreviousExit? fromMap(Map<String, Object?>? m) {
    if (m == null) return null;
    String? s(String k) {
      final v = m[k];
      return v == null || '$v'.isEmpty ? null : '$v';
    }

    int? i(String k) => (m[k] as num?)?.toInt();
    final timeMs = i('timeMs');
    return PreviousExit(
      // An uncaught Kotlin exception without an exit record (Android < 11) is a crash too.
      reason: s('reason') ?? (s('javaCrash') != null ? 'crash' : 'other'),
      description: s('description'),
      time: timeMs == null ? null : DateTime.fromMillisecondsSinceEpoch(timeMs),
      status: i('status'),
      importance: i('importance'),
      pssKb: i('pssKb'),
      rssKb: i('rssKb'),
      trace: s('trace'),
      javaCrash: s('javaCrash'),
      logcat: s('logcat'),
      device: s('device'),
      sdkInt: i('sdkInt'),
    );
  }

  /// `crash`, `crash_native`, `anr`, `low_memory`, `signaled`, `initialization_failure`,
  /// `excessive_resource_usage` or `other_<code>`.
  final String reason;
  final String? description;
  final DateTime? time;

  /// Exit status or signal number (ApplicationExitInfo.getStatus).
  final int? status;

  /// Process importance when it ended (100 = in front, 125 = foreground service).
  final int? importance;

  /// Memory of the process when it ended, in KiB (proportional / resident set size).
  final int? pssKb;
  final int? rssKb;

  /// ANR traces (thread dumps).
  final String? trace;

  /// Stack trace of an uncaught Kotlin/Java exception.
  final String? javaCrash;

  /// End of the app's own logcat (threadtime format).
  final String? logcat;

  /// Manufacturer, model and ABI.
  final String? device;
  final int? sdkInt;

  /// The reason in the interface language.
  String reasonText(AppLocalizations l10n) => switch (reason) {
    'crash' => l10n.errorCrashReasonCrash,
    'crash_native' => l10n.errorCrashReasonNative,
    'anr' => l10n.errorCrashReasonAnr,
    'low_memory' => l10n.errorCrashReasonLowMemory,
    'signaled' => l10n.errorCrashReasonSignaled,
    _ => l10n.errorCrashReasonOther(reason),
  };

  String _header() {
    final b = StringBuffer()
      ..writeln('Previous run ended abnormally: $reason')
      ..writeln('Time: ${time?.toIso8601String() ?? '?'}');
    if (description != null) b.writeln('Description: $description');
    if (status != null) b.writeln('Status/signal: $status');
    if (importance != null) b.writeln('Importance: $importance');
    if (pssKb != null || rssKb != null) {
      b.writeln('Memory: PSS ${pssKb ?? '?'} KiB, RSS ${rssKb ?? '?'} KiB');
    }
    if (device != null) b.writeln('Device: $device, API ${sdkInt ?? '?'}');
    return b.toString();
  }

  /// Lines of [logcat] that matter for a crash: errors and fatal messages (the native crash
  /// dump "Fatal signal …" and its backtrace are logged as fatal by debuggerd), the last
  /// [maxLines] of them.
  String logcatErrors({int maxLines = 80}) {
    final lines = (logcat ?? '')
        .split('\n')
        .where((l) => RegExp(r'^\S+\s+\S+\s+\d+\s+\d+\s+[EF]\s').hasMatch(l))
        .toList();
    return lines
        .skip(lines.length > maxLines ? lines.length - maxLines : 0)
        .join('\n');
  }

  /// Short form for the dialog and the issue: header, exception or ANR trace start, logcat
  /// errors.
  String excerpt() {
    final b = StringBuffer(_header());
    void section(String? title, String? text) {
      if (text == null || text.isEmpty) return;
      b.writeln();
      if (title != null) b.writeln(title);
      b.writeln(text);
    }

    section(null, javaCrash?.trim());
    section(null, trace == null ? null : _firstChars(trace!, 4000));
    section('logcat (errors):', logcatErrors());
    return b.toString().trimRight();
  }

  /// Everything, for the log file: header, exception, ANR traces and the whole logcat tail.
  String fullText() {
    final b = StringBuffer(_header());
    void section(String title, String? text) {
      if (text == null) return;
      b
        ..writeln('--- $title ---')
        ..writeln(text.trim());
    }

    section('uncaught exception', javaCrash);
    section('ANR traces', trace);
    section('logcat (end)', logcat);
    return b.toString();
  }

  static String _firstChars(String s, int n) =>
      s.length <= n ? s : '${s.substring(0, n)}\n…';
}

/// URL of a new issue in [issueRepository] with the form [issueTemplate] filled in: [title],
/// app [version], [platform] and the [details] (error text or log excerpt). [details] is cut
/// at the end until the URL is at most [maxLength] characters; [truncatedNote] is appended where
/// it was cut.
Uri issueUrl({
  String title = '',
  required String details,
  String? version,
  String? platform,
  String truncatedNote = '… (truncated, please attach the log file)',
  int maxLength = maxIssueUrlLength,
}) {
  Uri build(String d) =>
      Uri.https('github.com', '/$issueRepository/issues/new', {
        'template': issueTemplate,
        if (title.isNotEmpty) 'title': title,
        'version': ?version,
        'platform': ?platform,
        'details': d,
      });
  var uri = build(details);
  var n = details.length;
  while (uri.toString().length > maxLength && n > 0) {
    n = (n * 0.8).floor();
    uri = build('${details.substring(0, n)}\n$truncatedNote');
  }
  return uri;
}

/// Operating system and version of this device, for reports.
String platformDescription() => kIsWeb
    ? 'web'
    : '${Platform.operatingSystem} ${Platform.operatingSystemVersion}';

/// The address [target] if it is a web address that may be opened, else `null`: `https` or
/// `http` (a Git server in the local network) with a host. Links can come from a workspace or a server, and the system would also start programs
/// or other apps for other schemes, files and folders.
String? webAddress(String target) {
  final uri = Uri.tryParse(target.trim());
  return uri != null &&
          (uri.isScheme('https') || uri.isScheme('http')) &&
          uri.host.isNotEmpty
      ? uri.toString()
      : null;
}

/// Opens the web address [target] in the browser (web: in a new tab); `false` if that is not
/// possible here or [target] is no [webAddress].
Future<bool> openExternal(String target) async {
  final url = webAddress(target);
  if (url == null) return false;
  try {
    if (kIsWeb) {
      openInNewTab(url);
    } else if (Platform.isAndroid) {
      await AndroidPlatform.openUrl(url);
    } else if (Platform.isWindows) {
      await Process.start('rundll32', [
        'url.dll,FileProtocolHandler',
        url,
      ], mode: ProcessStartMode.detached);
    } else {
      await Process.start(Platform.isMacOS ? 'open' : 'xdg-open', [
        url,
      ], mode: ProcessStartMode.detached);
    }
    return true;
  } catch (_) {
    return false;
  }
}

/// Shows [folder] in the file manager (desktop); `false` if that is not possible here.
Future<bool> _openFolder(Directory folder) async {
  try {
    await Process.start(
      Platform.isWindows
          ? 'explorer'
          : Platform.isMacOS
          ? 'open'
          : 'xdg-open',
      [folder.path],
      mode: ProcessStartMode.detached,
    );
    return true;
  } catch (_) {
    return false;
  }
}

/// [openExternal] as a provider, so widget tests can open links without starting a browser.
final openExternalProvider = Provider<Future<bool> Function(String target)>(
  (ref) => openExternal,
);

/// [text] without the user's name in folder paths ([home] and the usual home folders) and
/// without user names and passwords in web addresses.
String withoutPersonalPaths(String text, {String? home}) {
  var s = text;
  if (home != null && home.length > 3) s = s.replaceAll(home, '~');
  return s
      .replaceAllMapped(
        RegExp(r'([A-Za-z]:(?:\\{1,2}|/)Users(?:\\{1,2}|/))[^\\/"\n:]+'),
        (m) => '${m[1]}user',
      )
      .replaceAllMapped(
        RegExp(r'''(/(?:home|Users)/)[^/\s"':]+'''),
        (m) => '${m[1]}user',
      )
      .replaceAll(RegExp(r'(?<=://)[^/\s@]+@'), '');
}

String? get _home => kIsWeb
    ? null
    : Platform.environment[Platform.isWindows ? 'USERPROFILE' : 'HOME'];

/// Shows the text of a report for [title]/[details] to edit, then opens the pre-filled issue
/// in the browser (an empty [title] leaves the title of the form to the user). The address of
/// that page carries the text, so GitHub receives it when the page opens: it is shown before.
/// The text also goes to the clipboard, complete: the page can open without it (the GitHub app
/// on a phone ignores the fields of the address) or with its start only. Tells the user if no
/// browser could be opened.
Future<void> reportOnGitHub(
  BuildContext context, {
  String title = '',
  required String details,
  String? version,
}) async {
  final l10n = context.l10n;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final open = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(openExternalProvider);
  final platform = platformDescription();
  final report = await showDialog<({String title, String details})>(
    context: context,
    builder: (_) => ReportDialog(
      title: withoutPersonalPaths(title, home: _home),
      details: withoutPersonalPaths(details, home: _home),
      system: [?version, platform].join(', '),
    ),
  );
  if (report == null) return;
  // Not awaited before the page opens: a browser (web app) opens a tab only right after the click.
  final copying = _copy(report.details);
  final uri = issueUrl(
    title: report.title,
    details: report.details,
    version: version,
    platform: platform,
    maxLength: !kIsWeb && Platform.isWindows
        ? maxIssueUrlLengthWindows
        : maxIssueUrlLength,
  );
  final opened = await open(uri.toString());
  final copied = await copying;
  if (!opened) {
    messenger?.showSnackBar(
      SnackBar(content: Text(l10n.errorReportOpenFailed(uri.toString()))),
    );
  } else if (copied) {
    messenger?.showSnackBar(SnackBar(content: Text(l10n.errorReportCopied)));
  }
}

/// Copies [text]; `false` without one or without a clipboard (the address still carries the text).
Future<bool> _copy(String text) async {
  if (text.trim().isEmpty) return false;
  try {
    await Clipboard.setData(ClipboardData(text: text));
    return true;
  } catch (_) {
    return false;
  }
}

/// The report before it leaves the device: title and text to edit, version and system.
class ReportDialog extends StatefulWidget {
  const ReportDialog({
    required this.title,
    required this.details,
    required this.system,
    super.key,
  });

  final String title;
  final String details;

  /// Version and operating system, sent with the text.
  final String system;

  @override
  State<ReportDialog> createState() => _ReportDialogState();
}

class _ReportDialogState extends State<ReportDialog> {
  late final _title = TextEditingController(text: widget.title);
  late final _details = TextEditingController(text: widget.details);

  @override
  void dispose() {
    _title.dispose();
    _details.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      key: const Key('dialog.report'),
      scrollable: true,
      title: Text(l10n.errorDialogReportButton),
      content: SizedBox(
        width: 560,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.errorReportCheck),
            const SizedBox(height: 12),
            TextField(
              key: const Key('dialog.report.title'),
              controller: _title,
              decoration: InputDecoration(
                labelText: l10n.errorReportTitleLabel,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('dialog.report.details'),
              controller: _details,
              minLines: 3,
              maxLines: 10,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              decoration: InputDecoration(
                labelText: l10n.errorReportDetailsLabel,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              l10n.errorReportSystem(widget.system),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.errorReportCancel),
        ),
        FilledButton(
          key: const Key('dialog.report.open'),
          onPressed: () => Navigator.pop(context, (
            title: _title.text.trim(),
            details: _details.text,
          )),
          child: Text(l10n.errorReportOpen),
        ),
      ],
    );
  }
}

/// Android: shares all log files as one text file through the share sheet. Desktop: opens the
/// log folder. Tells the user when that fails.
Future<void> shareOrOpenLog(BuildContext context, ErrorLog log) async {
  final l10n = context.l10n;
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    if (AndroidPlatform.available) {
      final text = await log.readAll();
      await AndroidPlatform.shareBytes(
        'jouleon-log.txt',
        Uint8List.fromList(utf8.encode(text)),
        mimeType: 'text/plain',
        title: l10n.errorDialogShareLogButton,
      );
    } else {
      final dir = log.directory;
      if (dir == null || !await _openFolder(dir)) {
        throw StateError(dir?.path ?? '-');
      }
    }
  } catch (e) {
    messenger?.showSnackBar(
      SnackBar(content: Text(l10n.errorShareLogFailed('$e'))),
    );
  }
}

/// Whether the log can be shared (Android) or its folder opened (desktop) here.
bool get canShareLog =>
    !kIsWeb && (!Platform.isAndroid || AndroidPlatform.available);

/// Android: asks CrashReports.kt about the end of the previous run. An abnormal end is written
/// to the log (in full, with logcat) and shown in a dialog with the report buttons once the app
/// has a navigator. Runs after `runApp`, so reading logcat does not delay the first frame.
Future<PreviousExit?> checkPreviousExit(
  ErrorReporter reporter, {
  Future<Map<String, Object?>?> Function() read = AndroidPlatform.previousExit,
}) async {
  final exit = PreviousExit.fromMap(await read());
  if (exit == null) return null;
  await reporter.log.append(
    '[${DateTime.now().toIso8601String()}] Android: previous exit\n${exit.fullText()}',
  );
  void show([_]) {
    final ctx = reporter.navigatorKey.currentContext;
    if (ctx == null) {
      WidgetsBinding.instance.addPostFrameCallback(show);
      return;
    }
    showPreviousExit(ctx, exit, reporter);
  }

  show();
  return exit;
}

/// Dialog "Jouleon was closed unexpectedly" for [exit], with the report buttons.
Future<void> showPreviousExit(
  BuildContext context,
  PreviousExit exit,
  ErrorReporter reporter,
) {
  final l10n = context.l10n;
  final report = ErrorReport(
    where: 'Android: previous exit (${exit.reason})',
    error: exit.excerpt(),
    time: exit.time,
  );
  return showErrorDetails(
    context,
    report,
    reporter,
    title: l10n.errorCrashTitle,
    body: l10n.errorCrashBody(exit.reasonText(l10n)),
    issueTitle:
        'Crash: ${exit.reason}'
        '${exit.description == null ? '' : ' (${exit.description})'}',
  );
}

/// Opens an issue without a specific error (About dialog): version, platform and the end of the
/// log, if there is one, so the user only describes the problem.
Future<void> reportProblem(BuildContext context, ErrorReporter reporter) async {
  final tail = await reporter.log.readAll(maxChars: 3000);
  if (!context.mounted) return;
  await reportOnGitHub(
    context,
    details: tail.isEmpty ? '' : 'End of the log:\n$tail',
    version: reporter.version,
  );
}

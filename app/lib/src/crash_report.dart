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
/// at the end until the URL is at most [maxIssueUrlLength] characters; [truncatedNote] is
/// appended where it was cut.
Uri issueUrl({
  String title = '',
  required String details,
  String? version,
  String? platform,
  String truncatedNote = '… (truncated, please attach the log file)',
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
  while (uri.toString().length > maxIssueUrlLength && n > 0) {
    n = (n * 0.8).floor();
    uri = build('${details.substring(0, n)}\n$truncatedNote');
  }
  return uri;
}

/// Operating system and version of this device, for reports.
String platformDescription() => kIsWeb
    ? 'web'
    : '${Platform.operatingSystem} ${Platform.operatingSystemVersion}';

/// Opens [target] (a web link or, on desktop, a folder) with the system (web: in a new tab);
/// `false` if that is not possible here.
Future<bool> openExternal(String target) async {
  try {
    if (kIsWeb) {
      openInNewTab(target);
      return true;
    }
    if (Platform.isAndroid) {
      await AndroidPlatform.openUrl(target);
      return true;
    }
    if (Platform.isWindows) {
      final isUrl = target.startsWith('http');
      await Process.start(
        isUrl ? 'rundll32' : 'explorer',
        isUrl ? ['url.dll,FileProtocolHandler', target] : [target],
        mode: ProcessStartMode.detached,
      );
      return true;
    }
    await Process.start(Platform.isMacOS ? 'open' : 'xdg-open', [
      target,
    ], mode: ProcessStartMode.detached);
    return true;
  } catch (_) {
    return false;
  }
}

/// [openExternal] as a provider, so widget tests can open links without starting a browser.
final openExternalProvider = Provider<Future<bool> Function(String target)>(
  (ref) => openExternal,
);

/// Opens the pre-filled issue for [title]/[details] in the browser (an empty [title] leaves the
/// title of the form to the user); tells the user if no
/// browser could be opened.
Future<void> reportOnGitHub(
  BuildContext context, {
  String title = '',
  required String details,
  String? version,
}) async {
  final l10n = context.l10n;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final uri = issueUrl(
    title: title,
    details: details,
    version: version,
    platform: platformDescription(),
  );
  if (!await openExternal(uri.toString())) {
    messenger?.showSnackBar(
      SnackBar(content: Text(l10n.errorReportOpenFailed(uri.toString()))),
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
      if (dir == null || !await openExternal(dir.path)) {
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

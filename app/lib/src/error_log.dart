// Unexpected errors: written to a log file in the app data folder (with rotation) and shown
// to the user with a "copy details" button.
//
// Sources: `FlutterError.onError` (framework errors, e.g. in a build method),
// `PlatformDispatcher.instance.onError` (uncaught asynchronous errors, e.g. a Rust panic that
// reaches Dart as a `PanicException`), and failed bridge calls that a screen catches and
// reports with [ErrorReporter.reportFfi].
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show PanicException;
import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import 'crash_report.dart';
import 'platform_android.dart';

/// Log file with size-based rotation: `jouleon.log` is the newest; when it would grow beyond
/// [maxBytes] it is renamed to `jouleon.log.1` (older ones shift up to `jouleon.log.<keep>`,
/// the oldest is deleted) and a new file is started.
class ErrorLog {
  ErrorLog({this.directory, this.maxBytes = 512 * 1024, this.keep = 3});

  /// Folder of the log files; `null` disables the file (tests, unknown data folder).
  final Directory? directory;

  /// Largest size of one log file in bytes before it is rotated.
  final int maxBytes;

  /// Number of rotated files kept next to the current one.
  final int keep;

  /// Name of the current log file.
  static const fileName = 'jouleon.log';

  Future<void> _pending = Future.value();

  /// The current log file, `null` if there is no [directory].
  File? get file => directory == null
      ? null
      : File('${directory!.path}${Platform.pathSeparator}$fileName');

  File _rotated(int k) => File('${file!.path}.$k');

  /// Appends [entry] (one or more lines); writes are serialised. Never throws: a log that
  /// cannot be written must not cause another error.
  Future<void> append(String entry) {
    final f = file;
    if (f == null) return Future.value();
    return _pending = _pending.then((_) async {
      try {
        await f.parent.create(recursive: true);
        final text = entry.endsWith('\n') ? entry : '$entry\n';
        if (await f.exists() && await f.length() + text.length > maxBytes) {
          await _rotate();
        }
        await f.writeAsString(text, mode: FileMode.append, flush: true);
      } catch (_) {
        // Nothing sensible left to do; the error is still shown in the app.
      }
    });
  }

  /// The text of all log files, oldest first, at most the last [maxChars] characters; empty if
  /// there is no log. Waits for pending writes.
  Future<String> readAll({int maxChars = 1 << 20}) async {
    final f = file;
    if (f == null) return '';
    await _pending;
    final b = StringBuffer();
    for (var k = keep; k >= 0; k--) {
      final part = k == 0 ? f : _rotated(k);
      try {
        if (await part.exists()) b.write(await part.readAsString());
      } catch (_) {
        // An unreadable part is skipped.
      }
    }
    final t = b.toString();
    return t.length <= maxChars ? t : t.substring(t.length - maxChars);
  }

  Future<void> _rotate() async {
    final oldest = _rotated(keep);
    if (await oldest.exists()) await oldest.delete();
    for (var k = keep - 1; k >= 1; k--) {
      final r = _rotated(k);
      if (await r.exists()) await r.rename(_rotated(k + 1).path);
    }
    if (keep >= 1) {
      await file!.rename(_rotated(1).path);
    } else {
      await file!.delete();
    }
  }
}

/// One reported error, as logged and as shown in the details dialog.
class ErrorReport {
  ErrorReport({
    required this.where,
    required this.error,
    this.stack,
    DateTime? time,
  }) : time = time ?? DateTime.now();

  /// Where it happened, e.g. `FlutterError`, `PlatformDispatcher`, `Rust: open`.
  final String where;
  final Object error;
  final StackTrace? stack;
  final DateTime time;

  /// First line of the error text, for the short message.
  String get summary {
    final t = '$error'.trim();
    final i = t.indexOf('\n');
    return i < 0 ? t : t.substring(0, i);
  }

  /// The full text: time, place, app version, platform, error and stack.
  String details({String? version}) {
    final b = StringBuffer()
      ..writeln('[${time.toIso8601String()}] $where')
      ..writeln(
        kIsWeb
            ? 'Jouleon ${version ?? '?'} · web'
            : 'Jouleon ${version ?? '?'} · ${Platform.operatingSystem} '
                  '${Platform.operatingSystemVersion}',
      )
      ..writeln('Error: $error');
    final s = stack?.toString().trim() ?? '';
    if (s.isNotEmpty) b.writeln(s);
    return b.toString();
  }
}

/// Logs errors to an [ErrorLog] and shows unexpected ones in the app.
class ErrorReporter {
  ErrorReporter({ErrorLog? log, this.version}) : log = log ?? ErrorLog();

  /// The reporter of the running app ([install] sets it); a file-less one by default.
  static ErrorReporter instance = ErrorReporter();

  final ErrorLog log;

  /// App version written into every entry (set once the Rust library is loaded).
  String? version;

  /// Messenger and navigator of the app, so a report can show a snack bar and a dialog
  /// from outside the widget tree. `JouleonApp` passes them to its `MaterialApp`.
  final messengerKey = GlobalKey<ScaffoldMessengerState>();
  final navigatorKey = GlobalKey<NavigatorState>();

  /// The latest report shown to the user (for tests and the details dialog).
  final latest = ValueNotifier<ErrorReport?>(null);

  /// Installs the global handlers and makes this the [instance]. The previous
  /// `FlutterError.onError` still runs (it prints to the console in debug builds).
  void install() {
    instance = this;
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      previous?.call(details);
      report(
        details.exception,
        details.stack,
        where:
            'FlutterError${details.library == null ? '' : ' (${details.library})'}',
      );
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      report(error, stack, where: 'PlatformDispatcher');
      return true;
    };
  }

  /// Writes a one-line note (app start, start and end of a calculation) to the log, so the
  /// entries before a crash show what the app was doing. Never shown.
  Future<void> note(String text) =>
      log.append('[${DateTime.now().toIso8601String()}] $text');

  /// Logs [error] and, if [show], tells the user with a "Details" action.
  Future<void> report(
    Object error,
    StackTrace? stack, {
    required String where,
    bool show = true,
  }) {
    final r = ErrorReport(where: where, error: error, stack: stack);
    final written = log.append(r.details(version: version));
    if (show) {
      latest.value = r;
      _show(r);
    }
    return written;
  }

  /// A failed bridge call at [where] (e.g. "open"): always logged; shown with details
  /// only when it is unexpected (a Rust panic), because the calling screen already shows the
  /// error text of an expected failure (invalid input, unreadable file).
  Future<void> reportFfi(Object error, StackTrace? stack, String where) =>
      report(
        error,
        stack,
        where: 'Rust: $where',
        show: error is PanicException,
      );

  void _show(ErrorReport r) {
    final messenger = messengerKey.currentState;
    if (messenger == null) return;
    // After the current frame: a report from a build method must not show UI while building.
    scheduleMicrotask(() {
      messenger.showSnackBar(
        SnackBar(
          key: const Key('error.snack'),
          content: Text(currentL10n.errorSnackbarText(r.summary)),
          duration: const Duration(seconds: 10),
          action: SnackBarAction(
            key: const Key('error.details'),
            label: currentL10n.errorDetailsAction,
            onPressed: () {
              final ctx = navigatorKey.currentContext;
              if (ctx != null) showErrorDetails(ctx, r, this);
            },
          ),
        ),
      );
    });
  }
}

/// Dialog with the full text of [r], where the log is, and the buttons "Copy details",
/// "Share log" (Android) or "Open log folder" (desktop) and "Report on GitHub" (pre-filled
/// issue, see crash_report.dart). [title] and [body] replace the default texts (used for the
/// crash of the previous run); [issueTitle] is the title of the issue.
Future<void> showErrorDetails(
  BuildContext context,
  ErrorReport r,
  ErrorReporter reporter, {
  String? title,
  String? body,
  String? issueTitle,
}) {
  final text = r.details(version: reporter.version);
  final path = reporter.log.file?.path;
  final l10n = context.l10n;
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      key: const Key('error.dialog'),
      title: Text(title ?? l10n.errorDialogTitle),
      content: SizedBox(
        width: 640,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(body ?? l10n.errorDialogBody),
            const SizedBox(height: 8),
            Text(
              l10n.errorDialogReportHint,
              key: const Key('error.reportHint'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (path != null) ...[
              const SizedBox(height: 8),
              Text(
                l10n.errorDialogLogPath(path),
                key: const Key('error.logPath'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            const SizedBox(height: 12),
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 320),
                child: SingleChildScrollView(
                  child: SelectableText(
                    text,
                    key: const Key('error.text'),
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('error.copy'),
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: text));
            if (context.mounted) {
              ScaffoldMessenger.maybeOf(
                context,
              )?.showSnackBar(SnackBar(content: Text(l10n.errorDialogCopied)));
            }
          },
          child: Text(l10n.errorDialogCopyButton),
        ),
        if (path != null && canShareLog)
          TextButton(
            key: const Key('error.shareLog'),
            onPressed: () => shareOrOpenLog(context, reporter.log),
            child: Text(
              AndroidPlatform.available
                  ? l10n.errorDialogShareLogButton
                  : l10n.errorDialogOpenLogFolderButton,
            ),
          ),
        TextButton(
          key: const Key('error.report'),
          onPressed: () => reportOnGitHub(
            context,
            title: issueTitle ?? 'Error: ${r.summary}',
            details: text,
            version: reporter.version,
          ),
          child: Text(l10n.errorDialogReportButton),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.errorDialogCloseButton),
        ),
      ],
    ),
  );
}

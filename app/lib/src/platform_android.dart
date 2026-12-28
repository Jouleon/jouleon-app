// Android side of the app (V11-AND-01): app directories, documents through the Storage Access
// Framework and the foreground service for background calculations. Talks to MainActivity.kt
// over the `dev.jouleon/platform` channel; every call is a no-op or `null` on other platforms.
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

import '../l10n/l10n.dart';
import 'device_limits.dart';
import 'error_log.dart';

/// `true` if [path] is an Android content URI (a document picked through the Storage Access
/// Framework) rather than a file system path.
bool isContentUri(String path) => path.startsWith('content://');

/// Short, readable name of [path] for menus and messages: the file name of a path, or the
/// document name encoded in the last segment of a content URI
/// (`content://…/document/primary%3ADownload%2Fbuck.jouleon` → `buck.jouleon`).
String displayPath(String path) {
  if (!isContentUri(path)) return path;
  final last = path.substring(path.lastIndexOf('/') + 1);
  String decoded;
  try {
    decoded = Uri.decodeComponent(last);
  } catch (_) {
    decoded = last;
  }
  final cut = decoded.lastIndexOf(RegExp(r'[/:]'));
  final name = cut < 0 ? decoded : decoded.substring(cut + 1);
  return name.isEmpty ? path : name;
}

/// Android services of MainActivity.kt.
class AndroidPlatform {
  AndroidPlatform._();

  static const _channel = MethodChannel('dev.jouleon/platform');

  static Directory? _files;
  static Directory? _cache;

  /// App-private files directory (`Context.getFilesDir()`), set by [init]; `null` before that
  /// and on other platforms.
  static Directory? get filesDir => _files;

  /// Whether the channel is there (Android app, not under `flutter test`).
  static bool get available =>
      !kIsWeb &&
      Platform.isAndroid &&
      !Platform.environment.containsKey('FLUTTER_TEST');

  /// Reads the app directories; call once before the first use of the data directory.
  static Future<void> init() async {
    if (!available) return;
    final dirs = await _channel.invokeMapMethod<String, String>('dirs');
    final files = dirs?['files'];
    if (files != null) _files = Directory(files);
    final cache = dirs?['cache'];
    if (cache != null) _cache = Directory(cache);
    // Memory and cores for the run limits (device_limits.dart); without them the smallest
    // mobile limits apply.
    try {
      DeviceResources.current = DeviceResources.fromMap(
        await _channel.invokeMethod<Map<Object?, Object?>>('deviceInfo'),
      );
    } catch (_) {
      DeviceResources.current = null;
    }
  }

  /// Schedules the background sync of the Git workspace (SyncWorker.kt).
  static Future<void> startBackgroundSync() async {
    if (available) await _channel.invokeMethod<void>('startSync');
  }

  /// Cancels the background sync; completes when a running one has ended.
  static Future<void> stopBackgroundSync() async {
    if (available) await _channel.invokeMethod<void>('stopSync');
  }

  /// Opens the share sheet for [bytes] as a file [name] ([mimeType]); [title] heads the sheet.
  /// The file is written to `cacheDir/share` (replacing an older one of that name) and served
  /// read-only by ShareProvider.kt.
  static Future<void> shareBytes(
    String name,
    Uint8List bytes, {
    required String mimeType,
    required String title,
  }) async {
    final cache = _cache;
    if (cache == null) throw StateError('cache directory unknown');
    final dir = Directory('${cache.path}/share');
    await dir.create(recursive: true);
    final file = File('${dir.path}/$name');
    await file.writeAsBytes(bytes, flush: true);
    await _channel.invokeMethod<void>('shareFile', {
      'path': file.path,
      'mimeType': mimeType,
      'title': title,
    });
  }

  /// Document picker (ACTION_OPEN_DOCUMENT); content URI or `null` if cancelled.
  static Future<String?> openDocument({List<String> mimeTypes = const []}) =>
      _channel.invokeMethod<String>('openDocument', {'mimeTypes': mimeTypes});

  /// "Save as" picker (ACTION_CREATE_DOCUMENT) for a new document [name]; content URI or `null`.
  static Future<String?> createDocument(String name, String mimeType) =>
      _channel.invokeMethod<String>('createDocument', {
        'name': name,
        'mimeType': mimeType,
      });

  /// Contents of the document [uri].
  static Future<Uint8List> read(String uri) async =>
      (await _channel.invokeMethod<Uint8List>('readUri', {'uri': uri})) ??
      Uint8List(0);

  /// Replaces the contents of the document [uri] with [bytes].
  static Future<void> write(String uri, List<int> bytes) =>
      _channel.invokeMethod<void>('writeUri', {
        'uri': uri,
        'bytes': Uint8List.fromList(bytes),
      });

  /// The abnormal end of the previous app process that was not reported yet (crash, native
  /// crash, ANR, kill for lack of memory), as read by CrashReports.kt; `null` if there was none
  /// or off Android. Keys: see `PreviousExit.fromMap` in crash_report.dart.
  static Future<Map<String, Object?>?> previousExit() async {
    if (!available) return null;
    try {
      final m = await _channel.invokeMethod<Map<Object?, Object?>>(
        'previousExit',
      );
      return m?.map((k, v) => MapEntry('$k', v));
    } catch (_) {
      return null;
    }
  }

  /// Opens [url] in a browser (ACTION_VIEW), also if another app claims the address.
  static Future<void> openUrl(String url) =>
      _channel.invokeMethod<void>('openUrl', {'url': url});

  static Future<void> _startRun(String title) =>
      _channel.invokeMethod<void>('startRun', {'title': title});

  static Future<void> _stopRun() => _channel.invokeMethod<void>('stopRun');
}

/// Keeps the app process alive while calculations run (Android foreground service, see
/// RunService.kt). Nested and parallel runs are counted; the service stops with the last one.
class BackgroundRuns {
  BackgroundRuns._();

  static int _active = 0;

  /// Number of calculations currently guarded.
  static int get active => _active;

  /// Awaits [run] with the foreground service running; [title] is the notification text (default:
  /// the translated "Jouleon is calculating").
  static Future<T> guard<T>(Future<T> run, {String? title}) async {
    final t = title ?? currentL10n.platformRunTitle;
    _begin(t);
    // Breadcrumb in the log: if the process dies during the run, the log shows what ran.
    ErrorReporter.instance.note('run start: $t');
    var ok = false;
    try {
      final r = await run;
      ok = true;
      return r;
    } finally {
      ErrorReporter.instance.note('run end: $t (${ok ? 'ok' : 'error'})');
      _end();
    }
  }

  static void _begin(String title) {
    if (_active++ == 0 && AndroidPlatform.available) {
      AndroidPlatform._startRun(title).catchError((_) {});
    }
  }

  static void _end() {
    if (--_active == 0 && AndroidPlatform.available) {
      AndroidPlatform._stopRun().catchError((_) {});
    }
  }
}

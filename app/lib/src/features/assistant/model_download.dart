// Download of a recommended GGUF model into Jouleon's data directory, with progress and a
// SHA-256 check of every file (main file and the extra parts of a split model). Only models
// with a known hash are offered (`RecommendedModelDto.sha256`); a file whose hash differs is
// deleted and never used.
import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../rust/api.dart';
import 'assistant_settings.dart';

/// Progress of one model download.
class DownloadProgress {
  const DownloadProgress({
    required this.received,
    this.total,
    this.verifying = false,
    this.done = false,
    this.error,
    this.path,
  });

  /// Bytes received over all files.
  final int received;

  /// Bytes of all files, if known.
  final int? total;
  final bool verifying;
  final bool done;
  final String? error;

  /// Path of the main model file once done.
  final String? path;

  /// 0 … 1, `null` if the total is unknown.
  double? get fraction =>
      total == null || total == 0 ? null : (received / total!).clamp(0.0, 1.0);

  bool get running => !done && error == null;
}

/// A file of a model download.
typedef ModelFile = ({String fileName, String url, String sha256, int? size});

/// The files of [m] (main file first), or `null` if it has no verified hash.
List<ModelFile>? modelFiles(RecommendedModelDto m) {
  final sha = m.sha256;
  if (sha == null) return null;
  return [
    (fileName: m.fileName, url: m.url, sha256: sha, size: m.sizeBytes?.toInt()),
    for (final p in m.extraParts)
      (
        fileName: p.fileName,
        url: p.url,
        sha256: p.sha256,
        size: p.sizeBytes.toInt(),
      ),
  ];
}

/// Downloads model files; replaced by a fake in widget tests.
abstract interface class ModelDownloader {
  /// Path of the main file if all files of [m] are already in the models directory with the
  /// expected size; `null` otherwise.
  Future<String?> existing(RecommendedModelDto m);

  /// Downloads every file of [m], reporting `(received, total)` over all files; returns the
  /// path of the main file. Throws on network errors, a hash mismatch or [cancel].
  Future<String> download(
    RecommendedModelDto m, {
    required void Function(int received, int? total, bool verifying) onProgress,
    required Completer<void> cancel,
  });
}

/// [ModelDownloader] with `package:http` into `<data dir>/models`.
class HttpModelDownloader implements ModelDownloader {
  const HttpModelDownloader();

  Directory _dir() {
    final d = jouleonDataDir();
    if (d == null) throw StateError('no data directory');
    return Directory('${d.path}${Platform.pathSeparator}models');
  }

  File _file(String name) =>
      File('${_dir().path}${Platform.pathSeparator}$name');

  @override
  Future<String?> existing(RecommendedModelDto m) async {
    final files = modelFiles(m);
    if (files == null) return null;
    try {
      for (final f in files) {
        final file = _file(f.fileName);
        if (!await file.exists()) return null;
        if (f.size != null && await file.length() != f.size) return null;
      }
      return _file(files.first.fileName).path;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<String> download(
    RecommendedModelDto m, {
    required void Function(int received, int? total, bool verifying) onProgress,
    required Completer<void> cancel,
  }) async {
    final files = modelFiles(m);
    if (files == null) {
      throw StateError('${m.name}: no verified SHA-256, manual download only');
    }
    await _dir().create(recursive: true);
    final total = m.totalSizeBytes?.toInt();
    var before = 0;
    final client = http.Client();
    try {
      for (final f in files) {
        final target = _file(f.fileName);
        final part = File('${target.path}.part');
        final response = await client.send(
          http.Request('GET', Uri.parse(f.url)),
        );
        if (response.statusCode != 200) {
          throw HttpException(
            'HTTP ${response.statusCode}',
            uri: Uri.parse(f.url),
          );
        }
        final sink = part.openWrite();
        final hashOut = _DigestSink();
        final hasher = sha256.startChunkedConversion(hashOut);
        var received = 0;
        try {
          await for (final chunk in response.stream) {
            if (cancel.isCompleted) throw const _Cancelled();
            sink.add(chunk);
            hasher.add(chunk);
            received += chunk.length;
            onProgress(before + received, total, false);
          }
        } finally {
          await sink.close();
        }
        onProgress(before + received, total, true);
        hasher.close();
        final hex = hashOut.value.toString();
        if (hex != f.sha256.toLowerCase()) {
          await part.delete();
          throw StateError(
            '${f.fileName}: SHA-256 mismatch (expected ${f.sha256}, got $hex); '
            'file deleted',
          );
        }
        await part.rename(target.path);
        before += received;
      }
      return _file(files.first.fileName).path;
    } on _Cancelled {
      for (final f in files) {
        final p = File('${_file(f.fileName).path}.part');
        if (await p.exists()) await p.delete();
      }
      rethrow;
    } finally {
      client.close();
    }
  }
}

class _Cancelled implements Exception {
  const _Cancelled();

  @override
  String toString() => 'cancelled';
}

class _DigestSink implements Sink<Digest> {
  late Digest value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}

final modelDownloaderProvider = Provider<ModelDownloader>(
  (ref) => const HttpModelDownloader(),
);

/// Running and finished downloads by model id.
final modelDownloadsProvider =
    NotifierProvider<ModelDownloads, Map<String, DownloadProgress>>(
      ModelDownloads.new,
    );

class ModelDownloads extends Notifier<Map<String, DownloadProgress>> {
  final _cancel = <String, Completer<void>>{};

  @override
  Map<String, DownloadProgress> build() => const {};

  void _set(String id, DownloadProgress p) => state = {...state, id: p};

  /// Starts downloading [m]; returns the main file path, or `null` on error / cancel.
  Future<String?> start(RecommendedModelDto m) async {
    if (state[m.id]?.running ?? false) return null;
    final dl = ref.read(modelDownloaderProvider);
    final cancel = _cancel[m.id] = Completer<void>();
    _set(m.id, DownloadProgress(received: 0, total: m.totalSizeBytes?.toInt()));
    try {
      final have = await dl.existing(m);
      final path =
          have ??
          await dl.download(
            m,
            cancel: cancel,
            onProgress: (r, t, v) => _set(
              m.id,
              DownloadProgress(received: r, total: t, verifying: v),
            ),
          );
      _set(
        m.id,
        DownloadProgress(
          received: state[m.id]?.received ?? 0,
          total: state[m.id]?.total,
          done: true,
          path: path,
        ),
      );
      return path;
    } catch (e) {
      _set(
        m.id,
        DownloadProgress(
          received: state[m.id]?.received ?? 0,
          total: state[m.id]?.total,
          error: e.toString(),
        ),
      );
      return null;
    } finally {
      _cancel.remove(m.id);
    }
  }

  void cancel(String id) {
    final c = _cancel[id];
    if (c != null && !c.isCompleted) c.complete();
  }
}

// Size limit for files the app reads and parses (#222): project, schematic, geometry and
// study files. Same limit and message as `jouleon_io::MAX_FILE_BYTES` /
// `IoError::TooLarge`, so a file refused here and one refused by Rust read the same.
import 'dart:convert';
import 'dart:io';

import 'platform_android.dart';

/// Largest file in bytes that is read (50 MiB, `jouleon_io::MAX_FILE_BYTES`).
const maxFileBytes = 50 * 1024 * 1024;

/// A file above [maxFileBytes]; its text matches Rust's `IoError::TooLarge`.
class FileTooLargeException implements Exception {
  const FileTooLargeException(this.bytes);

  /// Length of the refused file in bytes.
  final int bytes;

  @override
  String toString() =>
      'file too large: $bytes bytes, at most $maxFileBytes bytes '
      '(${maxFileBytes ~/ (1024 * 1024)} MiB) are read';
}

/// Throws [FileTooLargeException] when [bytes] exceeds [maxFileBytes].
void checkFileSize(int bytes) {
  if (bytes > maxFileBytes) throw FileTooLargeException(bytes);
}

/// Reads the UTF-8 text of [path] (a file path, or an Android content URI). A local file
/// above [maxFileBytes] is refused before it is read; a content URI after reading (Android
/// does not report the size first), but before it is decoded and parsed.
Future<String> readTextFileLimited(String path) async {
  if (isContentUri(path)) {
    final bytes = await AndroidPlatform.read(path);
    checkFileSize(bytes.length);
    return utf8.decode(bytes);
  }
  final file = File(path);
  checkFileSize(await file.length());
  return file.readAsString();
}

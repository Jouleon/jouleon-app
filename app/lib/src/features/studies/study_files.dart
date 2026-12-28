// Text-file dialogs of the study pages (load-profile CSV import/export). Behind an interface
// so widget tests can inject an in-memory fake through [studyFilesProvider].
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../file_limits.dart';
import '../../platform_android.dart';
import '../../save_file.dart';

/// Open/save dialogs and contents of CSV files.
abstract class StudyFileSystem {
  /// Asks for a CSV file to open; `null` if cancelled.
  Future<String?> pickOpenCsv();

  /// Asks where to save a CSV file; `null` if cancelled.
  Future<String?> pickSaveCsv({required String suggestedName});

  /// Reads the file at [path] as UTF-8 text.
  Future<String> read(String path);

  /// Writes [contents] as UTF-8 text to [path].
  Future<void> write(String path, String contents);
}

/// Native dialogs (`file_selector`) and the local file system; on Android the export goes
/// through the Storage Access Framework, where a "path" is a content URI ([isContentUri]).
class LocalStudyFileSystem implements StudyFileSystem {
  const LocalStudyFileSystem();

  static const _group = XTypeGroup(label: 'CSV', extensions: ['csv', 'txt']);

  @override
  Future<String?> pickOpenCsv() async =>
      (await openFile(acceptedTypeGroups: const [_group]))?.path;

  @override
  Future<String?> pickSaveCsv({required String suggestedName}) async =>
      Platform.isAndroid
      ? AndroidPlatform.createDocument(suggestedName, 'text/csv')
      : (await getSaveLocation(
          suggestedName: suggestedName,
          acceptedTypeGroups: const [_group],
        ))?.path;

  @override
  Future<String> read(String path) => readTextFileLimited(path);

  @override
  Future<void> write(String path, String contents) =>
      writeTextFile(path, contents);
}

/// File access of the study pages; tests override it.
final studyFilesProvider = Provider<StudyFileSystem>(
  (ref) => const LocalStudyFileSystem(),
);

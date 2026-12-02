// File access of the "Geometrie" tab: open/save dialogs and file contents for geometry models
// (`.json`) and Gmsh meshes (`.msh`). Behind an interface so widget tests inject an in-memory
// fake through [geometryFileSystemProvider]. On Android the Storage Access Framework is used,
// where a "path" is a content URI (as for project files, `project_io.dart`).
import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../platform_android.dart';
import '../../../l10n/l10n.dart';

/// Open/save dialogs and file contents of the geometry editor.
abstract class GeometryFileSystem {
  /// Asks for a file with one of [extensions] (without dot) to open; `null` if cancelled.
  Future<String?> pickOpen({
    required String label,
    required List<String> extensions,
  });

  /// Asks where to save a JSON model; `null` if cancelled.
  Future<String?> pickSave({required String suggestedName});

  /// Reads the file at [path] as UTF-8 text.
  Future<String> read(String path);

  /// Writes [contents] as UTF-8 text to [path].
  Future<void> write(String path, String contents);
}

/// Native dialogs (`file_selector`) and the local file system; Android: SAF documents.
class LocalGeometryFileSystem implements GeometryFileSystem {
  const LocalGeometryFileSystem();

  @override
  Future<String?> pickOpen({
    required String label,
    required List<String> extensions,
  }) async => Platform.isAndroid
      // `.msh` has no MIME type on Android, so every document is offered.
      ? AndroidPlatform.openDocument()
      : (await openFile(
          acceptedTypeGroups: [
            XTypeGroup(label: label, extensions: extensions),
          ],
        ))?.path;

  @override
  Future<String?> pickSave({required String suggestedName}) async =>
      Platform.isAndroid
      ? AndroidPlatform.createDocument(suggestedName, 'application/json')
      : (await getSaveLocation(
          suggestedName: suggestedName,
          acceptedTypeGroups: [
            XTypeGroup(
              label: currentL10n.field2dGeoFileTypeGeometry,
              extensions: const ['json'],
            ),
          ],
        ))?.path;

  @override
  Future<String> read(String path) async => isContentUri(path)
      ? utf8.decode(await AndroidPlatform.read(path))
      : File(path).readAsString();

  @override
  Future<void> write(String path, String contents) => isContentUri(path)
      ? AndroidPlatform.write(path, utf8.encode(contents))
      : File(path).writeAsString(contents, flush: true);
}

final geometryFileSystemProvider = Provider<GeometryFileSystem>(
  (ref) => const LocalGeometryFileSystem(),
);

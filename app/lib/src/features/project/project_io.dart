// File access of the project workspace: open/save dialogs, reading and writing `.jouleon`
// files, and the local list of recently used files. Both are behind interfaces so widget tests
// can inject in-memory fakes through the providers below.
import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../file_limits.dart';
import '../../platform_android.dart';
import '../../save_file.dart';
import '../../../l10n/l10n.dart';

/// File extension of Jouleon projects, without the dot.
const projectExtension = 'jouleon';

/// Open/save dialogs and file contents.
abstract class ProjectFileSystem {
  /// Asks the user for a project file to open; `null` if cancelled.
  Future<String?> pickOpenPath();

  /// Asks the user where to save; `null` if cancelled.
  Future<String?> pickSavePath({required String suggestedName});

  /// Whether there is a file at [path].
  Future<bool> exists(String path);

  /// Reads the file at [path] as UTF-8 text.
  Future<String> read(String path);

  /// Writes [contents] as UTF-8 text to [path].
  Future<void> write(String path, String contents);
}

/// Native dialogs (`file_selector`) and the local file system; on Android the Storage Access
/// Framework, where a "path" is a content URI ([isContentUri]).
class LocalProjectFileSystem implements ProjectFileSystem {
  const LocalProjectFileSystem();

  static XTypeGroup get _group => XTypeGroup(
    label: currentL10n.projectFileTypeLabel,
    extensions: const [projectExtension],
  );

  @override
  Future<String?> pickOpenPath() async => Platform.isAndroid
      // Android knows no MIME type for `.jouleon`, so every document is offered.
      ? AndroidPlatform.openDocument()
      : (await openFile(acceptedTypeGroups: [_group]))?.path;

  @override
  Future<String?> pickSavePath({required String suggestedName}) async =>
      Platform.isAndroid
      ? AndroidPlatform.createDocument(
          suggestedName,
          'application/octet-stream',
        )
      : (await getSaveLocation(
          suggestedName: suggestedName,
          acceptedTypeGroups: [_group],
        ))?.path;

  @override
  Future<bool> exists(String path) => File(path).exists();

  @override
  Future<String> read(String path) => readTextFileLimited(path);

  @override
  Future<void> write(String path, String contents) =>
      writeTextFile(path, contents);
}

/// Persistent list of recently used project paths, newest first.
abstract class RecentFilesStore {
  Future<List<String>> load();
  Future<void> save(List<String> paths);
}

/// File [name] in Jouleon's per-user config directory (`$XDG_CONFIG_HOME` or `~/.config` on
/// Linux, `~/Library/Application Support` on macOS, `%APPDATA%` on Windows, subdirectory
/// `jouleon`; `config` in the app-private files directory on Android); `null` if the base
/// directory is unknown.
File? jouleonConfigFile(String name) {
  if (Platform.isAndroid) {
    final files = AndroidPlatform.filesDir;
    return files == null ? null : File('${files.path}/config/$name');
  }
  final env = Platform.environment;
  String? base;
  if (Platform.isWindows) {
    base = env['APPDATA'];
  } else if (Platform.isMacOS) {
    final home = env['HOME'];
    base = home == null ? null : '$home/Library/Application Support';
  } else {
    final xdg = env['XDG_CONFIG_HOME'];
    final home = env['HOME'];
    base = (xdg != null && xdg.isNotEmpty)
        ? xdg
        : (home == null ? null : '$home/.config');
  }
  if (base == null) return null;
  final sep = Platform.pathSeparator;
  return File('$base${sep}jouleon$sep$name');
}

/// Stores the list as JSON in [jouleonConfigFile] `recent_files.json`.
class JsonRecentFilesStore implements RecentFilesStore {
  const JsonRecentFilesStore();

  File? _file() => jouleonConfigFile('recent_files.json');

  @override
  Future<List<String>> load() async {
    try {
      final f = _file();
      if (f == null || !await f.exists()) return const [];
      final data = jsonDecode(await f.readAsString());
      return data is List
          ? [
              for (final p in data)
                if (p is String) p,
            ]
          : const [];
    } catch (_) {
      // A broken or unreadable list is not worth an error dialog; start empty.
      return const [];
    }
  }

  @override
  Future<void> save(List<String> paths) async {
    try {
      final f = _file();
      if (f == null) return;
      await f.parent.create(recursive: true);
      await f.writeAsString(jsonEncode(paths), flush: true);
    } catch (_) {
      // Recent files are a convenience; never fail a save because of them.
    }
  }
}

final projectFileSystemProvider = Provider<ProjectFileSystem>(
  (ref) => const LocalProjectFileSystem(),
);

final recentFilesStoreProvider = Provider<RecentFilesStore>(
  (ref) => const JsonRecentFilesStore(),
);

/// Recently used project files, newest first, at most [RecentFiles.max].
final recentFilesProvider = AsyncNotifierProvider<RecentFiles, List<String>>(
  RecentFiles.new,
);

class RecentFiles extends AsyncNotifier<List<String>> {
  static const max = 8;

  @override
  Future<List<String>> build() => ref.read(recentFilesStoreProvider).load();

  /// Moves [path] to the front of the list and stores it.
  Future<void> add(String path) async {
    final current = state.value ?? await future;
    final next = [path, ...current.where((p) => p != path)].take(max).toList();
    state = AsyncData(next);
    await ref.read(recentFilesStoreProvider).save(next);
  }

  /// Removes [path] (e.g. after it could not be opened) and stores the list.
  Future<void> remove(String path) async {
    final current = state.value ?? await future;
    final next = current.where((p) => p != path).toList();
    state = AsyncData(next);
    await ref.read(recentFilesStoreProvider).save(next);
  }
}

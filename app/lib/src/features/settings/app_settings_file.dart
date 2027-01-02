// `app_settings.json` in Jouleon's config folder: the language and the colour theme of the user
// interface, one key each.
import 'dart:convert';
import 'dart:io';

import '../../save_file.dart';
import '../project/project_io.dart' show jouleonConfigFile;

/// Reads and writes single keys of the settings file; a key that is not written keeps its value.
class AppSettingsFile {
  /// [file] replaces the file in the config folder (tests).
  const AppSettingsFile([this._override]);

  final File? _override;

  /// Changes run one after the other, so that none loses the key of another.
  static Future<void> _last = Future.value();

  /// `null` under `flutter test`, so tests never read or change the developer's own settings.
  File? get _file =>
      _override ??
      (Platform.environment.containsKey('FLUTTER_TEST')
          ? null
          : jouleonConfigFile('app_settings.json'));

  /// The value of [key]; `null` if there is none or the file is not readable.
  Future<Object?> read(String key) async => (await _readAll())[key];

  Future<Map<String, Object?>> _readAll() async {
    try {
      final f = _file;
      if (f == null || !await f.exists()) return {};
      final data = jsonDecode(await f.readAsString());
      return data is Map<String, Object?> ? data : {};
    } catch (_) {
      return {}; // A broken file only loses the convenience.
    }
  }

  /// Stores [value] under [key]. Never fails: the choice is then only not remembered.
  Future<void> write(String key, Object value) => _last = _last.then((_) async {
    try {
      final f = _file;
      if (f == null) return;
      final data = {...await _readAll(), key: value};
      await f.parent.create(recursive: true);
      await writeTextFile(f.path, jsonEncode(data));
    } catch (_) {
      // See above.
    }
  });
}

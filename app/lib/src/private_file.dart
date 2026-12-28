// Files with secrets (the MCP token, the assistant's settings) in Jouleon's config folder:
// readable by the user's account only, also while they are written.
import 'dart:io';

/// `true` where files have Unix permissions that other accounts could use. Windows protects the
/// profile folder with its access list, Android gives every app a private folder.
bool get _unixModes => !Platform.isWindows && !Platform.isAndroid;

/// Writes [text] to [file] so that only the user's account can read it (folder mode 700, file
/// mode 600). The text goes to a new file next to it first, which then replaces [file]: the
/// secret is never in a file that others can read, and a crash leaves the old file whole.
/// Calls for one file run one after the other, so the last one counts.
///
/// Throws if the permissions cannot be set (a file system without them), unless [text] holds
/// no [secret].
Future<void> writePrivateFile(File file, String text, {bool secret = true}) {
  final before = _writing[file.path] ?? Future<void>.value();
  return _writing[file.path] = before
      .catchError((Object _) {})
      .then((_) => _write(file, text, secret));
}

final _writing = <String, Future<void>>{};

Future<void> _write(File file, String text, bool secret) async {
  Future<void> restrict(String mode, String path) async {
    if (!_unixModes) return;
    try {
      await _chmod(mode, path);
    } catch (_) {
      if (secret) rethrow;
    }
  }

  await file.parent.create(recursive: true);
  await restrict('700', file.parent.path);
  final tmp = File('${file.path}.tmp');
  if (await tmp.exists()) await tmp.delete();
  await tmp.create(exclusive: true);
  try {
    await restrict('600', tmp.path);
    await tmp.writeAsString(text, flush: true);
    await tmp.rename(file.path);
  } catch (_) {
    if (await tmp.exists()) await tmp.delete();
    rethrow;
  }
}

/// Takes the permissions of other accounts from the existing [file] (written by an older
/// version); does nothing where that is not possible.
Future<void> makePrivate(File file) async {
  if (!_unixModes) return;
  try {
    if (await file.exists()) await _chmod('600', file.path);
  } catch (_) {
    // A file system without permissions.
  }
}

Future<void> _chmod(String mode, String path) async {
  final r = await Process.run('chmod', [mode, path]);
  if (r.exitCode != 0) {
    throw FileSystemException('cannot restrict the permissions', path);
  }
}

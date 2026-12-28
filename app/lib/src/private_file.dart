// Files with secrets (the MCP token, the assistant's settings) in Jouleon's config folder:
// readable by the user's account only, also while they are written.
import 'dart:io';

/// `true` where files have Unix permissions that other accounts could use. Windows protects the
/// profile folder with its access list, Android gives every app a private folder.
bool get _unixModes => !Platform.isWindows && !Platform.isAndroid;

/// Writes [text] to [file] so that only the user's account can read it (folder mode 700, file
/// mode 600). The text goes to a new file next to it first, which then replaces [file]: the
/// secret is never in a file that others can read, and a crash leaves the old file whole.
/// Throws if the permissions cannot be set.
Future<void> writePrivateFile(File file, String text) async {
  await file.parent.create(recursive: true);
  if (_unixModes) await _chmod('700', file.parent.path);
  final tmp = File('${file.path}.tmp');
  if (await tmp.exists()) await tmp.delete();
  await tmp.create(exclusive: true);
  try {
    if (_unixModes) await _chmod('600', tmp.path);
    await tmp.writeAsString(text, flush: true);
    await tmp.rename(file.path);
  } catch (_) {
    if (await tmp.exists()) await tmp.delete();
    rethrow;
  }
}

/// Takes the read permission of other accounts from the existing [file] (written by an older
/// version).
Future<void> makePrivate(File file) async {
  if (_unixModes) await _chmod('600', file.path);
}

Future<void> _chmod(String mode, String path) async {
  final r = await Process.run('chmod', [mode, path]);
  if (r.exitCode != 0) {
    throw FileSystemException('cannot restrict the permissions', path);
  }
}

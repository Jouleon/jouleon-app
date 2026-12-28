// Saving to a file that the user chose: the old file stays whole until the new one is complete
// (jouleon/jouleon-app#49), and a file that the save dialog did not ask about is not replaced
// without a question (jouleon/jouleon-app#48).
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import 'platform_android.dart';

/// [writeFile] of the UTF-8 text [contents].
Future<void> writeTextFile(String path, String contents) =>
    writeFile(path, utf8.encode(contents));

/// Writes [bytes] to [path] (a file path, or an Android content URI).
///
/// A file gets its new content under another name in the same folder first and then replaces
/// the old one, so that a full disk, a lost network drive or a crash leaves the old file as it
/// was. A link stays a link, a write-protected file stays an error, and the permission bits of the
/// old file are kept (not its owner, access lists or further hard links). Where the folder takes
/// no new files, the file is written in place. A content URI is always written in place: Android
/// has no way to replace a document.
Future<void> writeFile(String path, List<int> bytes) async {
  if (isContentUri(path)) return AndroidPlatform.write(path, bytes);
  var file = File(path);
  final exists = await file.exists();
  if (await FileSystemEntity.isLink(path)) {
    if (!exists) {
      // The target is missing: this creates it, or fails, and keeps the link.
      await file.writeAsBytes(bytes, flush: true);
      return;
    }
    file = File(await file.resolveSymbolicLinks());
  }
  if (exists) {
    // Fails for a write-protected file, which the rename would replace all the same.
    await (await file.open(mode: FileMode.append)).close();
  }
  // Not the name of the file with an ending: that can be longer than a name may be.
  final tmp = File(
    '${file.parent.path}${Platform.pathSeparator}.jouleon-$pid-${_count++}.tmp',
  );
  try {
    await tmp.create(exclusive: true);
  } on PathAccessException {
    await file.writeAsBytes(bytes, flush: true);
    return;
  }
  try {
    if (exists) await _copyMode(file, tmp);
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(file.path);
  } catch (_) {
    try {
      await tmp.delete();
    } catch (_) {
      // The error of the save itself is the one to report.
    }
    rethrow;
  }
}

int _count = 0;

/// Gives [to] the Unix permissions of [from] (e.g. a project that a group may write); does
/// nothing where that is not possible.
Future<void> _copyMode(File from, File to) async {
  if (Platform.isWindows || Platform.isAndroid) return;
  final mode = (await from.stat()).mode & 0x1ff;
  if (mode == (await to.stat()).mode & 0x1ff) return;
  try {
    await Process.run('chmod', [mode.toRadixString(8), to.path]);
  } catch (_) {
    // The content counts; the file then has the permissions of a new file.
  }
}

/// [path] from a save dialog with [extension] (without dot) at the end. The dialog has asked
/// about replacing [path] itself; if the extension is missing and the file with it [exists],
/// this asks the user. `null` if they do not want to replace it.
Future<String?> withFileExtension(
  BuildContext context,
  String path,
  String extension, {
  required Future<bool> Function(String path) exists,
}) async {
  if (isContentUri(path) ||
      path.toLowerCase().endsWith('.${extension.toLowerCase()}')) {
    return path;
  }
  final full = '$path.$extension';
  if (!await exists(full)) return full;
  if (!context.mounted) return null;
  final yes = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      key: const Key('dialog.replaceFile'),
      title: Text(context.l10n.saveReplaceTitle),
      content: Text(context.l10n.saveReplaceMessage(full)),
      actions: [
        TextButton(
          key: const Key('dialog.replaceFile.cancel'),
          onPressed: () => Navigator.pop(context, false),
          child: Text(context.l10n.saveReplaceCancel),
        ),
        FilledButton(
          key: const Key('dialog.replaceFile.ok'),
          onPressed: () => Navigator.pop(context, true),
          child: Text(context.l10n.saveReplaceOk),
        ),
      ],
    ),
  );
  return yes == true ? full : null;
}

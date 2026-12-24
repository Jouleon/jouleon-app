// The example "digital controller in C over Python" (desktop only): a card on the start page that
// saves its files (`assets/examples/c-controller/`, a copy of `examples/c_controller/` of the repo
// jouleon-python) into a folder of the user. The app runs neither the C code nor Python.
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';

/// The files of the example.
const cControllerFiles = [
  'README.md',
  'pi_controller.c',
  'buck_c.py',
  'pi_buck.py',
];

/// Asks for the folder; `null` if cancelled. Replaced in widget tests.
final cControllerFolderPickerProvider = Provider<Future<String?> Function()>(
  (ref) =>
      () => getDirectoryPath(),
);

/// Writes the example into a new folder below [parent] and returns its path. A folder that is
/// already there (with the user's own code) is never written to: the new one gets a number.
Future<String> saveCControllerExample(String parent) async {
  final base = '$parent${Platform.pathSeparator}jouleon-c-controller';
  var dir = Directory(base);
  for (var k = 2; await dir.exists(); k++) {
    dir = Directory('$base-$k');
  }
  await dir.create(recursive: true);
  for (final name in cControllerFiles) {
    final text = await rootBundle.loadString(
      'assets/examples/c-controller/$name',
    );
    await File('${dir.path}${Platform.pathSeparator}$name').writeAsString(text);
  }
  return dir.path;
}

class CControllerCard extends ConsumerWidget {
  const CControllerCard({super.key});

  Future<void> _save(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final l = context.l10n;
    String text;
    try {
      final parent = await ref.read(cControllerFolderPickerProvider)();
      if (parent == null) return;
      text = l.startCControllerSaved(await saveCControllerExample(parent));
    } on Exception catch (e) {
      text = l.startCControllerFailed('$e');
    }
    messenger.showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return Card(
      child: InkWell(
        key: const Key('start.cController'),
        onTap: () => _save(context, ref),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      context.l10n.startCControllerTitle,
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  const Icon(Icons.save_alt, size: 18),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                context.l10n.startCControllerText,
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

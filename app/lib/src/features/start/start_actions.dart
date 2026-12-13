// Start-page actions that the empty states of other pages offer: open a bundled example (on
// the page it belongs to) and start a new project of a template.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../rust/api.dart';
import '../project/project_controller.dart';
import '../schematic/schematic_project.dart';
import 'start_panel.dart';

/// Replaces the open project by a new project of template [topology] (after asking about
/// unsaved changes) and hides the start page.
Future<void> startNewProject(WidgetRef ref, Topology topology) async {
  final confirm = ref.read(projectActionsProvider).confirmDiscard;
  if (confirm != null && !await confirm()) return;
  ref.read(projectProvider.notifier).newProject(topology);
  ref.read(startVisibleProvider.notifier).hide();
}

/// "Open example": opens the bundled example [exampleId] like its card on the start page
/// does (asks about unsaved changes, calculates it if cheap, shows its page).
class OpenExampleButton extends ConsumerWidget {
  const OpenExampleButton({super.key, required this.exampleId});

  /// File name of the example without extension, e.g. `buck-optimizer`.
  final String exampleId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final example = exampleById(exampleId);
    return OutlinedButton.icon(
      // The project workspace registers the action; it always exists in the app shell.
      onPressed: example == null
          ? null
          : () => ref.read(projectActionsProvider).openExample?.call(example),
      icon: const Icon(Icons.lightbulb_outline),
      label: Text(context.l10n.startOpenExampleButton),
    );
  }
}

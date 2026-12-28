// Saving a workspace project whose file a sync changed after the editor read it: both changes are
// merged by meaning (Rust, `vcs_merge_project`); values that both sides changed are the user's
// decision. Without this a save would undo the changes of the other device without a word.
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../rust/api.dart';
import '../project/project_controller.dart' show ProjectController;
import 'vcs_service.dart';

/// The project file that holds the changes from [base] to [ours] (the editor) and from [base]
/// to [theirs] (the file on disk). Asks the user if both changed the same value or the files
/// cannot be merged; `null` if cancelled.
Future<String?> mergeForSave(
  BuildContext context,
  VcsService vcs, {
  required String base,
  required String ours,
  required String theirs,
}) async {
  var merged = vcs.mergeProject(base, ours, theirs, null);
  String? reason = merged.reason;
  if (merged.conflicts.isNotEmpty) {
    final side = await _ask(context, SaveConflictDialog(merged.conflicts));
    if (side == null) return null;
    merged = vcs.mergeProject(base, ours, theirs, side);
    reason = merged.reason;
  }
  final json = merged.json;
  if (json != null) {
    try {
      return _asSaved(json);
    } catch (e) {
      reason = '$e';
    }
  }
  if (!context.mounted) return null;
  final side = await _ask(
    context,
    SaveConflictDialog(
      const [],
      reason: reason ?? '',
      // Not readable here: broken, or written by a newer Jouleon.
      canTakeTheirs: _readable(theirs),
    ),
  );
  return switch (side) {
    null => null,
    VcsSideDto.ours => ours,
    VcsSideDto.theirs => theirs,
  };
}

Future<VcsSideDto?> _ask(BuildContext context, SaveConflictDialog dialog) =>
    showDialog<VcsSideDto>(context: context, builder: (_) => dialog);

bool _readable(String json) {
  try {
    projectFileFromJson(json: json);
    return true;
  } catch (_) {
    return false;
  }
}

/// [json] the way the editor writes it; throws if it is not a valid project.
String _asSaved(String json) => projectFileToJson(
  file: ProjectController.withTemplateSchematic(
    projectFileFromJson(json: json),
  ),
);

/// Asks which side counts for [conflicts], or for the whole file when it cannot be merged
/// ([reason]). Returns the side, `null` if cancelled.
class SaveConflictDialog extends StatelessWidget {
  const SaveConflictDialog(
    this.conflicts, {
    this.reason,
    this.canTakeTheirs = true,
    super.key,
  });

  final List<VcsValueConflictDto> conflicts;
  final String? reason;
  final bool canTakeTheirs;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    String text(String? v) => v ?? l.workspaceConflictRemoved;
    return AlertDialog(
      key: const Key('dialog.saveConflict'),
      scrollable: true,
      title: Text(l.projectSaveConflictTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            reason == null
                ? l.projectSaveConflictBody
                : l.projectSaveConflictFile(reason!),
          ),
          for (final v in conflicts) ...[
            const Divider(),
            Text(v.path, style: theme.textTheme.labelLarge),
            Text(l.workspaceConflictBase(text(v.base))),
            Text(l.workspaceConflictMine(text(v.ours))),
            Text(l.workspaceConflictTheirs(text(v.theirs))),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.workspaceCancel),
        ),
        if (canTakeTheirs)
          TextButton(
            key: const Key('dialog.saveConflict.theirs'),
            onPressed: () => Navigator.pop(context, VcsSideDto.theirs),
            child: Text(l.projectSaveConflictTheirs),
          ),
        FilledButton(
          key: const Key('dialog.saveConflict.ours'),
          onPressed: () => Navigator.pop(context, VcsSideDto.ours),
          child: Text(l.projectSaveConflictMine),
        ),
      ],
    );
  }
}

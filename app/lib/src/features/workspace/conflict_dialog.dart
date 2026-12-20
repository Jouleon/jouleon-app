// Conflict dialog of the Git sync and branch merge (Git support G4): per conflicting value the
// common value, mine and theirs (with units, from Rust), a choice per value or per file, or
// "both as copies". Returns the choices; the caller merges again with them.
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../rust/api.dart';

/// Shows the dialog for [conflicts]; the user's choices, `null` if cancelled.
Future<VcsResolutionsDto?> showConflictDialog(
  BuildContext context,
  List<VcsConflictFileDto> conflicts,
) => showDialog<VcsResolutionsDto>(
  context: context,
  builder: (_) => ConflictDialog(conflicts: conflicts),
);

class ConflictDialog extends StatefulWidget {
  const ConflictDialog({required this.conflicts, super.key});

  final List<VcsConflictFileDto> conflicts;

  @override
  State<ConflictDialog> createState() => _ConflictDialogState();
}

class _ConflictDialogState extends State<ConflictDialog> {
  /// File path → value path → side.
  final _values = <String, Map<String, VcsSideDto>>{};

  /// File path → whole-file choice (wins over [_values]).
  final _files = <String, VcsFileChoiceDto>{};

  bool _decided(VcsConflictFileDto f) =>
      _files.containsKey(f.path) ||
      (f.values.isNotEmpty &&
          f.values.every((v) => _values[f.path]?.containsKey(v.path) ?? false));

  bool get _complete => widget.conflicts.every(_decided);

  VcsResolutionsDto _result() => VcsResolutionsDto(
    values: [
      for (final f in _values.entries)
        if (!_files.containsKey(f.key))
          for (final v in f.value.entries)
            VcsValueResolutionDto(file: f.key, path: v.key, side: v.value),
    ],
    files: [
      for (final f in _files.entries)
        VcsFileResolutionDto(file: f.key, choice: f.value),
    ],
  );

  void _all(VcsConflictFileDto f, VcsSideDto side) => setState(() {
    _files.remove(f.path);
    _values[f.path] = {for (final v in f.values) v.path: side};
  });

  String _text(String? v) => v ?? context.l10n.workspaceConflictRemoved;

  Widget _file(VcsConflictFileDto f) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final whole = _files[f.path];
    return Card(
      key: Key('conflict.file.${f.path}'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(f.title, style: theme.textTheme.titleSmall),
            Text(f.path, style: theme.textTheme.bodySmall),
            if (f.reason != null) ...[
              const SizedBox(height: 4),
              Text(l.workspaceConflictWholeFile(f.reason!)),
            ],
            for (final v in f.values) ...[
              const Divider(),
              Text(v.path, style: theme.textTheme.labelLarge),
              Text(l.workspaceConflictBase(_text(v.base))),
              const SizedBox(height: 4),
              // Wraps on phones: one choice per line if the row is too narrow.
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  ChoiceChip(
                    key: Key('conflict.${f.path}.${v.path}.ours'),
                    label: Text(l.workspaceConflictMine(_text(v.ours))),
                    selected:
                        whole == null &&
                        _values[f.path]?[v.path] == VcsSideDto.ours,
                    onSelected: (_) => setState(() {
                      _files.remove(f.path);
                      (_values[f.path] ??= {})[v.path] = VcsSideDto.ours;
                    }),
                  ),
                  ChoiceChip(
                    key: Key('conflict.${f.path}.${v.path}.theirs'),
                    label: Text(l.workspaceConflictTheirs(_text(v.theirs))),
                    selected:
                        whole == null &&
                        _values[f.path]?[v.path] == VcsSideDto.theirs,
                    onSelected: (_) => setState(() {
                      _files.remove(f.path);
                      (_values[f.path] ??= {})[v.path] = VcsSideDto.theirs;
                    }),
                  ),
                ],
              ),
            ],
            const Divider(),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                if (f.values.isNotEmpty) ...[
                  TextButton(
                    key: Key('conflict.${f.path}.allOurs'),
                    onPressed: () => _all(f, VcsSideDto.ours),
                    child: Text(l.workspaceConflictAllMine),
                  ),
                  TextButton(
                    key: Key('conflict.${f.path}.allTheirs'),
                    onPressed: () => _all(f, VcsSideDto.theirs),
                    child: Text(l.workspaceConflictAllTheirs),
                  ),
                ] else ...[
                  ChoiceChip(
                    key: Key('conflict.${f.path}.fileOurs'),
                    label: Text(l.workspaceConflictFileMine),
                    selected: whole == VcsFileChoiceDto.ours,
                    onSelected: (_) =>
                        setState(() => _files[f.path] = VcsFileChoiceDto.ours),
                  ),
                  ChoiceChip(
                    key: Key('conflict.${f.path}.fileTheirs'),
                    label: Text(l.workspaceConflictFileTheirs),
                    selected: whole == VcsFileChoiceDto.theirs,
                    onSelected: (_) => setState(
                      () => _files[f.path] = VcsFileChoiceDto.theirs,
                    ),
                  ),
                ],
                ChoiceChip(
                  key: Key('conflict.${f.path}.both'),
                  label: Text(l.workspaceConflictBoth),
                  selected: whole == VcsFileChoiceDto.both,
                  onSelected: (on) => setState(() {
                    if (on) {
                      _files[f.path] = VcsFileChoiceDto.both;
                    } else {
                      _files.remove(f.path);
                    }
                  }),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return AlertDialog(
      key: const Key('dialog.conflicts'),
      title: Text(l.workspaceConflictTitle),
      content: SizedBox(
        width: 640,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(l.workspaceConflictHint),
              const SizedBox(height: 8),
              for (final f in widget.conflicts) _file(f),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('dialog.conflicts.cancel'),
          onPressed: () => Navigator.pop(context),
          child: Text(l.workspaceCancel),
        ),
        FilledButton(
          key: const Key('dialog.conflicts.apply'),
          onPressed: _complete ? () => Navigator.pop(context, _result()) : null,
          child: Text(l.workspaceConflictApply),
        ),
      ],
    );
  }
}

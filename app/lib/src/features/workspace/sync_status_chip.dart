// Sync status in the app bar (Git support G4): synced, changes pending, offline, sign-in
// needed, conflict, and the current branch. Tapping it resolves a conflict or opens the
// workspace screen. Hidden without a workspace (and in the web demo, which has none).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../layout.dart';
import '../../shell/app_view.dart';
import 'conflict_dialog.dart';
import 'sync_controller.dart';

class SyncStatusChip extends ConsumerWidget {
  const SyncStatusChip({super.key});

  static (IconData, String) _look(AppLocalizations l, SyncIndicator i) =>
      switch (i) {
        SyncIndicator.none => (Icons.cloud_off, ''),
        SyncIndicator.syncing => (Icons.sync, l.workspaceStatusSyncing),
        SyncIndicator.synced => (
          Icons.cloud_done_outlined,
          l.workspaceStatusSynced,
        ),
        SyncIndicator.pending => (
          Icons.cloud_upload_outlined,
          l.workspaceStatusPending,
        ),
        SyncIndicator.offline => (Icons.cloud_off, l.workspaceStatusOffline),
        SyncIndicator.signIn => (Icons.key, l.workspaceStatusSignIn),
        SyncIndicator.conflict => (Icons.call_merge, l.workspaceStatusConflict),
        SyncIndicator.error => (Icons.error_outline, l.workspaceStatusError),
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(syncProvider);
    final indicator = s.indicator;
    if (indicator == SyncIndicator.none) return const SizedBox.shrink();
    final l = context.l10n;
    // Nothing more urgent to say: a team library that is not loaded, because parts are missing.
    final library =
        (indicator == SyncIndicator.synced ||
            indicator == SyncIndicator.pending) &&
        ref.watch(teamLibraryWaitsProvider);
    final (icon, text) = library
        ? (Icons.link_off, l.workspaceStatusLibrary)
        : _look(l, indicator);
    final branch = s.status?.branch;
    final scheme = Theme.of(context).colorScheme;
    final color = switch (indicator) {
      SyncIndicator.conflict || SyncIndicator.error => scheme.error,
      _ when library => scheme.error,
      SyncIndicator.synced => scheme.primary,
      _ => null,
    };
    final tooltip = [
      text,
      if (branch != null) l.workspaceStatusBranch(branch),
      if (s.error != null) s.error!,
    ].join('\n');
    // Phones: only the icon; wider windows: icon, state and branch.
    final label = isCompact(context)
        ? null
        : Text(branch == null ? text : l.workspaceStatusLabel(text, branch));
    return Tooltip(
      message: tooltip,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: label == null
            ? IconButton(
                key: const Key('sync.chip'),
                icon: Icon(icon, color: color),
                onPressed: () => _tap(context, ref),
              )
            : ActionChip(
                key: const Key('sync.chip'),
                avatar: Icon(icon, size: 18, color: color),
                label: label,
                onPressed: () => _tap(context, ref),
              ),
      ),
    );
  }

  static Future<void> _tap(BuildContext context, WidgetRef ref) async {
    if (ref.read(syncProvider).conflicts.isNotEmpty) {
      await resolveConflicts(context, ref);
      return;
    }
    openWorkspaceScreen(context);
  }
}

/// Shows the tab of the Git workspace.
void openWorkspaceScreen(BuildContext context) =>
    ViewHost.maybeOf(context)?.open(AppView.versions);

/// Shows the conflict dialog for the open conflicts and merges with the choices, again while
/// new conflicts come up. Cancelling leaves the conflicts open (nothing changed on disk).
Future<void> resolveConflicts(BuildContext context, WidgetRef ref) async {
  var conflicts = ref.read(syncProvider).conflicts;
  while (conflicts.isNotEmpty) {
    if (!context.mounted) return;
    final res = await showConflictDialog(context, conflicts);
    if (res == null) return;
    try {
      conflicts = await ref.read(syncProvider.notifier).resolve(res);
    } catch (_) {
      // The error is in the sync state (shown by the chip).
      return;
    }
  }
}

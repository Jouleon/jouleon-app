// The workspace screen (Git support G4/G5): local changes and sync, branches, history with
// readable changes, released versions (release, read-only view, compare) and the pinned team
// libraries. Opened from the sync status in the app bar and from the settings. All values and
// change texts come from Rust (jouleon_io::workspace); nothing is calculated here.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../crash_report.dart' show openExternalProvider;
import '../../rust/api.dart';
import '../datasheet/datasheet_import.dart' show userLibraryProvider;
import '../project/project_controller.dart';
import '../schematic/schematic_project.dart' show projectActionsProvider;
import 'compare_results.dart';
import 'github_api.dart';
import 'github_publish.dart';
import 'sync_controller.dart';
import 'sync_status_chip.dart';
import 'vcs_service.dart';
import 'workspace_card.dart' show askCredentials;
import 'workspace_config.dart';

/// Text of a failure for a snack bar.
String vcsErrorText(Object e) => switch (e) {
  VcsFailure() => e.message,
  GitHubFailure() => switch (e.kind) {
    GitHubFailureKind.unreachable => currentL10n.workspaceGitHubUnreachable,
    GitHubFailureKind.moved => currentL10n.workspaceGitHubMoved,
    GitHubFailureKind.refused => '$e',
  },
  _ => VcsFailure.of(e).message,
};

void _snack(BuildContext context, String text) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
}

String _time(BuildContext context, Object seconds) =>
    DateFormat.yMd(Localizations.localeOf(context).toLanguageTag())
        .add_Hm()
        .format(vcsTime(seconds));

/// Workspace-relative path of the open project, `null` if it is not in the workspace.
String? openProjectPath(WidgetRef ref) {
  final root = ref.read(activeWorkspaceRootProvider);
  final path = ref.read(projectProvider).path;
  if (root == null || path == null) return null;
  return ref.read(vcsServiceProvider).relativePath(root, path);
}

/// Reloads the open project from disk after its file changed under it (branch switch,
/// restore, pull); a project that is gone, or one with unsaved edits, stays open as it is.
Future<void> reloadOpenProject(WidgetRef ref) async {
  if (ref.read(projectProvider).dirty) return;
  final path = ref.read(projectProvider).path;
  final root = ref.read(activeWorkspaceRootProvider);
  if (path == null || root == null) return;
  if (ref.read(vcsServiceProvider).relativePath(root, path) == null) return;
  final f = File(path);
  if (!await f.exists()) return;
  final text = await f.readAsString();
  if (text != ref.read(projectProvider.notifier).diskText) {
    ref.read(projectProvider.notifier).open(text, path);
  }
}

class WorkspaceScreen extends ConsumerWidget {
  const WorkspaceScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final s = ref.watch(syncProvider);
    if (!s.active) {
      return Scaffold(
        appBar: AppBar(title: Text(l.workspaceScreenTitle)),
        body: Center(child: Text(l.workspaceNone)),
      );
    }
    return DefaultTabController(
      length: 5,
      // Opened from the status "Team library not loaded".
      initialIndex: ref.read(teamLibraryWaitsProvider) ? 4 : 0,
      child: Scaffold(
        appBar: AppBar(
          title: Text(s.status?.name ?? l.workspaceScreenTitle),
          actions: const [SyncStatusChip()],
          bottom: TabBar(
            isScrollable: true,
            tabs: [
              Tab(
                key: const Key('workspace.tab.changes'),
                text: l.workspaceTabChanges,
              ),
              Tab(
                key: const Key('workspace.tab.branches'),
                text: l.workspaceTabBranches,
              ),
              Tab(
                key: const Key('workspace.tab.history'),
                text: l.workspaceTabHistory,
              ),
              Tab(
                key: const Key('workspace.tab.versions'),
                text: l.workspaceTabVersions,
              ),
              Tab(
                key: const Key('workspace.tab.library'),
                text: l.workspaceTabLibrary,
              ),
            ],
          ),
        ),
        body: const TabBarView(
          children: [
            ChangesTab(),
            BranchesTab(),
            HistoryTab(),
            VersionsTab(),
            TeamLibraryTab(),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------------------------
// Changes and sync

class ChangesTab extends ConsumerStatefulWidget {
  const ChangesTab({super.key});

  @override
  ConsumerState<ChangesTab> createState() => _ChangesTabState();
}

class _ChangesTabState extends ConsumerState<ChangesTab> {
  final _message = TextEditingController();
  String? _suggested;

  @override
  void initState() {
    super.initState();
    _suggest();
  }

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  Future<void> _suggest() async {
    final root = ref.read(activeWorkspaceRootProvider);
    if (root == null) return;
    try {
      final m = await ref.read(vcsServiceProvider).commitMessage(root);
      if (!mounted) return;
      setState(() {
        if (_message.text.isEmpty || _message.text == _suggested) {
          _message.text = m;
        }
        _suggested = m;
      });
    } catch (_) {
      // The status line shows the problem.
    }
  }

  Future<void> _sync() async {
    await ref.read(syncProvider.notifier).sync(message: _message.text);
    if (!mounted) return;
    _message.clear();
    await reloadOpenProject(ref);
    if (mounted && ref.read(syncProvider).conflicts.isNotEmpty) {
      await resolveConflicts(context, ref);
      await reloadOpenProject(ref);
    }
    await _suggest();
  }

  Future<void> _discard() async {
    final l = context.l10n;
    final ok = await _confirm(
      context,
      l.workspaceDiscardTitle,
      l.workspaceDiscardMessage,
      l.workspaceDiscardConfirm,
    );
    if (!ok) return;
    try {
      await ref.read(syncProvider.notifier).discardChanges();
      await reloadOpenProject(ref);
      await _suggest();
    } catch (e) {
      if (mounted) _snack(context, vcsErrorText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final s = ref.watch(syncProvider);
    final st = s.status;
    final manual = s.config?.mode == SyncMode.manual;
    final changes = st?.changes ?? const <VcsFileStatusDto>[];
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (st != null) ...[
          Text(
            l.workspaceStatusLine(
              st.branch ?? '-',
              st.remoteUrl ?? l.workspaceNoRemote,
              st.ahead,
              st.behind,
            ),
            key: const Key('workspace.statusLine'),
          ),
          const SizedBox(height: 8),
        ],
        if (s.error != null)
          Text(
            s.error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (s.offline) Text(l.workspaceOfflineHint),
        if (s.authNeeded) Text(l.workspaceSignInHint),
        const SizedBox(height: 8),
        Text(
          changes.isEmpty ? l.workspaceNoChanges : l.workspaceChangesTitle,
          style: Theme.of(context).textTheme.titleSmall,
        ),
        for (final c in changes)
          ListTile(
            dense: true,
            leading: Icon(switch (c.status) {
              VcsChangeStatusDto.added => Icons.add,
              VcsChangeStatusDto.modified => Icons.edit_outlined,
              VcsChangeStatusDto.deleted => Icons.remove,
            }),
            title: Text(c.path),
          ),
        const SizedBox(height: 8),
        if (manual)
          TextField(
            key: const Key('workspace.commitMessage'),
            controller: _message,
            minLines: 1,
            maxLines: 4,
            decoration: InputDecoration(
              labelText: l.workspaceCommitMessageLabel,
            ),
          ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              key: const Key('workspace.sync'),
              onPressed: s.busy ? null : _sync,
              icon: const Icon(Icons.sync),
              label: Text(manual ? l.workspaceSyncManual : l.workspaceSyncNow),
            ),
            if (s.conflicts.isNotEmpty)
              OutlinedButton(
                key: const Key('workspace.resolve'),
                onPressed: () async {
                  await resolveConflicts(context, ref);
                  await reloadOpenProject(ref);
                },
                child: Text(l.workspaceResolveButton),
              ),
            if (changes.isNotEmpty)
              TextButton(
                key: const Key('workspace.discard'),
                onPressed: s.busy ? null : _discard,
                child: Text(l.workspaceDiscardButton),
              ),
          ],
        ),
      ],
    );
  }
}

Future<bool> _confirm(
  BuildContext context,
  String title,
  String message,
  String confirm,
) async {
  final l = context.l10n;
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(l.workspaceCancel),
            ),
            FilledButton(
              key: const Key('dialog.confirm'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(confirm),
            ),
          ],
        ),
      ) ??
      false;
}

Future<String?> _askText(
  BuildContext context, {
  required String title,
  required String label,
  String initial = '',
  required String confirm,
  int maxLines = 1,
}) async {
  final c = TextEditingController(text: initial);
  final l = context.l10n;
  final r = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextField(
        key: const Key('dialog.text'),
        controller: c,
        autofocus: true,
        maxLines: maxLines,
        decoration: InputDecoration(labelText: label),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.workspaceCancel),
        ),
        FilledButton(
          key: const Key('dialog.text.ok'),
          onPressed: () => Navigator.pop(context, c.text.trim()),
          child: Text(confirm),
        ),
      ],
    ),
  );
  c.dispose();
  return (r == null || r.isEmpty) ? null : r;
}

// ---------------------------------------------------------------------------------------------
// Branches

enum _Pending { commit, discard }

class BranchesTab extends ConsumerStatefulWidget {
  const BranchesTab({super.key});

  @override
  ConsumerState<BranchesTab> createState() => _BranchesTabState();
}

class _BranchesTabState extends ConsumerState<BranchesTab> {
  late Future<List<VcsBranchDto>> _branches = _load();

  Future<List<VcsBranchDto>> _load() async {
    final root = ref.read(activeWorkspaceRootProvider);
    return root == null
        ? const []
        : ref.read(vcsServiceProvider).branches(root);
  }

  void _reload() => setState(() {
    _branches = _load();
  });

  Future<void> _do(Future<void> Function() f) async {
    try {
      await f();
    } catch (e) {
      if (mounted) _snack(context, vcsErrorText(e));
    }
    if (mounted) _reload();
  }

  /// Commits or discards the open changes first (asks); `false` if cancelled.
  Future<bool> _clean() async {
    final l = context.l10n;
    final dirtyEditor = ref.read(projectProvider).dirty;
    final changes = ref.read(syncProvider).status?.changes ?? const [];
    if (!dirtyEditor && changes.isEmpty) return true;
    final choice = await showDialog<_Pending>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('dialog.branchUnsaved'),
        title: Text(l.workspaceBranchUnsavedTitle),
        content: Text(l.workspaceBranchUnsavedMessage),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l.workspaceCancel),
          ),
          TextButton(
            key: const Key('dialog.branchUnsaved.discard'),
            onPressed: () => Navigator.pop(context, _Pending.discard),
            child: Text(l.workspaceDiscardConfirm),
          ),
          FilledButton(
            key: const Key('dialog.branchUnsaved.commit'),
            onPressed: () => Navigator.pop(context, _Pending.commit),
            child: Text(l.workspaceCommitButton),
          ),
        ],
      ),
    );
    final sync = ref.read(syncProvider.notifier);
    switch (choice) {
      case _Pending.commit:
        if (dirtyEditor) {
          final save = ref.read(projectActionsProvider).save;
          if (save != null && !await save()) return false;
        }
        await sync.commitNow();
        return true;
      case _Pending.discard:
        await sync.discardChanges();
        return true;
      case null:
        return false;
    }
  }

  Future<void> _switch(String name) => _do(() async {
    if (!await _clean()) return;
    await ref.read(syncProvider.notifier).switchBranch(name);
    // The editor's unsaved edits were discarded or saved; show the branch's state.
    final path = ref.read(projectProvider).path;
    if (path != null && await File(path).exists()) {
      ref
          .read(projectProvider.notifier)
          .open(await File(path).readAsString(), path);
    }
  });

  Future<void> _create() async {
    final l = context.l10n;
    final name = await _askText(
      context,
      title: l.workspaceBranchNewTitle,
      label: l.workspaceBranchNameLabel,
      confirm: l.workspaceBranchCreate,
    );
    if (name == null) return;
    await _do(() async {
      await ref
          .read(syncProvider.notifier)
          .run(
            (root, _) => ref.read(vcsServiceProvider).createBranch(root, name),
          );
    });
    if (mounted) await _switch(name);
  }

  Future<void> _merge(String name) => _do(() async {
    final o = await ref.read(syncProvider.notifier).mergeBranch(name);
    if (!mounted) return;
    if (o.kind == VcsPullKindDto.conflicts) {
      await resolveConflicts(context, ref);
    }
    await reloadOpenProject(ref);
  });

  Future<void> _delete(String name) async {
    final l = context.l10n;
    if (!await _confirm(
      context,
      l.workspaceBranchDeleteTitle(name),
      l.workspaceBranchDeleteMessage,
      l.workspaceBranchDelete,
    )) {
      return;
    }
    await _do(
      () => ref
          .read(syncProvider.notifier)
          .run(
            (root, _) => ref.read(vcsServiceProvider).deleteBranch(root, name),
          ),
    );
  }

  /// Pull request from branch [name] into [base]: on GitHub with a stored sign-in it is
  /// created directly (title and text asked first), elsewhere the host's compare page opens.
  Future<void> _pullRequest(String name, String base) => _do(() async {
    final l = context.l10n;
    final repo = gitHubRepoOf(ref.read(syncProvider).status?.remoteUrl);
    final creds = repo == null
        ? null
        : await ref.read(syncProvider.notifier).credentials();
    if (repo != null && creds != null) {
      if (!mounted) return;
      final r = await showDialog<PullRequestText>(
        context: context,
        builder: (_) => PullRequestDialog(branch: name, base: base),
      );
      if (r == null) return;
      if (r.create) {
        final url = await ref
            .read(gitHubApiProvider)
            .createPullRequest(
              repo: repo,
              token: creds.token,
              head: name,
              base: base,
              title: r.title,
              body: r.body,
            );
        if (mounted) _snack(context, l.workspacePullRequestCreated);
        await ref.read(openExternalProvider)(url);
        return;
      }
    }
    final root = ref.read(activeWorkspaceRootProvider)!;
    final url = await ref
        .read(vcsServiceProvider)
        .pullRequestUrl(root, name, base);
    if (url == null) {
      if (mounted) _snack(context, l.workspacePullRequestNone);
      return;
    }
    await ref.read(openExternalProvider)(url);
  });

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final current = ref.watch(syncProvider.select((s) => s.status?.branch));
    return FutureBuilder<List<VcsBranchDto>>(
      future: _branches,
      builder: (context, snap) {
        if (snap.hasError) {
          return Center(child: Text(vcsErrorText(snap.error!)));
        }
        final list = snap.data;
        if (list == null) {
          return const Center(child: CircularProgressIndicator());
        }
        return ListView(
          padding: const EdgeInsets.all(8),
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                key: const Key('workspace.branch.new'),
                onPressed: _create,
                icon: const Icon(Icons.add),
                label: Text(l.workspaceBranchNewTitle),
              ),
            ),
            for (final b in list)
              ListTile(
                key: Key('workspace.branch.${b.name}'),
                leading: Icon(b.current ? Icons.check : Icons.call_split),
                title: Text(b.name),
                subtitle: Text(
                  b.remoteOnly
                      ? l.workspaceBranchRemoteOnly
                      : b.hasUpstream
                      ? l.workspaceBranchOnRemote
                      : l.workspaceBranchLocal,
                ),
                trailing: b.current
                    ? null
                    : PopupMenuButton<String>(
                        key: Key('workspace.branch.${b.name}.menu'),
                        onSelected: (a) => switch (a) {
                          'switch' => _switch(b.name),
                          'merge' => _merge(b.name),
                          'delete' => _delete(b.name),
                          _ => _pullRequest(b.name, current ?? 'main'),
                        },
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            value: 'switch',
                            child: Text(l.workspaceBranchSwitch),
                          ),
                          if (!b.remoteOnly)
                            PopupMenuItem(
                              value: 'merge',
                              child: Text(
                                l.workspaceBranchMerge(current ?? '-'),
                              ),
                            ),
                          if (!b.remoteOnly)
                            PopupMenuItem(
                              value: 'delete',
                              child: Text(l.workspaceBranchDelete),
                            ),
                          PopupMenuItem(
                            value: 'pr',
                            child: Text(l.workspacePullRequest),
                          ),
                        ],
                      ),
              ),
          ],
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------------------------
// History

/// Readable changes of one file as lines (`f_sw: 200 kHz → 250 kHz`).
Widget changeList(BuildContext context, List<VcsFileChangeDto> changes) {
  final l = context.l10n;
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final c in changes)
        Text(switch ((c.old, c.new_)) {
          (final String o, final String n) => l.workspaceChangeValue(
            c.path,
            o,
            n,
          ),
          (null, final String n) => l.workspaceChangeAdded(c.path, n),
          (final String o, null) => l.workspaceChangeRemoved(c.path, o),
          _ => c.path,
        }),
    ],
  );
}

class HistoryTab extends ConsumerStatefulWidget {
  const HistoryTab({super.key});

  @override
  ConsumerState<HistoryTab> createState() => _HistoryTabState();
}

class _HistoryTabState extends ConsumerState<HistoryTab> {
  /// `null`: the whole workspace; else a workspace file.
  String? _path;
  late Future<List<VcsCommitChangesDto>> _log = _load();

  Future<List<VcsCommitChangesDto>> _load() async {
    final root = ref.read(activeWorkspaceRootProvider);
    if (root == null) return const [];
    return ref.read(vcsServiceProvider).history(root, _path, 200);
  }

  void _scope(String? p) => setState(() {
    _path = p;
    _log = _load();
  });

  Future<void> _restore(VcsCommitChangesDto c) async {
    final l = context.l10n;
    final path = _path;
    if (path == null) return;
    if (!await _confirm(
      context,
      l.workspaceRestoreTitle,
      l.workspaceRestoreMessage(path, c.commit.summary),
      l.workspaceRestoreConfirm,
    )) {
      return;
    }
    try {
      await ref
          .read(syncProvider.notifier)
          .run(
            (root, cfg) => ref
                .read(vcsServiceProvider)
                .restore(root, c.commit.id, path, cfg.author),
          );
      await reloadOpenProject(ref);
      _scope(path);
    } catch (e) {
      if (mounted) _snack(context, vcsErrorText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final project = openProjectPath(ref);
    final vcs = ref.read(vcsServiceProvider);
    final parts = ref.watch(userLibraryProvider).value?.components ?? const [];
    final scopes = <String?, String>{
      null: l.workspaceHistoryAll,
      if (project != null) project: l.workspaceHistoryProject,
      for (final p in parts)
        vcs.libraryRecordPath(p.id): l.workspaceHistoryPart(p.id),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.all(8),
          child: DropdownButton<String?>(
            key: const Key('workspace.history.scope'),
            isExpanded: true,
            value: scopes.containsKey(_path) ? _path : null,
            items: [
              for (final e in scopes.entries)
                DropdownMenuItem(value: e.key, child: Text(e.value)),
            ],
            onChanged: _scope,
          ),
        ),
        Expanded(
          child: FutureBuilder<List<VcsCommitChangesDto>>(
            future: _log,
            builder: (context, snap) {
              if (snap.hasError) {
                return Center(child: Text(vcsErrorText(snap.error!)));
              }
              final list = snap.data;
              if (list == null) {
                return const Center(child: CircularProgressIndicator());
              }
              if (list.isEmpty) {
                return Center(child: Text(l.workspaceHistoryEmpty));
              }
              return ListView.builder(
                itemCount: list.length,
                itemBuilder: (context, i) {
                  final c = list[i];
                  return ExpansionTile(
                    key: Key('workspace.commit.$i'),
                    title: Text(c.commit.summary),
                    subtitle: Text(
                      l.workspaceCommitByline(
                        c.commit.author,
                        _time(context, c.commit.time),
                      ),
                    ),
                    childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    expandedCrossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final f in c.files) ...[
                        Text(
                          f.path,
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                        changeList(context, f.changes),
                      ],
                      if (_path != null && i > 0)
                        TextButton(
                          key: Key('workspace.commit.$i.restore'),
                          onPressed: () => _restore(c),
                          child: Text(l.workspaceRestoreConfirm),
                        ),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------------------------
// Versions

class VersionsTab extends ConsumerStatefulWidget {
  const VersionsTab({super.key});

  @override
  ConsumerState<VersionsTab> createState() => _VersionsTabState();
}

class _VersionsTabState extends ConsumerState<VersionsTab> {
  /// Released file: the open project's path, or `null` for the library.
  late String? _path = openProjectPath(ref);
  late Future<List<VcsTagDto>> _tags = _load();

  String get _prefix => ref.read(vcsServiceProvider).releasePrefix(_path ?? '');

  Future<List<VcsTagDto>> _load() async {
    final root = ref.read(activeWorkspaceRootProvider);
    if (root == null) return const [];
    return ref.read(vcsServiceProvider).tags(root, _prefix);
  }

  void _reload() => setState(() {
    _tags = _load();
  });

  Future<void> _release() async {
    final root = ref.read(activeWorkspaceRootProvider);
    if (root == null) return;
    final vcs = ref.read(vcsServiceProvider);
    try {
      final s = await vcs.nextVersions(root, _prefix);
      if (!mounted) return;
      final path = _path;
      final repo = gitHubRepoOf(ref.read(syncProvider).status?.remoteUrl);
      final creds = repo == null
          ? null
          : await ref.read(syncProvider.notifier).credentials();
      if (!mounted) return;
      final r = await showDialog<ReleaseChoice>(
        context: context,
        builder: (_) => ReleaseDialog(
          suggestion: s,
          prefix: _prefix,
          gitHub: creds != null,
          withReport:
              path != null &&
              ref.read(projectProvider).project.study.topology !=
                  Topology.circuit,
        ),
      );
      if (r == null) return;
      final rel = await ref
          .read(syncProvider.notifier)
          .release(_prefix, r.version, r.notes);
      if (!mounted) return;
      final l = context.l10n;
      _snack(
        context,
        rel.pushed || rel.pushError == null
            ? l.workspaceReleaseDone(rel.tag)
            : l.workspaceReleaseNotPushed(
                rel.tag,
                VcsFailure.of(rel.pushError!).message,
              ),
      );
      // Only for a tag that reached GitHub (see publishGitHubRelease).
      if (r.publish && rel.pushed && repo != null && creds != null) {
        final open = ref.read(openExternalProvider);
        try {
          final p = await publishGitHubRelease(
            ref,
            repo: repo,
            token: creds.token,
            root: root,
            tag: rel.tag,
            version: r.version,
            notes: r.notes,
            path: path,
          );
          if (p.attachError != null && mounted) {
            _snack(
              context,
              l.workspaceReleaseAttachFailed(vcsErrorText(p.attachError!)),
            );
          }
          await open(p.url);
        } catch (e) {
          // The version itself is released and pushed; only the page on GitHub is missing.
          if (mounted) {
            _snack(context, l.workspaceReleasePublishFailed(vcsErrorText(e)));
          }
        }
        if (!mounted) return;
      }
      _reload();
    } catch (e) {
      if (mounted) _snack(context, vcsErrorText(e));
    }
  }

  /// File of the released thing in the workspace (the library has many: none).
  String? get _file => _path;

  /// Opens version [t] of the project in the editor, read-only (it can be calculated; "Edit
  /// as copy" there makes it editable).
  Future<void> _view(VcsTagDto t) async {
    final root = ref.read(activeWorkspaceRootProvider);
    final file = _file;
    if (root == null || file == null) return;
    try {
      final text = await ref
          .read(vcsServiceProvider)
          .fileAt(root, t.name, file);
      if (!mounted || text == null) return;
      final confirm = ref.read(projectActionsProvider).confirmDiscard;
      if (confirm != null && !await confirm()) return;
      ref
          .read(projectProvider.notifier)
          .openVersion(
            text,
            t.version ?? t.name,
            origin: ref.read(projectProvider).path,
          );
      if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
    } catch (e) {
      if (mounted) _snack(context, vcsErrorText(e));
    }
  }

  Future<void> _compare(List<VcsTagDto> tags) async {
    final r = await showDialog<(String, String?)>(
      context: context,
      builder: (_) => CompareDialog(tags: tags),
    );
    if (r == null || !mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CompareVersionsPage(from: r.$1, to: r.$2, path: _file),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final project = openProjectPath(ref);
    return FutureBuilder<List<VcsTagDto>>(
      future: _tags,
      builder: (context, snap) {
        final tags = snap.data;
        return ListView(
          padding: const EdgeInsets.all(8),
          children: [
            SegmentedButton<bool>(
              key: const Key('workspace.versions.scope'),
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                  value: true,
                  enabled: project != null,
                  label: Text(l.workspaceVersionsProject),
                ),
                ButtonSegment(
                  value: false,
                  label: Text(l.workspaceVersionsLibrary),
                ),
              ],
              selected: {_path != null},
              onSelectionChanged: (s) {
                _path = s.first ? project : null;
                _reload();
              },
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  key: const Key('workspace.release'),
                  onPressed: _release,
                  icon: const Icon(Icons.sell_outlined),
                  label: Text(l.workspaceReleaseButton),
                ),
                if (tags != null && tags.isNotEmpty)
                  OutlinedButton.icon(
                    key: const Key('workspace.compare'),
                    onPressed: () => _compare(tags),
                    icon: const Icon(Icons.compare_arrows),
                    label: Text(l.workspaceCompareButton),
                  ),
              ],
            ),
            if (snap.hasError) Text(vcsErrorText(snap.error!)),
            if (tags == null && !snap.hasError)
              const Center(child: CircularProgressIndicator()),
            if (tags != null && tags.isEmpty) Text(l.workspaceVersionsEmpty),
            for (final t in tags ?? const <VcsTagDto>[])
              ListTile(
                key: Key('workspace.version.${t.name}'),
                leading: const Icon(Icons.sell_outlined),
                title: Text(t.version ?? t.name),
                subtitle: Text(
                  [
                    _time(context, t.time),
                    if (t.message.isNotEmpty) t.message,
                  ].join('\n'),
                ),
                trailing: _file == null
                    ? null
                    : IconButton(
                        tooltip: l.workspaceVersionView,
                        icon: const Icon(Icons.visibility_outlined),
                        onPressed: () => _view(t),
                      ),
              ),
          ],
        );
      },
    );
  }
}

/// Answer of [PullRequestDialog]: create it on GitHub with [title] and [body], or (`create`
/// = `false`) open the compare page in the browser instead.
typedef PullRequestText = ({bool create, String title, String body});

/// Title and description of a pull request from [branch] into [base].
class PullRequestDialog extends StatefulWidget {
  const PullRequestDialog({
    required this.branch,
    required this.base,
    super.key,
  });

  final String branch;
  final String base;

  @override
  State<PullRequestDialog> createState() => _PullRequestDialogState();
}

class _PullRequestDialogState extends State<PullRequestDialog> {
  late final _title = TextEditingController(text: widget.branch);
  final _body = TextEditingController();

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    PullRequestText answer(bool create) =>
        (create: create, title: _title.text.trim(), body: _body.text.trim());
    return AlertDialog(
      key: const Key('dialog.pullRequest'),
      title: Text(l.workspacePullRequestTitle(widget.branch, widget.base)),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const Key('dialog.pullRequest.title'),
                controller: _title,
                decoration: InputDecoration(
                  labelText: l.workspacePullRequestTitleLabel,
                ),
                onChanged: (_) => setState(() {}),
              ),
              TextField(
                key: const Key('dialog.pullRequest.body'),
                controller: _body,
                minLines: 2,
                maxLines: 6,
                decoration: InputDecoration(
                  labelText: l.workspacePullRequestBodyLabel,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.workspaceCancel),
        ),
        TextButton(
          key: const Key('dialog.pullRequest.browser'),
          onPressed: () => Navigator.pop(context, answer(false)),
          child: Text(l.workspacePullRequestBrowser),
        ),
        FilledButton(
          key: const Key('dialog.pullRequest.create'),
          onPressed: _title.text.trim().isEmpty
              ? null
              : () => Navigator.pop(context, answer(true)),
          child: Text(l.workspacePullRequestCreate),
        ),
      ],
    );
  }
}

/// Answer of [ReleaseDialog]; `publish`: also create a GitHub release.
typedef ReleaseChoice = ({String version, String notes, bool publish});

/// Version number (SemVer suggestion from the last tag) and release notes.
///
/// With [gitHub] (the remote is on GitHub and a sign-in is stored) a box offers a GitHub
/// release for the tag, for a project with the PDF report ([withReport]).
class ReleaseDialog extends StatefulWidget {
  const ReleaseDialog({
    required this.suggestion,
    required this.prefix,
    this.gitHub = false,
    this.withReport = false,
    super.key,
  });

  final VcsVersionSuggestionDto suggestion;
  final String prefix;
  final bool gitHub;
  final bool withReport;

  @override
  State<ReleaseDialog> createState() => _ReleaseDialogState();
}

class _ReleaseDialogState extends State<ReleaseDialog> {
  bool _publish = false;
  late final _version = TextEditingController(text: widget.suggestion.minor);
  final _notes = TextEditingController();

  @override
  void dispose() {
    _version.dispose();
    _notes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final s = widget.suggestion;
    return AlertDialog(
      key: const Key('dialog.release'),
      title: Text(l.workspaceReleaseTitle),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                s.last == null
                    ? l.workspaceReleaseFirst
                    : l.workspaceReleaseLast(s.last!),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  for (final v in {s.patch, s.minor, s.major})
                    ActionChip(
                      label: Text(v),
                      onPressed: () => setState(() => _version.text = v),
                    ),
                ],
              ),
              TextField(
                key: const Key('dialog.release.version'),
                controller: _version,
                decoration: InputDecoration(
                  labelText: l.workspaceReleaseVersionLabel,
                  helperText: l.workspaceReleaseTag(
                    '${widget.prefix}v${_version.text}',
                  ),
                ),
                onChanged: (_) => setState(() {}),
              ),
              TextField(
                key: const Key('dialog.release.notes'),
                controller: _notes,
                minLines: 2,
                maxLines: 6,
                decoration: InputDecoration(
                  labelText: l.workspaceReleaseNotesLabel,
                ),
              ),
              if (widget.gitHub)
                CheckboxListTile(
                  key: const Key('dialog.release.publish'),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: _publish,
                  onChanged: (v) => setState(() => _publish = v ?? false),
                  title: Text(l.workspaceReleasePublish),
                  subtitle: Text(
                    widget.withReport
                        ? l.workspaceReleasePublishReport
                        : l.workspaceReleasePublishNotes,
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.workspaceCancel),
        ),
        FilledButton(
          key: const Key('dialog.release.ok'),
          onPressed: RegExp(r'^\d+\.\d+\.\d+$').hasMatch(_version.text.trim())
              ? () => Navigator.pop(context, (
                  version: _version.text.trim(),
                  notes: _notes.text,
                  publish: _publish,
                ))
              : null,
          child: Text(l.workspaceReleaseButton),
        ),
      ],
    );
  }
}

/// Picks two versions to compare; `to` = `null` is the current state.
class CompareDialog extends StatefulWidget {
  const CompareDialog({required this.tags, super.key});

  final List<VcsTagDto> tags;

  @override
  State<CompareDialog> createState() => _CompareDialogState();
}

class _CompareDialogState extends State<CompareDialog> {
  late String _from = widget.tags.length > 1
      ? widget.tags[1].name
      : widget.tags.first.name;
  late String? _to = widget.tags.length > 1 ? widget.tags.first.name : null;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    String label(VcsTagDto t) => t.version ?? t.name;
    return AlertDialog(
      key: const Key('dialog.compare'),
      title: Text(l.workspaceCompareButton),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButtonFormField<String>(
            key: const Key('dialog.compare.from'),
            initialValue: _from,
            isExpanded: true,
            decoration: InputDecoration(labelText: l.workspaceCompareFrom),
            items: [
              for (final t in widget.tags)
                DropdownMenuItem(value: t.name, child: Text(label(t))),
            ],
            onChanged: (v) => setState(() => _from = v ?? _from),
          ),
          DropdownButtonFormField<String?>(
            key: const Key('dialog.compare.to'),
            initialValue: _to,
            isExpanded: true,
            decoration: InputDecoration(labelText: l.workspaceCompareTo),
            items: [
              DropdownMenuItem(
                value: null,
                child: Text(l.workspaceCompareCurrent),
              ),
              for (final t in widget.tags)
                DropdownMenuItem(value: t.name, child: Text(label(t))),
            ],
            onChanged: (v) => setState(() => _to = v),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.workspaceCancel),
        ),
        FilledButton(
          key: const Key('dialog.compare.ok'),
          onPressed: () => Navigator.pop(context, (_from, _to)),
          child: Text(l.workspaceCompareButton),
        ),
      ],
    );
  }
}

/// Parameter table of two versions with the changed values: path, before and after. Results
/// are not compared side by side here (they would need a recalculation of both versions).
class CompareVersionsPage extends ConsumerWidget {
  const CompareVersionsPage({
    required this.from,
    this.to,
    this.path,
    super.key,
  });

  final String from;
  final String? to;
  final String? path;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final root = ref.read(activeWorkspaceRootProvider);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          l.workspaceCompareTitle(from, to ?? l.workspaceCompareCurrent),
        ),
      ),
      body: root == null
          ? const SizedBox.shrink()
          : FutureBuilder<List<VcsFileDiffDto>>(
              future: ref.read(vcsServiceProvider).diff(root, from, to, path),
              builder: (context, snap) {
                if (snap.hasError) {
                  return Center(child: Text(vcsErrorText(snap.error!)));
                }
                final files = snap.data;
                if (files == null) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (files.isEmpty) {
                  return Center(child: Text(l.workspaceCompareSame));
                }
                return ListView(
                  padding: const EdgeInsets.all(8),
                  children: [
                    for (final f in files) ...[
                      Text(
                        f.path,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      if (f.changes.isEmpty)
                        Text(switch (f.status) {
                          VcsChangeStatusDto.added => l.workspaceFileAdded,
                          VcsChangeStatusDto.deleted => l.workspaceFileDeleted,
                          VcsChangeStatusDto.modified =>
                            l.workspaceFileModified,
                        }),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: DataTable(
                          key: Key('compare.table.${f.path}'),
                          columns: [
                            DataColumn(label: Text(l.workspaceCompareValue)),
                            DataColumn(label: Text(l.workspaceCompareBefore)),
                            DataColumn(label: Text(l.workspaceCompareAfter)),
                          ],
                          rows: [
                            for (final c in f.changes)
                              DataRow(
                                color: WidgetStatePropertyAll(
                                  Theme.of(context)
                                      .colorScheme
                                      .tertiaryContainer,
                                ),
                                cells: [
                                  DataCell(Text(c.path)),
                                  DataCell(Text(c.old ?? '–')),
                                  DataCell(Text(c.new_ ?? '–')),
                                ],
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                    if (path != null) ...[
                      Text(
                        l.compareResultsTitle,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 8),
                      _ResultsOfVersions(
                        root: root,
                        from: from,
                        to: to,
                        path: path!,
                      ),
                    ],
                  ],
                );
              },
            ),
    );
  }
}

/// Loads the project file [path] at [from] and at [to] (`null`: the working tree) and hands
/// both to [ResultsComparison].
class _ResultsOfVersions extends ConsumerStatefulWidget {
  const _ResultsOfVersions({
    required this.root,
    required this.from,
    required this.to,
    required this.path,
  });

  final String root;
  final String from;
  final String? to;
  final String path;

  @override
  ConsumerState<_ResultsOfVersions> createState() => _ResultsOfVersionsState();
}

class _ResultsOfVersionsState extends ConsumerState<_ResultsOfVersions> {
  late final Future<(String?, String?)> _files = _load();

  Future<(String?, String?)> _load() async {
    final vcs = ref.read(vcsServiceProvider);
    final w = widget;
    final before = await vcs.fileAt(w.root, w.from, w.path);
    final to = w.to;
    final after = to != null
        ? await vcs.fileAt(w.root, to, w.path)
        : await File('${w.root}${Platform.pathSeparator}${w.path}')
              .readAsString();
    return (before, after);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<(String?, String?)>(
    future: _files,
    builder: (context, snap) {
      if (snap.hasError) return Text(vcsErrorText(snap.error!));
      final files = snap.data;
      if (files == null) return const SizedBox.shrink();
      final (before, after) = files;
      if (before == null || after == null) {
        return Text(context.l10n.compareResultsMissing);
      }
      return ResultsComparison(before: before, after: after);
    },
  );
}

// ---------------------------------------------------------------------------------------------
// Team libraries

class TeamLibraryTab extends ConsumerWidget {
  const TeamLibraryTab({super.key});

  Future<void> _pin(
    BuildContext context,
    WidgetRef ref, [
    VcsPinnedLibraryDto? old,
  ]) async {
    final r = await showDialog<VcsPinnedLibraryDto>(
      context: context,
      builder: (_) => PinLibraryDialog(initial: old),
    );
    if (r == null || !context.mounted) return;
    await _change(context, ref, (root) async {
      final m = await ref.read(vcsServiceProvider).pinLibrary(root, r);
      // The user typed or confirmed the address here.
      await ref.read(syncProvider.notifier).trustLibrary(r.url);
      return m;
    });
  }

  /// Stores a sign-in for the host of a team library, then loads the libraries again.
  Future<void> _signIn(BuildContext context, WidgetRef ref, String host) async {
    final tokens = ref.read(tokenStoreProvider);
    try {
      final creds = await askCredentials(context, host);
      if (creds == null) return;
      await tokens.write(host, creds);
      ref.invalidate(teamLibrariesProvider);
    } catch (e) {
      if (context.mounted) _snack(context, vcsErrorText(e));
    }
  }

  Future<void> _signOut(WidgetRef ref, String host) async {
    await ref.read(tokenStoreProvider).delete(host);
    ref.invalidate(teamLibrariesProvider);
  }

  Future<void> _change(
    BuildContext context,
    WidgetRef ref,
    Future<VcsManifestDto> Function(String root) f,
  ) async {
    final sync = ref.read(syncProvider.notifier);
    try {
      await sync.run((root, _) => f(root));
      // The manifest is a workspace file: automatic mode commits it like a save.
      final root = ref.read(activeWorkspaceRootProvider);
      if (root != null) {
        await sync.afterSave(
          '$root${Platform.pathSeparator}jouleon-workspace.json',
        );
      }
      ref.invalidate(teamLibrariesProvider);
    } catch (e) {
      if (context.mounted) _snack(context, vcsErrorText(e));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final libs = ref.watch(teamLibrariesProvider);
    return ListView(
      padding: const EdgeInsets.all(8),
      children: [
        Text(l.workspaceTeamHint),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.icon(
            key: const Key('workspace.team.pin'),
            onPressed: () => _pin(context, ref),
            icon: const Icon(Icons.add_link),
            label: Text(l.workspaceTeamPin),
          ),
        ),
        ...libs.when(
          loading: () => [const Center(child: CircularProgressIndicator())],
          error: (e, _) => [Text(vcsErrorText(e))],
          data: (list) => [
            if (list.isEmpty) Text(l.workspaceTeamEmpty),
            for (final t in list) _card(context, ref, t),
          ],
        ),
      ],
    );
  }

  Widget _card(BuildContext context, WidgetRef ref, TeamLibraryEntry t) {
    final l = context.l10n;
    final pin = t.pin;
    final lib = t.library;
    final host = t.credentialsHost;
    final newer = lib?.newerTag;
    // The sign-in of the workspace's own remote is handled in the settings.
    final ownHost = remoteHost(ref.watch(syncProvider).status?.remoteUrl);
    final otherHost = host != null && host != ownHost;
    return Card(
      key: Key('workspace.team.${pin.name}'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l.workspaceTeamTitle(pin.name, pin.tag),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            Text(pin.url, style: Theme.of(context).textTheme.bodySmall),
            if (t.needsApproval) ...[
              const SizedBox(height: 8),
              Text(l.workspaceTeamApprove(librarySource(pin.url))),
              const SizedBox(height: 8),
              FilledButton(
                key: Key('workspace.team.${pin.name}.approve'),
                onPressed: () =>
                    ref.read(syncProvider.notifier).trustLibrary(pin.url),
                child: Text(l.workspaceTeamApproveButton),
              ),
            ],
            if (t.failure case final f?)
              Text(
                l.workspaceTeamFailed(vcsErrorText(f)),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (lib?.offline ?? false) Text(l.workspaceTeamOffline),
            if (newer != null)
              Row(
                children: [
                  Expanded(child: Text(l.workspaceTeamNewer(newer))),
                  TextButton(
                    key: Key('workspace.team.${pin.name}.update'),
                    onPressed: () => _change(
                      context,
                      ref,
                      (root) => ref
                          .read(vcsServiceProvider)
                          .pinLibrary(
                            root,
                            VcsPinnedLibraryDto(
                              name: pin.name,
                              url: pin.url,
                              tag: newer,
                            ),
                          ),
                    ),
                    child: Text(l.workspaceTeamUpdate),
                  ),
                ],
              ),
            if (lib != null) _TeamParts(json: lib.libraryJson),
            Wrap(
              spacing: 8,
              children: [
                if (otherHost && (t.failure?.authNeeded ?? false))
                  TextButton(
                    key: Key('workspace.team.${pin.name}.signIn'),
                    onPressed: () => _signIn(context, ref, host),
                    child: Text(l.workspaceTeamSignIn(host)),
                  ),
                if (otherHost && t.signedIn)
                  TextButton(
                    key: Key('workspace.team.${pin.name}.signOut'),
                    onPressed: () => _signOut(ref, host),
                    child: Text(l.workspaceTeamSignOut(host)),
                  ),
                TextButton(
                  onPressed: () => _pin(context, ref, pin),
                  child: Text(l.workspaceTeamEdit),
                ),
                TextButton(
                  onPressed: () => _change(
                    context,
                    ref,
                    (root) => ref
                        .read(vcsServiceProvider)
                        .unpinLibrary(root, pin.name),
                  ),
                  child: Text(l.workspaceTeamRemove),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The read-only parts of a team library.
class _TeamParts extends StatelessWidget {
  const _TeamParts({required this.json});

  final String? json;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final text = json;
    if (text == null) return Text(l.workspaceTeamNoParts);
    List<ComponentInfo> parts;
    try {
      parts = userLibraryComponents(userLibraryJson: text);
    } catch (e) {
      return Text(vcsErrorText(e));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l.workspaceTeamParts(parts.length)),
        for (final p in parts)
          ListTile(
            dense: true,
            leading: const Icon(Icons.lock_outline, size: 18),
            title: Text(p.id),
            subtitle: Text(p.description),
          ),
      ],
    );
  }
}

/// Name, URL and tag of a pinned library.
class PinLibraryDialog extends StatefulWidget {
  const PinLibraryDialog({this.initial, super.key});

  final VcsPinnedLibraryDto? initial;

  @override
  State<PinLibraryDialog> createState() => _PinLibraryDialogState();
}

class _PinLibraryDialogState extends State<PinLibraryDialog> {
  late final _name = TextEditingController(text: widget.initial?.name ?? '');
  late final _url = TextEditingController(text: widget.initial?.url ?? '');
  late final _tag = TextEditingController(
    text: widget.initial?.tag ?? 'library/v1.0.0',
  );

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _tag.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final userInfo =
        Uri.tryParse(_url.text.trim())?.userInfo.isNotEmpty ?? false;
    final ok =
        RegExp(r'^[A-Za-z0-9_\-][A-Za-z0-9_.\-]*$')
            .hasMatch(_name.text.trim()) &&
        _url.text.trim().isNotEmpty &&
        !userInfo &&
        _tag.text.trim().isNotEmpty;
    return AlertDialog(
      key: const Key('dialog.pin'),
      title: Text(l.workspaceTeamPin),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            key: const Key('dialog.pin.name'),
            controller: _name,
            enabled: widget.initial == null,
            decoration: InputDecoration(labelText: l.workspaceTeamNameLabel),
            onChanged: (_) => setState(() {}),
          ),
          TextField(
            key: const Key('dialog.pin.url'),
            controller: _url,
            decoration: InputDecoration(
              labelText: l.workspaceRemoteLabel,
              errorText: userInfo ? l.workspaceTeamUrlUserInfo : null,
              errorMaxLines: 4,
            ),
            onChanged: (_) => setState(() {}),
          ),
          TextField(
            key: const Key('dialog.pin.tag'),
            controller: _tag,
            decoration: InputDecoration(labelText: l.workspaceTeamTagLabel),
            onChanged: (_) => setState(() {}),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.workspaceCancel),
        ),
        FilledButton(
          key: const Key('dialog.pin.ok'),
          onPressed: ok
              ? () => Navigator.pop(
                  context,
                  VcsPinnedLibraryDto(
                    name: _name.text.trim(),
                    url: _url.text.trim(),
                    tag: _tag.text.trim(),
                  ),
                )
              : null,
          child: Text(l.workspaceTeamPinConfirm),
        ),
      ],
    );
  }
}

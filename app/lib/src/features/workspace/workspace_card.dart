// Settings → Workspace (Git support G4): create, clone or open a Git workspace, connect it to
// a remote, author, automatic or manual sync, sign-in (token for any host, GitHub device flow)
// and disconnect. Tokens go only into the key store ([TokenStore]).
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../crash_report.dart' show openExternalProvider;
import '../../platform.dart';
import '../../rust/api.dart';
import '../../widgets/outline_page.dart';
import '../assistant/assistant_settings.dart' show jouleonDataDir;
import '../datasheet/datasheet_import.dart' show userLibraryProvider;
import 'background_sync.dart' show backgroundSyncProvider;
import 'sync_controller.dart';
import 'sync_status_chip.dart' show openWorkspaceScreen;
import 'vcs_service.dart';
import 'workspace_config.dart';
import 'workspace_screen.dart';

/// Asks for a folder (desktop); `null` if cancelled. Replaced in widget tests.
final workspaceFolderPickerProvider = Provider<Future<String?> Function()>(
  (ref) =>
      () => getDirectoryPath(),
);

/// Default folder for a new or cloned workspace named [name]: `workspaces/<name>` in the app's
/// data folder (on Android the only place the app can use without a folder picker).
final defaultWorkspaceFolderProvider = Provider<String? Function(String name)>(
  (ref) => (name) {
    final d = jouleonDataDir();
    if (d == null) return null;
    final slug = name
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    final sep = Platform.pathSeparator;
    return '${d.path}${sep}workspaces$sep${slug.isEmpty ? 'workspace' : slug}';
  },
);

class WorkspaceCard extends ConsumerStatefulWidget {
  const WorkspaceCard({super.key});

  @override
  ConsumerState<WorkspaceCard> createState() => _WorkspaceCardState();
}

class _WorkspaceCardState extends ConsumerState<WorkspaceCard> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _remote = TextEditingController();
  SyncMode _mode = SyncMode.automatic;
  bool _background = false;
  bool _working = false;
  String? _error;
  String? _shownRoot;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _remote.dispose();
    super.dispose();
  }

  /// Takes the author and mode of the active workspace into the fields once.
  void _syncFields(SyncState s) {
    final c = s.config;
    if (c == null || c.root == _shownRoot) return;
    _shownRoot = c.root;
    _name.text = c.authorName;
    _email.text = c.authorEmail;
    _mode = c.mode;
    _background = c.background;
  }

  WorkspaceConfig get _draft => WorkspaceConfig(
    root: '',
    authorName: _name.text.trim(),
    authorEmail: _email.text.trim(),
    mode: _mode,
    background: _background,
  );

  Future<void> _busy(Future<void> Function() f) async {
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      await f();
    } catch (e) {
      if (mounted) setState(() => _error = vcsErrorText(e));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<String?> _folder(String name) async {
    if (isDesktopPlatform) {
      final picked = await ref.read(workspaceFolderPickerProvider)();
      if (picked != null) return picked;
    }
    return ref.read(defaultWorkspaceFolderProvider)(name);
  }

  Future<void> _create() async {
    final l = context.l10n;
    final r = await showDialog<(String, bool)>(
      context: context,
      builder: (_) => _NameFolderDialog(
        title: l.workspaceCreateTitle,
        label: l.workspaceNameLabel,
        confirm: l.workspaceCreateButton,
      ),
    );
    if (r == null) return;
    final (name, pick) = r;
    final root = pick
        ? await _folder(name)
        : ref.read(defaultWorkspaceFolderProvider)(name);
    if (root == null) return;
    await _busy(
      () => ref
          .read(syncProvider.notifier)
          .create(
            root: root,
            name: name,
            settings: _draft,
            userLibraryJson: ref.read(userLibraryProvider).value?.json,
          ),
    );
  }

  Future<void> _clone() async {
    final l = context.l10n;
    final r = await showDialog<(String, bool)>(
      context: context,
      builder: (_) => _NameFolderDialog(
        title: l.workspaceCloneTitle,
        label: l.workspaceRemoteLabel,
        confirm: l.workspaceCloneButton,
      ),
    );
    if (r == null) return;
    final (url, pick) = r;
    final name = url
        .split(RegExp(r'[/\\]'))
        .lastWhere((p) => p.isNotEmpty, orElse: () => 'workspace')
        .replaceAll(RegExp(r'\.git$'), '');
    final root = pick
        ? await _folder(name)
        : ref.read(defaultWorkspaceFolderProvider)(name);
    if (root == null) return;
    Future<void> run() => ref
        .read(syncProvider.notifier)
        .cloneFrom(url: url, root: root, settings: _draft);
    await _busy(() async {
      try {
        await run();
      } on Object catch (e) {
        // A private repository on a new device: sign in for its host, then clone again.
        final f = e is VcsFailure ? e : VcsFailure.of(e);
        final host = remoteHost(url);
        if (!f.authNeeded || host == null || !mounted) rethrow;
        final creds = await askCredentials(context, host);
        if (creds == null) rethrow;
        await ref.read(tokenStoreProvider).write(host.toLowerCase(), creds);
        await run();
      }
    });
  }

  Future<void> _openExisting() async {
    final root = await ref.read(workspaceFolderPickerProvider)();
    if (root == null) return;
    await _busy(
      () => ref.read(syncProvider.notifier).openExisting(root, _draft),
    );
  }

  Future<void> _saveSettings() async {
    final c = ref.read(syncProvider).config;
    if (c == null) return;
    await ref
        .read(syncProvider.notifier)
        .updateSettings(
          c.copyWith(
            authorName: _name.text.trim(),
            authorEmail: _email.text.trim(),
            mode: _mode,
            background: _background,
          ),
        );
  }

  Future<void> _signInToken(String? remoteUrl) async {
    final r = await showDialog<(String, VcsCredentialsDto)>(
      context: context,
      builder: (_) => TokenDialog(host: remoteHost(remoteUrl) ?? 'github.com'),
    );
    if (r == null) return;
    await _busy(() => ref.read(syncProvider.notifier).signIn(r.$1, r.$2));
  }

  Future<void> _signInGitHub() async {
    final creds = await showDialog<VcsCredentialsDto>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const DeviceFlowDialog(clientId: githubOAuthClientId),
    );
    if (creds == null) return;
    await _busy(
      () => ref.read(syncProvider.notifier).signIn('github.com', creds),
    );
  }

  Widget _authorFields(bool active) {
    final l = context.l10n;
    return Column(
      children: [
        TextField(
          key: const Key('workspace.authorName'),
          controller: _name,
          decoration: InputDecoration(labelText: l.workspaceAuthorNameLabel),
          onSubmitted: (_) => _saveSettings(),
          onTapOutside: active ? (_) => _saveSettings() : null,
        ),
        TextField(
          key: const Key('workspace.authorEmail'),
          controller: _email,
          decoration: InputDecoration(labelText: l.workspaceAuthorEmailLabel),
          onSubmitted: (_) => _saveSettings(),
          onTapOutside: active ? (_) => _saveSettings() : null,
        ),
        const SizedBox(height: 12),
        SegmentedButton<SyncMode>(
          key: const Key('workspace.mode'),
          showSelectedIcon: false,
          segments: [
            ButtonSegment(
              value: SyncMode.automatic,
              label: Text(l.workspaceModeAutomatic),
            ),
            ButtonSegment(
              value: SyncMode.manual,
              label: Text(l.workspaceModeManual),
            ),
          ],
          selected: {_mode},
          onSelectionChanged: (s) {
            setState(() => _mode = s.first);
            if (active) _saveSettings();
          },
        ),
        const SizedBox(height: 4),
        Text(
          _mode == SyncMode.automatic
              ? l.workspaceModeAutomaticHint
              : l.workspaceModeManualHint,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (ref.watch(backgroundSyncProvider).available &&
            _mode == SyncMode.automatic)
          SwitchListTile(
            key: const Key('workspace.background'),
            contentPadding: EdgeInsets.zero,
            title: Text(l.workspaceBackground),
            subtitle: Text(l.workspaceBackgroundHint),
            value: _background,
            onChanged: (v) {
              setState(() => _background = v);
              if (active) _saveSettings();
            },
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final s = ref.watch(syncProvider);
    _syncFields(s);
    final st = s.status;
    final children = <Widget>[
      OutlineHeading(l.workspaceCardTitle, level: 2),
      const SizedBox(height: 8),
    ];
    if (!s.active) {
      children.addAll([
        Text(l.workspaceCardHint),
        const SizedBox(height: 8),
        _authorFields(false),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton(
              key: const Key('workspace.create'),
              onPressed: _working ? null : _create,
              child: Text(l.workspaceCreateButton),
            ),
            OutlinedButton(
              key: const Key('workspace.clone'),
              onPressed: _working ? null : _clone,
              child: Text(l.workspaceCloneButton),
            ),
            if (isDesktopPlatform)
              TextButton(
                key: const Key('workspace.openExisting'),
                onPressed: _working ? null : _openExisting,
                child: Text(l.workspaceOpenExistingButton),
              ),
          ],
        ),
      ]);
    } else {
      final host = remoteHost(st?.remoteUrl);
      children.addAll([
        Text(
          l.workspaceActiveLine(st?.name ?? '', s.config!.root),
          key: const Key('workspace.active'),
        ),
        if (st?.branch != null) Text(l.workspaceStatusBranch(st!.branch!)),
        const SizedBox(height: 8),
        if (st?.remoteUrl != null)
          Text(
            l.workspaceRemoteLine(st!.remoteUrl!),
            key: const Key('workspace.remote'),
          )
        else
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('workspace.remoteUrl'),
                  controller: _remote,
                  decoration: InputDecoration(
                    labelText: l.workspaceRemoteLabel,
                    helperText: l.workspaceRemoteHint,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              TextButton(
                key: const Key('workspace.connect'),
                onPressed: _working
                    ? null
                    : () => _busy(
                        () => ref
                            .read(syncProvider.notifier)
                            .setRemote(_remote.text.trim()),
                      ),
                child: Text(l.workspaceConnectButton),
              ),
            ],
          ),
        const SizedBox(height: 8),
        _authorFields(true),
        const SizedBox(height: 12),
        Text(
          host == null
              ? l.workspaceSignInLocal
              : s.signedIn
              ? l.workspaceSignedIn(host)
              : l.workspaceNotSignedIn(host),
          key: const Key('workspace.signInState'),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton(
              key: const Key('workspace.signInToken'),
              onPressed: _working ? null : () => _signInToken(st?.remoteUrl),
              child: Text(l.workspaceSignInToken),
            ),
            // Device-flow tokens are GitHub tokens: only for remotes on github.com.
            if (githubOAuthClientId.isNotEmpty && host == 'github.com')
              OutlinedButton(
                key: const Key('workspace.signInGitHub'),
                onPressed: _working ? null : _signInGitHub,
                child: Text(l.workspaceSignInGitHub),
              ),
            if (s.signedIn)
              TextButton(
                key: const Key('workspace.signOut'),
                onPressed: () => ref.read(syncProvider.notifier).signOut(),
                child: Text(l.workspaceSignOut),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton(
              key: const Key('workspace.open'),
              onPressed: () => openWorkspaceScreen(context),
              child: Text(l.workspaceOpenButton),
            ),
            OutlinedButton(
              key: const Key('workspace.syncNow'),
              onPressed: s.busy
                  ? null
                  : () => ref.read(syncProvider.notifier).sync(),
              child: Text(l.workspaceSyncNow),
            ),
            TextButton(
              key: const Key('workspace.disconnect'),
              onPressed: () => ref.read(syncProvider.notifier).disconnect(),
              child: Text(l.workspaceDisconnect),
            ),
          ],
        ),
      ]);
    }
    if (_working) children.add(const LinearProgressIndicator());
    if (_error != null) {
      children.add(
        Text(
          _error!,
          key: const Key('workspace.error'),
          style: TextStyle(color: theme.colorScheme.error),
        ),
      );
    }
    return Card(
      key: const Key('settings.workspace'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: children,
        ),
      ),
    );
  }
}

/// A name or URL and "choose folder" (desktop) for create and clone.
class _NameFolderDialog extends StatefulWidget {
  const _NameFolderDialog({
    required this.title,
    required this.label,
    required this.confirm,
  });

  final String title;
  final String label;
  final String confirm;

  @override
  State<_NameFolderDialog> createState() => _NameFolderDialogState();
}

class _NameFolderDialogState extends State<_NameFolderDialog> {
  final _text = TextEditingController();
  bool _pick = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return AlertDialog(
      key: const Key('dialog.workspace'),
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            key: const Key('dialog.workspace.text'),
            controller: _text,
            autofocus: true,
            decoration: InputDecoration(labelText: widget.label),
            onChanged: (_) => setState(() {}),
          ),
          if (isDesktopPlatform)
            CheckboxListTile(
              key: const Key('dialog.workspace.pick'),
              contentPadding: EdgeInsets.zero,
              value: _pick,
              title: Text(l.workspaceChooseFolder),
              onChanged: (v) => setState(() => _pick = v ?? false),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.workspaceCancel),
        ),
        FilledButton(
          key: const Key('dialog.workspace.ok'),
          onPressed: _text.text.trim().isEmpty
              ? null
              : () => Navigator.pop(context, (_text.text.trim(), _pick)),
          child: Text(widget.confirm),
        ),
      ],
    );
  }
}

/// Asks for credentials for [host]: the GitHub device flow for github.com (when the OAuth
/// client id is set), a token otherwise. `null` when the user cancels.
Future<VcsCredentialsDto?> askCredentials(
  BuildContext context,
  String host,
) async {
  if (host == 'github.com' && githubOAuthClientId.isNotEmpty) {
    return showDialog<VcsCredentialsDto>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const DeviceFlowDialog(clientId: githubOAuthClientId),
    );
  }
  final r = await showDialog<(String, VcsCredentialsDto)>(
    context: context,
    builder: (_) => TokenDialog(host: host, fixedHost: true),
  );
  return r?.$2;
}

/// Personal access token for any host. The token field is obscured and never logged.
class TokenDialog extends StatefulWidget {
  const TokenDialog({required this.host, this.fixedHost = false, super.key});

  final String host;

  /// The token is stored for [host], which cannot be changed.
  final bool fixedHost;

  @override
  State<TokenDialog> createState() => _TokenDialogState();
}

class _TokenDialogState extends State<TokenDialog> {
  late final _host = TextEditingController(text: widget.host);
  final _user = TextEditingController();
  final _token = TextEditingController();

  @override
  void dispose() {
    _host.dispose();
    _user.dispose();
    _token.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final ok = _host.text.trim().isNotEmpty && _token.text.isNotEmpty;
    return AlertDialog(
      key: const Key('dialog.token'),
      title: Text(l.workspaceSignInToken),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(l.workspaceTokenHint),
          TextField(
            key: const Key('dialog.token.host'),
            controller: _host,
            enabled: !widget.fixedHost,
            decoration: InputDecoration(labelText: l.workspaceTokenHostLabel),
            onChanged: (_) => setState(() {}),
          ),
          TextField(
            key: const Key('dialog.token.user'),
            controller: _user,
            decoration: InputDecoration(labelText: l.workspaceTokenUserLabel),
          ),
          TextField(
            key: const Key('dialog.token.token'),
            controller: _token,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            decoration: InputDecoration(labelText: l.workspaceTokenLabel),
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
          key: const Key('dialog.token.ok'),
          onPressed: ok
              ? () => Navigator.pop(context, (
                  _host.text.trim().toLowerCase(),
                  VcsCredentialsDto(
                    username: _user.text.trim(),
                    token: _token.text,
                  ),
                ))
              : null,
          child: Text(l.workspaceSignInButton),
        ),
      ],
    );
  }
}

/// GitHub device flow: shows the user code, opens the verification page and polls with the
/// interval GitHub asks for. Returns the credentials, `null` if cancelled or failed.
class DeviceFlowDialog extends ConsumerStatefulWidget {
  const DeviceFlowDialog({required this.clientId, super.key});

  final String clientId;

  @override
  ConsumerState<DeviceFlowDialog> createState() => _DeviceFlowDialogState();
}

class _DeviceFlowDialogState extends ConsumerState<DeviceFlowDialog> {
  VcsDeviceCodeDto? _code;
  String? _message;
  bool _stopped = false;

  @override
  void initState() {
    super.initState();
    _run();
  }

  @override
  void dispose() {
    _stopped = true;
    super.dispose();
  }

  Future<void> _run() async {
    final vcs = ref.read(vcsServiceProvider);
    final l = currentL10n;
    try {
      final code = await vcs.deviceStart(widget.clientId);
      if (!mounted) return;
      setState(() => _code = code);
      var interval = code.interval;
      final deadline = DateTime.now().add(Duration(seconds: code.expiresIn));
      while (!_stopped && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(Duration(seconds: interval));
        if (_stopped || !mounted) return;
        final p = await vcs.devicePoll(widget.clientId, code.deviceCode);
        if (!mounted) return;
        switch (p.state) {
          case VcsDeviceStateDto.pending:
            break;
          case VcsDeviceStateDto.slowDown:
            interval = p.interval ?? interval + 5;
          case VcsDeviceStateDto.token:
            Navigator.pop(context, p.credentials);
            return;
          case VcsDeviceStateDto.denied:
            setState(() => _message = l.workspaceDeviceDenied);
            return;
          case VcsDeviceStateDto.expired:
            setState(() => _message = l.workspaceDeviceExpired);
            return;
        }
      }
      if (mounted && !_stopped) {
        setState(() => _message = l.workspaceDeviceExpired);
      }
    } catch (e) {
      if (mounted) setState(() => _message = vcsErrorText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final code = _code;
    return AlertDialog(
      key: const Key('dialog.device'),
      title: Text(l.workspaceSignInGitHub),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (code == null && _message == null) const LinearProgressIndicator(),
          if (code != null) ...[
            Text(l.workspaceDeviceHint(code.verificationUri)),
            const SizedBox(height: 8),
            SelectableText(
              code.userCode,
              key: const Key('dialog.device.code'),
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                FilledButton(
                  onPressed: () =>
                      ref.read(openExternalProvider)(code.verificationUri),
                  child: Text(l.workspaceDeviceOpen),
                ),
                TextButton(
                  onPressed: () =>
                      Clipboard.setData(ClipboardData(text: code.userCode)),
                  child: Text(l.workspaceDeviceCopy),
                ),
              ],
            ),
          ],
          if (_message != null) Text(_message!),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () {
            _stopped = true;
            Navigator.pop(context);
          },
          child: Text(l.workspaceCancel),
        ),
      ],
    );
  }
}

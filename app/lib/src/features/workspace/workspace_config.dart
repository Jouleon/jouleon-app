// Settings of the Git workspace (Git support G4): which folder, who commits, automatic or
// manual sync. Stored as JSON in the config folder; sign-in tokens never go there, only into
// the operating system's key store ([TokenStore]).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../rust/api.dart';
import '../project/project_io.dart' show jouleonConfigFile;

/// Public client id of the OAuth app "Jouleon" of the GitHub organisation jouleon, for "Sign in
/// with GitHub" (device flow; plan §9, decision 3). A client id is public (the app has no
/// client secret), so it lives in the code. The GitHub button is hidden when it is empty.
const githubOAuthClientId = 'Ov23li1Uxqwk0POrbIkW';

/// When the app syncs.
enum SyncMode {
  /// Commit on save, pull on start and when a project opens, push shortly after a save.
  automatic,

  /// Only the sync button: the user sees the changes and writes the message.
  manual,
}

/// The active workspace and its settings.
class WorkspaceConfig {
  const WorkspaceConfig({
    required this.root,
    this.authorName = '',
    this.authorEmail = '',
    this.mode = SyncMode.automatic,
    this.background = false,
  });

  /// Workspace folder (absolute).
  final String root;

  /// Author of commits and tags.
  final String authorName;
  final String authorEmail;

  final SyncMode mode;

  /// Android, automatic mode: also sync while the app is not on screen (background_sync.dart).
  /// Off until the user turns it on.
  final bool background;

  VcsAuthorDto get author => VcsAuthorDto(
    name: authorName.trim().isEmpty ? 'Jouleon' : authorName.trim(),
    email: authorEmail.trim().isEmpty
        ? 'jouleon@localhost'
        : authorEmail.trim(),
  );

  WorkspaceConfig copyWith({
    String? authorName,
    String? authorEmail,
    SyncMode? mode,
    bool? background,
  }) => WorkspaceConfig(
    root: root,
    authorName: authorName ?? this.authorName,
    authorEmail: authorEmail ?? this.authorEmail,
    mode: mode ?? this.mode,
    background: background ?? this.background,
  );

  Map<String, Object?> toJson() => {
    'root': root,
    'author_name': authorName,
    'author_email': authorEmail,
    'mode': mode.name,
    'background': background,
  };

  static WorkspaceConfig? fromJson(Object? data) {
    if (data is! Map || data['root'] is! String) return null;
    return WorkspaceConfig(
      root: data['root'] as String,
      authorName: data['author_name'] is String
          ? data['author_name'] as String
          : '',
      authorEmail: data['author_email'] is String
          ? data['author_email'] as String
          : '',
      mode: data['mode'] == SyncMode.manual.name
          ? SyncMode.manual
          : SyncMode.automatic,
      background: data['background'] == true,
    );
  }
}

/// Where [WorkspaceConfig] is kept.
abstract class WorkspaceConfigStore {
  Future<WorkspaceConfig?> load();

  /// Stores [config]; `null` forgets the workspace (its folder stays).
  Future<void> save(WorkspaceConfig? config);
}

/// `workspace.json` in the config folder. Does nothing under `flutter test`.
class JsonWorkspaceConfigStore implements WorkspaceConfigStore {
  const JsonWorkspaceConfigStore();

  File? _file() => Platform.environment.containsKey('FLUTTER_TEST')
      ? null
      : jouleonConfigFile('workspace.json');

  @override
  Future<WorkspaceConfig?> load() async {
    try {
      final f = _file();
      if (f == null || !await f.exists()) return null;
      return WorkspaceConfig.fromJson(jsonDecode(await f.readAsString()));
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> save(WorkspaceConfig? config) async {
    final f = _file();
    if (f == null) return;
    if (config == null) {
      if (await f.exists()) await f.delete();
      return;
    }
    await f.parent.create(recursive: true);
    await f.writeAsString(jsonEncode(config.toJson()), flush: true);
  }
}

/// No workspace ever (web demo).
class NoWorkspaceConfigStore implements WorkspaceConfigStore {
  const NoWorkspaceConfigStore();

  @override
  Future<WorkspaceConfig?> load() async => null;

  @override
  Future<void> save(WorkspaceConfig? config) async {}
}

/// Sign-in per Git host (user name and token), in the operating system's key store.
abstract class TokenStore {
  Future<VcsCredentialsDto?> read(String host);
  Future<void> write(String host, VcsCredentialsDto credentials);
  Future<void> delete(String host);
}

/// [TokenStore] on `flutter_secure_storage` (Windows Credential Manager, Secret Service on
/// Linux, Android Keystore). Does nothing under `flutter test`.
class SecureTokenStore implements TokenStore {
  const SecureTokenStore();

  static const _storage = FlutterSecureStorage();

  static bool get _off => Platform.environment.containsKey('FLUTTER_TEST');

  static String _key(String host) => 'jouleon.git.$host';

  @override
  Future<VcsCredentialsDto?> read(String host) async {
    if (_off) return null;
    try {
      final text = await _storage.read(key: _key(host));
      if (text == null) return null;
      final data = jsonDecode(text);
      if (data is! Map || data['token'] is! String) return null;
      return VcsCredentialsDto(
        username: data['username'] is String ? data['username'] as String : '',
        token: data['token'] as String,
      );
    } catch (_) {
      // A key store that cannot be read is treated as "not signed in"; the error text could
      // name the entry, so it is not shown or logged.
      return null;
    }
  }

  @override
  Future<void> write(String host, VcsCredentialsDto credentials) async {
    if (_off) return;
    await _storage.write(
      key: _key(host),
      value: jsonEncode({
        'username': credentials.username,
        'token': credentials.token,
      }),
    );
  }

  @override
  Future<void> delete(String host) async {
    if (_off) return;
    await _storage.delete(key: _key(host));
  }
}

final workspaceConfigStoreProvider = Provider<WorkspaceConfigStore>(
  (ref) => const JsonWorkspaceConfigStore(),
);

final tokenStoreProvider = Provider<TokenStore>(
  (ref) => const SecureTokenStore(),
);

/// Host of a remote URL for the key store (`github.com`); `null` for a local folder.
String? remoteHost(String? url) {
  if (url == null) return null;
  final u = Uri.tryParse(url.trim());
  if (u == null || (u.scheme != 'https' && u.scheme != 'http')) return null;
  return u.host.isEmpty ? null : u.host.toLowerCase();
}

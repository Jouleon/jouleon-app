// MCP server hosted by the desktop app (strategy §8): on/off, port, and the handover of the
// project open in the editor, so that an agent (e.g. Claude Code) sees the same project as
// the user, read-only, as `jouleon://project/current`.
//
// The server, its thread and every number it serves are on the Rust side (`jouleon-mcp`
// through `jouleon-ffi`); this controller only switches it and forwards the project JSON.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../platform.dart';
import '../../rust/api.dart';
import '../../private_file.dart';
import '../project/project_controller.dart';
import '../project/project_io.dart' show jouleonConfigFile;
import '../../messages.dart';

/// The bridge calls the controller uses; replaced by a fake in widget tests.
abstract interface class McpBackend {
  /// Port suggested in the settings.
  int get defaultPort;

  /// Starts (or restarts) the server on 127.0.0.1:[port] with bearer [token] (`null`: a new
  /// random one); throws the Rust error text.
  Future<McpServerInfo> start(int port, String? token);

  /// Stops the server.
  Future<void> stop();

  /// Hands over the editor's project as `.jouleon` JSON (`null`: none open).
  void setCurrentProject(String? json);
}

/// [McpBackend] backed by `jouleon-ffi`.
class RustMcpBackend implements McpBackend {
  const RustMcpBackend();

  @override
  int get defaultPort => mcpDefaultPort();

  @override
  Future<McpServerInfo> start(int port, String? token) =>
      mcpStart(port: port, token: token);

  @override
  Future<void> stop() => mcpStop();

  @override
  void setCurrentProject(String? json) => mcpSetCurrentProject(json: json);
}

final mcpBackendProvider = Provider<McpBackend>(
  (ref) => const RustMcpBackend(),
);

/// The user's MCP choice kept across app starts: switch position, port and the bearer token
/// (#214; `null` until the first start), so registered clients keep working after a restart.
typedef McpSettings = ({bool enabled, int port, String? token});

/// Persistent [McpSettings]; replaced by a fake in widget tests.
abstract interface class McpSettingsStore {
  /// The stored settings, `null` if none (first start) or unreadable.
  Future<McpSettings?> load();

  Future<void> save(McpSettings settings);
}

/// Stores the settings as JSON in [jouleonConfigFile] `mcp_server.json`. Does nothing under
/// `flutter test`, so tests never pick up (or change) the developer's own settings.
///
/// The file holds the bearer token, so only the user's account can read it
/// ([writePrivateFile]).
class JsonMcpSettingsStore implements McpSettingsStore {
  const JsonMcpSettingsStore({this.file});

  /// The settings file instead of the one in the config folder (tests).
  final File? file;

  File? _file() =>
      file ??
      (kIsWeb || Platform.environment.containsKey('FLUTTER_TEST')
          ? null
          : jouleonConfigFile('mcp_server.json'));

  /// Makes the file of an older version private at the start of the app, not only when the
  /// settings are opened.
  Future<void> protect() async {
    final f = _file();
    if (f != null) await makePrivate(f);
  }

  @override
  Future<McpSettings?> load() async {
    try {
      final f = _file();
      if (f == null || !await f.exists()) return null;
      await makePrivate(f);
      final data = jsonDecode(await f.readAsString());
      if (data is! Map) return null;
      final enabled = data['enabled'],
          port = data['port'],
          token = data['token'];
      if (enabled is! bool || port is! int || port < 0 || port > maxPort) {
        return null;
      }
      return (
        enabled: enabled,
        port: port,
        token: token is String && token.isNotEmpty ? token : null,
      );
    } catch (_) {
      return null; // A broken file only loses the convenience.
    }
  }

  @override
  Future<void> save(McpSettings settings) async {
    try {
      final f = _file();
      if (f == null) return;
      Map<String, Object?> data({required bool token}) => {
        'enabled': settings.enabled,
        'port': settings.port,
        if (token && settings.token != null) 'token': settings.token,
      };
      try {
        await writePrivateFile(f, jsonEncode(data(token: true)));
      } on FileSystemException {
        // No private file is possible here: keep the choice, but not the token.
        await writePrivateFile(
          f,
          jsonEncode(data(token: false)),
          secret: false,
        );
      }
    } catch (_) {
      // Never fail the switch because the settings could not be written.
    }
  }
}

final mcpSettingsStoreProvider = Provider<McpSettingsStore>(
  (ref) => const JsonMcpSettingsStore(),
);

/// Largest TCP port number.
const maxPort = 65535;

/// The command that registers the running server in Claude Code, with its bearer token.
String claudeAddCommand(String url, String token) =>
    'claude mcp add --transport http jouleon $url '
    '--header "Authorization: Bearer $token"';

/// Immutable snapshot of the MCP server settings.
class McpState {
  const McpState({
    required this.port,
    this.token,
    this.info,
    this.busy = false,
    this.error,
  });

  /// Port to start on (0: a free port chosen by the system).
  final int port;

  /// Bearer token for the next start (`null`: a new one is created), kept across app starts.
  final String? token;

  /// The running server, `null` while it is off.
  final McpServerInfo? info;

  /// `true` while starting or stopping.
  final bool busy;

  /// Error text of the last start, `null` if it worked.
  final String? error;

  bool get running => info != null;

  McpState copyWith({
    int? port,
    String? Function()? token,
    McpServerInfo? Function()? info,
    bool? busy,
    String? Function()? error,
  }) => McpState(
    port: port ?? this.port,
    token: token != null ? token() : this.token,
    info: info != null ? info() : this.info,
    busy: busy ?? this.busy,
    error: error != null ? error() : this.error,
  );
}

final mcpProvider = NotifierProvider<McpController, McpState>(
  McpController.new,
);

/// Switches the server. It only runs if the user switched it on: now, or at an earlier app
/// start (the switch and port are stored, see [McpSettingsStore]). Desktop only; on mobile
/// it stays off.
class McpController extends Notifier<McpState> {
  McpBackend get _backend => ref.read(mcpBackendProvider);
  McpSettingsStore get _store => ref.read(mcpSettingsStoreProvider);

  /// Completes when the stored settings have been applied (tests wait for it).
  late Future<void> restored;

  @override
  McpState build() {
    // Every edit of the open project reaches the server while it runs.
    ref.listen(projectProvider, (_, next) {
      if (state.running) _push(next);
    });
    restored = isDesktopPlatform ? Future(_restore) : Future.value();
    return McpState(port: _backend.defaultPort);
  }

  Future<void> _restore() async {
    final s = await _store.load();
    if (s == null || state.running || state.busy) return;
    state = state.copyWith(port: s.port, token: () => s.token);
    // A failed restart (e.g. port taken) keeps the stored choice for the next start.
    if (s.enabled) await _setEnabled(true, persist: false);
  }

  void _save() => _store.save((
    enabled: state.running,
    port: state.port,
    token: state.token,
  ));

  /// Forwards the open project file (with its simulation section); one that cannot be
  /// serialised (inconsistent while being edited) is skipped, so the agent keeps the last
  /// consistent version.
  void _push(ProjectState s) {
    try {
      _backend.setCurrentProject(projectFileToJson(file: s.file));
    } catch (_) {}
  }

  /// Sets the port for the next start. Ignored while the server runs or for invalid ports.
  void setPort(int port) {
    if (state.running || port < 0 || port > maxPort) return;
    state = state.copyWith(port: port, error: () => null);
    _save();
  }

  /// Starts or stops the server.
  Future<void> setEnabled(bool enabled) => _setEnabled(enabled, persist: true);

  /// Replaces the bearer token by a new random one (clients registered with the old token
  /// stop working). A running server is restarted with the new token.
  Future<void> renewToken() async {
    if (state.busy) return;
    state = state.copyWith(token: () => null);
    if (state.running && isDesktopPlatform) {
      state = state.copyWith(busy: true, error: () => null);
      try {
        final info = await _backend.start(state.port, null);
        state = state.copyWith(
          info: () => info,
          token: () => info.token,
          busy: false,
        );
      } catch (e) {
        state = state.copyWith(
          info: () => null,
          busy: false,
          error: () => localizedError(e),
        );
      }
    }
    _save();
  }

  Future<void> _setEnabled(bool enabled, {required bool persist}) async {
    if (state.busy || enabled == state.running || !isDesktopPlatform) return;
    state = state.copyWith(busy: true, error: () => null);
    if (enabled) {
      _push(ref.read(projectProvider));
      try {
        final info = await _backend.start(state.port, state.token);
        state = state.copyWith(
          info: () => info,
          token: () => info.token,
          busy: false,
        );
        // A new token must be stored even when the switch itself is not persisted.
        if (!persist) _save();
      } catch (e) {
        state = state.copyWith(busy: false, error: () => localizedError(e));
      }
    } else {
      await _backend.stop();
      state = state.copyWith(info: () => null, busy: false);
    }
    if (persist) _save();
  }
}

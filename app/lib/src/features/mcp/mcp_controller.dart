// MCP server hosted by the desktop app (strategy §8): on/off, port, and the handover of the
// project open in the editor, so that an agent (e.g. Claude Code) sees the same project as
// the user, read-only, as `jouleon://project/current`.
//
// The server, its thread and every number it serves are on the Rust side (`jouleon-mcp`
// through `jouleon-ffi`); this controller only switches it and forwards the project JSON.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../rust/api.dart';
import '../project/project_controller.dart';

/// The bridge calls the controller uses; replaced by a fake in widget tests.
abstract interface class McpBackend {
  /// Port suggested in the settings.
  int get defaultPort;

  /// Starts (or restarts) the server on 127.0.0.1:[port]; throws the Rust error text.
  Future<McpServerInfo> start(int port);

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
  Future<McpServerInfo> start(int port) => mcpStart(port: port);

  @override
  Future<void> stop() => mcpStop();

  @override
  void setCurrentProject(String? json) => mcpSetCurrentProject(json: json);
}

final mcpBackendProvider = Provider<McpBackend>(
  (ref) => const RustMcpBackend(),
);

/// Largest TCP port number.
const maxPort = 65535;

/// The command that registers the running server in Claude Code.
String claudeAddCommand(String url) =>
    'claude mcp add --transport http jouleon $url';

/// Immutable snapshot of the MCP server settings.
class McpState {
  const McpState({
    required this.port,
    this.info,
    this.busy = false,
    this.error,
  });

  /// Port to start on (0: a free port chosen by the system).
  final int port;

  /// The running server, `null` while it is off.
  final McpServerInfo? info;

  /// `true` while starting or stopping.
  final bool busy;

  /// Error text of the last start, `null` if it worked.
  final String? error;

  bool get running => info != null;

  McpState copyWith({
    int? port,
    McpServerInfo? Function()? info,
    bool? busy,
    String? Function()? error,
  }) => McpState(
    port: port ?? this.port,
    info: info != null ? info() : this.info,
    busy: busy ?? this.busy,
    error: error != null ? error() : this.error,
  );
}

final mcpProvider = NotifierProvider<McpController, McpState>(
  McpController.new,
);

/// Switches the server. Off at app start; it is never started without the user's switch.
class McpController extends Notifier<McpState> {
  McpBackend get _backend => ref.read(mcpBackendProvider);

  @override
  McpState build() {
    // Every edit of the open project reaches the server while it runs.
    ref.listen(projectProvider, (_, next) {
      if (state.running) _push(next.project);
    });
    return McpState(port: _backend.defaultPort);
  }

  /// Forwards [p]; a project that cannot be serialised (inconsistent while being edited) is
  /// skipped, so the agent keeps the last consistent version.
  void _push(ProjectDto p) {
    try {
      _backend.setCurrentProject(projectToJson(project: p));
    } catch (_) {}
  }

  /// Sets the port for the next start. Ignored while the server runs or for invalid ports.
  void setPort(int port) {
    if (state.running || port < 0 || port > maxPort) return;
    state = state.copyWith(port: port, error: () => null);
  }

  /// Starts or stops the server.
  Future<void> setEnabled(bool enabled) async {
    if (state.busy || enabled == state.running) return;
    state = state.copyWith(busy: true, error: () => null);
    if (enabled) {
      _push(ref.read(projectProvider).project);
      try {
        final info = await _backend.start(state.port);
        state = state.copyWith(info: () => info, busy: false);
      } catch (e) {
        state = state.copyWith(busy: false, error: () => e.toString());
      }
    } else {
      await _backend.stop();
      state = state.copyWith(info: () => null, busy: false);
    }
  }
}

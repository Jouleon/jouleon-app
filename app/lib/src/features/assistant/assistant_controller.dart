// State of the assistant panel: settings, the backend connection and the chat. Every number in
// an answer comes from the Rust tools; the controller only collects the streamed events.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../error_log.dart';
import '../../rust/api.dart';
import '../project/project_controller.dart';
import 'assistant_service.dart';
import 'assistant_settings.dart';

/// State of one tool call of an answer.
class ToolTrace {
  const ToolTrace({
    required this.id,
    required this.name,
    required this.argumentsJson,
    this.resultJson,
    this.isError = false,
  });

  final String id;
  final String name;

  /// Arguments, pretty-printed JSON.
  final String argumentsJson;

  /// Result as pretty-printed JSON (or the tool's error text); `null` while running.
  final String? resultJson;
  final bool isError;

  bool get running => resultJson == null;
}

enum TurnStatus { running, done, error, cancelled }

/// One user message and the assistant's reply.
class ChatTurn {
  const ChatTurn({
    required this.user,
    this.answer = '',
    this.tools = const [],
    this.unverified = const [],
    this.status = TurnStatus.running,
    this.error,
  });

  final String user;

  /// Streamed text while running; the final answer text when done (the unverified numbers'
  /// indices refer to it).
  final String answer;
  final List<ToolTrace> tools;
  final List<UnverifiedNumberDto> unverified;
  final TurnStatus status;

  /// Error message of a failed turn.
  final String? error;

  ChatTurn copyWith({
    String? answer,
    List<ToolTrace>? tools,
    List<UnverifiedNumberDto>? unverified,
    TurnStatus? status,
    String? error,
  }) => ChatTurn(
    user: user,
    answer: answer ?? this.answer,
    tools: tools ?? this.tools,
    unverified: unverified ?? this.unverified,
    status: status ?? this.status,
    error: error ?? this.error,
  );
}

enum ConnectionStatus { none, connecting, ready, failed }

/// The open project as the assistant gets it: its name and `.jouleon` text.
typedef AssistantProject = ({String name, String json});

/// The project of the "Project" page for the assistant, as it would be saved (with its
/// embedded components, unused ones dropped); `null` while it cannot be saved (invalid
/// inputs). Recomputed on every edit; tests without Rust override it.
final assistantProjectProvider = Provider<AssistantProject?>((ref) {
  final s = ref.watch(projectProvider);
  try {
    final json = projectFileToJson(
      file: ProjectFileDto(
        project: projectDropUnusedComponents(project: s.project),
        simulation: s.simulation,
      ),
    );
    return (name: s.project.name, json: json);
  } catch (_) {
    return null;
  }
});

class AssistantState {
  const AssistantState({
    this.settings = const AssistantSettings(),
    this.connection = ConnectionStatus.none,
    this.connectError,
    this.isLocal = true,
    this.backendName = '',
    this.turns = const [],
    this.panelOpen = false,
    this.projectName,
  });

  final AssistantSettings settings;
  final ConnectionStatus connection;
  final String? connectError;

  /// Of the current connection.
  final bool isLocal;
  final String backendName;
  final List<ChatTurn> turns;
  final bool panelOpen;

  /// Name of the open project the assistant sees; `null` if it gets none (no session yet,
  /// or the project cannot be saved).
  final String? projectName;

  bool get enabled => settings.mode != AssistantMode.off;

  bool get busy => turns.isNotEmpty && turns.last.status == TurnStatus.running;

  AssistantState copyWith({
    AssistantSettings? settings,
    ConnectionStatus? connection,
    String? Function()? connectError,
    bool? isLocal,
    String? backendName,
    List<ChatTurn>? turns,
    bool? panelOpen,
    String? Function()? projectName,
  }) => AssistantState(
    settings: settings ?? this.settings,
    connection: connection ?? this.connection,
    connectError: connectError != null ? connectError() : this.connectError,
    isLocal: isLocal ?? this.isLocal,
    backendName: backendName ?? this.backendName,
    turns: turns ?? this.turns,
    panelOpen: panelOpen ?? this.panelOpen,
    projectName: projectName != null ? projectName() : this.projectName,
  );
}

final assistantProvider = NotifierProvider<AssistantController, AssistantState>(
  AssistantController.new,
);

class AssistantController extends Notifier<AssistantState> {
  AssistantService get _service => ref.read(assistantServiceProvider);
  AssistantSettingsStore get _store => ref.read(assistantSettingsStoreProvider);

  AssistantConnection? _conn;
  Future<AssistantConnection?>? _connecting;
  StreamSubscription<AssistantEventDto>? _sub;

  /// Completes when the running [send] has ended (answer, error, cancel or [_stopListening]).
  Completer<void>? _done;

  /// Completes when the stored settings have been read (tests wait for it).
  late Future<void> restored;

  /// Language the open session was created for: the system instruction asks the model to
  /// answer in it. A change of the app language ends the session (see [_syncLanguage]).
  String? _connLanguage;

  /// `.jouleon` text last given to the connection (`null`: none given yet or cleared).
  String? _sentProject;

  /// The running [_syncProject]; [send] waits for it so the turn sees the project.
  Future<void> _projectSync = Future.value();

  @override
  AssistantState build() {
    ref.onDispose(_drop);
    // Every change of the open project reaches a running session at once.
    ref.listen(assistantProjectProvider, (_, p) {
      if (_conn != null) _syncProject(_conn!, p);
    });
    restored = Future.microtask(() async {
      final s = await _store.load();
      if (s != null) state = state.copyWith(settings: s);
    });
    return const AssistantState();
  }

  /// Stops receiving the running reply (its events would belong to a cleared chat).
  void _stopListening() {
    _sub?.cancel();
    _sub = null;
    final d = _done;
    _done = null;
    if (d != null && !d.isCompleted) d.complete();
  }

  /// Gives [c] the project [p] unless it already has that text.
  void _syncProject(AssistantConnection c, AssistantProject? p) {
    final json = p?.json;
    state = state.copyWith(projectName: () => p?.name);
    if (json == _sentProject) return;
    _sentProject = json;
    _projectSync = _projectSync.then((_) async {
      try {
        await c.setProject(json);
      } catch (e, st) {
        ErrorReporter.instance.reportFfi(e, st, 'assistant: send project');
        _sentProject = null;
        if (identical(c, _conn)) {
          state = state.copyWith(projectName: () => null);
        }
      }
    });
  }

  /// Ends the session (and the chat) if the app language changed since it was created: the
  /// language is part of the system instruction, which cannot be changed afterwards.
  void _syncLanguage() {
    if (_conn == null || _connLanguage == activeLanguageCode) return;
    _drop();
    state = state.copyWith(
      connection: ConnectionStatus.none,
      connectError: () => null,
      turns: const [],
    );
  }

  void _drop() {
    _stopListening();
    _connLanguage = null;
    _sentProject = null;
    _conn?.dispose();
    _conn = null;
    _connecting = null;
  }

  /// Applies and stores new settings. A change of backend ends the current session (and the
  /// chat); it is created again when needed.
  void updateSettings(AssistantSettings s) {
    final old = state.settings;
    if (!old.sameBackend(s)) {
      _drop();
      state = state.copyWith(
        connection: ConnectionStatus.none,
        connectError: () => null,
        turns: const [],
      );
    }
    state = state.copyWith(settings: s);
    _store.save(s);
    if (state.panelOpen && state.enabled && !old.sameBackend(s)) {
      unawaited(_ensureConnected());
    }
  }

  void setPanelOpen(bool open) {
    _syncLanguage();
    state = state.copyWith(panelOpen: open);
    if (open && state.enabled) unawaited(_ensureConnected());
  }

  void togglePanel() => setPanelOpen(!state.panelOpen);

  /// Retries a failed connection.
  Future<void> reconnect() async {
    _drop();
    state = state.copyWith(
      connection: ConnectionStatus.none,
      connectError: () => null,
    );
    await _ensureConnected();
  }

  Future<AssistantConnection?> _ensureConnected() {
    if (_conn != null) return Future.value(_conn);
    if (!state.enabled) return Future.value(null);
    return _connecting ??= _connect(state.settings);
  }

  Future<AssistantConnection?> _connect(AssistantSettings s) async {
    state = state.copyWith(
      connection: ConnectionStatus.connecting,
      connectError: () => null,
    );
    final language = activeLanguageCode;
    try {
      final c = await _service.connect(s);
      // Settings changed while loading: this session is stale.
      if (!identical(state.settings, s) && !state.settings.sameBackend(s)) {
        c.dispose();
        return null;
      }
      _conn = c;
      _connLanguage = language;
      state = state.copyWith(
        connection: ConnectionStatus.ready,
        isLocal: c.isLocal,
        backendName: c.backendName,
      );
      _syncProject(c, ref.read(assistantProjectProvider));
      return c;
    } catch (e) {
      _connecting = null;
      state = state.copyWith(
        connection: ConnectionStatus.failed,
        connectError: () => _errorText(e),
      );
      return null;
    }
  }

  /// Sends [text] and streams the reply into the last turn.
  Future<void> send(String text) async {
    final t = text.trim();
    if (t.isEmpty || state.busy || !state.enabled) return;
    _syncLanguage();
    state = state.copyWith(
      turns: [
        ...state.turns,
        ChatTurn(user: t),
      ],
    );
    final c = await _ensureConnected();
    if (c == null) {
      _updateLast(
        (turn) => turn.copyWith(
          status: TurnStatus.error,
          error: state.connectError ?? currentL10n.assistantPanelNotConnected,
        ),
      );
      return;
    }
    // The turn answers about the project as it is now.
    _syncProject(c, ref.read(assistantProjectProvider));
    await _projectSync;
    final done = _done = Completer<void>();
    _sub = c
        .send(t)
        .listen(
          _onEvent,
          onError: (Object e) {
            _updateLast(
              (turn) =>
                  turn.copyWith(status: TurnStatus.error, error: _errorText(e)),
            );
            _stopListening();
          },
          onDone: () {
            // A stream that ended without a final event (should not happen) ends the turn.
            _updateLast(
              (turn) => turn.status == TurnStatus.running
                  ? turn.copyWith(status: TurnStatus.cancelled)
                  : turn,
            );
            _stopListening();
          },
          cancelOnError: true,
        );
    await done.future;
  }

  void _onEvent(AssistantEventDto e) {
    switch (e.kind) {
      case AssistantEventKind.token:
        _updateLast((t) => t.copyWith(answer: t.answer + e.text));
      case AssistantEventKind.toolCallStarted:
        _updateLast(
          (t) => t.copyWith(
            tools: [
              ...t.tools,
              ToolTrace(
                id: e.toolCallId,
                name: e.toolName,
                argumentsJson: e.json,
              ),
            ],
          ),
        );
      case AssistantEventKind.toolCallFinished:
        _updateLast((t) {
          final tools = [...t.tools];
          final i = tools.lastIndexWhere(
            (x) => x.id == e.toolCallId && x.running,
          );
          final finished = ToolTrace(
            id: e.toolCallId,
            name: e.toolName,
            argumentsJson: i >= 0 ? tools[i].argumentsJson : '',
            resultJson: e.json,
            isError: e.toolError,
          );
          if (i >= 0) {
            tools[i] = finished;
          } else {
            tools.add(finished);
          }
          return t.copyWith(tools: tools);
        });
      case AssistantEventKind.answer:
        _updateLast(
          (t) => t.copyWith(
            answer: e.text,
            unverified: e.unverifiedNumbers,
            status: TurnStatus.done,
          ),
        );
      case AssistantEventKind.error:
        _updateLast((t) => t.copyWith(status: TurnStatus.error, error: e.text));
      case AssistantEventKind.cancelled:
        _updateLast((t) => t.copyWith(status: TurnStatus.cancelled));
      case AssistantEventKind.retry:
        // The streamed text of the last model turn is discarded and the model is asked
        // again (invented tool result, answer from a list without fetching the named
        // component, a "no tool fits" reply that names a tool, or an answer after a failed
        // tool call that was not repaired); e.text is for logs.
        _updateLast((t) => t.copyWith(answer: ''));
    }
  }

  void _updateLast(ChatTurn Function(ChatTurn) f) {
    if (state.turns.isEmpty) return;
    final turns = [...state.turns];
    turns[turns.length - 1] = f(turns.last);
    state = state.copyWith(turns: turns);
  }

  /// Cancels the running reply.
  void cancel() => _conn?.cancel();

  /// Clears the chat and the conversation in the backend.
  Future<void> clear() async {
    _conn?.cancel();
    _stopListening();
    state = state.copyWith(turns: const []);
    await _conn?.reset();
  }

  static String _errorText(Object e) {
    final s = e.toString();
    for (final p in ['AnyhowException(', 'Exception: ']) {
      if (s.startsWith(p)) {
        final rest = s.substring(p.length);
        return p.endsWith('(') && rest.endsWith(')')
            ? rest.substring(0, rest.length - 1)
            : rest;
      }
    }
    return s;
  }
}

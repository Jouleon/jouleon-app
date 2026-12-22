// State of the assistant panel: settings, the backend connection and the chat. Every number in
// an answer comes from the Rust tools; the controller only collects the streamed events.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../error_log.dart';
import '../../rust/api.dart';
import '../../rust/app_actions.dart';
import '../../shell/app_action_host.dart';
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

  Map<String, Object?> toJson(int maxResult) => {
    'id': id,
    'name': name,
    'arguments': argumentsJson,
    if (resultJson case final r?)
      'result': r.length > maxResult ? '${r.substring(0, maxResult)} …' : r,
    'error': isError,
  };

  static ToolTrace fromJson(Map<Object?, Object?> json) => ToolTrace(
    id: '${json['id']}',
    name: '${json['name']}',
    argumentsJson: '${json['arguments'] ?? ''}',
    // A call that was running when the app ended has no result.
    resultJson: '${json['result'] ?? ''}',
    isError: json['error'] == true,
  );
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
    this.local,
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

  /// Whether a model on this device answered; `null` if none did.
  final bool? local;

  ChatTurn copyWith({
    String? answer,
    List<ToolTrace>? tools,
    List<UnverifiedNumberDto>? unverified,
    TurnStatus? status,
    String? error,
    bool? local,
  }) => ChatTurn(
    user: user,
    answer: answer ?? this.answer,
    tools: tools ?? this.tools,
    unverified: unverified ?? this.unverified,
    status: status ?? this.status,
    error: error ?? this.error,
    local: local ?? this.local,
  );

  /// Stored form (saved conversations); a tool result longer than [maxResult] characters is
  /// cut.
  Map<String, Object?> toJson(int maxResult) => {
    'user': user,
    'answer': answer,
    'tools': [for (final t in tools) t.toJson(maxResult)],
    'unverified': [
      for (final n in unverified)
        {'text': n.text, 'value': n.value, 'start': n.start, 'end': n.end},
    ],
    'status': status.name,
    'error': ?error,
    'local': ?local,
  };

  /// Reads [toJson]; a turn that was running when the app ended counts as cancelled.
  static ChatTurn fromJson(Map<Object?, Object?> json) {
    List<Map<Object?, Object?>> list(String key) => [
      if (json[key] case final List<Object?> l) ...l.whereType<Map>(),
    ];
    final status = TurnStatus.values
        .where((s) => s.name == json['status'])
        .firstOrNull;
    return ChatTurn(
      user: '${json['user'] ?? ''}',
      answer: '${json['answer'] ?? ''}',
      tools: [for (final t in list('tools')) ToolTrace.fromJson(t)],
      unverified: [
        for (final n in list('unverified'))
          if (n case {
            'text': final String text,
            'value': final num value,
            'start': final int start,
            'end': final int end,
          })
            UnverifiedNumberDto(
              text: text,
              value: value.toDouble(),
              start: start,
              end: end,
            ),
      ],
      status: status == null || status == TurnStatus.running
          ? TurnStatus.cancelled
          : status,
      error: json['error'] is String ? json['error'] as String : null,
      local: json['local'] is bool ? json['local'] as bool : null,
    );
  }
}

/// The part of [turns] that a model may get to continue the conversation: finished answers. A
/// model in the cloud gets none that a model on this device gave, because the user has not
/// sent those anywhere.
List<AssistantPastTurnDto> turnsForModel(
  List<ChatTurn> turns, {
  required bool local,
}) => [
  for (final t in turns)
    if (t.status == TurnStatus.done && (local || t.local == false))
      AssistantPastTurnDto(
        user: t.user,
        answer: t.answer,
        toolResults: [
          for (final x in t.tools)
            if (!x.isError && !x.running) x.resultJson!,
        ],
      ),
];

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

  /// Counts the ended sessions: one that ends while it is being loaded is not used.
  int _session = 0;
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
    ref.onDispose(() {
      _stopListening();
      _conn?.dispose();
    });
    // Every change of the open project reaches a running session at once.
    ref.listen(assistantProjectProvider, (_, p) {
      if (_conn != null) _syncProject(_conn!, p);
    });
    // With the conversation of the assistant layout the model can operate the app; a session
    // is made for one or the other.
    ref.listen(appActionHostProvider, (_, _) => _endSession());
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

  /// Ends the session if the app language changed since it was created: the language is part
  /// of the system instruction, which cannot be changed afterwards.
  void _syncLanguage() {
    if (_conn == null || _connLanguage == activeLanguageCode) return;
    _endSession();
  }

  /// Ends the session; the chat stays, and the next session continues it.
  void _endSession() {
    final open = _conn != null || _connecting != null;
    _drop();
    if (state.busy) {
      _updateLast((t) => t.copyWith(status: TurnStatus.cancelled));
    }
    if (open || state.connection != ConnectionStatus.none) {
      state = state.copyWith(
        connection: ConnectionStatus.none,
        connectError: () => null,
      );
    }
  }

  void _drop() {
    _session++;
    // An action of the running message must not wait for the user any more.
    if (_sub != null) ref.read(appActionHostProvider)?.stop();
    _stopListening();
    _connLanguage = null;
    _sentProject = null;
    _conn?.dispose();
    _conn = null;
    _connecting = null;
  }

  /// Applies and stores new settings. A change of backend ends the current session; it is
  /// created again when needed and continues the chat ([turnsForModel]).
  void updateSettings(AssistantSettings s) {
    final old = state.settings;
    if (!old.sameBackend(s)) _endSession();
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
    final session = _session;
    try {
      final c = await _service.connect(s);
      // Settings changed while loading: this session is stale.
      if (session != _session) {
        c.dispose();
        return null;
      }
      if (ref.read(appActionHostProvider) case final host?) {
        await c.setAppHost(host.run);
      }
      final past = turnsForModel(state.turns, local: c.isLocal);
      if (past.isNotEmpty) await c.restore(past);
      if (session != _session) {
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
      if (session != _session) return null;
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
        // Not if the session was ended on purpose while it was loading.
        (turn) => turn.status != TurnStatus.running
            ? turn
            : turn.copyWith(
                status: TurnStatus.error,
                error:
                    state.connectError ??
                    currentL10n.assistantPanelNotConnected,
              ),
      );
      return;
    }
    _updateLast((turn) => turn.copyWith(local: c.isLocal));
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
  void cancel() {
    _conn?.cancel();
    ref.read(appActionHostProvider)?.stop();
  }

  /// Clears the chat and the conversation in the backend.
  Future<void> clear() => setTurns(const []);

  /// Replaces the chat with [turns] (a saved conversation), which the backend then continues.
  /// A running reply is cancelled.
  Future<void> setTurns(List<ChatTurn> turns) async {
    if (state.busy) cancel();
    _stopListening();
    state = state.copyWith(turns: turns);
    final c = _conn;
    if (c == null) return;
    final past = turnsForModel(turns, local: c.isLocal);
    await (past.isEmpty ? c.reset() : c.restore(past));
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

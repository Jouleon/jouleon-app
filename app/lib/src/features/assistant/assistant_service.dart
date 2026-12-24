// Bridge calls of the assistant behind an interface, so widget tests use a fake without Rust.
// The conversation loop, the tools and the number guard run in Rust (`jouleon-ai` through
// `jouleon-ffi`); Dart only shows the events.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../rust/api.dart';
import '../../rust/app_actions.dart';
import '../../platform.dart';
import 'assistant_settings.dart';
import 'claude_code.dart';
import 'gemini_nano.dart';

/// A running conversation with one backend.
abstract interface class AssistantConnection {
  /// `true` if no data leaves the device.
  bool get isLocal;

  /// Display name of the backend.
  String get backendName;

  /// Answers [text]; the stream ends after an `answer`, `error` or `cancelled` event.
  Stream<AssistantEventDto> send(String text);

  /// Cancels the running message.
  void cancel();

  /// Gives the conversation the project open in the app (`.jouleon` text) or, with `null`,
  /// none; waits for a running message. Throws the Rust error text.
  Future<void> setProject(String? json);

  /// Clears the conversation.
  Future<void> reset();

  /// Continues the conversation [turns], oldest first; waits for a running message.
  Future<void> restore(List<AssistantPastTurnDto> turns);

  /// Lets the model operate the app: [run] performs one action and answers when it has ended.
  Future<void> setAppHost(
    Future<AppActionReplyDto> Function(AppActionDto action) run,
  );

  /// Releases the backend (and a loaded model).
  void dispose();
}

/// Creates connections and lists the static assistant data.
abstract interface class AssistantService {
  /// Creates a session for [settings]; throws the Rust error text.
  Future<AssistantConnection> connect(AssistantSettings settings);

  /// Recommended local models.
  List<RecommendedModelDto> recommendedModels();

  /// Example prompts in both languages.
  List<ExamplePromptDto> examplePrompts();
}

/// [AssistantService] backed by `jouleon-ffi`.
class RustAssistantService implements AssistantService {
  const RustAssistantService({this.nano, this.claudeCode});

  /// Gemini Nano client for the local assistant on Android; `null` = the platform channel.
  final GeminiNanoClient? nano;

  /// Claude Code client for the cloud assistant through the Claude subscription (desktop).
  final ClaudeCodeClient? claudeCode;

  @override
  Future<AssistantConnection> connect(AssistantSettings s) async {
    if (s.mode == AssistantMode.local &&
        s.localEngine == LocalEngine.geminiNano &&
        GeminiNanoClient.supported) {
      final client = nano ?? GeminiNanoClient();
      final model = s.nanoModel;
      final status = await client.checkStatus(model);
      if (!status.ready) throw StateError(status.message(currentL10n));
      final session = await assistantCreatePlatform(
        language: activeLanguageCode,
        modelName: model.label(currentL10n),
        tokenLimit: status.tokenLimit,
        generate: (request) => client.generate(model, request),
      );
      return RustConnection(session);
    }
    // Claude Code exists on desktop only; Android always uses the API key (issue #341).
    if (s.mode == AssistantMode.cloud &&
        s.cloudAccess == CloudAccess.subscription &&
        isDesktopPlatform) {
      final client = claudeCode ?? ClaudeCodeClient();
      final status = await client.checkStatus(s.claudeCodePath);
      if (!status.ready) throw StateError(status.message(currentL10n));
      final exe = status.executable!;
      final session = await assistantCreateClaudeCode(
        language: activeLanguageCode,
        model: s.cloudModel,
        cloudConsent: s.cloudAllowed,
        generate: (request) => client.generate(
          executable: exe,
          model: s.cloudModel,
          request: request,
        ),
      );
      return RustConnection(session, onCancel: client.cancel);
    }
    final session = await assistantCreate(
      config: AssistantConfigDto(
        backend: switch (s.mode) {
          AssistantMode.off => AssistantBackendKind.off,
          AssistantMode.local => AssistantBackendKind.local,
          AssistantMode.cloud => AssistantBackendKind.cloud,
        },
        modelPath: s.modelPath,
        nCtx: s.nCtx,
        nThreads: s.nThreads,
        cloudApiKey: s.mode == AssistantMode.cloud ? s.apiKey : null,
        cloudModel: s.cloudModel,
        language: activeLanguageCode,
        cloudConsent: s.cloudAllowed,
      ),
    );
    return RustConnection(session);
  }

  @override
  List<RecommendedModelDto> recommendedModels() => recommendedModels_();

  @override
  List<ExamplePromptDto> examplePrompts() {
    try {
      return assistantExamplePrompts();
    } catch (_) {
      return const [];
    }
  }
}

// The generated top-level function has the same name as the interface method.
List<RecommendedModelDto> recommendedModels_() => recommendedModels();

/// [AssistantConnection] on an [AssistantSession].
class RustConnection implements AssistantConnection {
  RustConnection(this._session, {void Function()? onCancel})
    : _onCancel = onCancel, // ignore: prefer_initializing_formals
      isLocal = _session.isLocal,
      backendName = _session.backendName;

  final AssistantSession _session;

  /// Ends work outside Rust (the running `claude` process).
  final void Function()? _onCancel;

  @override
  final bool isLocal;

  @override
  final String backendName;

  @override
  Stream<AssistantEventDto> send(String text) =>
      assistantSend(session: _session, text: text);

  @override
  void cancel() {
    assistantCancel(session: _session);
    _onCancel?.call();
  }

  @override
  Future<void> reset() => assistantReset(session: _session);

  @override
  Future<void> restore(List<AssistantPastTurnDto> turns) =>
      assistantRestore(session: _session, turns: turns);

  @override
  Future<void> setAppHost(
    Future<AppActionReplyDto> Function(AppActionDto action) run,
  ) => assistantSetAppHost(session: _session, run: run);

  @override
  Future<void> setProject(String? json) =>
      assistantSetProject(session: _session, projectJson: json);

  @override
  void dispose() {
    assistantCancel(session: _session);
    _onCancel?.call();
    _session.dispose();
  }
}

final assistantServiceProvider = Provider<AssistantService>(
  (ref) => RustAssistantService(
    nano: ref.watch(geminiNanoProvider),
    claudeCode: ref.watch(claudeCodeProvider),
  ),
);

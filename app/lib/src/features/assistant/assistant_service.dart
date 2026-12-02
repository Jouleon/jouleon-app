// Bridge calls of the assistant behind an interface, so widget tests use a fake without Rust.
// The conversation loop, the tools and the number guard run in Rust (`jouleon-ai` through
// `jouleon-ffi`); Dart only shows the events.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../rust/api.dart';
import 'assistant_settings.dart';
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
  const RustAssistantService({this.nano});

  /// Gemini Nano client for the local assistant on Android; `null` = the platform channel.
  final GeminiNanoClient? nano;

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
        generate: (request) => client.generate(model, request),
      );
      return _RustConnection(session);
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
    return _RustConnection(session);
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

class _RustConnection implements AssistantConnection {
  _RustConnection(this._session)
    : isLocal = _session.isLocal,
      backendName = _session.backendName;

  final AssistantSession _session;

  @override
  final bool isLocal;

  @override
  final String backendName;

  @override
  Stream<AssistantEventDto> send(String text) =>
      assistantSend(session: _session, text: text);

  @override
  void cancel() => assistantCancel(session: _session);

  @override
  Future<void> reset() => assistantReset(session: _session);

  @override
  Future<void> setProject(String? json) =>
      assistantSetProject(session: _session, projectJson: json);

  @override
  void dispose() {
    assistantCancel(session: _session);
    _session.dispose();
  }
}

final assistantServiceProvider = Provider<AssistantService>(
  (ref) => RustAssistantService(nano: ref.watch(geminiNanoProvider)),
);

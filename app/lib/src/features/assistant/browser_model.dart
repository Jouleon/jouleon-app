// The assistant's language model in the web demo: it runs in the visitor's browser and is loaded
// once, after the visitor has agreed to the download. Only the web demo provides one
// ([browserModelProvider], implementation in `web/web_llm_web.dart`). The assistant loop, the
// tools and the number guard stay in Rust (`assistant_create_chat`); the model writes the next
// reply.
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../rust/api.dart';
import 'assistant_controller.dart';
import 'assistant_service.dart';
import 'assistant_settings.dart';

/// Why the model cannot run in this browser.
enum BrowserModelProblem {
  /// No WebGPU, or no graphics card for it.
  webgpu,

  /// The device is too small for the model.
  device,

  /// The browser has too little space for the download.
  storage,
}

/// Progress of [BrowserModel.load]: the fraction (0..1) of the download, then of the preparation.
typedef BrowserModelProgress = ({double fraction, bool download});

/// A language model that runs in the browser.
abstract interface class BrowserModel {
  /// Display name, e.g. "MiniCPM5 2B".
  String get name;

  /// Size of the download in bytes.
  int get downloadBytes;

  /// Tokens that prompt and reply may use together.
  int get tokenLimit;

  /// Whether the model can run here (`problem` is `null`) and whether the browser has it already.
  /// Loads nothing.
  Future<({BrowserModelProblem? problem, bool stored})> check();

  /// Loads the model, from the network or from the browser's store; does nothing if it is loaded.
  /// Throws the reason if that fails; a [BrowserModelProblem] if the model cannot run here after
  /// all.
  Future<void> load(void Function(BrowserModelProgress) onProgress);

  /// Ends a running [load], which then throws.
  void cancelLoad();

  /// Writes the reply to [prompt]. Never throws: a failure is in [ChatReplyDto.error].
  Future<ChatReplyDto> chat(ChatPromptDto prompt);

  /// Stops the running [chat].
  void interrupt();

  /// Deletes the model from the browser.
  Future<void> remove();
}

/// The model of this build; `null` everywhere but in the web demo.
final browserModelProvider = Provider<BrowserModel?>((ref) => null);

@immutable
class BrowserModelState {
  const BrowserModelState({
    this.checked = false,
    this.problem,
    this.stored = false,
    this.progress,
  });

  /// Whether [BrowserModel.check] has answered.
  final bool checked;
  final BrowserModelProblem? problem;

  /// Whether the browser has the model.
  final bool stored;

  /// Of the running load; `null` if none is running.
  final BrowserModelProgress? progress;

  /// Whether the visitor can start it.
  bool get offered => checked && problem == null;
}

final browserModelStateProvider =
    NotifierProvider<BrowserModelController, BrowserModelState>(
      BrowserModelController.new,
    );

/// Checks, loads and deletes the model of [browserModelProvider], and switches the assistant on
/// and off with it.
class BrowserModelController extends Notifier<BrowserModelState> {
  BrowserModel? get _model => ref.read(browserModelProvider);
  AssistantController get _assistant => ref.read(assistantProvider.notifier);

  Future<void>? _loading;

  @override
  BrowserModelState build() {
    final model = ref.watch(browserModelProvider);
    if (model != null) Future.microtask(() => _check(model));
    return const BrowserModelState();
  }

  Future<void> _check(BrowserModel model) async {
    final ({BrowserModelProblem? problem, bool stored}) r;
    try {
      r = await model.check();
    } catch (_) {
      if (ref.mounted) {
        state = const BrowserModelState(
          checked: true,
          problem: BrowserModelProblem.webgpu,
        );
      }
      return;
    }
    if (!ref.mounted) return;
    state = BrowserModelState(
      checked: true,
      problem: r.problem,
      stored: r.stored,
    );
    // Agreed to on an earlier visit. It is loaded with the first question.
    if (r.stored) _switch(AssistantMode.local);
  }

  void _switch(AssistantMode mode) => _assistant.updateSettings(
    ref.read(assistantProvider).settings.copyWith(mode: mode),
  );

  /// The visitor agrees to the download: loads the model and then asks it [question], if any.
  Future<void> start([String? question]) async {
    if (!state.offered) return;
    _switch(AssistantMode.local);
    await (question == null
        ? _assistant.reconnect()
        : _assistant.send(question));
  }

  /// The visitor ends the load; the assistant is off again.
  void cancel() {
    _switch(AssistantMode.off);
    _model?.cancelLoad();
  }

  /// Loads the model if it is not loaded; used by the session and before every reply, because a
  /// browser can take the graphics card away.
  Future<void> ensureLoaded() => _loading ??= _load().whenComplete(() {
    _loading = null;
  });

  Future<void> _load() async {
    final model = _model!;
    void show(BrowserModelProgress? p, {bool? stored}) {
      if (!ref.mounted) return;
      state = BrowserModelState(
        checked: true,
        stored: stored ?? state.stored,
        progress: p,
      );
    }

    try {
      await model.load(show);
      show(null, stored: true);
    } on BrowserModelProblem catch (p) {
      if (ref.mounted) {
        state = BrowserModelState(checked: true, problem: p);
        _switch(AssistantMode.off);
      }
      rethrow;
    } catch (_) {
      show(null);
      rethrow;
    }
  }

  /// Deletes the model from the browser and switches the assistant off.
  Future<void> remove() async {
    _switch(AssistantMode.off);
    await _model?.remove();
    if (ref.mounted) state = const BrowserModelState(checked: true);
  }
}

/// [AssistantService] of the web demo: the model of [browserModelProvider].
class BrowserAssistantService extends RustAssistantService {
  const BrowserAssistantService(this._ref);

  final Ref _ref;

  @override
  Future<AssistantConnection> connect(AssistantSettings s) async {
    final model = _ref.read(browserModelProvider)!;
    final controller = _ref.read(browserModelStateProvider.notifier);
    await controller.ensureLoaded();
    final session = await assistantCreateChat(
      language: activeLanguageCode,
      modelName: model.name,
      tokenLimit: model.tokenLimit,
      generate: (prompt) async {
        try {
          await controller.ensureLoaded();
        } catch (e) {
          return ChatReplyDto(text: '', error: '$e', cancelled: false);
        }
        return model.chat(prompt);
      },
    );
    return RustConnection(session, onCancel: model.interrupt);
  }

  /// What the tools of a small model can answer.
  @override
  List<ExamplePromptDto> examplePrompts() {
    final l = currentL10n;
    return [
      for (final (id, prompt) in [
        ('demo-new', l.webDemoExampleNew),
        ('demo-change', l.webDemoExampleChange),
        ('demo-losses', l.webDemoExampleLosses),
      ])
        ExamplePromptDto(id: id, language: activeLanguageCode, prompt: prompt),
    ];
  }
}

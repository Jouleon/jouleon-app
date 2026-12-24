import 'dart:convert';
import 'dart:js_interop';

import '../../l10n/l10n.dart';
import '../features/assistant/browser_model.dart';
import '../rust/dart_calls.dart';

/// `app/web/webllm/assistant.js`, which holds the model's addresses and runs WebLLM in a worker.
extension type _Module._(JSObject _) implements JSObject {
  external JSPromise<_Check> check();
  external JSPromise<JSAny?> load(JSFunction onProgress);
  external void cancelLoad();
  external JSPromise<JSString> chat(String request);
  external void interrupt();
  external JSPromise<JSAny?> remove();
}

extension type _Check._(JSObject _) implements JSObject {
  external String get reason;
  external bool get stored;
  external bool get files;
}

extension type _Error._(JSObject _) implements JSObject {
  external String? get message;
}

/// The model in the browser.
BrowserModel? createBrowserModel() => _WebLlm();

class _WebLlm implements BrowserModel {
  Future<_Module>? _loadingModule;
  _Module? _module;

  /// A small file; WebLLM itself is imported by [load].
  Future<_Module> _import() => _loadingModule ??= () async {
    final url = Uri.base.resolve('webllm/assistant.js').toString();
    final m = await importModule(url.toJS).toDart;
    return _module = m as _Module;
  }();

  @override
  String get name => 'MiniCPM5 2B';

  /// As in assistant.js, which compares it with the free space.
  @override
  int get downloadBytes => 1440000000;

  /// Less than the window of 8192 tokens in assistant.js: the Rust side only estimates the length
  /// of a prompt, and the browser counts it.
  @override
  int get tokenLimit => 6000;

  @override
  Future<BrowserModelCheck> check() async {
    final r = await (await _import()).check().toDart;
    return (
      problem: switch (r.reason) {
        '' => null,
        'device' => BrowserModelProblem.device,
        'storage' => BrowserModelProblem.storage,
        _ => BrowserModelProblem.webgpu,
      },
      stored: r.stored,
      files: r.files,
    );
  }

  @override
  Future<void> load(void Function(BrowserModelProgress) onProgress) async {
    final m = await _import();
    try {
      await m
          .load(
            (JSNumber fraction, JSBoolean download) {
              onProgress((
                fraction: fraction.toDartDouble,
                download: download.toDart,
              ));
            }.toJS,
          )
          .toDart;
    } catch (e) {
      if (_message(e) == 'storage') throw BrowserModelProblem.storage;
      throw _LoadError(_text(e));
    }
  }

  @override
  void cancelLoad() => _module?.cancelLoad();

  @override
  Future<ChatReplyDto> chat(ChatPromptDto prompt) async {
    try {
      final reply = await (await _import())
          .chat(
            jsonEncode({
              'messages': [
                for (final m in prompt.messages)
                  {'role': m.role, 'content': m.content},
              ],
              'grammar': prompt.grammar,
              'maxTokens': prompt.maxTokens.toInt(),
              'temperature': prompt.temperature,
            }),
          )
          .toDart;
      final r = jsonDecode(reply.toDart) as Map<String, Object?>;
      return ChatReplyDto(
        text: r['text']! as String,
        cancelled: r['cancelled'] == true,
      );
    } catch (e) {
      return ChatReplyDto(text: '', error: _text(e), cancelled: false);
    }
  }

  @override
  void interrupt() => _module?.interrupt();

  @override
  Future<void> remove() async => (await _import()).remove().toDart;

  static String _text(Object e) => currentL10n.webDemoModelFailed(_message(e));

  /// The message of a JavaScript error.
  static String _message(Object e) {
    try {
      return (e as _Error).message ?? '$e';
    } catch (_) {
      return '$e'; // Not a JavaScript error.
    }
  }
}

/// Why the model did not load, for the visitor.
class _LoadError implements Exception {
  const _LoadError(this.message);

  final String message;

  @override
  String toString() => message;
}

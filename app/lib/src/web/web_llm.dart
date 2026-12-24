// The language model of the web demo's assistant (`features/assistant/browser_model.dart`): the
// web build runs it with WebLLM; the VM (desktop, Android, `flutter test`) has none.
export 'web_llm_stub.dart' if (dart.library.js_interop) 'web_llm_web.dart';

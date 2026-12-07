// Browser download of a generated file (web demo, v2.5.0). The web build uses
// `browser_file_web.dart`; on the VM (desktop, Android, `flutter test`) the stub throws, since
// the web services are never used there.
export 'browser_file_stub.dart'
    if (dart.library.js_interop) 'browser_file_web.dart';

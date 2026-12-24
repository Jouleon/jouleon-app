// What the web demo (v2.5.0) needs from the browser: downloads, new tabs and the question before
// the page is left with unsaved work. The web build uses
// `browser_file_web.dart`; the VM (desktop, Android, `flutter test`) gets a stub, since the web
// services are never used there.
export 'browser_file_stub.dart'
    if (dart.library.js_interop) 'browser_file_web.dart';

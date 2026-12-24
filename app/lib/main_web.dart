// Entry point of the web demo (v2.5.0): `flutter build web --wasm -t lib/main_web.dart`, see
// scripts/web/build.sh. The Rust core runs as WebAssembly in this browser tab; the page needs
// no server besides static files and sends no data anywhere. The assistant's language model is
// loaded from other sites once the visitor agrees (src/web/web_llm.dart).
import 'package:flutter/services.dart'
    show BrowserContextMenu, FontLoader, rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'src/about.dart';
import 'src/app.dart';
import 'src/error_log.dart';
import 'src/rust/frb_generated.dart';
import 'src/web/self_test.dart';
import 'src/web/web_services.dart';
import 'src/web/web_shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // No log file in the browser: errors are shown with their details only.
  final reporter = ErrorReporter(log: ErrorLog(directory: null));
  reporter.install();
  registerBundledLicenses();
  await Future.wait([
    RustLib.init(),
    _loadFallbackFonts(),
    // The app has menus of its own on the right button (schematic editor, tabs, text fields).
    BrowserContextMenu.disableContextMenu(),
  ]);
  reporter.version = appVersion();
  // `?selftest`: compare the WebAssembly core with the native build (scripts/web/e2e.js).
  if (Uri.base.queryParameters.containsKey('selftest')) {
    runSelfTest().catchError((Object e) {
      debugPrint('JOULEON_SELFTEST_FAILED $e');
      return '';
    });
  }
  runApp(
    ProviderScope(
      overrides: webDemoOverrides(),
      child: const JouleonApp(
        home: WebDemoShell(),
        fontFamilyFallback: _fallbackFonts,
      ),
    ),
  );
}

/// Bundled Noto fonts (assets/fonts, also used by the PDF report) as fallback for glyphs such
/// as arrows and math symbols. Without them Flutter web would fetch Noto fonts from
/// fonts.gstatic.com, and the demo must not load anything after start.
const _fallbackFonts = ['JouleonNotoSans', 'JouleonNotoSansMath'];

Future<void> _loadFallbackFonts() async {
  final sans = FontLoader(_fallbackFonts[0])
    ..addFont(rootBundle.load('assets/fonts/NotoSans-Regular.ttf'))
    ..addFont(rootBundle.load('assets/fonts/NotoSans-Bold.ttf'));
  final math = FontLoader(_fallbackFonts[1])
    ..addFont(rootBundle.load('assets/fonts/NotoSansMath-Regular.ttf'));
  await Future.wait([sans.load(), math.load()]);
}

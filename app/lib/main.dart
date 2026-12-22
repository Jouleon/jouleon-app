import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'src/about.dart';
import 'src/app.dart';
import 'src/crash_report.dart';
import 'src/error_log.dart';
import 'src/features/assistant/assistant_settings.dart';
import 'src/features/settings/language_settings.dart';
import 'src/features/settings/layout_settings.dart';
import 'src/features/settings/tab_settings.dart';
import 'src/platform_android.dart';
import 'src/rust/frb_generated.dart';
import 'src/shell/side_tabs.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Android: app directories come from the activity, before the data folder is used.
  await AndroidPlatform.init();
  // Unexpected errors go to `<data folder>/logs/jouleon.log` (rotated) and are shown with
  // their details; installed before the Rust library loads, so a failing load is logged too.
  final data = jouleonDataDir();
  final reporter = ErrorReporter(
    log: ErrorLog(
      directory: data == null
          ? null
          : Directory('${data.path}${Platform.pathSeparator}logs'),
    ),
  );
  reporter.install();
  registerBundledLicenses();
  await RustLib.init();
  reporter.version = appVersion();
  // Session marker, so the entries of one run can be told apart in the log.
  reporter.note(
    'app start: Jouleon ${reporter.version} · ${platformDescription()}',
  );
  // The stored interface language is read before the first frame (no flash of the wrong one).
  final language = await const JsonLanguageStore().load();
  // The pages shown in the navigation; Project, Schematic and Plot on first start.
  final tabs = await const JsonTabStore().load() ?? {...defaultVisibleTabs};
  // The window layout and, for the assistant layout, the side tabs of each project.
  final layout = await const JsonLayoutStore().load();
  final sideTabs = await const JsonSideTabsStore().load();
  runApp(
    ProviderScope(
      overrides: [
        if (language != null)
          initialLanguageProvider.overrideWithValue(language),
        initialVisibleTabsProvider.overrideWithValue(tabs),
        if (layout != null) initialLayoutProvider.overrideWithValue(layout),
        initialSideTabsProvider.overrideWithValue(sideTabs),
      ],
      child: const JouleonApp(),
    ),
  );
  // Android: a crash that ended the previous run (native crash, ANR, out of memory) is logged
  // and shown now; it never reached the Dart error handlers.
  checkPreviousExit(reporter);
}

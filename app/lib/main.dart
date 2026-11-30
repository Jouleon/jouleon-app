import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'src/about.dart';
import 'src/app.dart';
import 'src/error_log.dart';
import 'src/features/assistant/assistant_settings.dart';
import 'src/rust/frb_generated.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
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
  runApp(const ProviderScope(child: JouleonApp()));
}

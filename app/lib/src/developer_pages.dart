// Developer pages: the "Buck (demo)" page (the first prototype of the project page) and the
// plot source "Demo signal (100 000 samples)" (the plot performance check,
// integration_test/plot_perf_test.dart). They are offered in debug and profile builds only;
// a release build hides them unless it is built with
// `--dart-define=JOULEON_DEVELOPER_PAGES=true`.
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether this build offers the developer pages (see the file comment).
const bool developerPagesInBuild = bool.fromEnvironment(
  'JOULEON_DEVELOPER_PAGES',
  defaultValue: !kReleaseMode,
);

/// Whether the developer pages are offered; overridden in widget tests of the release
/// behaviour.
final developerPagesProvider = Provider<bool>((ref) => developerPagesInBuild);

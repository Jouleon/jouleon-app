// Runs around every test file of this package (picked up by `flutter test` automatically).
//
// The tests were written when the app was German only, so each test starts with a *German
// system language*: `JouleonApp` in "System" mode then shows
// German, and text lookups such as `find.text('Projekt')` keep working. Tests of the English
// side (or of another system language) override it, see test/l10n/language_switch_test.dart.
import 'dart:async';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/l10n/l10n.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Number formatting of pure unit tests (no app) stays English: the active language is only
  // changed by a running JouleonApp, and is reset after every test.
  setUp(() {
    final binding = TestWidgetsFlutterBinding.instance;
    binding.platformDispatcher.localesTestValue = const [Locale('de', 'DE')];
    setActiveLanguageCode(fallbackLanguageCode);
  });
  tearDown(() {
    TestWidgetsFlutterBinding.instance.platformDispatcher
        .clearLocalesTestValue();
    setActiveLanguageCode(fallbackLanguageCode);
  });
  await testMain();
}

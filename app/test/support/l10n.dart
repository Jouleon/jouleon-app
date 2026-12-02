// Helpers for widget tests of screens that read `context.l10n`.
import 'package:jouleon/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

/// A `MaterialApp` showing [home] in [locale] (German by default, like the tests were written)
/// with the app's localization delegates. Use it instead of a bare `MaterialApp` for screens
/// that have been moved to ARB texts.
///
/// Like the running app (`JouleonApp`) it also sets the *active language* ([setActiveLanguageCode]),
/// so texts read through `currentL10n` and number formatting follow [locale]; the test setup
/// resets it after every test.
Widget l10nApp({required Widget home, Locale locale = const Locale('de')}) {
  setActiveLanguageCode(locale.languageCode);
  return MaterialApp(
    locale: locale,
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: appSupportedLocales,
    home: home,
  );
}

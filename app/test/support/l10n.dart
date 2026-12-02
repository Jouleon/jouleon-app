// Helpers for widget tests of screens that read `context.l10n`.
import 'package:jouleon/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

/// A `MaterialApp` showing [home] in [locale] (German by default, like the tests were written)
/// with the app's localization delegates. Use it instead of a bare `MaterialApp` for screens
/// that have been moved to ARB texts.
Widget l10nApp({required Widget home, Locale locale = const Locale('de')}) =>
    MaterialApp(
      locale: locale,
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: appSupportedLocales,
      // Keeps `currentL10n` and the number format (units.dart) in step with the shown language,
      // as `JouleonApp` does.
      builder: (context, child) {
        setActiveLanguageCode(locale.languageCode);
        return child ?? const SizedBox.shrink();
      },
      home: home,
    );

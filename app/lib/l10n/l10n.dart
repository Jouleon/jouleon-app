// Entry point for translated texts: `import '<...>/l10n/l10n.dart';`, then `context.l10n.navProject`.
//
// Besides the generated [AppLocalizations] this file holds the *active language* for code that
// has no BuildContext (number formatting in units.dart, error texts in messages.dart, texts
// that a controller builds). See README.md in this folder.
import 'package:material_ui/material_ui.dart';

import 'app_localizations.dart';

export 'app_localizations.dart';

/// Delegates for `MaterialApp.localizationsDelegates`: this app's texts and the framework's own
/// strings (Material, Cupertino, Widgets) from `material_ui`. Use these instead of the generated
/// `AppLocalizations.localizationsDelegates`, which lists the deprecated Flutter SDK delegates.
const List<LocalizationsDelegate<dynamic>> appLocalizationsDelegates = [
  AppLocalizations.delegate,
  ...GlobalMaterialLocalizations.delegates,
];

/// Locales for `MaterialApp.supportedLocales`.
const List<Locale> appSupportedLocales = AppLocalizations.supportedLocales;

/// Languages the user interface is translated into. German is the template language.
const supportedLanguageCodes = ['de', 'en'];

/// Language used when the system language is not one of [supportedLanguageCodes].
const fallbackLanguageCode = 'en';

/// Picks the UI locale from the system's preferred [locales] (most preferred first): the first
/// one whose language is supported, otherwise English. The country is dropped (`de_AT` → `de`).
Locale resolveAppLocale(List<Locale>? locales) {
  for (final l in locales ?? const <Locale>[]) {
    if (supportedLanguageCodes.contains(l.languageCode)) {
      return Locale(l.languageCode);
    }
  }
  return const Locale(fallbackLanguageCode);
}

String _active = fallbackLanguageCode;

/// Language code (`de` or `en`) the app currently shows. Set by [setActiveLanguageCode] from
/// the app's `MaterialApp` whenever the locale changes; English until then (unit tests of pure
/// functions, early start).
String get activeLanguageCode => _active;

/// `true` while the user interface is German.
bool get isGerman => _active == 'de';

/// Sets [activeLanguageCode]. Called by `JouleonApp`; tests use it to pin a language (and reset
/// it with `addTearDown`). An unsupported [code] selects the fallback language.
void setActiveLanguageCode(String code) {
  _active = supportedLanguageCodes.contains(code) ? code : fallbackLanguageCode;
}

/// The translations of the [activeLanguageCode], for code without a BuildContext (controllers,
/// error texts, PDF export). In widgets prefer `context.l10n`: it rebuilds when the language
/// changes, this getter does not by itself.
AppLocalizations get currentL10n => lookupAppLocalizations(Locale(_active));

extension L10nContext on BuildContext {
  /// Translations of the language the app is shown in.
  AppLocalizations get l10n => AppLocalizations.of(this);
}

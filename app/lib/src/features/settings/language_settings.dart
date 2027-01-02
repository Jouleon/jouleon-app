// Language setting of the user interface: System / Deutsch / English, kept in
// `app_settings.json` in Jouleon's config folder like the MCP and assistant settings.
//
// The choice feeds `MaterialApp.locale` (see app.dart), so switching needs no restart. Project
// files are language-neutral and never store it.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'app_settings_file.dart';

/// The user's choice of the interface language.
enum AppLanguage {
  /// Follow the operating system: German or English, English for any other language.
  system,

  /// Deutsch.
  de,

  /// English.
  en;

  /// The locale to force, `null` for [system] (the app then resolves the system language).
  Locale? get locale => switch (this) {
    AppLanguage.system => null,
    AppLanguage.de => const Locale('de'),
    AppLanguage.en => const Locale('en'),
  };

  /// Reads the stored name; anything unknown is [system].
  static AppLanguage fromName(Object? name) =>
      AppLanguage.values.where((l) => l.name == name).firstOrNull ??
      AppLanguage.system;
}

/// Persistent [AppLanguage]; replaced by a fake in widget tests.
abstract interface class LanguageStore {
  /// The stored choice, `null` if none (first start) or unreadable.
  Future<AppLanguage?> load();

  Future<void> save(AppLanguage language);
}

/// Stores the choice in [AppSettingsFile].
class JsonLanguageStore implements LanguageStore {
  const JsonLanguageStore([this._file = const AppSettingsFile()]);

  final AppSettingsFile _file;

  @override
  Future<AppLanguage?> load() async {
    final name = await _file.read('language');
    return name == null ? null : AppLanguage.fromName(name);
  }

  @override
  Future<void> save(AppLanguage language) =>
      _file.write('language', language.name);
}

final languageStoreProvider = Provider<LanguageStore>(
  (ref) => const JsonLanguageStore(),
);

/// The choice read at app start (`main()` loads it before the first frame, so the app does not
/// flash in the wrong language); tests override it.
final initialLanguageProvider = Provider<AppLanguage>(
  (ref) => AppLanguage.system,
);

final languageProvider = NotifierProvider<LanguageController, AppLanguage>(
  LanguageController.new,
);

/// Holds the language choice and stores every change.
class LanguageController extends Notifier<AppLanguage> {
  @override
  AppLanguage build() => ref.read(initialLanguageProvider);

  /// Switches the interface language; takes effect in the next frame.
  void set(AppLanguage language) {
    if (language == state) return;
    state = language;
    ref.read(languageStoreProvider).save(language);
  }
}

// Language setting of the user interface: System / Deutsch / English, kept in
// `app_settings.json` in Jouleon's config folder like the MCP and assistant settings.
//
// The choice feeds `MaterialApp.locale` (see app.dart), so switching needs no restart. Project
// files are language-neutral and never store it.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../project/project_io.dart' show jouleonConfigFile;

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

/// Stores the choice as JSON in [jouleonConfigFile] `app_settings.json`. Does nothing under
/// `flutter test`, so tests never read or change the developer's own settings.
class JsonLanguageStore implements LanguageStore {
  const JsonLanguageStore();

  File? _file() => Platform.environment.containsKey('FLUTTER_TEST')
      ? null
      : jouleonConfigFile('app_settings.json');

  @override
  Future<AppLanguage?> load() async {
    try {
      final f = _file();
      if (f == null || !await f.exists()) return null;
      final data = jsonDecode(await f.readAsString());
      if (data is! Map) return null;
      return AppLanguage.fromName(data['language']);
    } catch (_) {
      return null; // A broken file only loses the convenience.
    }
  }

  @override
  Future<void> save(AppLanguage language) async {
    try {
      final f = _file();
      if (f == null) return;
      await f.parent.create(recursive: true);
      await f.writeAsString(
        jsonEncode({'language': language.name}),
        flush: true,
      );
    } catch (_) {
      // Never fail the switch because the settings could not be written.
    }
  }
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

// Colour theme of the user interface: System / Light / Dark / Future, kept in
// `app_settings.json`. The choice feeds `MaterialApp` (see app.dart), so it takes effect at once.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import 'app_settings_file.dart';

/// The user's choice of the colour theme.
enum AppColorTheme {
  /// Light or dark, as the operating system is set.
  system,
  light,
  dark,

  /// The colours of jouleon-android, always dark. The default.
  future;

  /// The name in the settings.
  String label(AppLocalizations l) => switch (this) {
    AppColorTheme.system => l.settingsThemeSystem,
    AppColorTheme.light => l.settingsThemeLight,
    AppColorTheme.dark => l.settingsThemeDark,
    AppColorTheme.future => l.settingsThemeFuture,
  };

  /// Reads the stored name; `null` if it is unknown.
  static AppColorTheme? fromName(Object? name) =>
      AppColorTheme.values.where((t) => t.name == name).firstOrNull;
}

/// Persistent [AppColorTheme]; replaced by a fake in widget tests.
abstract interface class ColorThemeStore {
  /// The stored choice, `null` if none (first start) or unreadable.
  Future<AppColorTheme?> load();

  Future<void> save(AppColorTheme theme);
}

/// Stores the choice in [AppSettingsFile].
class JsonColorThemeStore implements ColorThemeStore {
  const JsonColorThemeStore([this._file = const AppSettingsFile()]);

  final AppSettingsFile _file;

  @override
  Future<AppColorTheme?> load() async =>
      AppColorTheme.fromName(await _file.read('theme'));

  @override
  Future<void> save(AppColorTheme theme) => _file.write('theme', theme.name);
}

final colorThemeStoreProvider = Provider<ColorThemeStore>(
  (ref) => const JsonColorThemeStore(),
);

/// The choice read at app start (`main()` loads it before the first frame, so the app does not
/// flash in the wrong colours), [AppColorTheme.future] if none is stored; tests override it.
final initialColorThemeProvider = Provider<AppColorTheme>(
  (ref) => AppColorTheme.future,
);

final colorThemeProvider =
    NotifierProvider<ColorThemeController, AppColorTheme>(
      ColorThemeController.new,
    );

/// Holds the colour theme and stores every change.
class ColorThemeController extends Notifier<AppColorTheme> {
  @override
  AppColorTheme build() => ref.read(initialColorThemeProvider);

  /// Switches the colours; takes effect in the next frame.
  void set(AppColorTheme theme) {
    if (theme == state) return;
    state = theme;
    ref.read(colorThemeStoreProvider).save(theme);
  }
}

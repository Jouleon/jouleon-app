import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import 'error_log.dart';
import 'features/settings/language_settings.dart';
import 'features/settings/theme_settings.dart';
import 'shell/assistant_shell.dart';
import 'theme.dart';

/// Root widget. Expects `RustLib.init()` to have run and a `ProviderScope` above it.
///
/// The interface language is [languageProvider]: a chosen language is forced, "System" follows
/// the operating system (German or English, English for anything else, see
/// [resolveAppLocale]). A change takes effect in the next frame, without a restart. The same holds
/// for the colours ([colorThemeProvider]): "System" is light or dark as the operating system is set.
class JouleonApp extends ConsumerWidget {
  /// [home] replaces the app shell: the web demo's shell (`main_web.dart`) and tests of the app
  /// frame without the Rust library.
  const JouleonApp({super.key, this.home, this.fontFamilyFallback});

  final Widget? home;

  /// Font families tried for glyphs the default font lacks (e.g. arrows); the web demo passes
  /// its bundled Noto fonts so the browser never downloads a fallback font.
  final List<String>? fontFamilyFallback;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final errors = ErrorReporter.instance;
    final language = ref.watch(languageProvider);
    final colors = ref.watch(colorThemeProvider);
    return MaterialApp(
      title: 'Jouleon',
      locale: language.locale,
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: appSupportedLocales,
      localeListResolutionCallback: (locales, _) => resolveAppLocale(locales),
      builder: (context, child) => ActiveLanguage(child: child!),
      scaffoldMessengerKey: errors.messengerKey,
      navigatorKey: errors.navigatorKey,
      theme: jouleonTheme(Brightness.light, fontFamilyFallback),
      darkTheme: colors == AppColorTheme.future
          ? futureTheme(fontFamilyFallback)
          : jouleonTheme(Brightness.dark, fontFamilyFallback),
      themeMode: switch (colors) {
        AppColorTheme.system => ThemeMode.system,
        AppColorTheme.light => ThemeMode.light,
        AppColorTheme.dark || AppColorTheme.future => ThemeMode.dark,
      },
      home: home ?? const AssistantShell(),
    );
  }
}

/// Publishes the language of the surrounding [Localizations] as [activeLanguageCode] (read by
/// number formatting and error texts, which have no BuildContext) and, when it changes,
/// rebuilds the whole widget tree once: widgets that call `formatSi` or `localizedError` do not
/// depend on [Localizations] and would otherwise keep their old text until something else
/// rebuilds them. The state of the screens (selected tab, Riverpod, scroll) is kept.
class ActiveLanguage extends StatefulWidget {
  const ActiveLanguage({super.key, required this.child});

  final Widget child;

  @override
  State<ActiveLanguage> createState() => _ActiveLanguageState();
}

class _ActiveLanguageState extends State<ActiveLanguage> {
  String? _code;

  void _rebuildAll() {
    if (!mounted) return;
    void mark(Element e) {
      e.markNeedsBuild();
      e.visitChildren(mark);
    }

    (context as Element).visitChildren(mark);
  }

  @override
  Widget build(BuildContext context) {
    final code = Localizations.localeOf(context).languageCode;
    setActiveLanguageCode(code);
    if (_code != null && _code != code) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _rebuildAll());
    }
    _code = code;
    return widget.child;
  }
}

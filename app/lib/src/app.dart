import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import 'error_log.dart';
import 'features/settings/language_settings.dart';
import 'shell/assistant_shell.dart';

/// Root widget. Expects `RustLib.init()` to have run and a `ProviderScope` above it.
///
/// The interface language is [languageProvider]: a chosen language is forced, "System" follows
/// the operating system (German or English, English for anything else, see
/// [resolveAppLocale]). A change takes effect in the next frame, without a restart.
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
      darkTheme: jouleonTheme(Brightness.dark, fontFamilyFallback),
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

/// The one input field style of the app: the underlined field of the project page, for text
/// fields and for the menus with a text field ([DropdownMenu], which is outlined by default).
/// Widgets do not set their own border.
const InputDecorationTheme jouleonInputDecoration = InputDecorationTheme(
  border: UnderlineInputBorder(),
);

/// Theme of the app in [brightness]; [fontFamilyFallback] as in [JouleonApp].
ThemeData jouleonTheme(
  Brightness brightness,
  List<String>? fontFamilyFallback,
) => ThemeData(
  colorSchemeSeed: Colors.deepOrange,
  brightness: brightness,
  useMaterial3: true,
  fontFamilyFallback: fontFamilyFallback,
  inputDecorationTheme: jouleonInputDecoration,
  dropdownMenuTheme: const DropdownMenuThemeData(
    inputDecorationTheme: jouleonInputDecoration,
  ),
);

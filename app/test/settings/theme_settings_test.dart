// The colour theme: the choice in the settings, what MaterialApp gets from it, the colours of
// "Future" and the settings file that it shares with the language. No Rust library needed.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/app.dart';
import 'package:jouleon/src/features/settings/app_settings_file.dart';
import 'package:jouleon/src/features/settings/language_settings.dart';
import 'package:jouleon/src/features/settings/settings_page.dart';
import 'package:jouleon/src/features/settings/theme_settings.dart';
import 'package:jouleon/src/theme.dart';
import 'package:jouleon/src/widgets/line_plot.dart';
import 'package:material_ui/material_ui.dart';

class FakeColorThemeStore implements ColorThemeStore {
  AppColorTheme? stored;

  @override
  Future<AppColorTheme?> load() async => stored;

  @override
  Future<void> save(AppColorTheme theme) async => stored = theme;
}

/// A file that is there but cannot be read, as one that another program holds on Windows.
class _LockedFile extends Fake implements File {
  bool written = false;

  @override
  Future<bool> exists() async => true;

  @override
  Future<Uint8List> readAsBytes() async =>
      throw const FileSystemException('locked');

  /// The way to the new content goes through the folder.
  @override
  Directory get parent {
    written = true;
    return Directory.systemTemp;
  }
}

/// Contrast ratio of WCAG 2.
double contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

void main() {
  Future<FakeColorThemeStore> pump(
    WidgetTester tester, {
    AppColorTheme? initial,
    double width = 800,
  }) async {
    tester.view.physicalSize = Size(width, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = FakeColorThemeStore();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          colorThemeStoreProvider.overrideWithValue(store),
          if (initial != null)
            initialColorThemeProvider.overrideWithValue(initial),
        ],
        child: const JouleonApp(
          home: Scaffold(
            body: Padding(
              padding: EdgeInsets.all(24),
              child: SingleChildScrollView(child: ColorThemeCard()),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return store;
  }

  ThemeData shown(WidgetTester tester) =>
      Theme.of(tester.element(find.byType(ColorThemeCard)));

  testWidgets('"System" follows the operating system', (tester) async {
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    await pump(tester, initial: AppColorTheme.system);
    expect(shown(tester).brightness, Brightness.light);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();
    expect(shown(tester).brightness, Brightness.dark);
    expect(shown(tester).colorScheme.surface, isNot(futureColorScheme.surface));
  });

  testWidgets('a choice takes effect at once and is stored', (tester) async {
    final store = await pump(tester);
    for (final (label, choice, brightness) in [
      ('Dunkel', AppColorTheme.dark, Brightness.dark),
      ('Futuristisch', AppColorTheme.future, Brightness.dark),
      ('Hell', AppColorTheme.light, Brightness.light),
    ]) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(store.stored, choice);
      final theme = shown(tester);
      expect(theme.brightness, brightness);
      final future = choice == AppColorTheme.future;
      expect(theme.colorScheme == futureColorScheme, future);
      expect(plotColorsOf(theme), future ? futurePlotPalette : plotPalette);
    }
  });

  testWidgets('without a stored choice the app starts with "Future"', (
    tester,
  ) async {
    await pump(tester);
    expect(shown(tester).colorScheme, futureColorScheme);
  });

  testWidgets('a stored choice is used from the start', (tester) async {
    await pump(tester, initial: AppColorTheme.light);
    expect(shown(tester).brightness, Brightness.light);
  });

  testWidgets('the four names fit on a narrow phone', (tester) async {
    await pump(tester, width: 320);
    expect(tester.takeException(), isNull);
    final heights = {
      for (final t in ['System', 'Hell', 'Dunkel', 'Futuristisch'])
        tester.getSize(find.text(t)).height,
    };
    expect(heights.single, lessThan(24), reason: 'one line each');
  });

  test('"Future" is readable', () {
    const c = futureColorScheme;
    for (final (on, back) in [
      (c.onPrimary, c.primary),
      (c.onPrimaryContainer, c.primaryContainer),
      (c.onSecondary, c.secondary),
      (c.onSecondaryContainer, c.secondaryContainer),
      (c.onTertiary, c.tertiary),
      (c.onTertiaryContainer, c.tertiaryContainer),
      (c.onError, c.error),
      (c.onErrorContainer, c.errorContainer),
      (c.onInverseSurface, c.inverseSurface),
      for (final s in [c.surface, c.surfaceContainerLow]) ...[
        (c.onSurface, s),
        (c.primary, s),
      ],
      for (final s in [c.surfaceContainerLow, c.surfaceContainerHigh])
        (c.error, s),
      (c.tertiary, c.surfaceContainerLow),
      (c.onSurface, c.surfaceContainerHighest),
      (c.onSurfaceVariant, c.surfaceContainerHighest),
    ]) {
      expect(
        contrast(on, back),
        greaterThanOrEqualTo(4.5),
        reason: '$on $back',
      );
    }
    // A switch that is off: its thumb on its track.
    expect(contrast(c.outline, c.surfaceContainerHighest), greaterThan(3));
    expect(futurePlotPalette.toSet(), hasLength(plotPalette.length));
    for (final line in futurePlotPalette) {
      expect(contrast(line, c.surfaceContainerLow), greaterThan(3));
    }
  });

  group('settings file', () {
    late Directory dir;
    late File file;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('jouleon_settings');
      file = File('${dir.path}/sub/app_settings.json');
    });
    tearDown(() => dir.deleteSync(recursive: true));

    test('language and colour theme keep each other', () async {
      final settings = AppSettingsFile(file);
      final language = JsonLanguageStore(settings);
      final colors = JsonColorThemeStore(settings);
      expect(await language.load(), isNull);
      expect(await colors.load(), isNull);
      // Not awaited one by one: the second must not read the file before the first is done.
      await Future.wait([
        language.save(AppLanguage.en),
        colors.save(AppColorTheme.future),
      ]);
      expect(await language.load(), AppLanguage.en);
      expect(await colors.load(), AppColorTheme.future);
      await language.save(AppLanguage.de);
      expect(jsonDecode(file.readAsStringSync()), {
        'language': 'de',
        'theme': 'future',
      });
    });

    test('a file that cannot be read now is not replaced', () async {
      final locked = _LockedFile();
      final settings = AppSettingsFile(locked);
      expect(await settings.read('theme'), isNull);
      await settings.write('theme', 'dark');
      expect(locked.written, isFalse);
    });

    test('a broken file or an unknown name gives no choice', () async {
      file.createSync(recursive: true);
      file.writeAsStringSync('{"theme": "neon"}');
      expect(await JsonColorThemeStore(AppSettingsFile(file)).load(), isNull);
      file.writeAsStringSync('{"theme"');
      expect(await JsonColorThemeStore(AppSettingsFile(file)).load(), isNull);
      await JsonColorThemeStore(AppSettingsFile(file)).save(AppColorTheme.dark);
      expect(
        await JsonColorThemeStore(AppSettingsFile(file)).load(),
        AppColorTheme.dark,
      );
    });
  });
}

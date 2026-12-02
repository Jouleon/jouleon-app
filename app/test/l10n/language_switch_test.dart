// The interface language (V23-APP-01): system language resolution, the choice in the settings,
// switching without a restart, persistence, and number formatting following the language.
// This file does not need the Rust library (the app shell is replaced by a probe screen); the
// real shell and settings page are covered in shell_language_test.dart.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:jouleon/src/app.dart';
import 'package:jouleon/src/features/settings/language_settings.dart';
import 'package:jouleon/src/features/settings/settings_page.dart';
import 'package:jouleon/src/messages.dart';
import 'package:jouleon/src/units.dart';
import 'package:material_ui/material_ui.dart';

class FakeLanguageStore implements LanguageStore {
  FakeLanguageStore([this.stored]);

  AppLanguage? stored;
  final saved = <AppLanguage>[];

  @override
  Future<AppLanguage?> load() async => stored;

  @override
  Future<void> save(AppLanguage language) async {
    saved.add(language);
    stored = language;
  }
}

/// Formats without a BuildContext and without depending on `Localizations`, like the result
/// tables do; being `const`, it is only rebuilt when the app rebuilds the whole tree.
class _Plain extends StatelessWidget {
  const _Plain();

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Text(formatSi(1.5, 'W'), key: const Key('probe.number')),
      Text(
        localizedError('invalid parameter: v_out must be above 0'),
        key: const Key('probe.error'),
      ),
    ],
  );
}

/// A screen without Rust: the language card, a navigation label from ARB, and texts that are
/// formatted without a BuildContext (like the result tables are).
class _Probe extends StatelessWidget {
  const _Probe();

  @override
  Widget build(BuildContext context) => Scaffold(
    body: ListView(
      children: [
        Text(context.l10n.navProject, key: const Key('probe.label')),
        const _Plain(),
        const LanguageCard(),
      ],
    ),
  );
}

Future<ProviderContainer> pumpApp(
  WidgetTester tester, {
  AppLanguage initial = AppLanguage.system,
  FakeLanguageStore? store,
}) async {
  tester.view.physicalSize = const Size(1200, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [
      initialLanguageProvider.overrideWithValue(initial),
      languageStoreProvider.overrideWithValue(store ?? FakeLanguageStore()),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const JouleonApp(home: _Probe()),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

String _text(WidgetTester tester, String key) =>
    tester.widget<Text>(find.byKey(Key(key))).data!;

void main() {
  group('resolveAppLocale', () {
    test('German and English are kept, the country is dropped', () {
      expect(resolveAppLocale([const Locale('de', 'AT')]), const Locale('de'));
      expect(resolveAppLocale([const Locale('en', 'GB')]), const Locale('en'));
    });

    test('any other system language falls back to English', () {
      expect(resolveAppLocale([const Locale('fr', 'FR')]), const Locale('en'));
      expect(resolveAppLocale(const []), const Locale('en'));
      expect(resolveAppLocale(null), const Locale('en'));
    });

    test('the first supported language of the preference list wins', () {
      expect(
        resolveAppLocale([const Locale('fr'), const Locale('de', 'CH')]),
        const Locale('de'),
      );
    });
  });

  testWidgets('system language German (test default) shows German', (
    tester,
  ) async {
    await pumpApp(tester);
    expect(_text(tester, 'probe.label'), 'Projekt');
    expect(_text(tester, 'probe.number'), '1,5 W');
    expect(_text(tester, 'probe.error'), startsWith('Ungültiger Parameter'));
  });

  testWidgets('system language French falls back to English', (tester) async {
    tester.platformDispatcher.localesTestValue = const [Locale('fr', 'FR')];
    await pumpApp(tester);
    expect(_text(tester, 'probe.label'), 'Project');
    expect(_text(tester, 'probe.number'), '1.5 W');
    // English: Rust's text, not translated.
    expect(
      _text(tester, 'probe.error'),
      'invalid parameter: v_out must be above 0',
    );
  });

  testWidgets('switching the language needs no restart and is stored', (
    tester,
  ) async {
    final store = FakeLanguageStore();
    final container = await pumpApp(tester, store: store);
    expect(_text(tester, 'probe.label'), 'Projekt');
    expect(find.text('Sprache'), findsOneWidget);

    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    expect(container.read(languageProvider), AppLanguage.en);
    expect(_text(tester, 'probe.label'), 'Project');
    expect(find.text('Language'), findsOneWidget);
    expect(find.text('Sprache'), findsNothing);
    // Texts formatted without BuildContext are rebuilt as well.
    expect(_text(tester, 'probe.number'), '1.5 W');
    expect(_text(tester, 'probe.error'), startsWith('invalid parameter'));
    expect(activeLanguageCode, 'en');
    expect(store.saved, [AppLanguage.en]);

    await tester.tap(find.text('Deutsch'));
    await tester.pumpAndSettle();
    expect(_text(tester, 'probe.label'), 'Projekt');
    expect(_text(tester, 'probe.number'), '1,5 W');
    expect(activeLanguageCode, 'de');
    expect(store.saved, [AppLanguage.en, AppLanguage.de]);

    // "System" follows the (German) system language again.
    await tester.tap(find.text('System'));
    await tester.pumpAndSettle();
    expect(container.read(languageProvider), AppLanguage.system);
    expect(_text(tester, 'probe.label'), 'Projekt');
    expect(store.saved.last, AppLanguage.system);
  });

  testWidgets('a stored language overrides the system language at start', (
    tester,
  ) async {
    await pumpApp(tester, initial: AppLanguage.en);
    expect(_text(tester, 'probe.label'), 'Project');
    expect(_text(tester, 'probe.number'), '1.5 W');
  });

  testWidgets('the framework strings follow the language too', (tester) async {
    await pumpApp(tester, initial: AppLanguage.en);
    final ctx = tester.element(find.byKey(const Key('probe.label')));
    expect(MaterialLocalizations.of(ctx).backButtonTooltip, 'Back');
    await tester.tap(find.text('Deutsch'));
    await tester.pumpAndSettle();
    expect(MaterialLocalizations.of(ctx).backButtonTooltip, 'Zurück');
  });

  test('stored names round-trip, unknown names mean "system"', () {
    for (final l in AppLanguage.values) {
      expect(AppLanguage.fromName(l.name), l);
    }
    expect(AppLanguage.fromName('fr'), AppLanguage.system);
    expect(AppLanguage.fromName(null), AppLanguage.system);
    expect(AppLanguage.de.locale, const Locale('de'));
    expect(AppLanguage.system.locale, isNull);
  });

  test('active language and current translations without a context', () {
    setActiveLanguageCode('de');
    expect(currentL10n.navSettings, 'Einstellungen');
    setActiveLanguageCode('en');
    expect(currentL10n.navSettings, 'Settings');
    setActiveLanguageCode('xx');
    expect(activeLanguageCode, 'en');
  });

  testWidgets('the copy snackbar and tooltips come from the translations', (
    tester,
  ) async {
    // A pure l10n check without the MCP card (it needs the Rust library): placeholders.
    await tester.pumpWidget(const SizedBox());
    setActiveLanguageCode('de');
    expect(
      currentL10n.settingsMcpIndicatorTooltip('http://127.0.0.1:1/mcp'),
      'MCP-Server läuft: http://127.0.0.1:1/mcp',
    );
    setActiveLanguageCode('en');
    expect(currentL10n.settingsMcpPortError(65535), 'Port 0 … 65535');
    expect(currentL10n.settingsMcpStartFailed('boom'), 'Start failed: boom');
  });
}

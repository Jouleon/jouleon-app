// Widget tests of Settings → Assistant with fakes (no Rust): off by default, the cloud needs
// the ticked opt-in, local model file and recommended-model download, persistence.
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/assistant/assistant_controller.dart';
import 'package:jouleon/src/features/assistant/assistant_service.dart';
import 'package:jouleon/src/features/assistant/assistant_settings.dart';
import 'package:jouleon/src/features/assistant/assistant_settings_card.dart';
import 'package:jouleon/src/features/assistant/gemini_nano.dart';
import 'package:jouleon/src/features/assistant/model_download.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:material_ui/material_ui.dart';

import '../support/l10n.dart';
import 'fakes.dart';

/// Local models are a desktop feature; `flutter test` defaults to Android.
final desktop = TargetPlatformVariant.only(TargetPlatform.linux);

void main() {
  Future<ProviderContainer> pumpCard(
    WidgetTester tester, {
    FakeSettingsStore? store,
    FakeAssistantService? service,
    ModelDownloader? downloader,
    String? pickedModel,
    GeminiNanoClient? nano,
    Locale locale = const Locale('de'),
  }) async {
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          assistantServiceProvider.overrideWithValue(
            service ?? FakeAssistantService(),
          ),
          assistantProjectProvider.overrideWithValue(null),
          assistantSettingsStoreProvider.overrideWithValue(
            store ?? FakeSettingsStore(),
          ),
          modelFilePickerProvider.overrideWithValue(() async => pickedModel),
          if (downloader != null)
            modelDownloaderProvider.overrideWithValue(downloader),
          if (nano != null) geminiNanoProvider.overrideWithValue(nano),
        ],
        child: l10nApp(
          locale: locale,
          home: const Scaffold(
            body: SingleChildScrollView(child: AssistantSettingsCard()),
          ),
        ),
      ),
    );
    final c = ProviderScope.containerOf(
      tester.element(find.byType(AssistantSettingsCard)),
    );
    await c.read(assistantProvider.notifier).restored;
    await tester.pumpAndSettle();
    return c;
  }

  AssistantMode mode(ProviderContainer c) =>
      c.read(assistantProvider).settings.mode;

  test('settings file: cloud without stored consent is read as off', () {
    final s = AssistantSettings.fromJson({
      'mode': 'cloud',
      'cloud_consent': false,
      'api_key': 'k',
    });
    expect(s.mode, AssistantMode.off);
    expect(AssistantSettings.fromJson('garbage').mode, AssistantMode.off);
    final back = AssistantSettings.fromJson(
      const AssistantSettings(
        mode: AssistantMode.cloud,
        cloudConsent: true,
        apiKey: 'k',
        nCtx: 4096,
      ).toJson(),
    );
    expect(back.mode, AssistantMode.cloud);
    expect(back.nCtx, 4096);
  });

  test('settings file: a consent to an older text does not count', () {
    final old = AssistantSettings.fromJson({
      'mode': 'cloud',
      'cloud_consent': true,
    });
    expect(old.mode, AssistantMode.off);
    expect(old.cloudConsent, isFalse);
    expect(old.consentOutdated, isTrue);
    expect(old.copyWith(nCtx: 1).consentOutdated, isTrue);
    expect(old.copyWith(mode: AssistantMode.off).consentOutdated, isFalse);
  });

  testWidgets('off by default', (tester) async {
    final c = await pumpCard(tester);
    expect(mode(c), AssistantMode.off);
    expect(
      find.text(
        'Kein Assistent (Standard). Jouleon funktioniert vollständig ohne.',
      ),
      findsOneWidget,
    );
    expect(find.byKey(const Key('assistant.apiKey')), findsNothing);
    expect(find.byKey(const Key('assistant.modelPath')), findsNothing);
  });

  testWidgets('cloud cannot be enabled without ticking the opt-in', (
    tester,
  ) async {
    final store = FakeSettingsStore();
    final c = await pumpCard(tester, store: store);

    await tester.tap(find.byKey(const Key('assistant.mode.cloud')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('assistant.optIn')), findsOneWidget);
    // The dialog says what leaves the device.
    final body = tester
        .widget<Text>(find.byKey(const Key('assistant.optIn.body')))
        .data!;
    expect(body, contains('Text des Gesprächs'));
    expect(body, contains('Zusammenfassung des geöffneten Projekts'));
    expect(body, contains('Ergebnisse der Jouleon-Werkzeuge'));
    expect(body, contains('Anthropic'));

    // Confirm is disabled until the checkbox is ticked.
    final confirm = find.byKey(const Key('assistant.optIn.confirm'));
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('assistant.optIn')), findsOneWidget);

    // Cancel: stays off, nothing stored.
    await tester.tap(find.byKey(const Key('assistant.optIn.cancel')));
    await tester.pumpAndSettle();
    expect(mode(c), AssistantMode.off);
    expect(c.read(assistantProvider).settings.cloudConsent, isFalse);
    expect(store.saved, isEmpty);

    // Tick and confirm: cloud with consent, stored.
    await tester.tap(find.byKey(const Key('assistant.mode.cloud')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('assistant.optIn.checkbox')));
    await tester.pump();
    expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(mode(c), AssistantMode.cloud);
    expect(store.stored!.cloudConsent, isTrue);
    expect(store.stored!.mode, AssistantMode.cloud);

    // Model name defaults to claude-opus-5-5; API key note says where it is stored.
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('assistant.cloudModel')))
          .controller!
          .text,
      'claude-opus-5-5',
    );
    expect(find.byKey(const Key('assistant.apiKeyNote')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('assistant.apiKey')), ' sk-1 ');
    await tester.pump();
    expect(store.stored!.apiKey, 'sk-1');

    // Withdraw: off, no consent and no key; switching back asks again.
    await tester.tap(find.byKey(const Key('assistant.revoke')));
    await tester.pumpAndSettle();
    expect(mode(c), AssistantMode.off);
    expect(store.stored!.cloudConsent, isFalse);
    expect(store.stored!.apiKey, isEmpty);
    expect(find.byKey(const Key('assistant.deleteKey')), findsNothing);
    await tester.tap(find.byKey(const Key('assistant.mode.cloud')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('assistant.optIn')), findsOneWidget);
  });

  testWidgets('a key without a consent can be deleted', (tester) async {
    final store = FakeSettingsStore(const AssistantSettings(apiKey: 'k'));
    await pumpCard(tester, store: store);
    await tester.tap(find.byKey(const Key('assistant.deleteKey')));
    await tester.pumpAndSettle();
    expect(store.stored!.apiKey, isEmpty);
    expect(find.byKey(const Key('assistant.deleteKey')), findsNothing);
  });

  testWidgets('local: model file, context size, threads', (tester) async {
    final store = FakeSettingsStore();
    final c = await pumpCard(
      tester,
      store: store,
      pickedModel: '/models/qwen.gguf',
    );
    await tester.tap(find.byKey(const Key('assistant.mode.local')));
    await tester.pumpAndSettle();
    expect(mode(c), AssistantMode.local);
    expect(find.text('Keine Modelldatei gewählt'), findsOneWidget);

    await tester.tap(find.byKey(const Key('assistant.pickModel')));
    await tester.pumpAndSettle();
    expect(find.text('/models/qwen.gguf'), findsOneWidget);
    expect(store.stored!.modelPath, '/models/qwen.gguf');

    await tester.enterText(find.byKey(const Key('assistant.nCtx')), '4096');
    await tester.enterText(find.byKey(const Key('assistant.threads')), '6');
    await tester.pump();
    expect(store.stored!.nCtx, 4096);
    expect(store.stored!.nThreads, 6);
  }, variant: desktop);

  testWidgets('recommended models: only verified ones are downloaded, with '
      'progress', (tester) async {
    final downloader = FakeDownloader();
    final service = FakeAssistantService(
      models: [
        model(
          id: 'big',
          sha256: 'a' * 64,
          size: 1000,
          extraParts: [
            ModelFilePartDto(
              fileName: 'big-2.gguf',
              url: 'https://example.invalid/big-2.gguf',
              sha256: 'b' * 64,
              sizeBytes: BigInt.from(1000),
            ),
          ],
        ),
        model(id: 'unverified'),
      ],
    );
    final store = FakeSettingsStore(
      const AssistantSettings(mode: AssistantMode.local),
    );
    await pumpCard(
      tester,
      store: store,
      service: service,
      downloader: downloader,
    );

    // No hash: manual download with the link, no button.
    expect(
      find.byKey(const Key('assistant.model.unverified.manual')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('assistant.model.unverified.download')),
      findsNothing,
    );
    expect(
      find.text('https://example.invalid/unverified.gguf'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('assistant.model.big.download')));
    await tester.pump();
    expect(downloader.requests, ['big']);
    downloader.progress!(500, 2000, false);
    await tester.pump();
    final bar = tester.widget<LinearProgressIndicator>(
      find.byKey(const Key('assistant.model.big.progress')),
    );
    expect(bar.value, closeTo(0.25, 1e-12));
    downloader.progress!(2000, 2000, true);
    await tester.pump();
    expect(find.text('SHA-256 wird geprüft …'), findsOneWidget);

    downloader.done.complete('/data/models/big.gguf');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('assistant.model.big.done')), findsOneWidget);
    expect(store.stored!.modelPath, '/data/models/big.gguf');
  }, variant: desktop);

  testWidgets('English texts', (tester) async {
    await pumpCard(tester, locale: const Locale('en'));
    expect(find.text('Assistant'), findsOneWidget);
    expect(find.text('Off'), findsOneWidget);
    expect(find.text('Local model'), findsOneWidget);
  });

  testWidgets(
    'Android: Gemini Nano is the local engine, with check and download',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      var status = 'downloadable';
      final calls = <String>[];
      final nano = GeminiNanoClient(
        invoke: (m, [a]) async {
          calls.add('$m ${a?['stage']}/${a?['preference']}');
          if (m == 'download') status = 'available';
          return m == 'checkStatus' ? {'status': status} : null;
        },
      );
      final store = FakeSettingsStore(
        const AssistantSettings(mode: AssistantMode.local),
      );
      final c = await pumpCard(tester, store: store, nano: nano);
      expect(find.byKey(const Key('assistant.engine')), findsOneWidget);
      expect(find.byKey(const Key('assistant.nanoModel')), findsOneWidget);
      // GGUF details are hidden while Gemini Nano is chosen.
      expect(find.byKey(const Key('assistant.modelPath')), findsNothing);

      await tester.tap(find.byKey(const Key('assistant.nanoCheck')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('assistant.nanoStatus')), findsOneWidget);
      await tester.tap(find.byKey(const Key('assistant.nanoDownload')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Bereit'), findsOneWidget);
      expect(calls, [
        'checkStatus stable/full',
        'download stable/full',
        'checkStatus stable/full',
      ]);

      // GGUF fallback: the download list, but no own-file picker on Android.
      await tester.tap(find.byKey(const Key('assistant.engine.gguf')));
      await tester.pumpAndSettle();
      expect(c.read(assistantProvider).settings.localEngine, LocalEngine.gguf);
      expect(find.byKey(const Key('assistant.modelPath')), findsOneWidget);
      expect(find.byKey(const Key('assistant.pickModel')), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    },
  );
}

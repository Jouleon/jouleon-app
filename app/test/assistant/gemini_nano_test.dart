import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:jouleon/src/features/assistant/assistant_settings.dart';
import 'package:jouleon/src/features/assistant/gemini_nano.dart';
import 'package:jouleon/src/rust/api.dart';

final _de = lookupAppLocalizations(const Locale('de'));
final _en = lookupAppLocalizations(const Locale('en'));

void main() {
  group('GeminiNanoClient', () {
    test(
      'passes stage, preference and the capped budget to the channel',
      () async {
        final calls = <(String, Map<String, Object?>?)>[];
        final client = GeminiNanoClient(
          invoke: (m, [a]) async {
            calls.add((m, a));
            return {'text': '{"answer": "ok"}', 'truncated': false};
          },
        );
        final r = await client.generate(
          NanoModel.previewFast,
          const PlatformPromptDto(system: 'S', prompt: 'P', maxTokens: 4096),
        );
        expect(r.text, '{"answer": "ok"}');
        expect(r.error, isNull);
        expect(calls.single.$1, 'generate');
        expect(calls.single.$2, {
          'stage': 'preview',
          'preference': 'fast',
          'system': 'S',
          'prompt': 'P',
          'maxTokens': GeminiNanoClient.outputTokenCap,
        });
      },
    );

    test('platform errors become reply errors, not exceptions', () async {
      final client = GeminiNanoClient(
        invoke: (m, [a]) async =>
            throw PlatformException(code: 'busy', message: 'ausgelastet'),
      );
      final r = await client.generate(
        NanoModel.stableFull,
        const PlatformPromptDto(system: '', prompt: 'P', maxTokens: 10),
      );
      expect(r.error, 'ausgelastet');
    });

    test(
      'status maps the channel answer; failures read as unavailable',
      () async {
        final ok = GeminiNanoClient(
          invoke: (m, [a]) async => {
            'status': 'available',
            'tokenLimit': 4000,
            'baseModel': 'nano-v3',
          },
        );
        final s = await ok.checkStatus(NanoModel.stableFull);
        expect(s.ready, isTrue);
        expect(s.message(_de), 'Bereit (Kontext: 4000 Token), nano-v3.');
        final none = GeminiNanoClient(
          invoke: (m, [a]) async => throw MissingPluginException(),
        );
        expect(
          (await none.checkStatus(NanoModel.stableFull)).availability,
          NanoAvailability.unavailable,
        );
        // The platform's reason reaches the settings line.
        final failed = GeminiNanoClient(
          invoke: (m, [a]) async => {
            'status': 'unavailable',
            'detail': 'Gemini Nano: AICore fehlt (Fehler 601)',
          },
        );
        final f = await failed.checkStatus(NanoModel.stableFull);
        expect(f.availability, NanoAvailability.unavailable);
        expect(
          f.message(_de),
          endsWith('Grund: Gemini Nano: AICore fehlt (Fehler 601)'),
        );
        expect(
          const NanoStatus(NanoAvailability.unavailable).message(_en),
          endsWith('a GGUF model.'),
        );
      },
    );

    test('download errors carry the platform message', () async {
      final client = GeminiNanoClient(
        invoke: (m, [a]) async =>
            throw PlatformException(code: 'download', message: 'kein Netz'),
      );
      expect(
        () => client.download(NanoModel.stableFull),
        throwsA(
          isA<StateError>().having((e) => e.message, 'message', 'kein Netz'),
        ),
      );
    });

    test('supported only on Android', () {
      expect(GeminiNanoClient.supported, isFalse);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final android = GeminiNanoClient.supported;
      debugDefaultTargetPlatformOverride = null;
      expect(android, isTrue);
    });
  });

  test(
    'settings keep engine and Nano model; defaults are Gemini Nano stable',
    () {
      const d = AssistantSettings();
      expect(d.localEngine, LocalEngine.geminiNano);
      expect(d.nanoModel, NanoModel.stableFull);
      final s = d.copyWith(
        localEngine: LocalEngine.gguf,
        nanoModel: NanoModel.previewFull,
      );
      final back = AssistantSettings.fromJson(s.toJson());
      expect(back.localEngine, LocalEngine.gguf);
      expect(back.nanoModel, NanoModel.previewFull);
      expect(back.sameBackend(s), isTrue);
      expect(s.sameBackend(d), isFalse);
      expect(
        AssistantSettings.fromJson({'local_engine': 'x', 'nano_model': 'y'})
            .nanoModel,
        NanoModel.stableFull,
      );
    },
  );

  test('provider gives one client', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    expect(c.read(geminiNanoProvider), same(c.read(geminiNanoProvider)));
  });
}

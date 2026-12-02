// Gemini Nano through Android AICore (V11-AND-02, as in the CERETAU app): the on-device model of
// the local assistant on Android. GeminiNano.kt runs the ML Kit GenAI Prompt API; this file talks
// to it over the `dev.jouleon/gemini_nano` channel. The assistant loop, the tools and the number
// guard stay in Rust (`assistant_create_platform`); Gemini Nano only writes the next reply.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../rust/api.dart';

/// Engine of the local assistant on Android.
enum LocalEngine {
  /// Gemini Nano of the operating system (Android AICore); default on Android.
  geminiNano,

  /// A downloaded GGUF model through llama.cpp (fallback for phones without AICore; the only
  /// local engine on desktop).
  gguf,
}

/// The Gemini Nano models AICore can serve, addressed by release stage and preference of the
/// Prompt API. Which ones exist depends on the phone.
enum NanoModel {
  stableFull('stable', 'full'),
  stableFast('stable', 'fast'),
  previewFull('preview', 'full'),
  previewFast('preview', 'fast');

  const NanoModel(this.stage, this.preference);

  /// `stable` or `preview` (AICore Developer Preview).
  final String stage;

  /// `full` or `fast`.
  final String preference;

  /// Display name in the language of [l10n], also the backend name of the session
  /// (`local: <label>`).
  String label(AppLocalizations l10n) => switch (this) {
    NanoModel.stableFull => l10n.assistantNanoModelStableFull,
    NanoModel.stableFast => l10n.assistantNanoModelStableFast,
    NanoModel.previewFull => l10n.assistantNanoModelPreviewFull,
    NanoModel.previewFast => l10n.assistantNanoModelPreviewFast,
  };

  /// The model stored under [name]; unknown names give the stable full model.
  static NanoModel fromName(String? name) =>
      NanoModel.values.where((m) => m.name == name).firstOrNull ??
      NanoModel.stableFull;
}

/// Whether a Gemini Nano model can answer on this phone.
enum NanoAvailability { available, downloadable, downloading, unavailable }

/// Result of [GeminiNanoClient.checkStatus].
class NanoStatus {
  const NanoStatus(
    this.availability, {
    this.tokenLimit,
    this.baseModel,
    this.detail,
  });

  final NanoAvailability availability;

  /// Context window in tokens, if AICore reports it.
  final int? tokenLimit;

  /// Model name as AICore reports it.
  final String? baseModel;

  /// Why the model is unavailable, as the platform reports it (ML Kit error, missing AICore);
  /// shown under the status line so a failure on a supported phone can be told apart from a
  /// phone without AICore.
  final String? detail;

  bool get ready => availability == NanoAvailability.available;

  /// One line for the settings card, in the language of [l10n].
  String message(AppLocalizations l10n) {
    return switch (availability) {
      NanoAvailability.available => switch ((tokenLimit, baseModel)) {
        (null, null) => l10n.assistantNanoReady,
        (final t?, null) => l10n.assistantNanoReadyContext(t),
        (null, final b?) => l10n.assistantNanoReadyBase(b),
        (final t?, final b?) => l10n.assistantNanoReadyContextBase(t, b),
      },
      NanoAvailability.downloadable => l10n.assistantNanoDownloadable,
      NanoAvailability.downloading => l10n.assistantNanoDownloading,
      NanoAvailability.unavailable => () {
        final why = detail?.trim() ?? '';
        return why.isEmpty
            ? l10n.assistantNanoUnavailable
            : l10n.assistantNanoUnavailableReason(why);
      }(),
    };
  }
}

/// Calls of the native side; tests inject a fake.
typedef NanoInvoker = Future<Object?> Function(
  String method, [
  Map<String, Object?>? arguments,
]);

const _channel = MethodChannel('dev.jouleon/gemini_nano');

Future<Object?> _channelInvoke(
  String method, [
  Map<String, Object?>? arguments,
]) => _channel.invokeMethod<Object?>(method, arguments);

/// Gemini Nano through the platform channel.
class GeminiNanoClient {
  GeminiNanoClient({NanoInvoker? invoke}) : _invoke = invoke ?? _channelInvoke;

  final NanoInvoker _invoke;

  /// Output budget asked for at most: the on-device model's window is small, and a Jouleon
  /// reply (one tool call or a short answer) fits well inside it.
  static const outputTokenCap = 1024;

  /// `true` where AICore can exist: on Android, or in widget tests that set
  /// `debugDefaultTargetPlatformOverride` to Android (`flutter test` reports Android as the
  /// default target platform, so [defaultTargetPlatform] alone would switch every test).
  static bool get supported =>
      debugDefaultTargetPlatformOverride == TargetPlatform.android ||
      (!kIsWeb && Platform.isAndroid);

  Map<String, Object?> _model(NanoModel m) => {
    'stage': m.stage,
    'preference': m.preference,
  };

  /// Availability of [model]; never throws (no AICore = unavailable).
  Future<NanoStatus> checkStatus(NanoModel model) async {
    try {
      final r = await _invoke('checkStatus', _model(model));
      final map = r is Map ? r : const {};
      final availability = NanoAvailability.values
          .where((a) => a.name == map['status'])
          .firstOrNull;
      return NanoStatus(
        availability ?? NanoAvailability.unavailable,
        tokenLimit: map['tokenLimit'] is int ? map['tokenLimit'] as int : null,
        baseModel: map['baseModel'] is String
            ? map['baseModel'] as String
            : null,
        detail: map['detail'] is String ? map['detail'] as String : null,
      );
    } on PlatformException catch (e) {
      return NanoStatus(
        NanoAvailability.unavailable,
        detail: e.message ?? e.code,
      );
    } catch (e) {
      return NanoStatus(NanoAvailability.unavailable, detail: '$e');
    }
  }

  /// Downloads [model] through AICore; throws the platform's message on failure.
  Future<void> download(NanoModel model) async {
    try {
      await _invoke('download', _model(model));
    } on PlatformException catch (e) {
      throw StateError(e.message ?? e.code);
    }
  }

  /// Generates the reply to [request] with [model]. Never throws: failures come back in
  /// [PlatformReplyDto.error], which the Rust loop reports as the turn's error.
  Future<PlatformReplyDto> generate(
    NanoModel model,
    PlatformPromptDto request,
  ) async {
    try {
      final r = await _invoke('generate', {
        ..._model(model),
        'system': request.system,
        'prompt': request.prompt,
        'maxTokens': request.maxTokens.clamp(1, outputTokenCap),
      });
      final map = r is Map ? r : const {};
      final text = map['text'] is String ? map['text'] as String : '';
      return PlatformReplyDto(text: text);
    } on PlatformException catch (e) {
      return PlatformReplyDto(text: '', error: e.message ?? e.code);
    } catch (e) {
      return PlatformReplyDto(text: '', error: 'Gemini Nano: $e');
    }
  }
}

final geminiNanoProvider = Provider<GeminiNanoClient>(
  (ref) => GeminiNanoClient(),
);

// Settings of the built-in assistant (P6-APP-01): off (default) / local GGUF model / opt-in
// cloud, kept in `assistant.json` in Jouleon's config folder like the MCP settings.
//
// The cloud API key is stored in the same file (not in the OS keychain): a keychain plugin
// (flutter_secure_storage) needs libsecret and a running Secret Service on Linux, which the
// headless CI and many desktop setups lack. The file is made readable by the user only
// (chmod 600 on Linux/macOS) and the settings screen says where the key is stored.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../platform_android.dart';
import 'claude_code.dart';
import 'gemini_nano.dart';
import '../project/project_io.dart' show jouleonConfigFile;

/// Which assistant backend is configured.
enum AssistantMode {
  /// No assistant (default).
  off,

  /// A local model; no data leaves the device. Desktop: a GGUF model (llama.cpp). Android:
  /// Gemini Nano (AICore) or a GGUF model, see [AssistantSettings.localEngine].
  local,

  /// The opt-in cloud backend: the Anthropic API with the user's own key, or (desktop) the
  /// user's Claude subscription through Claude Code, see [AssistantSettings.cloudAccess].
  cloud,
}

/// Default cloud model (`jouleon_llm::cloud::DEFAULT_MODEL`).
const defaultCloudModel = 'claude-opus-5-5';

/// Default context window of the local model in tokens (`LocalOptions::default`).
const defaultContextTokens = 12288;

/// The user's assistant settings.
class AssistantSettings {
  const AssistantSettings({
    this.mode = AssistantMode.off,
    this.modelPath,
    this.nCtx = defaultContextTokens,
    this.nThreads = 0,
    this.cloudModel = defaultCloudModel,
    this.apiKey = '',
    this.cloudConsent = false,
    this.localEngine = LocalEngine.geminiNano,
    this.nanoModel = NanoModel.stableFull,
    this.cloudAccess = CloudAccess.apiKey,
    this.claudeCodePath,
    this.applyDirectly = false,
  });

  final AssistantMode mode;

  /// Path of the local `.gguf` model file.
  final String? modelPath;

  /// Context window of the local model in tokens (> 0).
  final int nCtx;

  /// CPU threads of the local model; 0 = all cores.
  final int nThreads;

  /// Cloud model id.
  final String cloudModel;

  /// Cloud API key (stored in the settings file, see the file header).
  final String apiKey;

  /// `true` only after the user ticked the opt-in checkbox of the cloud dialog.
  final bool cloudConsent;

  /// Android: engine of the local assistant (ignored on desktop, which has only GGUF).
  final LocalEngine localEngine;

  /// Android: the Gemini Nano model of [LocalEngine.geminiNano].
  final NanoModel nanoModel;

  /// How the cloud backend reaches Claude: API key (default) or, on desktop, the Claude
  /// subscription through the user's Claude Code CLI (issue #341).
  final CloudAccess cloudAccess;

  /// Explicit path of the `claude` executable; `null` = search (see [ClaudeCodeClient]).
  final String? claudeCodePath;

  /// The assistant's changes of the project are applied without asking first.
  final bool applyDirectly;

  /// Language the assistant (and the features built on it, e.g. the datasheet import) uses:
  /// the language of the app, `de` or `en`. It is not stored.
  String get language => activeLanguageCode;

  /// The cloud backend may only be used with the user's consent.
  bool get cloudAllowed => cloudConsent && mode == AssistantMode.cloud;

  AssistantSettings copyWith({
    AssistantMode? mode,
    String? Function()? modelPath,
    int? nCtx,
    int? nThreads,
    String? cloudModel,
    String? apiKey,
    bool? cloudConsent,
    LocalEngine? localEngine,
    NanoModel? nanoModel,
    CloudAccess? cloudAccess,
    String? Function()? claudeCodePath,
    bool? applyDirectly,
  }) => AssistantSettings(
    mode: mode ?? this.mode,
    modelPath: modelPath != null ? modelPath() : this.modelPath,
    nCtx: nCtx ?? this.nCtx,
    nThreads: nThreads ?? this.nThreads,
    cloudModel: cloudModel ?? this.cloudModel,
    apiKey: apiKey ?? this.apiKey,
    cloudConsent: cloudConsent ?? this.cloudConsent,
    localEngine: localEngine ?? this.localEngine,
    nanoModel: nanoModel ?? this.nanoModel,
    cloudAccess: cloudAccess ?? this.cloudAccess,
    claudeCodePath: claudeCodePath != null
        ? claudeCodePath()
        : this.claudeCodePath,
    applyDirectly: applyDirectly ?? this.applyDirectly,
  );

  /// `true` if [other] can keep the backend session of these settings (nothing that the
  /// session was created with differs). The language is not a setting: the assistant answers
  /// in the language of the app (see `AssistantController`).
  bool sameBackend(AssistantSettings other) =>
      mode == other.mode &&
      modelPath == other.modelPath &&
      nCtx == other.nCtx &&
      nThreads == other.nThreads &&
      cloudModel == other.cloudModel &&
      apiKey == other.apiKey &&
      cloudConsent == other.cloudConsent &&
      localEngine == other.localEngine &&
      nanoModel == other.nanoModel &&
      cloudAccess == other.cloudAccess &&
      claudeCodePath == other.claudeCodePath;

  Map<String, Object?> toJson() => {
    'mode': mode.name,
    'model_path': modelPath,
    'n_ctx': nCtx,
    'n_threads': nThreads,
    'cloud_model': cloudModel,
    'api_key': apiKey,
    'cloud_consent': cloudConsent,
    'local_engine': localEngine.name,
    'nano_model': nanoModel.name,
    'cloud_access': cloudAccess.jsonName,
    'claude_code_path': claudeCodePath,
    'apply_directly': applyDirectly,
  };

  /// Reads [json]; unknown or broken entries fall back to the defaults. Cloud without the
  /// stored consent is read as off.
  static AssistantSettings fromJson(Object? json) {
    if (json is! Map) return const AssistantSettings();
    T? get<T>(String k) => json[k] is T ? json[k] as T : null;
    final mode = AssistantMode.values
        .where((m) => m.name == get<String>('mode'))
        .firstOrNull;
    final consent = get<bool>('cloud_consent') ?? false;
    final nCtx = get<int>('n_ctx');
    final nThreads = get<int>('n_threads');
    return AssistantSettings(
      mode: mode == AssistantMode.cloud && !consent
          ? AssistantMode.off
          : (mode ?? AssistantMode.off),
      modelPath: get<String>('model_path'),
      nCtx: nCtx != null && nCtx > 0 ? nCtx : defaultContextTokens,
      nThreads: nThreads != null && nThreads >= 0 ? nThreads : 0,
      cloudModel: (get<String>('cloud_model') ?? '').trim().isEmpty
          ? defaultCloudModel
          : get<String>('cloud_model')!,
      apiKey: get<String>('api_key') ?? '',
      cloudConsent: consent,
      localEngine:
          LocalEngine.values
              .where((e) => e.name == get<String>('local_engine'))
              .firstOrNull ??
          LocalEngine.geminiNano,
      nanoModel: NanoModel.fromName(get<String>('nano_model')),
      cloudAccess: CloudAccess.fromJson(json['cloud_access']),
      claudeCodePath: (get<String>('claude_code_path') ?? '').trim().isEmpty
          ? null
          : get<String>('claude_code_path')!.trim(),
      applyDirectly: get<bool>('apply_directly') ?? false,
    );
  }
}

/// Persistent [AssistantSettings]; replaced by a fake in widget tests.
abstract interface class AssistantSettingsStore {
  /// The stored settings, `null` if none or unreadable.
  Future<AssistantSettings?> load();

  Future<void> save(AssistantSettings settings);
}

/// Stores the settings as JSON in [jouleonConfigFile] `assistant.json`. Does nothing under
/// `flutter test`, so tests never read or change the developer's own settings.
class JsonAssistantSettingsStore implements AssistantSettingsStore {
  const JsonAssistantSettingsStore();

  File? _file() => Platform.environment.containsKey('FLUTTER_TEST')
      ? null
      : jouleonConfigFile('assistant.json');

  @override
  Future<AssistantSettings?> load() async {
    try {
      final f = _file();
      if (f == null || !await f.exists()) return null;
      return AssistantSettings.fromJson(jsonDecode(await f.readAsString()));
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> save(AssistantSettings settings) async {
    try {
      final f = _file();
      if (f == null) return;
      await f.parent.create(recursive: true);
      if (!await f.exists()) await f.create();
      // Restrict before the key is written (best effort; Windows uses the profile's ACL,
      // Android app storage is private to the app).
      if (!Platform.isWindows && !Platform.isAndroid) {
        await Process.run('chmod', ['600', f.path]);
      }
      await f.writeAsString(jsonEncode(settings.toJson()), flush: true);
    } catch (_) {
      // Never fail a settings change because the file could not be written.
    }
  }
}

final assistantSettingsStoreProvider = Provider<AssistantSettingsStore>(
  (ref) => const JsonAssistantSettingsStore(),
);

/// Jouleon's per-user data directory (downloaded models, user library):
/// `$XDG_DATA_HOME/jouleon` or `~/.local/share/jouleon` on Linux,
/// `~/Library/Application Support/jouleon` on macOS, `%LOCALAPPDATA%\jouleon` on Windows,
/// the app-private files directory on Android; `null` if the base directory is unknown.
Directory? jouleonDataDir() {
  if (Platform.isAndroid) return AndroidPlatform.filesDir;
  final env = Platform.environment;
  String? base;
  if (Platform.isWindows) {
    base = env['LOCALAPPDATA'] ?? env['APPDATA'];
  } else if (Platform.isMacOS) {
    final home = env['HOME'];
    base = home == null ? null : '$home/Library/Application Support';
  } else {
    final xdg = env['XDG_DATA_HOME'];
    final home = env['HOME'];
    base = (xdg != null && xdg.isNotEmpty)
        ? xdg
        : (home == null ? null : '$home/.local/share');
  }
  if (base == null) return null;
  return Directory('$base${Platform.pathSeparator}jouleon');
}

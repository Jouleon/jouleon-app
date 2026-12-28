// Settings of the built-in assistant (P6-APP-01): off (default) / local GGUF model / opt-in
// cloud, kept in `assistant.json` in Jouleon's config folder like the MCP settings.
//
// The cloud API key goes to the operating system's key store. Linux without a running Secret
// Service has none: there the key stays in `assistant.json`, which only the user's account can
// read ([writePrivateFile]). The settings screen says so.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../../l10n/l10n.dart';
import '../../platform_android.dart';
import '../../private_file.dart';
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

/// Version of the text the user agrees to in the cloud dialog. A consent to an older text does
/// not count: version 2 names the summary of the open project that every message carries.
const cloudConsentVersion = 2;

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
    this.consentOutdated = false,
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

  /// Cloud API key (stored in the key store, see the file header).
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

  /// The user agreed to an older text of the consent, so the cloud assistant was switched off
  /// until they agree again. Shown until the mode is chosen; not stored.
  final bool consentOutdated;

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
    consentOutdated: consentOutdated && mode == null,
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

  /// The settings as stored in the file; the API key is left out (see
  /// [JsonAssistantSettingsStore]).
  Map<String, Object?> toJson() => {
    'mode': mode.name,
    'model_path': modelPath,
    'n_ctx': nCtx,
    'n_threads': nThreads,
    'cloud_model': cloudModel,
    'cloud_consent': cloudConsent,
    'cloud_consent_version': cloudConsentVersion,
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
    final agreed = get<bool>('cloud_consent') ?? false;
    final consent =
        agreed &&
        (get<int>('cloud_consent_version') ?? 1) >= cloudConsentVersion;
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
      consentOutdated: mode == AssistantMode.cloud && agreed && !consent,
    );
  }
}

/// Persistent [AssistantSettings]; replaced by a fake in widget tests.
abstract interface class AssistantSettingsStore {
  /// The stored settings, `null` if none or unreadable.
  Future<AssistantSettings?> load();

  Future<void> save(AssistantSettings settings);
}

/// One secret in the operating system's key store; replaced by a fake in tests. The calls throw
/// when there is no key store.
class ApiKeyStore {
  const ApiKeyStore();

  static const _storage = FlutterSecureStorage();
  static const _name = 'jouleon.assistant.api_key';

  Future<String?> read() => _storage.read(key: _name);
  Future<void> write(String key) => _storage.write(key: _name, value: key);
  Future<void> delete() => _storage.delete(key: _name);
}

/// Where the API key is.
enum _KeyPlace {
  none,
  keyStore,

  /// No key store on this system: in the settings file.
  file,

  /// In the key store, which could not be read (e.g. locked).
  unreadable,
}

/// Stores the settings as JSON in [jouleonConfigFile] `assistant.json` and the API key in the
/// key store. Does nothing under `flutter test`, so tests never read or change the developer's
/// own settings.
class JsonAssistantSettingsStore implements AssistantSettingsStore {
  JsonAssistantSettingsStore({this.file, this.keys = const ApiKeyStore()});

  /// The settings file instead of the one in the config folder (tests).
  final File? file;
  final ApiKeyStore keys;

  String _key = '';
  _KeyPlace _place = _KeyPlace.none;

  /// The consent as last loaded or saved, and a key whose deletion failed.
  bool _consent = false;
  bool _deletePending = false;

  Future<AssistantSettings?>? _loading;

  /// Settings waiting to be written, and the running write.
  AssistantSettings? _next;
  Future<void>? _writing;

  File? _file() =>
      file ??
      (kIsWeb || Platform.environment.containsKey('FLUTTER_TEST')
          ? null
          : jouleonConfigFile('assistant.json'));

  @override
  Future<AssistantSettings?> load() => _loading = _load();

  Future<AssistantSettings?> _load() async {
    try {
      final f = _file();
      if (f == null || !await f.exists()) return null;
      final data = jsonDecode(await f.readAsString());
      if (data is! Map) return null;
      final settings = AssistantSettings.fromJson(data);
      _consent = settings.cloudConsent;
      if (data['api_key'] case final String key when key.isNotEmpty) {
        // Written by an older version or without a key store: move it if there is one now.
        _key = key;
        _place = _KeyPlace.file;
        if (await _moveToKeyStore(key)) {
          _place = _KeyPlace.keyStore;
          try {
            await _writeFile(f, settings);
          } catch (_) {
            // The key stays in the file as well; the next save removes it.
          }
        }
      } else if (data['api_key_in_key_store'] == true) {
        try {
          _key = await keys.read() ?? '';
          _place = _key.isEmpty ? _KeyPlace.none : _KeyPlace.keyStore;
        } catch (_) {
          _place = _KeyPlace.unreadable;
        }
      }
      return settings.copyWith(apiKey: _key);
    } catch (_) {
      return null;
    }
  }

  Future<bool> _moveToKeyStore(String key) async {
    try {
      await keys.write(key);
      return await keys.read() == key;
    } catch (_) {
      return false;
    }
  }

  /// Writes the newest settings; calls that come while a write runs are joined into one.
  /// Throws if the settings could not be written or the key not be deleted.
  @override
  Future<void> save(AssistantSettings settings) {
    _next = settings;
    return _writing ??= _writeAll();
  }

  Future<void> _writeAll() async {
    try {
      await (_loading ?? load());
      while (_next != null) {
        final s = _next!;
        _next = null;
        try {
          await _write(s);
        } catch (_) {
          if (_next == null) rethrow;
        }
      }
    } finally {
      _writing = null;
    }
  }

  Future<void> _write(AssistantSettings s) async {
    final f = _file();
    if (f == null) return;
    var deleteFailed = false;
    final withdrawn = _consent && !s.cloudConsent;
    _consent = s.cloudConsent;
    if (s.apiKey.isNotEmpty) {
      if (s.apiKey != _key || _place == _KeyPlace.unreadable) {
        _place = await _moveToKeyStore(s.apiKey)
            ? _KeyPlace.keyStore
            : _KeyPlace.file;
        _key = s.apiKey;
      }
    } else if (_place != _KeyPlace.none &&
        // A key that could not be read is not one the user cleared.
        (_place != _KeyPlace.unreadable || withdrawn || _deletePending)) {
      try {
        await keys.delete();
        _place = _KeyPlace.none;
      } catch (_) {
        if (_place == _KeyPlace.file) {
          _place = _KeyPlace.none;
        } else {
          _place = _KeyPlace.unreadable;
          deleteFailed = true;
        }
      }
      _key = '';
      _deletePending = deleteFailed;
    }
    await _writeFile(f, s);
    if (deleteFailed) {
      throw Exception(currentL10n.assistantSettingsKeyDeleteFailed);
    }
  }

  Future<void> _writeFile(File f, AssistantSettings s) => writePrivateFile(
    f,
    jsonEncode({
      ...s.toJson(),
      if (_place == _KeyPlace.file) 'api_key': _key,
      if (_place == _KeyPlace.keyStore || _place == _KeyPlace.unreadable)
        'api_key_in_key_store': true,
    }),
    secret: _place == _KeyPlace.file,
  );
}

final assistantSettingsStoreProvider = Provider<AssistantSettingsStore>(
  (ref) => JsonAssistantSettingsStore(),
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

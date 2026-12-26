// Claude subscription instead of an API key (issue #341, desktop only): the cloud assistant runs
// on the user's own, locally installed and signed-in Claude Code CLI. Jouleon starts
// `claude -p` as a subprocess for each model turn; the CLI authenticates itself. Jouleon never
// reads, stores or forwards a Claude token and offers no claude.ai login (Anthropic's terms,
// https://code.claude.com/docs/en/legal-and-compliance, "Authentication and credential use").
//
// The conversation loop, the tools and the number guard stay in Rust
// (`assistant_create_claude_code`, `jouleon_llm::prompted::PromptedBackend`): the CLI gets the
// system instruction and the conversation as text and answers in the JSON reply protocol, like
// Gemini Nano on Android. Claude Code's own tools and MCP servers are switched off.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../rust/api.dart';

/// How the cloud assistant reaches Claude.
enum CloudAccess {
  /// Anthropic API with the user's own API key (default).
  apiKey('api_key'),

  /// The user's installed, signed-in Claude Code CLI; usage counts against their Claude plan.
  subscription('subscription');

  const CloudAccess(this.jsonName);

  /// Value in `assistant.json`.
  final String jsonName;

  /// The access stored under [name]; unknown or missing values give [apiKey].
  static CloudAccess fromJson(Object? name) =>
      CloudAccess.values.where((a) => a.jsonName == name).firstOrNull ??
      CloudAccess.apiKey;
}

/// State of the local Claude Code installation.
enum ClaudeCodeState { notInstalled, notSignedIn, signedIn, failed }

/// Result of [ClaudeCodeClient.checkStatus].
class ClaudeCodeStatus {
  const ClaudeCodeStatus(
    this.state, {
    this.executable,
    this.authMethod,
    this.detail,
  });

  final ClaudeCodeState state;

  /// Path of the `claude` executable that was found.
  final String? executable;

  /// Sign-in method as `claude auth status` reports it (e.g. `claude.ai`).
  final String? authMethod;

  /// Error text (explicit path missing, unreadable status).
  final String? detail;

  bool get ready => state == ClaudeCodeState.signedIn && executable != null;

  /// One line for the settings card, in the language of [l10n].
  String message(AppLocalizations l10n) => switch (state) {
    ClaudeCodeState.signedIn => l10n.assistantClaudeCodeSignedIn(
      executable ?? 'claude',
    ),
    ClaudeCodeState.notSignedIn => l10n.assistantClaudeCodeNotSignedIn(
      executable ?? 'claude',
    ),
    ClaudeCodeState.notInstalled =>
      detail == null
          ? l10n.assistantClaudeCodeNotInstalled
          : l10n.assistantClaudeCodePathMissing(detail!),
    ClaudeCodeState.failed => l10n.assistantClaudeCodeStatusFailed(
      detail ?? '',
    ),
  };
}

/// Result of a finished `claude` process.
typedef ClaudeExit = ({int exitCode, String stdout, String stderr});

/// A running `claude` process.
abstract interface class ClaudeProcess {
  /// Completes when the process has exited.
  Future<ClaudeExit> get done;

  /// Ends the process.
  void kill();
}

/// Starts `claude`: [stdin] is written and closed, [environment] replaces the inherited one
/// where given. Throws [ProcessException] if the program cannot be started. Tests inject a fake.
typedef ClaudeLauncher = Future<ClaudeProcess> Function(
  String executable,
  List<String> arguments, {
  required String workingDirectory,
  required Map<String, String> environment,
  String? stdin,
});

/// Directory listing used to find `claude`; tests inject a fake file system.
typedef FileExists = bool Function(String path);

/// Runs one model turn on the user's Claude Code CLI.
class ClaudeCodeClient {
  ClaudeCodeClient({
    ClaudeLauncher? launch,
    FileExists? exists,
    Map<String, String>? environment,
    bool? windows,
    Future<Directory> Function()? createTempDir,
  }) : _launch = launch ?? _launchProcess,
       _exists = exists ?? ((p) => File(p).existsSync()),
       _env = environment ?? Platform.environment,
       _windows = windows ?? Platform.isWindows,
       _createTempDir =
           createTempDir ??
           (() => Directory.systemTemp.createTemp('jouleon-claude-'));

  final ClaudeLauncher _launch;
  final FileExists _exists;
  final Map<String, String> _env;
  final bool _windows;
  final Future<Directory> Function() _createTempDir;

  /// Processes of the running turn and status check; [cancel] ends them.
  final Set<ClaudeProcess> _running = {};

  /// Counts [cancel], for a turn whose process is still being started.
  int _cancels = 0;

  /// Name of the system prompt file in the turn's temporary directory.
  static const systemPromptFileName = 'system-prompt.txt';

  /// The arguments of one isolated turn: print mode with JSON output, the given model and
  /// system prompt, no built-in tools, no MCP servers, no permission prompts, no saved session,
  /// no user/project settings (hooks, plugins), one turn. The prompt comes on stdin; with a
  /// [picture] as a stream of JSON messages ([pictureMessage]), the only input that takes one.
  static List<String> turnArguments({
    required String model,
    required String systemPromptFile,
    bool picture = false,
  }) => [
    '-p',
    if (picture) ...['--input-format', 'stream-json'],
    '--output-format',
    // Input and output formats go together; print mode streams only with `--verbose`.
    if (picture) ...['stream-json', '--verbose'] else 'json',
    if (model.trim().isNotEmpty) ...['--model', model.trim()],
    '--system-prompt-file',
    systemPromptFile,
    '--tools',
    '',
    '--strict-mcp-config',
    '--disallowedTools',
    'mcp__*',
    '--permission-mode',
    'dontAsk',
    '--no-session-persistence',
    '--setting-sources',
    '',
    '--max-turns',
    '1',
  ];

  /// Candidate paths of `claude`, in search order: [explicitPath] alone if set; otherwise every
  /// `PATH` entry, then the folders the installers use (a desktop launch often lacks the
  /// shell's `PATH`).
  List<String> candidates(String? explicitPath) {
    final explicit = explicitPath?.trim() ?? '';
    if (explicit.isNotEmpty) return [explicit];
    final sep = _windows ? ';' : ':';
    final slash = _windows ? r'\' : '/';
    final names = _windows
        ? const ['claude.exe', 'claude.cmd']
        : const ['claude'];
    final dirs = <String>[
      ...(_env['PATH'] ?? _env['Path'] ?? '')
          .split(sep)
          .where((d) => d.trim().isNotEmpty),
    ];
    if (_windows) {
      final profile = _env['USERPROFILE'];
      final appData = _env['APPDATA'];
      final local = _env['LOCALAPPDATA'];
      if (profile != null) {
        dirs.add('$profile\\.local\\bin');
        dirs.add('$profile\\.claude\\local');
      }
      if (local != null) dirs.add('$local\\Programs\\claude');
      if (appData != null) dirs.add('$appData\\npm');
    } else {
      final home = _env['HOME'];
      if (home != null) {
        dirs.add('$home/.local/bin');
        dirs.add('$home/.claude/local');
        dirs.add('$home/.npm-global/bin');
        dirs.add('$home/.bun/bin');
      }
      dirs.addAll(const [
        '/opt/homebrew/bin',
        '/usr/local/bin',
        '/home/linuxbrew/.linuxbrew/bin',
        '/usr/bin',
      ]);
    }
    final out = <String>[];
    for (final d in dirs) {
      final dir = d.endsWith(slash) ? d.substring(0, d.length - 1) : d;
      for (final n in names) {
        final p = '$dir$slash$n';
        if (!out.contains(p)) out.add(p);
      }
    }
    return out;
  }

  /// The `claude` executable to run, or `null` if none is found.
  String? locate(String? explicitPath) =>
      candidates(explicitPath).where(_exists).firstOrNull;

  /// Environment of the child: the app's, with the executable's folder in front of `PATH`, so
  /// an npm install finds its `node` next to it.
  Map<String, String> _childEnvironment(String executable) {
    final env = Map<String, String>.of(_env);
    final slash = _windows ? r'\' : '/';
    final i = executable.lastIndexOf(slash);
    if (i > 0) {
      final key = env.containsKey('PATH') || !_windows ? 'PATH' : 'Path';
      final sep = _windows ? ';' : ':';
      final old = env[key] ?? '';
      env[key] = old.isEmpty
          ? executable.substring(0, i)
          : '${executable.substring(0, i)}$sep$old';
    }
    return env;
  }

  /// Whether `claude` is installed and signed in (`claude auth status`). Never throws.
  Future<ClaudeCodeStatus> checkStatus(String? explicitPath) async {
    final exe = locate(explicitPath);
    if (exe == null) {
      final explicit = explicitPath?.trim() ?? '';
      return ClaudeCodeStatus(
        ClaudeCodeState.notInstalled,
        detail: explicit.isEmpty ? null : explicit,
      );
    }
    Directory? dir;
    try {
      dir = await _createTempDir();
      final p = await _launch(
        exe,
        const ['auth', 'status', '--json'],
        workingDirectory: dir.path,
        environment: _childEnvironment(exe),
      );
      _running.add(p);
      final ClaudeExit r;
      try {
        r = await p.done.timeout(const Duration(seconds: 30));
      } finally {
        _running.remove(p);
      }
      return parseStatus(exe, r);
    } on ProcessException catch (e) {
      final explicit = explicitPath?.trim() ?? '';
      return ClaudeCodeStatus(
        ClaudeCodeState.notInstalled,
        detail: explicit.isEmpty ? null : '${e.executable}: ${e.message}',
      );
    } on TimeoutException {
      return ClaudeCodeStatus(
        ClaudeCodeState.failed,
        executable: exe,
        detail: 'claude auth status: timeout',
      );
    } catch (e) {
      return ClaudeCodeStatus(
        ClaudeCodeState.failed,
        executable: exe,
        detail: '$e',
      );
    } finally {
      await _delete(dir);
    }
  }

  /// Reads the output of `claude auth status --json`.
  static ClaudeCodeStatus parseStatus(String executable, ClaudeExit r) {
    final json = _decodeObject(r.stdout);
    if (json != null && json['loggedIn'] is bool) {
      final method = json['authMethod'] is String
          ? json['authMethod'] as String
          : null;
      return ClaudeCodeStatus(
        json['loggedIn'] == true
            ? ClaudeCodeState.signedIn
            : ClaudeCodeState.notSignedIn,
        executable: executable,
        authMethod: method,
      );
    }
    final text = [
      r.stderr.trim(),
      r.stdout.trim(),
    ].where((t) => t.isNotEmpty).join('\n');
    return ClaudeCodeStatus(
      ClaudeCodeState.failed,
      executable: executable,
      detail: text.isEmpty ? 'exit code ${r.exitCode}' : _shorten(text),
    );
  }

  /// The user message on stdin for a turn with a picture: the [png] first, then [prompt].
  static String pictureMessage(String prompt, Uint8List png) {
    final message = jsonEncode({
      'type': 'user',
      'message': {
        'role': 'user',
        'content': [
          {
            'type': 'image',
            'source': {
              'type': 'base64',
              'media_type': 'image/png',
              'data': base64Encode(png),
            },
          },
          {'type': 'text', 'text': prompt},
        ],
      },
    });
    return '$message\n';
  }

  /// Generates the reply to [request] with [model] on [executable]; [png] is shown to the model
  /// with it. Never throws: failures come
  /// back in [PlatformReplyDto.error], which the Rust loop reports as the turn's error. The
  /// turn runs in a new empty temporary directory (no project `CLAUDE.md` or settings are
  /// picked up), which is deleted afterwards.
  Future<PlatformReplyDto> generate({
    required String executable,
    required String model,
    required PlatformPromptDto request,
    Uint8List? png,
  }) async {
    Directory? dir;
    final cancels = _cancels;
    try {
      dir = await _createTempDir();
      final slash = _windows ? r'\' : '/';
      final systemFile = '${dir.path}$slash$systemPromptFileName';
      await File(systemFile).writeAsString(request.system, flush: true);
      if (_cancels != cancels) {
        return const PlatformReplyDto(text: '', error: 'cancelled');
      }
      final p = await _launch(
        executable,
        turnArguments(
          model: model,
          systemPromptFile: systemFile,
          picture: png != null,
        ),
        workingDirectory: dir.path,
        environment: _childEnvironment(executable),
        stdin: png == null
            ? request.prompt
            : pictureMessage(request.prompt, png),
      );
      _running.add(p);
      if (_cancels != cancels) p.kill();
      try {
        return parseTurn(await p.done);
      } finally {
        _running.remove(p);
      }
    } on ProcessException catch (e) {
      return PlatformReplyDto(
        text: '',
        error: currentL10n.assistantClaudeCodeStartFailed(
          e.executable,
          e.message,
        ),
      );
    } catch (e) {
      return PlatformReplyDto(text: '', error: 'Claude Code: $e');
    } finally {
      await _delete(dir);
    }
  }

  /// Maps the output of `claude -p` (one JSON object, or the `result` line of a stream) to a reply
  /// or an error.
  static PlatformReplyDto parseTurn(ClaudeExit r) {
    final json = _decodeObject(r.stdout);
    if (json != null) {
      final result = json['result'] is String ? json['result'] as String : '';
      final isError = json['is_error'] == true || r.exitCode != 0;
      if (!isError && result.trim().isNotEmpty) {
        return PlatformReplyDto(text: result);
      }
      final message = result.trim().isNotEmpty
          ? result.trim()
          : (json['subtype'] is String ? json['subtype'] as String : '');
      return PlatformReplyDto(text: '', error: _errorText(message, r));
    }
    return PlatformReplyDto(text: '', error: _errorText('', r));
  }

  static String _errorText(String message, ClaudeExit r) {
    final detail = [
      message,
      r.stderr.trim(),
    ].where((t) => t.isNotEmpty).join('\n');
    final lower = detail.toLowerCase();
    if (lower.contains('not signed in') ||
        lower.contains('not logged in') ||
        lower.contains('authentication') ||
        lower.contains('please run /login') ||
        lower.contains('invalid api key')) {
      return currentL10n.assistantClaudeCodeAuthError(_shorten(detail));
    }
    if (lower.contains('usage limit') || lower.contains('rate limit')) {
      return currentL10n.assistantClaudeCodeLimitError(_shorten(detail));
    }
    if (detail.isEmpty) {
      return currentL10n.assistantClaudeCodeFailed('exit code ${r.exitCode}');
    }
    return currentL10n.assistantClaudeCodeFailed(_shorten(detail));
  }

  /// Ends the running turn or status check (the assistant's cancel button, a closed session).
  void cancel() {
    _cancels++;
    for (final p in _running.toList()) {
      p.kill();
    }
  }

  static Map<String, Object?>? _decodeObject(String text) {
    final t = text.trim();
    if (t.isEmpty) return null;
    try {
      final v = jsonDecode(t);
      return v is Map<String, Object?> ? v : null;
    } catch (_) {
      // `--output-format json` writes one object, `stream-json` one per line, the result last:
      // take the last result, else the last line that is an object.
      Map<String, Object?>? last;
      for (final line in t.split('\n').reversed) {
        try {
          final v = jsonDecode(line.trim());
          if (v is! Map<String, Object?>) continue;
          if (v['type'] == 'result') return v;
          last ??= v;
        } catch (_) {}
      }
      return last;
    }
  }

  static String _shorten(String s) =>
      s.length <= 500 ? s : '${s.substring(0, 500)} …';

  static Future<void> _delete(Directory? dir) async {
    if (dir == null) return;
    try {
      await dir.delete(recursive: true);
    } catch (_) {
      // A file still open on Windows: the system's temp cleanup removes it later.
    }
  }
}

class _IoClaudeProcess implements ClaudeProcess {
  _IoClaudeProcess(this._p, String? stdin) {
    final out = _p.stdout.transform(utf8.decoder).join();
    final err = _p.stderr.transform(utf8.decoder).join();
    if (stdin != null) _p.stdin.write(stdin);
    final closed = _p.stdin.close().catchError((_) {});
    done = () async {
      final code = await _p.exitCode;
      await closed;
      return (exitCode: code, stdout: await out, stderr: await err);
    }();
  }

  final Process _p;

  @override
  late final Future<ClaudeExit> done;

  @override
  void kill() {
    // Windows: a `.cmd` shim runs `node` as a child; kill the whole tree.
    if (Platform.isWindows) {
      Process.run('taskkill', ['/PID', '${_p.pid}', '/T', '/F']).ignore();
    }
    _p.kill();
  }
}

Future<ClaudeProcess> _launchProcess(
  String executable,
  List<String> arguments, {
  required String workingDirectory,
  required Map<String, String> environment,
  String? stdin,
}) async {
  final lower = executable.toLowerCase();
  final p = await Process.start(
    executable,
    arguments,
    workingDirectory: workingDirectory,
    environment: environment,
    includeParentEnvironment: false,
    // npm installs `claude.cmd` on Windows, which only cmd.exe runs.
    runInShell: lower.endsWith('.cmd') || lower.endsWith('.bat'),
  );
  return _IoClaudeProcess(p, stdin);
}

final claudeCodeProvider = Provider<ClaudeCodeClient>(
  (ref) => ClaudeCodeClient(),
);

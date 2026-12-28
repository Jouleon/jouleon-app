// Claude subscription through Claude Code (issue #341): argument building, finding `claude`,
// reply and status parsing, error mapping, cancel and temp-directory cleanup with a fake
// process, and the settings switch (desktop only).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:jouleon/src/features/assistant/assistant_controller.dart';
import 'package:jouleon/src/features/assistant/assistant_service.dart';
import 'package:jouleon/src/features/assistant/assistant_settings.dart';
import 'package:jouleon/src/features/assistant/assistant_settings_card.dart';
import 'package:jouleon/src/features/assistant/claude_code.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:material_ui/material_ui.dart';

import '../support/l10n.dart';
import 'fakes.dart';

class FakeProcess implements ClaudeProcess {
  FakeProcess([ClaudeExit? exit]) {
    if (exit != null) _done.complete(exit);
  }

  final _done = Completer<ClaudeExit>();
  bool killed = false;

  void finish(ClaudeExit exit) => _done.complete(exit);

  @override
  Future<ClaudeExit> get done => _done.future;

  @override
  void kill() {
    killed = true;
    if (!_done.isCompleted) {
      _done.complete((exitCode: -9, stdout: '', stderr: ''));
    }
  }
}

class Launch {
  Launch(this.executable, this.arguments, this.cwd, this.env, this.stdin);
  final String executable;
  final List<String> arguments;
  final String cwd;
  final Map<String, String> env;
  final String? stdin;

  /// Text of the system prompt file while the process ran.
  String? systemPrompt;
  bool cwdExisted = false;
}

ClaudeExit ok(String stdout) => (exitCode: 0, stdout: stdout, stderr: '');

const _signedIn =
    '{"loggedIn": true, "authMethod": "claude.ai", "apiProvider": "firstParty"}';
const _signedOut = '{"loggedIn": false, "authMethod": "none"}';

void main() {
  setUp(() => setActiveLanguageCode('en'));
  tearDown(() => setActiveLanguageCode('de'));

  ClaudeCodeClient client({
    required FutureOr<ClaudeProcess> Function(Launch) onLaunch,
    Set<String> files = const {'/home/u/.local/bin/claude'},
    Map<String, String> env = const {'HOME': '/home/u', 'PATH': '/usr/bin'},
    bool windows = false,
    List<Launch>? log,
  }) => ClaudeCodeClient(
    exists: files.contains,
    environment: env,
    windows: windows,
    launch:
        (
          exe,
          args, {
          required workingDirectory,
          required environment,
          stdin,
        }) async {
          final l = Launch(exe, args, workingDirectory, environment, stdin);
          l.cwdExisted = Directory(workingDirectory).existsSync();
          final i = args.indexOf('--system-prompt-file');
          if (i >= 0) l.systemPrompt = File(args[i + 1]).readAsStringSync();
          log?.add(l);
          return onLaunch(l);
        },
  );

  const request = PlatformPromptDto(
    system: 'SYSTEM',
    prompt: 'User:\nHi\n\nAssistant:\n',
    maxTokens: 4096,
  );

  group('arguments', () {
    test('one isolated print-mode turn without tools, MCP or settings', () {
      final a = ClaudeCodeClient.turnArguments(
        model: ' claude-opus-5-5 ',
        systemPromptFile: '/tmp/x/system-prompt.txt',
      );
      expect(a, [
        '-p',
        '--output-format',
        'json',
        '--model',
        'claude-opus-5-5',
        '--system-prompt-file',
        '/tmp/x/system-prompt.txt',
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
      ]);
      // No credential handling and no --bare (which would skip the subscription sign-in).
      expect(a.join(' '), isNot(contains('token')));
      expect(a, isNot(contains('--bare')));
      expect(
        ClaudeCodeClient.turnArguments(model: '', systemPromptFile: 'f'),
        isNot(contains('--model')),
      );
    });
  });

  group('finding claude', () {
    test('PATH first, then the installer folders (desktop launch)', () {
      final c = ClaudeCodeClient(
        exists: (_) => false,
        environment: const {'HOME': '/home/u', 'PATH': '/a:/b/'},
        windows: false,
      );
      final list = c.candidates(null);
      expect(list.take(2), ['/a/claude', '/b/claude']);
      expect(list, contains('/home/u/.local/bin/claude'));
      expect(list, contains('/home/u/.claude/local/claude'));
      expect(list, contains('/opt/homebrew/bin/claude'));
      expect(c.locate(null), isNull);
      final found = ClaudeCodeClient(
        exists: (p) => p == '/home/u/.local/bin/claude',
        environment: const {'HOME': '/home/u', 'PATH': '/usr/bin'},
        windows: false,
      );
      expect(found.locate(null), '/home/u/.local/bin/claude');
    });

    test('Windows: .exe and the npm .cmd shim, user profile folders', () {
      final c = ClaudeCodeClient(
        exists: (_) => false,
        environment: const {
          'Path': r'C:\Windows',
          'USERPROFILE': r'C:\Users\u',
          'APPDATA': r'C:\Users\u\AppData\Roaming',
        },
        windows: true,
      );
      final list = c.candidates(null);
      expect(list.first, r'C:\Windows\claude.exe');
      expect(list, contains(r'C:\Users\u\.local\bin\claude.exe'));
      expect(list, contains(r'C:\Users\u\AppData\Roaming\npm\claude.cmd'));
    });

    test('an explicit path is the only candidate', () {
      final c = ClaudeCodeClient(
        exists: (_) => true,
        environment: const {'PATH': '/usr/bin'},
        windows: false,
      );
      expect(c.candidates('  /opt/claude  '), ['/opt/claude']);
    });
  });

  group('status', () {
    test('signed in, not signed in, not installed, explicit path', () async {
      final log = <Launch>[];
      final signedIn = await client(
        log: log,
        onLaunch: (_) => FakeProcess(ok(_signedIn)),
      ).checkStatus(null);
      expect(signedIn.state, ClaudeCodeState.signedIn);
      expect(signedIn.ready, isTrue);
      expect(signedIn.executable, '/home/u/.local/bin/claude');
      expect(signedIn.authMethod, 'claude.ai');
      expect(log.single.arguments, ['auth', 'status', '--json']);
      // The executable's folder is put in front of PATH (npm installs need node there).
      expect(log.single.env['PATH'], '/home/u/.local/bin:/usr/bin');
      expect(Directory(log.single.cwd).existsSync(), isFalse);

      final out = await client(
        onLaunch: (_) =>
            FakeProcess((exitCode: 1, stdout: _signedOut, stderr: '')),
      ).checkStatus(null);
      expect(out.state, ClaudeCodeState.notSignedIn);
      expect(out.message(currentL10n), contains('/login'));

      final missing = await client(
        files: const {},
        onLaunch: (_) => throw StateError('must not start'),
      ).checkStatus(null);
      expect(missing.state, ClaudeCodeState.notInstalled);
      expect(missing.message(currentL10n), contains('not found'));

      final explicit = await client(
        files: const {},
        onLaunch: (_) => throw StateError('must not start'),
      ).checkStatus('/nowhere/claude');
      expect(explicit.state, ClaudeCodeState.notInstalled);
      expect(explicit.message(currentL10n), contains('/nowhere/claude'));
    });

    test('a program that cannot start or prints no JSON', () async {
      final cannot = await client(
        onLaunch: (_) => throw const ProcessException('claude', [], 'denied'),
      ).checkStatus(null);
      expect(cannot.state, ClaudeCodeState.notInstalled);
      final old = await client(
        onLaunch: (_) => FakeProcess((
          exitCode: 1,
          stdout: '',
          stderr: 'unknown command auth',
        )),
      ).checkStatus(null);
      expect(old.state, ClaudeCodeState.failed);
      expect(old.message(currentL10n), contains('unknown command auth'));
    });
  });

  group('turn', () {
    test('prompt on stdin, system prompt in a file, result text back, '
        'temp directory removed', () async {
      final log = <Launch>[];
      final r =
          await client(
            log: log,
            onLaunch: (_) => FakeProcess(
              ok(
                '{"type":"result","subtype":"success","is_error":false,'
                '"result":"{\\"answer\\": \\"42 W\\"}"}',
              ),
            ),
          ).generate(
            executable: '/home/u/.local/bin/claude',
            model: 'claude-opus-5-5',
            request: request,
          );
      expect(r.error, isNull);
      expect(r.text, '{"answer": "42 W"}');
      final l = log.single;
      expect(l.stdin, request.prompt);
      expect(l.systemPrompt, 'SYSTEM');
      expect(l.cwdExisted, isTrue);
      expect(l.arguments, contains('claude-opus-5-5'));
      expect(Directory(l.cwd).existsSync(), isFalse);
    });

    test('a picture goes in as a message of a JSON stream', () async {
      final log = <Launch>[];
      final r =
          await client(
            log: log,
            onLaunch: (_) => FakeProcess(
              ok(
                '{"type":"system","subtype":"init"}\n'
                '{"type":"assistant","message":{"content":[]}}\n'
                '{"type":"result","is_error":false,"result":"{\\"parts\\": []}"}\n'
                '{"type":"system","subtype":"end"}\n',
              ),
            ),
          ).generate(
            executable: '/home/u/.local/bin/claude',
            model: 'claude-opus-5-5',
            request: request,
            png: Uint8List.fromList([1, 2, 3]),
          );
      expect(r.error, isNull);
      expect(r.text, '{"parts": []}');
      final l = log.single;
      expect(l.arguments.take(6), [
        '-p',
        '--input-format',
        'stream-json',
        '--output-format',
        'stream-json',
        '--verbose',
      ]);
      // Everything after the formats is the isolated turn without a picture.
      expect(
        l.arguments.skip(6),
        ClaudeCodeClient.turnArguments(
          model: 'claude-opus-5-5',
          systemPromptFile:
              l.arguments[l.arguments.indexOf('--system-prompt-file') + 1],
        ).skip(3),
      );
      // One line, the picture before the text.
      expect(l.stdin!.trimRight(), isNot(contains('\n')));
      final message = jsonDecode(l.stdin!) as Map<String, Object?>;
      expect(message['type'], 'user');
      expect((message['message']! as Map)['content'], [
        {
          'type': 'image',
          'source': {
            'type': 'base64',
            'media_type': 'image/png',
            'data': base64Encode([1, 2, 3]),
          },
        },
        {'type': 'text', 'text': request.prompt},
      ]);
    });

    test(
      'errors: not signed in, usage limit, other, no JSON, no start',
      () async {
        Future<PlatformReplyDto> run(ClaudeExit e) =>
            client(onLaunch: (_) => FakeProcess(e))
                .generate(executable: 'claude', model: 'm', request: request);
        final auth = await run((
          exitCode: 1,
          stdout:
              '{"is_error":true,"result":"Not logged in · Please run /login"}',
          stderr: '',
        ));
        expect(auth.error, contains('not signed in'));
        final limit = await run((
          exitCode: 1,
          stdout: '{"is_error":true,"result":"Claude usage limit reached"}',
          stderr: '',
        ));
        expect(limit.error, contains('usage limit'));
        final other = await run((
          exitCode: 1,
          stdout: '{"is_error":true,"result":"model not found: m"}',
          stderr: '',
        ));
        expect(other.error, contains('model not found: m'));
        final noJson = await run((exitCode: 2, stdout: '', stderr: 'boom'));
        expect(noJson.error, contains('boom'));
        final empty = await run(ok('{"is_error":false,"result":""}'));
        expect(empty.error, isNotNull);
        final noStart = await client(
          onLaunch: (_) => throw const ProcessException('claude', [], 'gone'),
        ).generate(executable: 'claude', model: 'm', request: request);
        expect(noStart.error, contains('gone'));
      },
    );

    test('cancel also ends a turn that is just starting', () async {
      final started = Completer<ClaudeProcess>();
      final p = FakeProcess();
      final log = <Launch>[];
      final c = client(log: log, onLaunch: (_) => started.future);
      final reply = c.generate(executable: 'e', model: 'm', request: request);
      while (log.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      c.cancel();
      started.complete(p);
      expect((await reply).error, isNotNull);
      expect(p.killed, isTrue);
    });

    test('cancel kills the running process and cleans up', () async {
      final p = FakeProcess();
      final log = <Launch>[];
      final c = client(log: log, onLaunch: (_) => p);
      final reply = c.generate(
        executable: 'claude',
        model: 'm',
        request: request,
      );
      await Future<void>.delayed(Duration.zero);
      while (log.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      c.cancel();
      final r = await reply;
      expect(p.killed, isTrue);
      expect(r.error, isNotNull);
      expect(Directory(log.single.cwd).existsSync(), isFalse);
    });
  });

  group('settings', () {
    test('cloud_access and claude_code_path are stored; old files read as '
        'API key', () {
      const s = AssistantSettings(
        mode: AssistantMode.cloud,
        cloudConsent: true,
        cloudAccess: CloudAccess.subscription,
        claudeCodePath: '/opt/claude',
      );
      final json = s.toJson();
      expect(json['cloud_access'], 'subscription');
      expect(json['claude_code_path'], '/opt/claude');
      final back = AssistantSettings.fromJson(json);
      expect(back.cloudAccess, CloudAccess.subscription);
      expect(back.claudeCodePath, '/opt/claude');
      expect(back.sameBackend(s), isTrue);
      expect(
        s.sameBackend(s.copyWith(cloudAccess: CloudAccess.apiKey)),
        isFalse,
      );
      expect(s.sameBackend(s.copyWith(claudeCodePath: () => null)), isFalse);
      final old = AssistantSettings.fromJson({
        'mode': 'cloud',
        'cloud_consent': true,
        'cloud_consent_version': cloudConsentVersion,
        'api_key': 'k',
      });
      expect(old.cloudAccess, CloudAccess.apiKey);
      expect(old.claudeCodePath, isNull);
      expect(
        AssistantSettings.fromJson({'cloud_access': 'nonsense'}).cloudAccess,
        CloudAccess.apiKey,
      );
    });
  });

  group('settings card', () {
    Future<ProviderContainer> pump(
      WidgetTester tester,
      ClaudeCodeClient claude,
    ) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            assistantServiceProvider.overrideWithValue(FakeAssistantService()),
            assistantProjectProvider.overrideWithValue(null),
            assistantSettingsStoreProvider.overrideWithValue(
              FakeSettingsStore(
                const AssistantSettings(
                  mode: AssistantMode.cloud,
                  cloudConsent: true,
                  apiKey: 'k',
                ),
              ),
            ),
            claudeCodeProvider.overrideWithValue(claude),
          ],
          child: l10nApp(
            locale: const Locale('en'),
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

    testWidgets(
      'desktop: switch API key | Claude subscription, path and test',
      (tester) async {
        final claude = ClaudeCodeClient(
          exists: (p) => p == '/opt/claude',
          environment: const {'PATH': '/usr/bin'},
          windows: false,
          launch: (
            exe,
            args, {
            required workingDirectory,
            required environment,
            stdin,
          }) async => FakeProcess(ok(_signedIn)),
        );
        final c = await pump(tester, claude);
        expect(find.byKey(const Key('assistant.cloudAccess')), findsOneWidget);
        expect(find.byKey(const Key('assistant.apiKey')), findsOneWidget);
        expect(find.byKey(const Key('assistant.claudeCodePath')), findsNothing);

        await tester.tap(
          find.byKey(const Key('assistant.cloudAccess.subscription')),
        );
        await tester.pumpAndSettle();
        expect(
          c.read(assistantProvider).settings.cloudAccess,
          CloudAccess.subscription,
        );
        expect(find.byKey(const Key('assistant.apiKey')), findsNothing);
        expect(
          find.byKey(const Key('assistant.subscriptionNote')),
          findsOneWidget,
        );
        await tester.enterText(
          find.byKey(const Key('assistant.claudeCodePath')),
          '/opt/claude',
        );
        await tester.pump();
        expect(
          c.read(assistantProvider).settings.claudeCodePath,
          '/opt/claude',
        );

        await tester.runAsync(() async {
          await tester.tap(find.byKey(const Key('assistant.claudeCodeTest')));
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Claude Code is signed in (/opt/claude)'),
          findsOneWidget,
        );
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    testWidgets('Android: no switch, API key only', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await pump(tester, ClaudeCodeClient(exists: (_) => false));
      expect(find.byKey(const Key('assistant.cloudAccess')), findsNothing);
      expect(find.byKey(const Key('assistant.apiKey')), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });
  });
}

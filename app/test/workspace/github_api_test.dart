// GitHub calls of the workspace (pull request, release, attachments) against a mock client:
// what is sent, what comes back, and that the token never shows up in an error.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jouleon/src/features/workspace/github_api.dart';

const _repo = GitHubRepo('acme', 'team');
const _token = 'secret-token';

void main() {
  test('repository of a remote URL', () {
    expect(gitHubRepoOf('https://github.com/acme/team.git'), _repo);
    expect(gitHubRepoOf('https://github.com/acme/team/'), _repo);
    expect(gitHubRepoOf('https://GitHub.com/acme/team'), _repo);
    for (final url in [
      null,
      '',
      '/media/share/team.git',
      'https://gitlab.com/acme/team.git',
      'https://github.com.evil.example/acme/team.git',
      'http://github.com/acme/team.git',
      'https://github.com/acme',
      'https://github.com/acme/team/tree/main',
    ]) {
      expect(gitHubRepoOf(url), isNull, reason: '$url');
    }
  });

  test('creates a pull request', () async {
    late http.Request sent;
    final api = GitHubApi(
      MockClient((r) async {
        sent = r;
        return http.Response(
          '{"html_url": "https://github.com/acme/team/pull/7"}',
          201,
        );
      }),
    );
    final url = await api.createPullRequest(
      repo: _repo,
      token: _token,
      head: 'faster',
      base: 'main',
      title: 'Größere f_sw',
      body: 'text',
    );
    expect(url, 'https://github.com/acme/team/pull/7');
    expect(sent.method, 'POST');
    expect(sent.url.toString(), 'https://api.github.com/repos/acme/team/pulls');
    expect(sent.headers['Authorization'], 'Bearer $_token');
    expect(jsonDecode(utf8.decode(sent.bodyBytes)), {
      'title': 'Größere f_sw',
      'head': 'faster',
      'base': 'main',
      'body': 'text',
    });
  });

  test('an existing pull request is returned instead', () async {
    final api = GitHubApi(
      MockClient((r) async {
        if (r.method == 'POST') {
          return http.Response('{"message": "Validation Failed"}', 422);
        }
        expect(r.url.queryParameters, {
          'head': 'acme:faster',
          'base': 'main',
          'state': 'open',
        });
        return http.Response(
          '[{"html_url": "https://github.com/acme/team/pull/3"}]',
          200,
        );
      }),
    );
    expect(
      await api.createPullRequest(
        repo: _repo,
        token: _token,
        head: 'faster',
        base: 'main',
        title: 't',
      ),
      'https://github.com/acme/team/pull/3',
    );
  });

  test('a refused pull request shows the text of GitHub', () async {
    final api = GitHubApi(
      MockClient(
        (r) async => r.method == 'POST'
            ? http.Response(
                '{"message": "Validation Failed", '
                '"errors": [{"field": "head", "code": "invalid"}]}',
                422,
              )
            : http.Response('[]', 200),
      ),
    );
    await expectLater(
      api.createPullRequest(
        repo: _repo,
        token: _token,
        head: 'local-only',
        base: 'main',
        title: 't',
      ),
      throwsA(
        isA<GitHubFailure>()
            .having((f) => f.status, 'status', 422)
            .having(
              (f) => f.message,
              'message',
              'Validation Failed: head invalid',
            ),
      ),
    );
  });

  test('a moved repository is told apart from a refusal', () async {
    GitHubApi answering(int status) => GitHubApi(
      MockClient((r) async => http.Response('{"message": "m"}', status)),
    );
    for (final (status, kind) in [
      (307, GitHubFailureKind.moved),
      (403, GitHubFailureKind.refused),
    ]) {
      await expectLater(
        answering(status)
            .createRelease(repo: _repo, token: _token, tag: 't', name: 'n'),
        throwsA(isA<GitHubFailure>().having((f) => f.kind, 'kind', kind)),
      );
    }
  });

  test('creates a release and attaches a file to it', () async {
    final sent = <http.Request>[];
    final api = GitHubApi(
      MockClient((r) async {
        sent.add(r);
        return http.Response(
          jsonEncode({
            'id': 5,
            'html_url': 'https://github.com/acme/team/releases/5',
            'upload_url':
                'https://uploads.github.com/repos/acme/team/releases/5/assets'
                '{?name,label}',
          }),
          201,
        );
      }),
    );
    final release = await api.createRelease(
      repo: _repo,
      token: _token,
      tag: 'project/buck/v1.2.0',
      name: 'Buck 1.2.0',
      notes: 'n',
    );
    expect(release.htmlUrl, 'https://github.com/acme/team/releases/5');
    expect(jsonDecode(sent.single.body), {
      'tag_name': 'project/buck/v1.2.0',
      'name': 'Buck 1.2.0',
      'body': 'n',
    });

    await api.uploadAsset(
      release: release,
      token: _token,
      fileName: 'buck 1.2.0.pdf',
      bytes: Uint8List.fromList([1, 2, 255]),
      contentType: 'application/pdf',
    );
    final up = sent.last;
    expect(up.url.host, 'uploads.github.com');
    expect(up.url.queryParameters, {'name': 'buck 1.2.0.pdf'});
    expect(up.headers['Content-Type'], 'application/pdf');
    expect(up.bodyBytes, [1, 2, 255]);
  });

  test('no token in a network error, no upload to a foreign host', () async {
    final hosts = <String>[];
    final api = GitHubApi(
      MockClient((r) async {
        hosts.add(r.url.host);
        throw http.ClientException('no route', r.url);
      }),
    );
    await expectLater(
      api.createRelease(repo: _repo, token: _token, tag: 't', name: 'n'),
      throwsA(
        isA<GitHubFailure>()
            .having((f) => f.status, 'status', 0)
            .having((f) => '$f', 'text', isNot(contains(_token))),
      ),
    );
    // A release answer that names a foreign upload host gets neither file nor token.
    await expectLater(
      api.uploadAsset(
        release: const GitHubRelease(
          htmlUrl: '',
          uploadUrl: 'https://evil.example/assets',
        ),
        token: _token,
        fileName: 'f',
        bytes: Uint8List(1),
        contentType: 'application/pdf',
      ),
      throwsA(isA<GitHubFailure>()),
    );
    expect(hosts, ['api.github.com']);
  });
}

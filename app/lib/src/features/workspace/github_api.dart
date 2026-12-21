// GitHub REST calls of the workspace (Git support G5, "review on the host" and "release
// assets"): create a pull request, create a release for a pushed tag and attach files to it.
// Used only when the workspace's remote is on github.com and the key store has a token for it
// (device-flow sign-in or a personal access token with repository access). The token is sent
// only to api.github.com and uploads.github.com, never logged and never part of an error text.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

/// Owner and name of a repository on github.com.
class GitHubRepo {
  const GitHubRepo(this.owner, this.name);

  final String owner;
  final String name;

  @override
  bool operator ==(Object other) =>
      other is GitHubRepo && other.owner == owner && other.name == name;

  @override
  int get hashCode => Object.hash(owner, name);

  @override
  String toString() => '$owner/$name';
}

/// The repository of an HTTPS remote URL on github.com
/// (`https://github.com/<owner>/<name>[.git][/]`), or `null` for any other remote.
GitHubRepo? gitHubRepoOf(String? remoteUrl) {
  if (remoteUrl == null) return null;
  final u = Uri.tryParse(remoteUrl.trim());
  if (u == null || u.scheme != 'https') return null;
  if (u.host.toLowerCase() != 'github.com') return null;
  final parts = u.pathSegments.where((s) => s.isNotEmpty).toList();
  if (parts.length != 2) return null;
  final name = parts[1].endsWith('.git')
      ? parts[1].substring(0, parts[1].length - 4)
      : parts[1];
  if (parts[0].isEmpty || name.isEmpty) return null;
  return GitHubRepo(parts[0], name);
}

/// Why a GitHub call failed; the screen has a text for the first two.
enum GitHubFailureKind {
  /// No connection.
  unreachable,

  /// The repository was renamed or transferred: the remote URL is out of date.
  moved,

  /// GitHub said no; [GitHubFailure.message] tells why.
  refused,
}

/// A failed GitHub call: [message] is GitHub's own message (no token, no headers).
class GitHubFailure implements Exception {
  const GitHubFailure(this.status, this.message);

  /// HTTP status code; 0 when GitHub could not be reached.
  final int status;
  final String message;

  GitHubFailureKind get kind => switch (status) {
    0 => GitHubFailureKind.unreachable,
    301 || 302 || 307 || 308 => GitHubFailureKind.moved,
    _ => GitHubFailureKind.refused,
  };

  @override
  String toString() => status == 0 ? message : 'GitHub $status: $message';
}

/// A release created on GitHub.
class GitHubRelease {
  const GitHubRelease({required this.htmlUrl, required this.uploadUrl});

  /// Page of the release.
  final String htmlUrl;

  /// Upload endpoint for assets, without its URI template part (`{?name,label}`).
  final String uploadUrl;
}

/// GitHub REST API v3 with a bearer token. Tests pass a mock [http.Client].
class GitHubApi {
  GitHubApi(this._client, {this.api = 'https://api.github.com'});

  final http.Client _client;

  /// API root; tests may point it elsewhere.
  final String api;

  Map<String, String> _headers(String token, {String? contentType}) => {
    'Authorization': 'Bearer $token',
    'Accept': 'application/vnd.github+json',
    'X-GitHub-Api-Version': '2022-11-28',
    'User-Agent': 'Jouleon',
    'Content-Type': ?contentType,
  };

  Future<Map<String, dynamic>> _json(Future<http.Response> call) async {
    final http.Response r;
    try {
      r = await call;
    } catch (e) {
      throw GitHubFailure(0, '$e');
    }
    final Object? body = r.body.isEmpty ? null : _decode(r.body);
    if (r.statusCode >= 200 && r.statusCode < 300) {
      return body is Map<String, dynamic> ? body : {'items': body};
    }
    throw GitHubFailure(r.statusCode, _message(body) ?? r.reasonPhrase ?? '');
  }

  static Object? _decode(String s) {
    try {
      return jsonDecode(s);
    } catch (_) {
      return null;
    }
  }

  /// GitHub's error text: `message` plus the first entry of `errors`.
  static String? _message(Object? body) {
    if (body is! Map) return null;
    final m = body['message'];
    final errors = body['errors'];
    String? first;
    if (errors is List && errors.isNotEmpty) {
      final e = errors.first;
      first = e is Map
          ? (e['message'] ?? [?e['field'], ?e['code']].join(' ')).toString()
          : '$e';
    }
    return [?m?.toString(), ?first].join(': ');
  }

  /// Opens a pull request from [head] into [base] of [repo] and returns its page. If one is
  /// open already for the two branches, returns that one's page instead.
  Future<String> createPullRequest({
    required GitHubRepo repo,
    required String token,
    required String head,
    required String base,
    required String title,
    String body = '',
  }) async {
    final url = Uri.parse('$api/repos/${repo.owner}/${repo.name}/pulls');
    try {
      final r = await _json(
        _client.post(
          url,
          headers: _headers(token, contentType: 'application/json'),
          body: jsonEncode({
            'title': title,
            'head': head,
            'base': base,
            'body': body,
          }),
        ),
      );
      return r['html_url'] as String;
    } on GitHubFailure catch (f) {
      if (f.status != 422) rethrow;
      // "A pull request already exists": show that one.
      final open = await _json(
        _client.get(
          url.replace(
            queryParameters: {
              'head': '${repo.owner}:$head',
              'base': base,
              'state': 'open',
            },
          ),
          headers: _headers(token),
        ),
      );
      final items = open['items'];
      if (items is List && items.isNotEmpty && items.first is Map) {
        return (items.first as Map)['html_url'] as String;
      }
      rethrow;
    }
  }

  /// Creates the release of the pushed [tag] in [repo] with [name] and [notes].
  Future<GitHubRelease> createRelease({
    required GitHubRepo repo,
    required String token,
    required String tag,
    required String name,
    String notes = '',
  }) async {
    final r = await _json(
      _client.post(
        Uri.parse('$api/repos/${repo.owner}/${repo.name}/releases'),
        headers: _headers(token, contentType: 'application/json'),
        body: jsonEncode({'tag_name': tag, 'name': name, 'body': notes}),
      ),
    );
    final upload = (r['upload_url'] as String).split('{').first;
    return GitHubRelease(htmlUrl: r['html_url'] as String, uploadUrl: upload);
  }

  /// Attaches [bytes] as [fileName] ([contentType]) to [release].
  Future<void> uploadAsset({
    required GitHubRelease release,
    required String token,
    required String fileName,
    required Uint8List bytes,
    required String contentType,
  }) async {
    final url = Uri.parse(release.uploadUrl);
    if (url.scheme != 'https' || url.host != 'uploads.github.com') {
      throw GitHubFailure(400, 'upload_url: ${url.host}');
    }
    await _json(
      _client.post(
        url.replace(queryParameters: {'name': fileName}),
        headers: _headers(token, contentType: contentType),
        body: bytes,
      ),
    );
  }
}

/// The GitHub client of the app; tests override it with a mock client.
final gitHubApiProvider = Provider<GitHubApi>((ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return GitHubApi(client);
});

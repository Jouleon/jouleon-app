// Release and pull request on GitHub from the workspace screen: the real Rust library reads the
// project, Git and GitHub are fakes.
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jouleon/src/crash_report.dart' show openExternalProvider;
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/report/report_data.dart';
import 'package:jouleon/src/features/report/report_export.dart';
import 'package:jouleon/src/features/results/results_providers.dart';
import 'package:jouleon/src/features/workspace/github_api.dart';
import 'package:jouleon/src/features/workspace/sync_controller.dart';
import 'package:jouleon/src/features/workspace/vcs_service.dart';
import 'package:jouleon/src/features/workspace/workspace_config.dart';
import 'package:jouleon/src/features/workspace/workspace_screen.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:material_ui/material_ui.dart';

import '../results/fixtures.dart';
import '../support/l10n.dart';
import '../support/rust_library.dart';
import 'fakes.dart';

const _path = 'projects/buck.jouleon';

/// [FakeVcs] with one project, no version yet and a branch `faster`.
class _Vcs extends FakeVcs {
  _Vcs(this.json, {this.pushed = true});

  final String json;
  final bool pushed;

  @override
  String releasePrefix(String path) =>
      path.isEmpty ? 'library/' : 'project/buck/';

  @override
  Future<List<VcsTagDto>> tags(String root, String prefix) async => const [];

  @override
  Future<VcsVersionSuggestionDto> nextVersions(
    String root,
    String prefix,
  ) async => const VcsVersionSuggestionDto(
    patch: '0.0.1',
    minor: '0.1.0',
    major: '1.0.0',
  );

  @override
  Future<VcsReleaseDto> release(
    String root,
    String prefix,
    String version,
    String notes,
    VcsAuthorDto author,
    VcsCredentialsDto? creds,
  ) async => VcsReleaseDto(
    tag: '${prefix}v$version',
    pushed: pushed,
    pushError: pushed ? null : '[offline] no network',
  );

  @override
  Future<String?> fileAt(String root, String rev, String path) async {
    calls.add('fileAt $rev $path');
    return json;
  }

  @override
  Future<List<VcsBranchDto>> branches(String root) async => const [
    VcsBranchDto(
      name: 'main',
      current: true,
      remoteOnly: false,
      hasUpstream: true,
    ),
    VcsBranchDto(
      name: 'faster',
      current: false,
      remoteOnly: false,
      hasUpstream: true,
    ),
  ];

  @override
  Future<String?> pullRequestUrl(
    String root,
    String branch,
    String base,
  ) async => 'https://github.com/acme/team/compare/$base...$branch';
}

class _Results extends ResultsApi {
  const _Results();

  @override
  Future<LossBalance> evaluate(
    ProjectDto project, {
    double? esr,
    double? cOut,
  }) async => buckBalance;
}

class _Report extends ReportApi {
  const _Report();

  @override
  Future<Uint8List> build(ReportData data) async =>
      utf8.encode('PDF ${data.project.name} ${data.balance.totalW}');
}

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  late List<http.Request> sent;
  late List<String> opened;

  Future<_Vcs> pump(
    WidgetTester tester,
    Widget tab, {
    bool signedIn = true,
    bool pushed = true,
    int uploadStatus = 201,
  }) async {
    final json = projectFileToJson(
      file: projectFileNew(topology: Topology.buck),
    );
    final vcs = _Vcs(json, pushed: pushed);
    sent = [];
    opened = [];
    final tokens = MemoryTokenStore();
    if (signedIn) {
      await tokens.write(
        'github.com',
        const VcsCredentialsDto(username: 'ada', token: 'secret'),
      );
    }
    final c = ProviderContainer(
      overrides: [
        vcsServiceProvider.overrideWithValue(vcs),
        workspaceConfigStoreProvider.overrideWithValue(
          MemoryConfigStore(
            const WorkspaceConfig(root: fakeRoot, mode: SyncMode.manual),
          ),
        ),
        tokenStoreProvider.overrideWithValue(tokens),
        resultsApiProvider.overrideWithValue(const _Results()),
        reportApiProvider.overrideWithValue(const _Report()),
        openExternalProvider.overrideWithValue((url) async {
          opened.add(url);
          return true;
        }),
        gitHubApiProvider.overrideWithValue(
          GitHubApi(
            MockClient((r) async {
              sent.add(r);
              if (r.url.host == 'uploads.github.com') {
                return http.Response('{"message": "too large"}', uploadStatus);
              }
              return http.Response(
                jsonEncode({
                  'html_url': 'https://github.com/acme/team/x/1',
                  'upload_url': 'https://uploads.github.com/a{?name,label}',
                }),
                201,
              );
            }),
          ),
        ),
      ],
    );
    addTearDown(c.dispose);
    c.read(syncProvider);
    await tester.pump();
    c.read(projectProvider.notifier).open(json, '$fakeRoot/$_path');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: l10nApp(home: Scaffold(body: tab)),
      ),
    );
    await tester.pumpAndSettle();
    return vcs;
  }

  Future<void> release(WidgetTester tester, {bool publish = true}) async {
    await tester.tap(find.byKey(const Key('workspace.release')));
    await tester.pumpAndSettle();
    final box = find.byKey(const Key('dialog.release.publish'));
    if (publish && box.evaluate().isNotEmpty) await tester.tap(box);
    await tester.pump();
    await tester.tap(find.byKey(const Key('dialog.release.ok')));
    await tester.pumpAndSettle();
  }

  testWidgets('a release goes to GitHub with project file and report', (
    tester,
  ) async {
    final vcs = await pump(tester, const VersionsTab());
    await release(tester);
    expect(sent.map((r) => r.url.path), [
      '/repos/acme/team/releases',
      '/a',
      '/a',
    ]);
    expect(jsonDecode(sent[0].body)['tag_name'], 'project/buck/v0.1.0');
    expect(sent[1].url.queryParameters['name'], 'buck-0.1.0.jouleon');
    expect(sent[1].body, vcs.json);
    expect(sent[2].url.queryParameters['name'], 'buck-0.1.0.pdf');
    expect(sent[2].body, endsWith('4.72'));
    expect(
      vcs.calls,
      contains('fileAt project/buck/v0.1.0 $_path'),
      reason: 'the files are those of the tag',
    );
    expect(opened, ['https://github.com/acme/team/x/1']);
  });

  testWidgets('no GitHub release unless wanted, signed in and pushed', (
    tester,
  ) async {
    await pump(tester, const VersionsTab());
    await release(tester, publish: false);
    expect(sent, isEmpty);

    await pump(tester, const VersionsTab(), signedIn: false);
    await release(tester);
    expect(sent, isEmpty);

    // GitHub would create the unknown tag at its default branch.
    await pump(tester, const VersionsTab(), pushed: false);
    await release(tester);
    expect(sent, isEmpty);
    expect(opened, isEmpty);
  });

  testWidgets('a failed attachment is reported, the release page opens', (
    tester,
  ) async {
    await pump(tester, const VersionsTab(), uploadStatus: 413);
    await release(tester);
    expect(sent, hasLength(2));
    expect(opened, hasLength(1));
    // The snack bar of the release itself comes first.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.textContaining('too large'), findsOneWidget);
  });

  Future<void> pullRequest(WidgetTester tester) async {
    await tester.tap(find.byType(PopupMenuButton<String>).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pull-Request öffnen'));
    await tester.pumpAndSettle();
  }

  testWidgets('creates a pull request, or opens the compare page', (
    tester,
  ) async {
    await pump(tester, const BranchesTab());
    await pullRequest(tester);
    await tester.enterText(
      find.byKey(const Key('dialog.pullRequest.title')),
      'Faster switching',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('dialog.pullRequest.create')));
    await tester.pumpAndSettle();
    expect(jsonDecode(sent.single.body), {
      'title': 'Faster switching',
      'head': 'faster',
      'base': 'main',
      'body': '',
    });
    expect(opened, ['https://github.com/acme/team/x/1']);

    await pullRequest(tester);
    await tester.tap(find.byKey(const Key('dialog.pullRequest.browser')));
    await tester.pumpAndSettle();
    expect(sent, hasLength(1));
    expect(opened.last, endsWith('/compare/main...faster'));
  });

  testWidgets('without a sign-in the compare page opens at once', (
    tester,
  ) async {
    await pump(tester, const BranchesTab(), signedIn: false);
    await pullRequest(tester);
    expect(find.byKey(const Key('dialog.pullRequest')), findsNothing);
    expect(opened, ['https://github.com/acme/team/compare/main...faster']);
  });
}

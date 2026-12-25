// Publishes a released version on GitHub (Git support G5): a GitHub release for the pushed tag,
// for a template project with its PDF report and project file attached. The numbers of the
// report come from the Rust core, as in the report export.
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../rust/api.dart';
import '../project/project_controller.dart' show projectAsStored;
import '../report/report_data.dart';
import '../report/report_export.dart';
import '../results/results_providers.dart';
import 'github_api.dart';
import 'vcs_service.dart';

/// Result of [publishGitHubRelease]: the page of the release and, if a file could not be
/// attached, why ([attachError]; the release itself exists then).
typedef PublishedRelease = ({String url, Object? attachError});

/// Creates the GitHub release of the pushed [tag] with [notes] in [repo]. [path] is the
/// released project file in the workspace [root], `null` for the library (notes only). The
/// attached files are made from the file at the tag, not from the editor.
///
/// Call it only for a tag that is on GitHub: for an unknown tag GitHub would create one itself
/// at the default branch.
Future<PublishedRelease> publishGitHubRelease(
  WidgetRef ref, {
  required GitHubRepo repo,
  required String token,
  required String root,
  required String tag,
  required String version,
  required String notes,
  required String? path,
}) async {
  // Read everything before the first await: the page may close while GitHub answers.
  final github = ref.read(gitHubApiProvider);
  final vcs = ref.read(vcsServiceProvider);
  final report = ref.read(reportApiProvider);
  final results = ref.read(resultsApiProvider);

  final json = path == null ? null : await vcs.fileAt(root, tag, path);
  final file = json == null ? null : projectFileFromJson(json: json);
  final release = await github.createRelease(
    repo: repo,
    token: token,
    tag: tag,
    name: '${file?.project.name ?? repo.name} $version',
    notes: notes,
  );
  if (json == null || file == null) {
    return (url: release.htmlUrl, attachError: null);
  }
  try {
    final base = '${path!.split('/').last.replaceAll('.jouleon', '')}-$version';
    await github.uploadAsset(
      release: release,
      token: token,
      fileName: '$base.jouleon',
      bytes: utf8.encode(json),
      contentType: 'application/json',
    );
    // The report of an own circuit needs a finished schematic run; it is not made here.
    if (file.project.study.topology != Topology.circuit) {
      final pdf = await report.build(
        ReportData(
          project: projectAsStored(file.project),
          balance: await results.evaluate(
            file.project,
            esr: file.simulation.esr,
            cOut: file.simulation.cOut,
          ),
          esr: file.simulation.esr,
          cOut: file.simulation.cOut,
          version: report.version(),
          date: report.now(),
          components: report.components(),
        ),
      );
      await github.uploadAsset(
        release: release,
        token: token,
        fileName: '$base.pdf',
        bytes: pdf,
        contentType: 'application/pdf',
      );
    }
    return (url: release.htmlUrl, attachError: null);
  } catch (e) {
    return (url: release.htmlUrl, attachError: e);
  }
}

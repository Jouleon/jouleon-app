// Git workspace calls (Git support G4/G5) behind an interface, so widget tests can replace the
// bridge with a fake. Every call goes to `jouleon-ffi` (`vcs_*` in api.rs), which runs it on a
// worker thread; no Git logic and no physics here.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../rust/api.dart';

/// A failed Git call: the code in brackets that the bridge puts in front of its error text
/// (`[network] ...`) and the text after it.
class VcsFailure implements Exception {
  const VcsFailure(this.code, this.message);

  /// Reads `[code] message`; an error without a code is `git`.
  factory VcsFailure.of(Object error) {
    final text = error.toString();
    final m = RegExp(r'\[([a-z_]+)\]\s*(.*)', dotAll: true).firstMatch(text);
    return m == null
        ? VcsFailure('git', text)
        : VcsFailure(m.group(1)!, m.group(2)!.trim());
  }

  final String code;
  final String message;

  bool get offline => code == 'network';
  bool get authNeeded => code == 'auth';

  @override
  String toString() => message;
}

/// The Git operations the app uses (mirrors the `vcs_*` functions of the bridge).
abstract class VcsService {
  Future<VcsStatusDto> init(String root, String name, VcsAuthorDto author);
  Future<VcsStatusDto> clone(String url, String root, VcsCredentialsDto? creds);
  Future<VcsStatusDto> status(String root);
  Future<VcsStatusDto> setRemote(String root, String url);
  Future<String> commitMessage(String root);
  Future<String?> commitAll(String root, String message, VcsAuthorDto author);
  Future<VcsPullOutcomeDto> pull(
    String root,
    VcsCredentialsDto? creds,
    VcsAuthorDto author,
    VcsResolutionsDto resolutions,
  );
  Future<VcsPushOutcomeDto> push(String root, VcsCredentialsDto? creds);
  Future<VcsStatusDto> discardChanges(String root);
  Future<List<VcsBranchDto>> branches(String root);
  Future<void> createBranch(String root, String name);
  Future<VcsStatusDto> switchBranch(String root, String name);
  Future<void> deleteBranch(String root, String name);
  Future<VcsPullOutcomeDto> mergeBranch(
    String root,
    String name,
    VcsAuthorDto author,
    VcsResolutionsDto resolutions,
  );
  Future<String?> pullRequestUrl(String root, String branch, String base);
  String releasePrefix(String path);
  Future<List<VcsTagDto>> tags(String root, String prefix);
  Future<VcsVersionSuggestionDto> nextVersions(String root, String prefix);
  Future<VcsReleaseDto> release(
    String root,
    String prefix,
    String version,
    String notes,
    VcsAuthorDto author,
    VcsCredentialsDto? creds,
  );
  Future<List<VcsCommitChangesDto>> history(
    String root,
    String? path,
    int limit,
  );
  Future<List<VcsFileDiffDto>> diff(
    String root,
    String from,
    String? to,
    String? path,
  );
  Future<String?> fileAt(String root, String rev, String path);
  List<VcsFileChangeDto> values(String json);
  Future<String?> restore(
    String root,
    String rev,
    String path,
    VcsAuthorDto author,
  );
  String projectPath(String root, String name, String? current);
  VcsSaveMergeDto mergeProject(
    String base,
    String ours,
    String theirs,
    VcsSideDto? side,
  );
  String? relativePath(String root, String path);
  String libraryRecordPath(String id);
  Future<String?> libraryLoad(String root);
  Future<void> librarySave(String root, String json);
  Future<VcsManifestDto> manifest(String root);
  Future<VcsManifestDto> pinLibrary(String root, VcsPinnedLibraryDto pin);
  Future<VcsManifestDto> unpinLibrary(String root, String name);

  /// [creds] belong to the pin's address [url]; the call fails if the pin has another one now.
  Future<VcsTeamLibraryDto> teamLibrary(
    String root,
    String name,
    String url,
    VcsCredentialsDto? creds,
  );
  String? joinLibraries(String? own, List<String> others);
  Future<VcsDeviceCodeDto> deviceStart(String clientId);
  Future<VcsDevicePollDto> devicePoll(String clientId, String deviceCode);
}

/// [VcsService] through the Rust bridge. Every error becomes a [VcsFailure].
class RustVcsService implements VcsService {
  const RustVcsService();

  Future<T> _run<T>(Future<T> Function() f) async {
    try {
      return await f();
    } catch (e) {
      throw VcsFailure.of(e);
    }
  }

  T _sync<T>(T Function() f) {
    try {
      return f();
    } catch (e) {
      throw VcsFailure.of(e);
    }
  }

  @override
  Future<VcsStatusDto> init(String root, String name, VcsAuthorDto author) =>
      _run(() => vcsInit(root: root, name: name, author: author));

  @override
  Future<VcsStatusDto> clone(
    String url,
    String root,
    VcsCredentialsDto? creds,
  ) => _run(() => vcsClone(url: url, root: root, credentials: creds));

  @override
  Future<VcsStatusDto> status(String root) => _run(() => vcsStatus(root: root));

  @override
  Future<VcsStatusDto> setRemote(String root, String url) =>
      _run(() => vcsSetRemote(root: root, url: url));

  @override
  Future<String> commitMessage(String root) =>
      _run(() => vcsCommitMessage(root: root));

  @override
  Future<String?> commitAll(String root, String message, VcsAuthorDto author) =>
      _run(() => vcsCommitAll(root: root, message: message, author: author));

  @override
  Future<VcsPullOutcomeDto> pull(
    String root,
    VcsCredentialsDto? creds,
    VcsAuthorDto author,
    VcsResolutionsDto resolutions,
  ) => _run(
    () => vcsPull(
      root: root,
      credentials: creds,
      author: author,
      resolutions: resolutions,
    ),
  );

  @override
  Future<VcsPushOutcomeDto> push(String root, VcsCredentialsDto? creds) =>
      _run(() => vcsPush(root: root, credentials: creds));

  @override
  Future<VcsStatusDto> discardChanges(String root) =>
      _run(() => vcsDiscardChanges(root: root));

  @override
  Future<List<VcsBranchDto>> branches(String root) =>
      _run(() => vcsBranches(root: root));

  @override
  Future<void> createBranch(String root, String name) =>
      _run(() => vcsCreateBranch(root: root, name: name));

  @override
  Future<VcsStatusDto> switchBranch(String root, String name) =>
      _run(() => vcsSwitchBranch(root: root, name: name));

  @override
  Future<void> deleteBranch(String root, String name) =>
      _run(() => vcsDeleteBranch(root: root, name: name));

  @override
  Future<VcsPullOutcomeDto> mergeBranch(
    String root,
    String name,
    VcsAuthorDto author,
    VcsResolutionsDto resolutions,
  ) => _run(
    () => vcsMergeBranch(
      root: root,
      name: name,
      author: author,
      resolutions: resolutions,
    ),
  );

  @override
  Future<String?> pullRequestUrl(String root, String branch, String base) =>
      _run(() => vcsPullRequestUrl(root: root, branch: branch, base: base));

  @override
  String releasePrefix(String path) => vcsReleasePrefix(path: path);

  @override
  Future<List<VcsTagDto>> tags(String root, String prefix) =>
      _run(() => vcsTags(root: root, prefix: prefix));

  @override
  Future<VcsVersionSuggestionDto> nextVersions(String root, String prefix) =>
      _run(() => vcsNextVersions(root: root, prefix: prefix));

  @override
  Future<VcsReleaseDto> release(
    String root,
    String prefix,
    String version,
    String notes,
    VcsAuthorDto author,
    VcsCredentialsDto? creds,
  ) => _run(
    () => vcsRelease(
      root: root,
      prefix: prefix,
      version: version,
      notes: notes,
      author: author,
      credentials: creds,
    ),
  );

  @override
  Future<List<VcsCommitChangesDto>> history(
    String root,
    String? path,
    int limit,
  ) => _run(() => vcsHistory(root: root, path: path, limit: limit));

  @override
  Future<List<VcsFileDiffDto>> diff(
    String root,
    String from,
    String? to,
    String? path,
  ) => _run(() => vcsDiff(root: root, from: from, to: to, path: path));

  @override
  Future<String?> fileAt(String root, String rev, String path) =>
      _run(() => vcsFileAt(root: root, rev: rev, path: path));

  @override
  List<VcsFileChangeDto> values(String json) =>
      _sync(() => vcsValues(json: json));

  @override
  Future<String?> restore(
    String root,
    String rev,
    String path,
    VcsAuthorDto author,
  ) => _run(() => vcsRestore(root: root, rev: rev, path: path, author: author));

  @override
  String projectPath(String root, String name, String? current) =>
      vcsProjectPath(root: root, name: name, current: current);

  @override
  VcsSaveMergeDto mergeProject(
    String base,
    String ours,
    String theirs,
    VcsSideDto? side,
  ) => _sync(
    () => vcsMergeProject(base: base, ours: ours, theirs: theirs, side: side),
  );

  @override
  String? relativePath(String root, String path) =>
      vcsRelativePath(root: root, path: path);

  @override
  String libraryRecordPath(String id) => vcsLibraryRecordPath(id: id);

  @override
  Future<String?> libraryLoad(String root) =>
      _run(() => vcsLibraryLoad(root: root));

  @override
  Future<void> librarySave(String root, String json) =>
      _run(() => vcsLibrarySave(root: root, libraryJson: json));

  @override
  Future<VcsManifestDto> manifest(String root) =>
      _run(() => vcsManifest(root: root));

  @override
  Future<VcsManifestDto> pinLibrary(String root, VcsPinnedLibraryDto pin) =>
      _run(() => vcsPinLibrary(root: root, library_: pin));

  @override
  Future<VcsManifestDto> unpinLibrary(String root, String name) =>
      _run(() => vcsUnpinLibrary(root: root, name: name));

  @override
  Future<VcsTeamLibraryDto> teamLibrary(
    String root,
    String name,
    String url,
    VcsCredentialsDto? creds,
  ) => _run(
    () => vcsTeamLibrary(root: root, name: name, url: url, credentials: creds),
  );

  @override
  String? joinLibraries(String? own, List<String> others) =>
      _sync(() => vcsJoinLibraries(own: own, others: others));

  @override
  Future<VcsDeviceCodeDto> deviceStart(String clientId) =>
      _run(() => vcsDeviceStart(clientId: clientId));

  @override
  Future<VcsDevicePollDto> devicePoll(String clientId, String deviceCode) =>
      _run(() => vcsDevicePoll(clientId: clientId, deviceCode: deviceCode));
}

final vcsServiceProvider = Provider<VcsService>(
  (ref) => const RustVcsService(),
);

/// Seconds since the Unix epoch (a bridge `PlatformInt64`) as a local time.
DateTime vcsTime(Object seconds) =>
    DateTime.fromMillisecondsSinceEpoch(int.parse(seconds.toString()) * 1000);

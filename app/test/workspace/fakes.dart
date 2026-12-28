// Fakes of the workspace tests: Git calls, stored settings and the key store in memory.
import 'package:jouleon/src/features/workspace/vcs_service.dart';
import 'package:jouleon/src/features/workspace/workspace_config.dart';
import 'package:jouleon/src/rust/api.dart';

const fakeRoot = '/ws/team';
const fakeRemote = 'https://github.com/acme/team.git';

VcsStatusDto fakeStatus({
  List<VcsFileStatusDto> changes = const [],
  String? remote = fakeRemote,
  int ahead = 0,
}) => VcsStatusDto(
  root: fakeRoot,
  name: 'Team',
  branch: 'main',
  head: 'abc$ahead${changes.length}',
  remoteUrl: remote,
  hasUpstream: true,
  ahead: ahead,
  behind: 0,
  changes: changes,
);

const fakeConflict = VcsConflictFileDto(
  path: 'projects/buck.jouleon',
  title: 'Buck',
  values: [
    VcsValueConflictDto(
      path: 'study.operating_point.f_sw',
      base: '200 kHz',
      ours: '300 kHz',
      theirs: '250 kHz',
    ),
  ],
  removedHere: false,
  removedThere: false,
);

/// Records the calls; the workspace is a counter of commits.
class FakeVcs implements VcsService {
  final calls = <String>[];
  VcsStatusDto current = fakeStatus();
  String message = '';
  List<VcsConflictFileDto> pullConflicts = const [];
  final resolutions = <VcsResolutionsDto>[];

  @override
  Future<VcsStatusDto> init(
    String root,
    String name,
    VcsAuthorDto author,
  ) async {
    calls.add('init $root $name ${author.name}');
    current = VcsStatusDto(
      root: root,
      name: name,
      branch: 'main',
      head: '1',
      hasUpstream: false,
      ahead: 0,
      behind: 0,
      changes: const [],
    );
    return current;
  }

  /// Remotes that answer like a private repository without credentials.
  bool cloneNeedsAuth = false;

  @override
  Future<VcsStatusDto> clone(
    String url,
    String root,
    VcsCredentialsDto? creds,
  ) async {
    if (cloneNeedsAuth && creds == null) {
      throw '[auth] sign-in required for $url';
    }
    calls.add('clone $url $root ${creds?.username}');
    current = VcsStatusDto(
      root: root,
      name: 'team',
      branch: 'main',
      head: '1',
      remoteUrl: url,
      hasUpstream: true,
      ahead: 0,
      behind: 0,
      changes: const [],
    );
    return current;
  }

  @override
  Future<VcsStatusDto> status(String root) async => current;

  @override
  Future<String> commitMessage(String root) async => message;

  @override
  Future<String?> commitAll(
    String root,
    String message,
    VcsAuthorDto author,
  ) async {
    calls.add('commit $message');
    current = fakeStatus(ahead: current.ahead + 1);
    return 'c';
  }

  @override
  Future<VcsPullOutcomeDto> pull(
    String root,
    VcsCredentialsDto? creds,
    VcsAuthorDto author,
    VcsResolutionsDto res,
  ) async {
    calls.add('pull');
    final none = res.values.isEmpty && res.files.isEmpty;
    if (!none) resolutions.add(res);
    if (pullConflicts.isNotEmpty && none) {
      return VcsPullOutcomeDto(
        kind: VcsPullKindDto.conflicts,
        conflicts: pullConflicts,
      );
    }
    return const VcsPullOutcomeDto(
      kind: VcsPullKindDto.upToDate,
      conflicts: [],
    );
  }

  @override
  Future<VcsPushOutcomeDto> push(String root, VcsCredentialsDto? creds) async {
    calls.add('push ${creds?.token == null ? 'anonymous' : 'signed in'}');
    current = fakeStatus();
    return const VcsPushOutcomeDto(pushed: true, branch: 'main');
  }

  @override
  String? relativePath(String root, String path) =>
      path.startsWith('$root/') ? path.substring(root.length + 1) : null;

  @override
  Future<void> librarySave(String root, String json) async =>
      calls.add('library');

  @override
  VcsSaveMergeDto mergeProject(
    String base,
    String ours,
    String theirs,
    VcsSideDto? side,
  ) => const RustVcsService().mergeProject(base, ours, theirs, side);

  List<VcsPinnedLibraryDto> pins = [];

  /// Library text per address; one that is missing answers "sign-in required" without
  /// credentials.
  final teamJson = <String, String>{};

  @override
  Future<VcsManifestDto> manifest(String root) async =>
      VcsManifestDto(name: 'Team', libraries: pins);

  @override
  Future<VcsManifestDto> pinLibrary(String root, VcsPinnedLibraryDto p) {
    pins = [...pins.where((o) => o.name != p.name), p];
    return manifest(root);
  }

  @override
  Future<VcsTeamLibraryDto> teamLibrary(
    String root,
    String name,
    String url,
    VcsCredentialsDto? creds,
  ) async {
    final pin = pins.firstWhere((p) => p.name == name);
    if (pin.url != url) throw const VcsFailure('invalid', 'address changed');
    calls.add('team ${pin.url} ${creds?.token ?? 'anonymous'}');
    final json = teamJson[pin.url];
    if (json == null && creds == null) {
      throw const VcsFailure('auth', 'sign-in required');
    }
    return VcsTeamLibraryDto(pin: pin, libraryJson: json, offline: false);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class MemoryConfigStore implements WorkspaceConfigStore {
  MemoryConfigStore([this.stored]);

  WorkspaceConfig? stored;

  @override
  Future<WorkspaceConfig?> load() async => stored;

  @override
  Future<void> save(WorkspaceConfig? config) async => stored = config;
}

class MemoryTokenStore implements TokenStore {
  final tokens = <String, VcsCredentialsDto>{};

  @override
  Future<VcsCredentialsDto?> read(String host) async => tokens[host];

  @override
  Future<void> write(String host, VcsCredentialsDto c) async =>
      tokens[host] = c;

  @override
  Future<void> delete(String host) async => tokens.remove(host);
}

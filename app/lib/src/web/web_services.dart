// Services of the web demo (v2.5.0): the browser replaces the file system. Projects are opened
// by upload and saved by download, the PDF report is a download, and nothing is stored between
// visits. `main_web.dart` installs these through [webDemoOverrides].
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import '../../l10n/l10n.dart';
import '../features/datasheet/datasheet_import.dart';
import '../features/project/project_io.dart';
import '../features/plot/plot_export.dart';
import '../features/report/report_export.dart';
import '../features/settings/language_settings.dart';
import '../features/workspace/workspace_config.dart';
import '../shell/app_view.dart';
import '../shell/side_tabs.dart';
import 'browser_file.dart';

/// `true` in the web demo: the pages hide what needs the desktop app (own circuits from files,
/// schematic editor, 2D field, assistant). Overridden by [webDemoOverrides].
final webDemoProvider = Provider<bool>((ref) => false);

/// The views of the web demo.
const webDemoViews = {
  AppView.project,
  AppView.results,
  AppView.report,
  AppView.help,
};

/// Download URL of the desktop app, linked from the demo's banner.
const desktopAppDownloadUrl = 'https://github.com/jouleon/jouleon/releases';

/// Cross-simulator benchmark report of this release, linked from the demo's banner. Relative to
/// the site's base href; the release workflow writes the page (scripts/web/add_benchmark.py),
/// other builds get a placeholder.
const benchmarkReportUrl = 'benchmark/';

/// Project files in the browser: "open" uploads a `.jouleon` file and keeps its text in memory
/// under its file name (the "path" of the workspace); "save" downloads the text under that name.
class BrowserProjectFileSystem implements ProjectFileSystem {
  BrowserProjectFileSystem({this.download = downloadBytes});

  /// The download function; tests replace it.
  final void Function(String name, Uint8List bytes, String mimeType) download;

  /// Text of every file opened or saved in this visit, by name.
  final Map<String, String> _files = {};

  @override
  Future<String?> pickOpenPath() async {
    final file = await openFile(
      acceptedTypeGroups: [
        XTypeGroup(
          label: currentL10n.projectFileTypeLabel,
          extensions: const [projectExtension],
        ),
      ],
    );
    if (file == null) return null;
    // Same limit as `jouleon_io::MAX_FILE_BYTES` (file_limits.dart is not used here because
    // it imports dart:io); Rust refuses a larger text with the same message anyway.
    const maxFileBytes = 50 * 1024 * 1024;
    final bytes = await file.length();
    if (bytes > maxFileBytes) {
      throw Exception(
        'file too large: $bytes bytes, at most $maxFileBytes bytes (50 MiB) are read',
      );
    }
    _files[file.name] = await file.readAsString();
    return file.name;
  }

  @override
  Future<String?> pickSavePath({required String suggestedName}) async =>
      suggestedName.toLowerCase().endsWith('.$projectExtension')
      ? suggestedName
      : '$suggestedName.$projectExtension';

  @override
  Future<String> read(String path) async {
    final text = _files[path];
    if (text == null) throw StateError('$path is not open in this browser tab');
    return text;
  }

  @override
  Future<void> write(String path, String contents) async {
    _files[path] = contents;
    download(path, utf8.encode(contents), 'application/json');
  }
}

/// Recently used files of this visit only (nothing is stored in the browser).
class MemoryRecentFilesStore implements RecentFilesStore {
  List<String> _paths = const [];

  @override
  Future<List<String>> load() async => _paths;

  @override
  Future<void> save(List<String> paths) async => _paths = List.of(paths);
}

/// The interface language of this visit only.
class MemoryLanguageStore implements LanguageStore {
  @override
  Future<AppLanguage?> load() async => null;

  @override
  Future<void> save(AppLanguage language) async {}
}

/// Tabs and panel width of this visit only.
class NoSideTabsStore implements SideTabsStore {
  const NoSideTabsStore();

  @override
  Future<SideTabsMemory> load() async => const SideTabsMemory();

  @override
  Future<void> save(SideTabsMemory memory) async {}
}

/// No user library in the demo (the datasheet import is a desktop feature).
class EmptyUserLibraryStore implements UserLibraryStore {
  const EmptyUserLibraryStore();

  @override
  String? get location => null;

  @override
  Future<String?> load() async => null;

  @override
  Future<void> save(String json) async {}
}

/// The PDF report as a browser download instead of a save dialog.
class BrowserReportApi extends ReportApi {
  const BrowserReportApi({this.download = downloadBytes});

  /// The download function; tests replace it.
  final void Function(String name, Uint8List bytes, String mimeType) download;

  @override
  Future<String?> pickSavePath(String suggestedName) async => suggestedName;

  @override
  Future<void> write(String path, Uint8List bytes) async =>
      download(path, bytes, 'application/pdf');
}

/// The plot export as a browser download instead of a save dialog.
class BrowserPlotExportApi extends PlotExportApi {
  const BrowserPlotExportApi({this.download = downloadBytes});

  /// The download function; tests replace it.
  final void Function(String name, Uint8List bytes, String mimeType) download;

  @override
  bool get canShare => false;

  @override
  Future<String?> pickSavePath(
    String suggestedName, {
    required String label,
    required String extension,
    required String mimeType,
  }) async => suggestedName;

  @override
  Future<void> write(
    String path,
    Uint8List bytes, {
    required String mimeType,
  }) async => download(path, bytes, mimeType);
}

/// Provider overrides of the web demo; [download] replaces the browser download in tests.
List<Override> webDemoOverrides({
  void Function(String name, Uint8List bytes, String mimeType) download =
      downloadBytes,
}) => [
  webDemoProvider.overrideWithValue(true),
  availableViewsProvider.overrideWithValue(webDemoViews),
  sideTabsStoreProvider.overrideWithValue(const NoSideTabsStore()),
  projectFileSystemProvider.overrideWithValue(
    BrowserProjectFileSystem(download: download),
  ),
  recentFilesStoreProvider.overrideWithValue(MemoryRecentFilesStore()),
  languageStoreProvider.overrideWithValue(MemoryLanguageStore()),
  userLibraryStoreProvider.overrideWithValue(const EmptyUserLibraryStore()),
  // No Git in the browser: never a workspace.
  workspaceConfigStoreProvider.overrideWithValue(
    const NoWorkspaceConfigStore(),
  ),
  reportApiProvider.overrideWithValue(BrowserReportApi(download: download)),
  plotExportApiProvider.overrideWithValue(
    BrowserPlotExportApi(download: download),
  ),
];

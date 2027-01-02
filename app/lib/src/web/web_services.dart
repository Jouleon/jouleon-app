// Services of the web demo (v2.5.0): the browser replaces the file system. Projects, schematics
// and SPICE netlists are opened by upload and saved by download, the PDF report and the plot
// export are downloads, and nothing but the language model of the assistant is stored between
// visits. `main_web.dart` installs these through [webDemoOverrides].
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import '../../l10n/l10n.dart';
import '../file_limits.dart';
import '../features/switching/detailed_devices.dart';
import '../features/assistant/assistant_service.dart';
import '../features/assistant/browser_model.dart';
import '../features/datasheet/datasheet_import.dart';
import '../features/project/project_io.dart';
import '../features/plot/plot_export.dart';
import '../features/report/report_export.dart';
import '../features/schematic/schematic_api.dart';
import '../features/settings/language_settings.dart';
import '../features/settings/theme_settings.dart';
import '../features/workspace/workspace_config.dart';
import '../shell/app_view.dart';
import '../shell/side_tabs.dart';
import 'browser_file.dart';
import 'web_llm.dart';

/// `true` in the web demo: the pages hide what needs the desktop app (settings, saved
/// conversations) and what the browser keeps for itself. Overridden by [webDemoOverrides].
final webDemoProvider = Provider<bool>((ref) => false);

/// The views of the web demo.
const webDemoViews = {
  AppView.project,
  AppView.results,
  AppView.schematic,
  AppView.plot,
  AppView.switching,
  AppView.emc,
  AppView.frequency,
  AppView.report,
  AppView.help,
};

/// Download URL of the desktop app, linked from the demo's banner.
const desktopAppDownloadUrl = 'https://github.com/jouleon/jouleon/releases';

/// Cross-simulator benchmark report of this release, linked from the demo's banner. Relative to
/// the site's base href; the release workflow writes the page (scripts/web/add_benchmark.py),
/// other builds get a placeholder.
const benchmarkReportUrl = 'benchmark/';

/// Asks the user for a file of a type; `null` if cancelled.
typedef UploadFile = Future<XFile?> Function(XTypeGroup type);

Future<XFile?> _uploadFile(XTypeGroup type) =>
    openFile(acceptedTypeGroups: [type]);

/// Text files of this visit: an uploaded file is kept under its name (the "path" of the pages), a
/// saved one is kept in memory and downloaded under that name.
class _BrowserTextFiles {
  _BrowserTextFiles(this.download, this.upload);

  final void Function(String name, Uint8List bytes, String mimeType) download;
  final UploadFile upload;

  /// Reads each file opened or saved in this visit, by name.
  final Map<String, Future<String> Function()> _files = {};

  /// Asks for a file of [type]; its name, or `null` if cancelled. The file is read in [read],
  /// where the pages show an error (too large, not UTF-8).
  Future<String?> pick(XTypeGroup type) async {
    final file = await upload(type);
    if (file == null) return null;
    _files[file.name] = () async {
      // Refused before it is read; same limit and message as Rust's.
      checkFileSize(await file.length());
      final text = await file.readAsString();
      // Kept: the browser cannot read the file again once it changed on the disk.
      _files[file.name] = () async => text;
      return text;
    };
    return file.name;
  }

  Future<String> read(String path) async {
    final file = _files[path];
    if (file == null) throw StateError('$path is not open in this browser tab');
    return file();
  }

  void write(String path, String contents, String mimeType) {
    _files[path] = () async => contents;
    download(path, utf8.encode(contents), mimeType);
  }
}

/// Project files in the browser: "open" uploads a `.jouleon` file and keeps its text in memory
/// under its file name (the "path" of the workspace); "save" downloads the text under that name.
class BrowserProjectFileSystem implements ProjectFileSystem {
  BrowserProjectFileSystem({
    void Function(String name, Uint8List bytes, String mimeType) download =
        downloadBytes,
    UploadFile upload = _uploadFile,
  }) : _files = _BrowserTextFiles(download, upload);

  final _BrowserTextFiles _files;

  @override
  Future<String?> pickOpenPath() => _files.pick(
    XTypeGroup(
      label: currentL10n.projectFileTypeLabel,
      extensions: const [projectExtension],
    ),
  );

  @override
  Future<String?> pickSavePath({required String suggestedName}) async =>
      suggestedName.toLowerCase().endsWith('.$projectExtension')
      ? suggestedName
      : '$suggestedName.$projectExtension';

  /// A download replaces nothing.
  @override
  Future<bool> exists(String path) async => false;

  @override
  Future<String> read(String path) => _files.read(path);

  @override
  Future<void> write(String path, String contents) async =>
      _files.write(path, contents, 'application/json');
}

/// Schematic files and SPICE netlists in the browser: upload to open or import, download to save
/// or export.
class BrowserSchematicFileSystem implements SchematicFileSystem {
  BrowserSchematicFileSystem({
    void Function(String name, Uint8List bytes, String mimeType) download =
        downloadBytes,
    UploadFile upload = _uploadFile,
  }) : _files = _BrowserTextFiles(download, upload);

  final _BrowserTextFiles _files;

  @override
  Future<String?> pickOpen(SchematicFileKind kind) =>
      _files.pick(schematicFileTypeGroup(kind));

  /// The editor suggests a name with its extension; the browser asks for the place.
  @override
  Future<String?> pickSave(
    SchematicFileKind kind, {
    required String suggestedName,
  }) async => suggestedName;

  @override
  Future<String> read(String path) => _files.read(path);

  @override
  Future<void> write(String path, String contents) async => _files.write(
    path,
    contents,
    path.toLowerCase().endsWith('.json') ? 'application/json' : 'text/plain',
  );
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

/// The colours of this visit only.
class MemoryColorThemeStore implements ColorThemeStore {
  @override
  Future<AppColorTheme?> load() async => null;

  @override
  Future<void> save(AppColorTheme theme) async {}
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

/// The devices of the user stay in memory: a demo page keeps nothing between visits.
class MemoryDetailedDeviceStore implements DetailedDeviceStore {
  String? _json;

  @override
  Future<String?> load() async => _json;

  @override
  Future<void> save(String json) async => _json = json;
}

/// The PDF report as a browser download instead of a save dialog.
class BrowserReportApi extends ReportApi {
  const BrowserReportApi({this.download = downloadBytes});

  /// The download function; tests replace it.
  final void Function(String name, Uint8List bytes, String mimeType) download;

  @override
  Future<String?> pickSavePath(String suggestedName) async => suggestedName;

  @override
  Future<bool> exists(String path) async => false;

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
  BrowserModel? model,
}) => [
  webDemoProvider.overrideWithValue(true),
  browserModelProvider.overrideWithValue(model ?? createBrowserModel()),
  assistantServiceProvider.overrideWith(BrowserAssistantService.new),
  availableViewsProvider.overrideWithValue(webDemoViews),
  sideTabsStoreProvider.overrideWithValue(const NoSideTabsStore()),
  projectFileSystemProvider.overrideWithValue(
    BrowserProjectFileSystem(download: download),
  ),
  schematicFileSystemProvider.overrideWithValue(
    BrowserSchematicFileSystem(download: download),
  ),
  recentFilesStoreProvider.overrideWithValue(MemoryRecentFilesStore()),
  languageStoreProvider.overrideWithValue(MemoryLanguageStore()),
  colorThemeStoreProvider.overrideWithValue(MemoryColorThemeStore()),
  userLibraryStoreProvider.overrideWithValue(const EmptyUserLibraryStore()),
  detailedDeviceStoreProvider.overrideWithValue(MemoryDetailedDeviceStore()),
  // No Git in the browser: never a workspace.
  workspaceConfigStoreProvider.overrideWithValue(
    const NoWorkspaceConfigStore(),
  ),
  reportApiProvider.overrideWithValue(BrowserReportApi(download: download)),
  plotExportApiProvider.overrideWithValue(
    BrowserPlotExportApi(download: download),
  ),
];

// Saving a workspace project whose file a sync changed after the editor read it
// (jouleon/jouleon-app#46). The merge itself is the real one from Rust.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/app.dart';
import 'package:jouleon/src/features/datasheet/datasheet_import.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/project/project_edit.dart';
import 'package:jouleon/src/features/project/project_io.dart';
import 'package:jouleon/src/features/workspace/vcs_service.dart';
import 'package:jouleon/src/features/workspace/workspace_config.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/shell/app_view.dart';
import 'package:material_ui/material_ui.dart';

import '../project/project_workspace_test.dart'
    show MemoryFileSystem, MemoryRecentStore;
import '../support/layout.dart';
import '../support/rust_library.dart';
import 'fakes.dart';

const _path = '$fakeRoot/projects/p.jouleon';

/// The library of the workspace; each read counts.
class _Vcs extends FakeVcs {
  String? library;

  @override
  Future<String?> libraryLoad(String root) async => library;
}

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  late MemoryFileSystem fs;
  late _Vcs vcs;

  /// [text] with [name] and ambient temperature [t] in °C, as a sync writes it.
  String edited(String text, {String? name, double? t}) {
    final v = jsonDecode(text) as Map<String, dynamic>;
    if (name != null) v['name'] = name;
    if (t != null) (v['thermal'] as Map)['t_ambient'] = t;
    return const JsonEncoder.withIndent('  ').convert(v);
  }

  Future<ProviderContainer> pumpApp(WidgetTester tester) async {
    fs = MemoryFileSystem();
    vcs = _Vcs();
    fs.files[_path] = projectFileToJson(
      file: projectFileNew(topology: Topology.buck),
    );
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          projectFileSystemProvider.overrideWithValue(fs),
          recentFilesStoreProvider.overrideWithValue(MemoryRecentStore()),
          vcsServiceProvider.overrideWithValue(vcs),
          workspaceConfigStoreProvider.overrideWithValue(
            MemoryConfigStore(
              const WorkspaceConfig(root: fakeRoot, mode: SyncMode.manual),
            ),
          ),
          tokenStoreProvider.overrideWithValue(MemoryTokenStore()),
        ],
        child: const JouleonApp(),
      ),
    );
    await tester.pumpAndSettle();
    await openView(tester, AppView.project);
    final c = appContainer(tester);
    c.read(projectProvider.notifier).open(fs.files[_path]!, _path);
    await tester.pumpAndSettle();
    return c;
  }

  Future<void> rename(
    WidgetTester tester,
    ProviderContainer c,
    String name,
  ) async {
    final p = c.read(projectProvider).project;
    c.read(projectProvider.notifier).update(p.copyWith(name: name));
    await tester.pumpAndSettle();
  }

  Future<void> save(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
  }

  Map<String, dynamic> onDisk() =>
      jsonDecode(fs.files[_path]!) as Map<String, dynamic>;

  testWidgets('a save keeps what a sync brought into the file', (tester) async {
    final c = await pumpApp(tester);
    await rename(tester, c, 'Mine');
    fs.files[_path] = edited(fs.files[_path]!, t: 77);
    await save(tester);
    expect(find.byKey(const Key('dialog.saveConflict')), findsNothing);
    expect(onDisk()['name'], 'Mine');
    expect((onDisk()['thermal'] as Map)['t_ambient'], 77);
    // The editor shows the merged project.
    final s = c.read(projectProvider);
    expect(s.dirty, isFalse);
    expect(s.project.name, 'Mine');
    expect(s.project.thermal.tAmbient, 77);
  });

  testWidgets('the same value changed on both sides is a question', (
    tester,
  ) async {
    final c = await pumpApp(tester);
    await rename(tester, c, 'Mine');
    final theirs = edited(fs.files[_path]!, name: 'Theirs', t: 77);
    fs.files[_path] = theirs;

    await save(tester);
    expect(find.byKey(const Key('dialog.saveConflict')), findsOneWidget);
    expect(find.textContaining('Theirs'), findsOneWidget);
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();
    expect(fs.files[_path], theirs);
    expect(c.read(projectProvider).dirty, isTrue);

    await save(tester);
    await tester.tap(find.byKey(const Key('dialog.saveConflict.ours')));
    await tester.pumpAndSettle();
    expect(onDisk()['name'], 'Mine');
    expect((onDisk()['thermal'] as Map)['t_ambient'], 77);
  });

  testWidgets('a file that cannot be merged is not overwritten silently', (
    tester,
  ) async {
    final c = await pumpApp(tester);
    await rename(tester, c, 'Mine');
    fs.files[_path] = '<<<<<<< broken';
    await save(tester);
    expect(find.byKey(const Key('dialog.saveConflict')), findsOneWidget);
    expect(fs.files[_path], '<<<<<<< broken');
    // Nothing readable to take.
    expect(find.byKey(const Key('dialog.saveConflict.theirs')), findsNothing);
    await tester.tap(find.byKey(const Key('dialog.saveConflict.ours')));
    await tester.pumpAndSettle();
    expect(onDisk()['name'], 'Mine');
    expect(c.read(projectProvider).dirty, isFalse);
  });

  testWidgets('without a change on disk a save writes the editor state', (
    tester,
  ) async {
    final c = await pumpApp(tester);
    await rename(tester, c, 'One');
    await save(tester);
    await rename(tester, c, 'Two');
    await save(tester);
    expect(onDisk()['name'], 'Two');
    expect(c.read(projectProvider).canUndo, isTrue);
  });

  testWidgets('parts that a sync brought are read before a part is added', (
    tester,
  ) async {
    final c = await pumpApp(tester);
    expect((await c.read(userLibraryProvider.future)).json, isNull);
    vcs.library = '{"format_version": 4, "parts": []}';
    expect(await c.read(userLibraryProvider.notifier).reload(), vcs.library);
    // A library that cannot be read stops the save instead of being replaced.
    vcs.library = 'broken';
    await expectLater(
      c.read(userLibraryProvider.notifier).reload(),
      throwsException,
    );
  });
}

// User components in the project editor (V1-APP-01): a part of the user library is offered
// next to the built-in parts, choosing it embeds a copy into the project (format 7), the
// marker and source are shown, unused copies are dropped on save, and a file of a newer
// Jouleon is refused with its own message. Real Rust library (test/support/rust_library.dart)
// and in-memory files.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/app.dart';
import 'package:jouleon/src/features/datasheet/datasheet_import.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/project/project_edit.dart';
import 'package:jouleon/src/features/project/project_io.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/shell/app_view.dart';
import 'package:material_ui/material_ui.dart';

import '../support/layout.dart';
import '../support/rust_library.dart';
import 'project_workspace_test.dart' show MemoryFileSystem, MemoryRecentStore;

class _Library implements UserLibraryStore {
  _Library(this.json);

  String? json;

  @override
  String? get location => null;

  @override
  Future<String?> load() async => json;

  @override
  Future<void> save(String json) async => this.json = json;
}

/// The example project with an embedded component (examples/projects/).
final _example = File('assets/examples/user-component.jouleon')
    .readAsStringSync();

const _userId = 'example-user-si-100v';

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  late MemoryFileSystem fs;

  Future<void> pumpApp(WidgetTester tester, {String? userLibrary}) async {
    fs = MemoryFileSystem();
    tester.view.physicalSize = const Size(1600, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          projectFileSystemProvider.overrideWithValue(fs),
          recentFilesStoreProvider.overrideWithValue(MemoryRecentStore()),
          userLibraryStoreProvider.overrideWithValue(_Library(userLibrary)),
        ],
        child: const JouleonApp(),
      ),
    );
    await tester.pumpAndSettle();
    await openView(tester, AppView.project);
  }

  ProviderContainer container(WidgetTester tester) => appContainer(tester);

  ProjectState state(WidgetTester tester) =>
      container(tester).read(projectProvider);

  Future<void> shortcut(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester, String part, String text) async {
    final d = find.byKey(Key('part.$part'));
    await tester.ensureVisible(d);
    await tester.tap(d);
    await tester.pumpAndSettle();
    await tester.tap(find.text(text).last);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'an own record of a built-in part is listed until a placement uses the '
    'built-in one',
    (tester) async {
      const id = 'G3R40MT12K';
      final library = jsonDecode(
        projectFromJson(json: _example).componentsJson,
      ) as Map<String, dynamic>;
      final own = (library['parts'] as List).single as Map<String, dynamic>;
      own['id'] = id;
      own['source'] = {
        'kind': 'datasheet',
        'title': 'Own copy',
        'manufacturer': 'M',
        'revision': '1',
        'page': '3',
        'extracted_by': {'method': 'manual'},
      };
      await pumpApp(tester, userLibrary: jsonEncode(library));
      List<ComponentOriginDto> origins() => [
        for (final c in container(tester).read(partChoicesProvider))
          if (c.id == id) c.origin,
      ];
      expect(origins(), [ComponentOriginDto.userLibrary]);

      // Neither project has embedded components; the second one uses the built-in part.
      final first = state(tester).project;
      final second = first.withPartLibraryId('high_side', id);
      expect(second.componentsJson, first.componentsJson);
      final controller = container(tester).read(projectProvider.notifier);
      controller.open(projectToJson(project: second), '/p/second.jouleon');
      await tester.pumpAndSettle();
      expect(origins(), [ComponentOriginDto.builtin]);
      controller.open(projectToJson(project: first), '/p/first.jouleon');
      await tester.pumpAndSettle();
      expect(origins(), [ComponentOriginDto.userLibrary]);
    },
  );

  testWidgets('a user-library part is offered, embedded on use and saved', (
    tester,
  ) async {
    // A user library with the component of the example project (library file text).
    final library = projectFromJson(json: _example).componentsJson;
    await pumpApp(tester, userLibrary: library);
    expect(state(tester).project.componentsJson, isEmpty);

    await choose(
      tester,
      'high_side',
      '$_userId · Si MOSFET · eigene Bibliothek',
    );
    final p = state(tester).project;
    expect(p.parts.firstWhere((x) => x.id == 'high_side').libraryId, _userId);
    final embedded = projectComponents(project: p);
    expect(embedded.map((c) => c.id), [_userId]);
    expect(embedded.single.origin, ComponentOriginDto.project);
    expect(state(tester).canCalculate, isTrue);
    // Marker and source below the picker; the dropdown now shows the project's copy.
    expect(find.byKey(const Key('part.high_side.source')), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('part.high_side.source'))).data,
      startsWith('Eigenes Bauteil (im Projekt gespeichert) · Quelle:'),
    );
    expect(find.text('$_userId · Si MOSFET · eigenes Bauteil'), findsOneWidget);

    // Saved with the component (format 7); the file evaluates like the open project.
    fs.savePaths.add('/p/user.jouleon');
    await shortcut(tester, LogicalKeyboardKey.keyS);
    final saved = fs.files['/p/user.jouleon']!;
    expect(saved, contains('"format_version": 15'));
    expect(saved, contains('"components"'));
    expect(saved, contains(_userId));
    expect(
      projectToJson(project: projectFileFromJson(json: saved).project),
      projectToJson(project: state(tester).project),
    );

    // Back to a built-in part: the copy stays selectable until the next save drops it.
    await choose(tester, 'high_side', 'example-si-100v · Si MOSFET');
    expect(projectComponents(project: state(tester).project), hasLength(1));
    expect(find.textContaining('eigenes Bauteil'), findsWidgets);
    await shortcut(tester, LogicalKeyboardKey.keyS);
    final resaved = fs.files['/p/user.jouleon']!;
    expect(resaved, isNot(contains('"components"')));
    expect(state(tester).project.componentsJson, isEmpty);
    expect(state(tester).dirty, isFalse);
  });

  testWidgets(
    'a project with an embedded part opens without the user library',
    (tester) async {
      await pumpApp(tester);
      fs.files['/p/ex.jouleon'] = _example;
      fs.openPaths.add('/p/ex.jouleon');
      await shortcut(tester, LogicalKeyboardKey.keyO);
      expect(state(tester).path, '/p/ex.jouleon');
      expect(state(tester).validationError, isNull);
      expect(
        find.text('$_userId · Si MOSFET · eigenes Bauteil'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('part.high_side.source')), findsOneWidget);
      expect(find.byKey(const Key('part.low_side.source')), findsNothing);
      // Saving it unchanged writes the same text in the current format 9 (canonical
      // writer, component kept; a v7 file differs only in its version number).
      await shortcut(tester, LogicalKeyboardKey.keyS);
      expect(
        fs.files['/p/ex.jouleon'],
        _example.replaceFirst('"format_version": 7', '"format_version": 15'),
      );
    },
  );

  testWidgets('a file of a newer Jouleon is refused with an update hint', (
    tester,
  ) async {
    await pumpApp(tester);
    fs.files['/p/new.jouleon'] = _example.replaceFirst(
      '"format_version": 15',
      '"format_version": 16',
    );
    fs.openPaths.add('/p/new.jouleon');
    await shortcut(tester, LogicalKeyboardKey.keyO);
    expect(state(tester).path, isNull);
    expect(
      find.textContaining('mit einer neueren Jouleon-Version erstellt'),
      findsOneWidget,
    );
  });
}

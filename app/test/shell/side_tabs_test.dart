// The rules of the side tabs (concept §3, jouleon/jouleon#378), one test per rule, in the real
// app. Needs the native library, see test/support/rust_library.dart.
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/developer_pages.dart';
import 'package:jouleon/src/features/datasheet/datasheet_import.dart';
import 'package:jouleon/src/features/datasheet/plecs_import.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/project/project_edit.dart';
import 'package:jouleon/src/features/schematic/schematic_project.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/rust/plecs.dart';
import 'package:jouleon/src/shell/app_view.dart';
import 'package:jouleon/src/shell/side_tabs.dart';
import 'package:material_ui/material_ui.dart';

import '../support/rust_library.dart';
import 'shell_support.dart';

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  String example(String id) =>
      File('assets/examples/$id.jouleon').readAsStringSync();

  /// Without the tabs that open with every project, for the rules about single tabs.
  const fewTabs = SideTabsMemory(circuitTabs: false);

  /// Views in the order of their tabs on screen.
  List<AppView> tabOrder(WidgetTester tester) {
    final shown = [
      for (final v in AppView.values)
        if (find.byKey(Key('tab.${v.name}')).evaluate().isNotEmpty) v,
    ];
    double x(AppView v) =>
        tester.getTopLeft(find.byKey(Key('tab.${v.name}'))).dx;
    return shown..sort((a, b) => x(a).compareTo(x(b)));
  }

  testWidgets('rule 1: one tab per view', (tester) async {
    final app = ShellApp(tester);
    await app.pump();
    await app.openByMenu(AppView.schematic);
    await app.openByMenu(AppView.plot);
    expect(tabOrder(tester), [AppView.schematic, AppView.plot]);
    expect(find.byKey(const Key('view.plot')), findsOneWidget);
    // Asking for the schematic again brings its tab to the front.
    await app.openByMenu(AppView.schematic);
    expect(tabOrder(tester), [AppView.schematic, AppView.plot]);
    expect(app.tabs.active, AppView.schematic);
    // The same from a page that asks for another one.
    app.container.read(navigationRequestProvider.notifier).show(AppView.plot);
    await tester.pumpAndSettle();
    expect(app.tabs.active, AppView.plot);
    expect(app.tabs.open, hasLength(2));
  });

  testWidgets('rule 2: a tab that pops up does not disturb typing', (
    tester,
  ) async {
    final app = ShellApp(tester);
    await app.pump(memory: fewTabs);
    await app.openByMenu(AppView.project);
    final field = find.byKey(const Key('project.name'));
    await tester.tap(field);
    await tester.enterText(field, 'Mein Buck');
    await tester.pump();
    final focus = FocusManager.instance.primaryFocus;

    // Ctrl+Enter while typing: the results wait behind the form, marked with a dot.
    await app.waitForResult(() => app.keys(LogicalKeyboardKey.enter));
    expect(app.tabs.active, AppView.project);
    expect(app.tabs.open, [AppView.project, AppView.results]);
    expect(find.byKey(const Key('tab.results.news')), findsOneWidget);
    expect(FocusManager.instance.primaryFocus, focus);

    // Looking at them removes the dot.
    await app.tap('tab.results');
    expect(app.tabs.active, AppView.results);
    expect(find.byKey(const Key('tab.results.news')), findsNothing);

    // With the mouse on "Calculate" nobody is typing: the results come to the front, and the
    // shortcuts still work although the form with the focus is hidden.
    await app.tap('tab.project');
    await app.tapAndCalculate('project.calculate');
    expect(app.tabs.active, AppView.results);
    await app.waitForResult(() => app.keys(LogicalKeyboardKey.enter));
  });

  testWidgets('rule 3: a tab closed by hand stays closed until asked for', (
    tester,
  ) async {
    final app = ShellApp(tester);
    await app.pump(memory: fewTabs);
    await app.openByMenu(AppView.project);
    await app.tapAndCalculate('project.calculate');
    await app.tap('tab.results.close');
    expect(app.tabs.open, [AppView.project]);
    await app.tapAndCalculate('project.calculate');
    expect(app.tabs.open, [AppView.project]);
    // The card in the conversation leads to it, and from then on it pops up again.
    await app.tap('result.show');
    expect(app.tabs.active, AppView.results);
    await app.tap('tab.project');
    await app.tapAndCalculate('project.calculate');
    expect(app.tabs.active, AppView.results);
  });

  testWidgets('rule 4: the tabs are remembered per project', (tester) async {
    final app = ShellApp(tester);
    app.files.files['/p/a.jouleon'] = example('buck-inductor');
    app.files.files['/p/b.jouleon'] = example('half-bridge');
    app.files.openPaths.addAll(['/p/a.jouleon', '/p/b.jouleon']);
    await app.pump();
    await app.tap('sidebar.open');
    // The first time: its inputs, with schematic and plot behind them.
    expect(app.tabs.open, [AppView.project, AppView.schematic, AppView.plot]);
    expect(app.tabs.active, AppView.project);
    expect(app.tabs.news, isEmpty);
    await app.openByMenu(AppView.mission);
    await app.tap('tab.schematic.close');
    await app.tap('tab.plot');
    await app.tap('tab.project.close');

    await app.tap('sidebar.open');
    expect(app.container.read(projectProvider).path, '/p/b.jouleon');
    expect(app.tabs.open, [AppView.project, AppView.schematic, AppView.plot]);

    await app.tap('sidebar.recent.1');
    expect(app.container.read(projectProvider).path, '/p/a.jouleon');
    expect(app.tabs.open, [AppView.plot, AppView.mission]);
    expect(app.tabs.active, AppView.plot);
    expect(app.tabs.closed, {AppView.project, AppView.schematic});

    // What is stored survives a restart of the app.
    final stored = SideTabsMemory.fromJson(app.tabsStore.memory.toJson());
    expect(stored.projects.keys, ['/p/b.jouleon', '/p/a.jouleon']);
    expect(stored.projects['/p/a.jouleon']!.open, [
      AppView.plot,
      AppView.mission,
    ]);
    expect(stored.projects['/p/a.jouleon']!.active, AppView.plot);
    expect(stored.projects['/p/a.jouleon']!.closed, {
      AppView.project,
      AppView.schematic,
    });
  });

  testWidgets(
    'schematic and plot open with every project, unless switched off',
    (tester) async {
      final app = ShellApp(tester);
      for (final (f, id) in [
        ('a', 'buck-inductor'),
        ('b', 'half-bridge'),
        ('c', 'boost-converter'),
        ('d', 'buck-inductor'),
      ]) {
        app.files.files['/p/$f.jouleon'] = example(id);
      }
      app.files.openPaths.addAll([
        for (final f in ['a', 'b', 'c', 'd']) '/p/$f.jouleon',
      ]);
      // Files of 3.6.0: one had the results open, in the other every tab was closed.
      await app.pump(
        memory: SideTabsMemory.fromJson({
          'projects': {
            '/p/a.jouleon': {
              'open': ['project', 'results'],
              'active': 'results',
              'closed': <String>[],
            },
            '/p/b.jouleon': {
              'open': <String>[],
              'closed': ['project'],
            },
          },
        }),
      );
      expect(app.tabs.circuitTabs, isTrue);
      expect(app.tabs.open, isEmpty);
      await app.tap('sidebar.open');
      expect(app.tabs.open, [
        AppView.project,
        AppView.results,
        AppView.schematic,
        AppView.plot,
      ]);
      expect(app.tabs.active, AppView.results);
      // A help tab stays from one project to the next; it is not a tab of the project.
      await app.openByMenu(AppView.help);
      await app.tap('sidebar.open');
      expect(app.tabs.open, [AppView.help]);
      await app.tap('tab.help.close');
      expect(app.tabs.open, isEmpty);

      await app.openByMenu(AppView.settings);
      await app.tap('settings.circuitTabs');
      expect(app.tabsStore.memory.toJson()['circuitTabs'], isFalse);
      await app.tap('sidebar.open');
      expect(app.container.read(projectProvider).path, '/p/c.jouleon');
      expect(app.tabs.open, [AppView.settings, AppView.project]);

      // Switched on again: at once for the open project, and nothing moves to the front.
      await app.tap('tab.settings');
      await app.tap('settings.circuitTabs');
      expect(app.tabs.open, [
        AppView.settings,
        AppView.project,
        AppView.schematic,
        AppView.plot,
      ]);
      expect(app.tabs.active, AppView.settings);
      expect(
        SideTabsMemory.fromJson(app.tabsStore.memory.toJson()).circuitTabs,
        isTrue,
      );
    },
  );

  testWidgets('the project of the start page gets schematic and plot with its '
      'first tab', (tester) async {
    final app = ShellApp(tester);
    await app.pump();
    await app.openByMenu(AppView.help);
    expect(app.tabs.open, [AppView.help]);
    await app.openByMenu(AppView.project);
    expect(app.tabs.open, [
      AppView.help,
      AppView.project,
      AppView.schematic,
      AppView.plot,
    ]);
    expect(app.tabs.active, AppView.project);
    // Only once: closed is closed.
    await app.tap('tab.plot.close');
    await app.tapAndCalculate('project.calculate');
    expect(app.tabs.open, isNot(contains(AppView.plot)));
  });

  testWidgets('rule 5: reorder by dragging, context menu', (tester) async {
    final app = ShellApp(tester);
    await app.pump(memory: fewTabs);
    for (final v in [AppView.project, AppView.plot, AppView.help]) {
      await app.openByMenu(v);
    }
    // Drag the first tab behind the second one.
    final from = tester.getCenter(find.byKey(const Key('tab.project')));
    final to = tester.getCenter(find.byKey(const Key('tab.plot')));
    final g = await tester.startGesture(from, kind: PointerDeviceKind.mouse);
    for (var i = 1; i <= 10; i++) {
      await g.moveTo(Offset.lerp(from, to.translate(40, 0), i / 10)!);
      await tester.pump(const Duration(milliseconds: 50));
    }
    await g.up();
    await tester.pumpAndSettle();
    expect(app.tabs.open, [AppView.plot, AppView.project, AppView.help]);
    expect(tabOrder(tester), app.tabs.open);

    Future<void> menu(AppView v, String action) async {
      await tester.tap(
        find.byKey(Key('tab.${v.name}')),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      await app.tap('tab.menu.$action');
    }

    await menu(AppView.plot, 'closeRight');
    expect(app.tabs.open, [AppView.plot]);
    expect(app.tabs.active, AppView.plot);
    await app.openByMenu(AppView.help);
    await app.openByMenu(AppView.settings);
    await menu(AppView.help, 'closeOthers');
    expect(app.tabs.open, [AppView.help]);
    await menu(AppView.help, 'close');
    expect(app.tabs.open, isEmpty);
    expect(find.byKey(const Key('side.panel')).hitTestable(), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('rule 6: keyboard', (tester) async {
    final app = ShellApp(tester);
    await app.pump(memory: fewTabs, assistantOn: true);
    await app.shortcut(LogicalKeyboardKey.keyT);
    await app.tap('view.menu.project');
    await app.shortcut(LogicalKeyboardKey.keyT);
    await app.tap('view.menu.measurement');
    expect(app.tabs.open, [AppView.project, AppView.measurement]);
    await app.shortcut(LogicalKeyboardKey.tab);
    expect(app.tabs.active, AppView.project);
    await app.shortcut(LogicalKeyboardKey.tab, shift: true);
    expect(app.tabs.active, AppView.measurement);

    // Undo and calculate belong to the project's tabs, not to another page.
    final ctl = app.container.read(projectProvider.notifier);
    final name = app.container.read(projectProvider).project.name;
    ctl.update(
      app.container.read(projectProvider).project.copyWith(name: 'Anders'),
    );
    await tester.pumpAndSettle();
    await app.shortcut(LogicalKeyboardKey.keyZ);
    expect(app.container.read(projectProvider).project.name, 'Anders');
    await app.shortcut(LogicalKeyboardKey.enter);
    expect(app.container.read(projectProvider).calculation, 0);
    await app.shortcut(LogicalKeyboardKey.tab);
    expect(app.tabs.active, AppView.project);
    await app.shortcut(LogicalKeyboardKey.keyZ);
    expect(app.container.read(projectProvider).project.name, name);

    // Ctrl+W closes the shown tab, Ctrl+Shift+A goes to the input line.
    await app.shortcut(LogicalKeyboardKey.keyW);
    expect(app.tabs.open, [AppView.measurement]);
    await app.shortcut(LogicalKeyboardKey.keyA, shift: true);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'assistant.input');
    // F1: help of the shown view, as a tab.
    await tester.sendKeyEvent(LogicalKeyboardKey.f1);
    await tester.pumpAndSettle();
    expect(app.tabs.active, AppView.help);
    expect(find.byKey(const Key('help.measurement')), findsOneWidget);
  });

  testWidgets('rule 7: "+" offers every view', (tester) async {
    final app = ShellApp(tester);
    await app.pump();
    await app.tap('view.menu');
    for (final v in AppView.values) {
      expect(find.byKey(Key('view.menu.${v.name}')), findsOneWidget);
    }
    await app.tap('view.menu.measurement');
    expect(find.byKey(const Key('measurement.page')), findsOneWidget);
  });

  testWidgets('a release build has no demo page and no demo signal', (
    tester,
  ) async {
    final app = ShellApp(tester);
    await app.pump(
      overrides: [developerPagesProvider.overrideWithValue(false)],
    );
    app.tabsCtl.open(AppView.buck);
    await tester.pumpAndSettle();
    expect(app.tabs.open, isEmpty);
    await app.tap('view.menu');
    expect(find.byKey(const Key('view.menu.settings')), findsOneWidget);
    expect(find.byKey(const Key('view.menu.buck')), findsNothing);
    await app.tap('view.menu.plot');
    await app.tap('plot.menu');
    await app.tap('plot.source');
    expect(find.text('Sweep (letzter Lauf) (keine Daten)'), findsWidgets);
    expect(find.text('Demo-Signal (100 000 Abtastwerte)'), findsNothing);
  });

  testWidgets('debug and profile builds offer the demo page and signal', (
    tester,
  ) async {
    final app = ShellApp(tester);
    await app.pump();
    await app.openByMenu(AppView.buck);
    expect(app.tabs.active, AppView.buck);
    await app.openByMenu(AppView.plot);
    await app.tap('plot.menu');
    await app.tap('plot.source');
    expect(find.text('Demo-Signal (100 000 Abtastwerte)'), findsWidgets);
  });

  testWidgets('closing a tab loses no work', (tester) async {
    final app = ShellApp(tester);
    await app.pump();
    // A typed value in the project.
    await app.openByMenu(AppView.project);
    await tester.enterText(find.byKey(const Key('project.name')), 'Geändert');
    await tester.pumpAndSettle();
    await app.tap('tab.project.close');
    await app.openByMenu(AppView.project);
    expect(find.text('Geändert'), findsWidgets);

    // A datasheet whose values are being checked and are not saved anywhere yet.
    app.container.read(datasheetDraftProvider.notifier).start((
      extract: _extract,
      fileName: 'x.pdf',
    ));
    await app.openByMenu(AppView.datasheet);
    await tester.enterText(
      find.byKey(const Key('datasheet.reviewer')),
      'Prüferin',
    );
    await app.tap('tab.datasheet.close');
    expect(find.text('Prüferin'), findsNothing);
    await app.openByMenu(AppView.datasheet);
    expect(find.text('Prüferin'), findsOneWidget);
    await app.tap('datasheet.cancel');
    expect(app.container.read(datasheetDraftProvider), isNull);
    expect(find.byKey(const Key('library.import')), findsOneWidget);

    // The same for a PLECS model; a second import leads to the one in progress.
    app.container.read(plecsDraftProvider.notifier).start((
      model: plecsRead(file: _plecs),
      file: _plecs,
      fileName: 'x.xml',
    ));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('plecs.tj')), '125');
    await tester.enterText(find.byKey(const Key('plecs.reviewer')), 'Ada');
    await app.tap('tab.datasheet.close');
    await app.openByMenu(AppView.settings);
    for (final button in ['library.import', 'library.importPlecs']) {
      await tester.ensureVisible(find.byKey(Key(button)));
      await tester.pumpAndSettle();
      await app.tap(button);
      expect(app.tabs.active, AppView.datasheet);
      expect(find.text('125'), findsOneWidget);
      expect(find.text('Ada'), findsOneWidget);
      await app.openByMenu(AppView.settings);
    }
    await app.openByMenu(AppView.datasheet);
    await app.tap('plecs.cancel');
    expect(app.container.read(plecsDraftProvider), isNull);
  });

  testWidgets('expand, divider and the remembered width', (tester) async {
    final app = ShellApp(tester);
    await app.pump();
    await app.openByMenu(AppView.plot);
    double width() => tester.getSize(find.byKey(const Key('side.panel'))).width;
    final auto = width();
    await tester.drag(
      find.byKey(const Key('side.grip')),
      const Offset(150, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(width(), closeTo(auto - 150, 25));
    expect(app.tabsStore.memory.width, closeTo(width(), 0.01));
    // Never narrower than a page needs, however far the grip is dragged.
    await tester.drag(find.byKey(const Key('side.grip')), const Offset(900, 0));
    await tester.pumpAndSettle();
    expect(width(), 360);

    await app.tap('side.expand');
    expect(width(), 1600);
    expect(find.byKey(const Key('sidebar')), findsNothing);
    await app.tap('side.expand');
    expect(width(), 360);
  });

  test('stored tabs: broken or unknown content is skipped', () {
    expect(SideTabsMemory.fromJson('x').projects, isEmpty);
    final m = SideTabsMemory.fromJson({
      'width': 'wide',
      'projects': {
        '/a': {
          'open': ['plot', 'gone', 'plot', 3],
          'active': 'gone',
        },
        '/b': 7,
      },
    });
    expect(m.width, isNull);
    expect(m.projects.keys, ['/a']);
    expect(m.projects['/a']!.open, [AppView.plot]);
    expect(m.projects['/a']!.active, isNull);
  });
}

final _plecs = File(
  '../jouleon-ffi/tests/shared/jouleon-io/data/plecs_example.xml',
).readAsBytesSync();

const _extract = DatasheetExtractDto(
  view: DatasheetViewDto(
    candidateJson: '{}',
    partNumber: 'X1',
    manufacturer: 'M',
    documentTitle: 'T',
    revision: '1',
    deviceKind: 'mosfet',
    fields: [],
    notes: [],
  ),
  pageCount: 1,
  excerpt: '',
);

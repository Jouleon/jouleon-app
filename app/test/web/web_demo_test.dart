// Web demo (v2.5.0): browser services (upload/download instead of files) and the demo shell,
// on the VM with the native Rust library and a fake download. The WebAssembly build itself is
// tested in the browser by scripts/web/test.sh.
import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/app.dart';
import 'package:jouleon/src/theme.dart';
import 'package:jouleon/src/features/schematic/schematic_api.dart';
import 'package:jouleon/src/features/schematic/schematic_canvas.dart';
import 'package:jouleon/src/features/schematic/schematic_controller.dart';
import 'package:jouleon/src/features/schematic/schematic_run.dart';
import 'package:jouleon/src/features/schematic/template_schematic_view.dart';
import 'package:jouleon/src/file_limits.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/rust/schematic.dart';
import 'package:jouleon/src/shell/app_view.dart';
import 'package:jouleon/src/shell/side_tabs.dart';
import 'package:jouleon/src/web/web_services.dart';
import 'package:jouleon/src/web/web_shell.dart';
import 'package:jouleon/src/widgets/line_plot.dart';
import 'package:material_ui/material_ui.dart';

import '../support/l10n.dart';
import '../support/rust_library.dart';

/// One download of the fake browser.
typedef Download = ({String name, Uint8List bytes, String mimeType});

/// An uploaded file with these [bytes].
class _Upload extends Fake implements XFile {
  _Upload(this.name, this.bytes, {int? size}) : size = size ?? bytes.length;

  @override
  final String name;
  final List<int> bytes;
  final int size;

  @override
  Future<int> length() async => size;

  @override
  Future<String> readAsString({Encoding encoding = utf8}) async =>
      encoding.decode(bytes);
}

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  group('BrowserProjectFileSystem', () {
    test(
      'save downloads the project under its name with the extension',
      () async {
        final downloads = <Download>[];
        final fs = BrowserProjectFileSystem(
          download: (name, bytes, mimeType) =>
              downloads.add((name: name, bytes: bytes, mimeType: mimeType)),
        );
        expect(
          await fs.pickSavePath(suggestedName: 'Mein Buck'),
          'Mein Buck.jouleon',
        );
        expect(
          await fs.pickSavePath(suggestedName: 'b6.JOULEON'),
          'b6.JOULEON',
        );
        await fs.write('Mein Buck.jouleon', '{"a": "Ω"}');
        expect(downloads, hasLength(1));
        expect(downloads.single.name, 'Mein Buck.jouleon');
        expect(downloads.single.mimeType, 'application/json');
        expect(utf8.decode(downloads.single.bytes), '{"a": "Ω"}');
        // A saved file can be opened again in the same tab (recent files).
        expect(await fs.read('Mein Buck.jouleon'), '{"a": "Ω"}');
      },
    );

    test('reading a file that was never opened fails', () async {
      final fs = BrowserProjectFileSystem(download: (_, _, _) {});
      expect(fs.read('nie.jouleon'), throwsStateError);
    });
  });

  group('BrowserSchematicFileSystem', () {
    test(
      'save and export download the text under the suggested name',
      () async {
        final downloads = <Download>[];
        final fs = BrowserSchematicFileSystem(
          download: (name, bytes, mimeType) =>
              downloads.add((name: name, bytes: bytes, mimeType: mimeType)),
        );
        final json = await fs.pickSave(
          SchematicFileKind.schematic,
          suggestedName: 'Filter.jsch.json',
        );
        await fs.write(json!, '{"title": "Ω"}');
        final cir = await fs.pickSave(
          SchematicFileKind.spice,
          suggestedName: 'Filter.cir',
        );
        await fs.write(cir!, 'R1 a 0 1');
        expect(downloads.map((d) => (d.name, d.mimeType)), [
          ('Filter.jsch.json', 'application/json'),
          ('Filter.cir', 'text/plain'),
        ]);
        expect(utf8.decode(downloads.first.bytes), '{"title": "Ω"}');
        expect(await fs.read('Filter.cir'), 'R1 a 0 1');
      },
    );

    test(
      'an upload that cannot be read fails in read, not in the dialog',
      () async {
        // The pages catch errors of `read` and show them.
        Future<Object?> readError(_Upload file) async {
          final fs = BrowserSchematicFileSystem(
            download: (_, _, _) {},
            upload: (_) async => file,
          );
          final path = await fs.pickOpen(SchematicFileKind.spice);
          expect(path, file.name);
          try {
            await fs.read(path!);
            return null;
          } catch (e) {
            return e;
          }
        }

        expect(
          await readError(_Upload('ok.cir', utf8.encode('R1 a 0 1'))),
          null,
        );
        // A Latin-1 netlist: "1µ" is not UTF-8.
        expect(
          await readError(_Upload('lt.cir', latin1.encode('C1 b 0 1µ'))),
          isFormatException,
        );
        expect(
          await readError(_Upload('big.cir', const [], size: maxFileBytes + 1)),
          isA<FileTooLargeException>(),
        );
      },
    );

    test('reading a file that was never opened fails', () async {
      final fs = BrowserSchematicFileSystem(download: (_, _, _) {});
      expect(fs.read('nie.jsch.json'), throwsStateError);
    });
  });

  test(
    'BrowserReportApi downloads the PDF instead of asking for a path',
    () async {
      final downloads = <Download>[];
      final api = BrowserReportApi(
        download: (name, bytes, mimeType) =>
            downloads.add((name: name, bytes: bytes, mimeType: mimeType)),
      );
      expect(await api.pickSavePath('Bericht.pdf'), 'Bericht.pdf');
      await api.write('Bericht.pdf', Uint8List.fromList([37, 80, 68, 70]));
      expect(downloads.single.name, 'Bericht.pdf');
      expect(downloads.single.mimeType, 'application/pdf');
      expect(downloads.single.bytes, [37, 80, 68, 70]);
    },
  );

  testWidgets('the banner links to the desktop app', (tester) async {
    final opened = <String>[];
    await tester.pumpWidget(
      l10nApp(
        home: Scaffold(body: WebDemoBanner(openUrl: opened.add)),
      ),
    );
    expect(find.textContaining('Web-Demo'), findsOneWidget);
    await tester.tap(find.byKey(const Key('webDemo.download')));
    expect(opened, [desktopAppDownloadUrl]);
  });

  testWidgets('the banner links to the benchmark report of the release', (
    tester,
  ) async {
    final opened = <String>[];
    await tester.pumpWidget(
      l10nApp(
        home: Scaffold(body: WebDemoBanner(openUrl: opened.add)),
      ),
    );
    await tester.tap(find.byKey(const Key('webDemo.benchmark')));
    // Relative: the page lies next to the demo, below the site's base href.
    expect(opened, ['benchmark/']);
    expect(benchmarkReportUrl, 'benchmark/');
  });

  testWidgets('on a phone the banner is short, small and has icon buttons', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final opened = <String>[];
    await tester.pumpWidget(
      l10nApp(
        home: Scaffold(
          body: WebDemoBanner(openUrl: opened.add, onClose: () {}),
        ),
      ),
    );
    expect(
      find.text(
        'Web-Demo: rechnet nur im Browser. Mehr in der Desktop- und Android-App.',
      ),
      findsOneWidget,
    );
    // Icon buttons with tooltips instead of labelled buttons.
    expect(find.text('Benchmark'), findsNothing);
    expect(find.byTooltip('Benchmark'), findsOneWidget);
    expect(find.byTooltip('Hinweis ausblenden'), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const Key('webDemo.banner'))).height,
      lessThan(56),
    );
    await tester.tap(find.byKey(const Key('webDemo.benchmark')));
    expect(opened, [benchmarkReportUrl]);
  });

  testWidgets('without onClose the banner has no X', (tester) async {
    await tester.pumpWidget(
      l10nApp(home: const Scaffold(body: WebDemoBanner())),
    );
    expect(find.byKey(const Key('webDemo.close')), findsNothing);
  });

  group('demo shell', () {
    late List<Download> downloads;

    Future<void> pumpDemo(
      WidgetTester tester, {
      Size size = const Size(1600, 1000),
    }) async {
      downloads = [];
      void download(String name, Uint8List bytes, String mimeType) =>
          downloads.add((name: name, bytes: bytes, mimeType: mimeType));
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: webDemoOverrides(download: download),
          child: const JouleonApp(home: WebDemoShell()),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> ctrl(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    Future<void> type(WidgetTester tester, String text) async {
      await tester.enterText(find.byKey(const Key('assistant.input')), text);
      await tester.pumpAndSettle();
    }

    Future<void> command(WidgetTester tester, String text) async {
      await type(tester, text);
      await tester.tap(find.byKey(const Key('assistant.send')));
      await tester.pump();
      // A calculation runs in Rust, in real time.
      for (var i = 0; i < 200; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 100));
        if (find.byType(CircularProgressIndicator).evaluate().isEmpty) break;
      }
      await tester.pumpAndSettle();
    }

    testWidgets('shows the banner and the shell with the views of the demo', (
      tester,
    ) async {
      await pumpDemo(tester);
      expect(find.byKey(const Key('webDemo.banner')), findsOneWidget);
      expect(find.byKey(const Key('start.panel')), findsOneWidget);
      expect(find.byKey(const Key('webDemo.language')), findsOneWidget);
      expect(find.byKey(const Key('webDemo.about')), findsOneWidget);
      expect(
        Theme.of(tester.element(find.byKey(const Key('start.panel')))),
        isA<ThemeData>().having(
          (t) => t.colorScheme,
          'colours',
          futureColorScheme,
        ),
      );
      await tester.tap(find.byKey(const Key('webDemo.theme')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hell'));
      await tester.pumpAndSettle();
      expect(
        Theme.of(tester.element(find.byKey(const Key('start.panel'))))
            .brightness,
        Brightness.light,
      );
      // No assistant to set up and no settings; the VM has no language model
      // (browser_model_test.dart).
      expect(find.textContaining('Befehle gehen auch ohne'), findsOneWidget);
      expect(find.byKey(const Key('conversation.setup')), findsNothing);
      expect(find.byKey(const Key('sidebar.settings')), findsNothing);
      expect(find.byTooltip('Ansicht öffnen'), findsOneWidget);
      await tester.tap(find.byKey(const Key('view.menu')));
      await tester.pumpAndSettle();
      for (final v in AppView.values) {
        expect(
          find.byKey(Key('view.menu.${v.name}')),
          webDemoViews.contains(v) ? findsOneWidget : findsNothing,
          reason: v.name,
        );
      }
    });

    testWidgets('commands work; a missing view is not offered', (tester) async {
      await pumpDemo(tester);
      await command(tester, '/neu buck');
      expect(find.byKey(const Key('tab.project')), findsOneWidget);
      await type(tester, '/zeige m');
      expect(find.byKey(const Key('input.completions')), findsNothing);
      await type(tester, '/zeige r');
      expect(find.byKey(const Key('input.completion.report')), findsOneWidget);
      await command(tester, '/zeige mission');
      expect(
        find.textContaining('„Lastprofil“ gibt es nur in der'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('tab.mission')), findsNothing);
      await command(tester, '/zeige report');
      expect(find.byKey(const Key('tab.report')), findsOneWidget);
      await command(tester, 'Wie warm wird der Schalter?');
      expect(find.byKey(const Key('input.notACommand')), findsOneWidget);
    });

    testWidgets('an example about another page opens as a project', (
      tester,
    ) async {
      await pumpDemo(tester);
      final card = find.byKey(const Key('start.example.buck-drive-cycle'));
      await tester.ensureVisible(card);
      await tester.runAsync(() async {
        await tester.tap(card);
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tab.project')), findsOneWidget);
      expect(find.byKey(const Key('tab.mission')), findsNothing);
    });

    testWidgets('the shortcuts of the browser stay with the browser', (
      tester,
    ) async {
      await pumpDemo(tester);
      await command(tester, '/neu buck');
      final tabs = find.byKey(const Key('tab.project'));
      await ctrl(tester, LogicalKeyboardKey.keyW);
      expect(tabs, findsOneWidget);
      await ctrl(tester, LogicalKeyboardKey.keyT);
      expect(find.byKey(const Key('view.menu.report')), findsNothing);
    });

    testWidgets('the X closes the banner for this visit', (tester) async {
      await pumpDemo(tester);
      await tester.tap(find.byKey(const Key('webDemo.close')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webDemo.banner')), findsNothing);
      expect(find.byKey(const Key('start.panel')), findsOneWidget);
    });

    testWidgets('the banner can be swiped away sideways', (tester) async {
      await pumpDemo(tester);
      await tester.fling(
        find.byKey(const Key('webDemo.banner')),
        const Offset(-800, 0),
        2000,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webDemo.banner')), findsNothing);
    });

    testWidgets('the banner can be swiped away upwards', (tester) async {
      await pumpDemo(tester);
      await tester.fling(
        find.byKey(const Key('webDemo.banner')),
        const Offset(0, -60),
        1000,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webDemo.banner')), findsNothing);
    });

    testWidgets('on a phone the banner slides away while scrolling down', (
      tester,
    ) async {
      await pumpDemo(tester);
      tester.view.physicalSize = const Size(390, 800);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webDemo.banner')), findsOneWidget);
      final scrollable = find
          .descendant(
            of: find.byKey(const Key('start.panel')),
            matching: find.byWidgetPredicate(
              (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
            ),
          )
          .first;
      await tester.drag(scrollable, const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webDemo.banner')), findsNothing);
      // Back at the top it comes back (it was not closed).
      await tester.drag(scrollable, const Offset(0, 2000));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webDemo.banner')), findsOneWidget);
    });

    testWidgets('File › New offers the templates and own circuits', (
      tester,
    ) async {
      await pumpDemo(tester);
      await ctrl(tester, LogicalKeyboardKey.keyN);
      expect(find.byKey(const Key('dialog.new.buck')), findsOneWidget);
      expect(find.byKey(const Key('dialog.new.fromSpice')), findsOneWidget);
      expect(
        find.byKey(const Key('dialog.new.fromSchematicFile')),
        findsOneWidget,
      );
      final circuit = find.byKey(const Key('dialog.new.circuit'));
      await tester.ensureVisible(circuit);
      await tester.tap(circuit);
      await tester.pumpAndSettle();
      // The empty circuit is linked to the editor, which comes to the front.
      expect(find.byKey(const Key('tab.schematic')), findsOneWidget);
      expect(find.byType(SchematicCanvas), findsOneWidget);
      expect(find.byKey(const Key('schematic.linked')), findsOneWidget);
      expect(downloads, isEmpty);
    });

    /// Opens the example "Controlled buck" and waits for its run.
    Future<ProviderContainer> openControlledBuck(WidgetTester tester) async {
      final card = find.byKey(const Key('start.example.controlled-buck'));
      await tester.ensureVisible(card);
      await tester.runAsync(() async {
        await tester.tap(card);
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      final container = ProviderScope.containerOf(
        tester.element(find.byType(WebDemoShell)),
      );
      for (var i = 0; i < 500; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 100));
        if (container.read(projectCircuitRunProvider).phase ==
            SchematicRunPhase.done) {
          break;
        }
      }
      await tester.pumpAndSettle();
      expect(
        container.read(projectCircuitRunProvider).phase,
        SchematicRunPhase.done,
      );
      return container;
    }

    void expectWholeDrawing(WidgetTester tester, ProviderContainer container) {
      final canvas = tester.state<SchematicCanvasState>(
        find.byType(SchematicCanvas),
      );
      final size = canvas.context.size!;
      for (final s in container.read(schematicProvider).doc.symbols) {
        final p = canvas.gridToLocal(GridPointDto(x: s.x, y: s.y));
        expect((Offset.zero & size).contains(p), isTrue, reason: s.name);
      }
    }

    testWidgets('the controlled buck shows its schematic and its curves', (
      tester,
    ) async {
      await pumpDemo(tester);
      expectWholeDrawing(tester, await openControlledBuck(tester));
      await command(tester, '/zeige plot');
      expect(find.byKey(const Key('tab.plot')), findsOneWidget);
      expect(find.byType(LinePlot), findsWidgets);
    });

    testWidgets('on a phone the schematic is seen whole, too', (tester) async {
      await pumpDemo(tester, size: const Size(412, 840));
      final container = await openControlledBuck(tester);
      container.read(sideTabsProvider.notifier).showChat(false);
      await tester.pumpAndSettle();
      expectWholeDrawing(tester, container);
    });

    testWidgets('a line more above the canvas does not rescale the drawing', (
      tester,
    ) async {
      await pumpDemo(tester, size: const Size(1400, 900));
      await openControlledBuck(tester);
      SchematicCanvasState canvas() =>
          tester.state<SchematicCanvasState>(find.byType(SchematicCanvas));
      final view = canvas().view;
      expect(canvas().isFitted, isTrue);
      tester.view.physicalSize = const Size(1400, 876);
      await tester.pumpAndSettle();
      expect(canvas().view, same(view));
      // A real change of the size does.
      tester.view.physicalSize = const Size(1400, 600);
      await tester.pumpAndSettle();
      expect(canvas().view, isNot(same(view)));
      expect(canvas().isFitted, isTrue);
    });

    testWidgets('a template project shows its schematic', (tester) async {
      await pumpDemo(tester);
      await command(tester, '/neu buck');
      await command(tester, '/zeige schematic');
      expect(find.byKey(const Key('tab.schematic')), findsOneWidget);
      expect(find.byType(TemplateSchematicView), findsOneWidget);
    });

    testWidgets('unsaved work: a changed project, or a drawing of its own', (
      tester,
    ) async {
      await pumpDemo(tester);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(WebDemoShell)),
      );
      expect(container.read(unsavedWorkProvider), isFalse);
      final editor = container.read(schematicProvider.notifier);
      final doc = container.read(schematicProvider).doc;
      editor.commit(
        schematicFromSpice(
          text: '* RC\nV1 a 0 1\nR1 a b 1k\nC1 b 0 1u\n.end\n',
        ),
      );
      expect(container.read(unsavedWorkProvider), isTrue);
      editor.load(doc);
      expect(container.read(unsavedWorkProvider), isFalse);
      // The drawing of an own-circuit project that was given up is not work of its own.
      editor.load(doc, linkedGeneration: -1);
      editor.commit(schematicFromSpice(text: 'RC\nR1 a 0 1k\n.end\n'));
      expect(container.read(schematicProvider).dirty, isTrue);
      expect(container.read(unsavedWorkProvider), isFalse);
      await command(tester, '/neu buck');
      await command(tester, 'f_sw 400k');
      expect(container.read(unsavedWorkProvider), isTrue);
    });

    testWidgets('Save downloads the project file', (tester) async {
      await pumpDemo(tester);
      await ctrl(tester, LogicalKeyboardKey.keyS);
      expect(downloads, hasLength(1));
      final d = downloads.single;
      expect(d.name, endsWith('.jouleon'));
      final file = projectFileFromJson(json: utf8.decode(d.bytes));
      expect(file.project.study.topology, Topology.buck);
    });
  });
}

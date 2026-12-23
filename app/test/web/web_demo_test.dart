// Web demo (v2.5.0): browser services (upload/download instead of files) and the demo shell,
// on the VM with the native Rust library and a fake download. The WebAssembly build itself is
// tested in the browser by scripts/web/test.sh.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/app.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/shell/app_view.dart';
import 'package:jouleon/src/web/web_services.dart';
import 'package:jouleon/src/web/web_shell.dart';
import 'package:material_ui/material_ui.dart';

import '../support/l10n.dart';
import '../support/rust_library.dart';

/// One download of the fake browser.
typedef Download = ({String name, Uint8List bytes, String mimeType});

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

    Future<void> pumpDemo(WidgetTester tester) async {
      downloads = [];
      void download(String name, Uint8List bytes, String mimeType) =>
          downloads.add((name: name, bytes: bytes, mimeType: mimeType));
      tester.view.physicalSize = const Size(1600, 1000);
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
      // No assistant to set up and no settings.
      expect(find.textContaining('Befehle gehen auch hier'), findsOneWidget);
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
      expect(
        find.textContaining('beantwortet der Assistent in der Desktop'),
        findsOneWidget,
      );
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

    testWidgets('File › New offers the templates but no own circuits', (
      tester,
    ) async {
      await pumpDemo(tester);
      await ctrl(tester, LogicalKeyboardKey.keyN);
      expect(find.byKey(const Key('dialog.new.buck')), findsOneWidget);
      expect(find.byKey(const Key('dialog.new.fromSpice')), findsNothing);
      expect(
        find.byKey(const Key('dialog.new.fromSchematicFile')),
        findsNothing,
      );
      final circuit = tester.widget<SimpleDialogOption>(
        find.byKey(const Key('dialog.new.circuit')),
      );
      expect(circuit.onPressed, isNull);
      expect(find.text('Nur in der Desktop-App'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('dialog.new.b6')));
      await tester.tap(find.byKey(const Key('dialog.new.b6')));
      await tester.pumpAndSettle();
      expect(downloads, isEmpty);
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

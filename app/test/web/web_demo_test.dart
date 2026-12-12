// Web demo (v2.5.0): browser services (upload/download instead of files) and the demo shell,
// on the VM with the native Rust library and a fake download. The WebAssembly build itself is
// tested in the browser by scripts/web/test.sh.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/app.dart';
import 'package:jouleon/src/features/project/project_page.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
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

    testWidgets('shows the banner and the project workspace only', (
      tester,
    ) async {
      await pumpDemo(tester);
      expect(find.byKey(const Key('webDemo.banner')), findsOneWidget);
      expect(find.byKey(const Key('project.calculate')), findsOneWidget);
      // No navigation to the desktop-only screens.
      expect(find.byKey(const Key('nav.plot')), findsNothing);
      expect(find.byType(NavigationRail), findsNothing);
    });

    testWidgets('the X closes the banner for this visit', (tester) async {
      await pumpDemo(tester);
      await tester.tap(find.byKey(const Key('webDemo.close')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webDemo.banner')), findsNothing);
      expect(find.byKey(const Key('project.calculate')), findsOneWidget);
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
            of: find.byType(ProjectWorkspace),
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

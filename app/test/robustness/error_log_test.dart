// Error log with rotation, the "Unerwarteter Fehler" message with "Details kopieren", and the
// About dialog with the bundled licences (V1-APP-01). No Rust library needed.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show PanicException;
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:jouleon/src/about.dart';
import 'package:jouleon/src/error_log.dart';
import 'package:jouleon/src/features/help/help_page.dart';
import 'package:material_ui/material_ui.dart';

import '../support/l10n.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('jouleon_log'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('the log rotates and keeps at most keep + 1 files', () async {
    final log = ErrorLog(directory: dir, maxBytes: 100, keep: 2);
    for (var k = 0; k < 6; k++) {
      await log.append('entry $k ${'x' * 60}');
    }
    final names = dir.listSync().map((f) => f.uri.pathSegments.last).toSet();
    expect(names, {'jouleon.log', 'jouleon.log.1', 'jouleon.log.2'});
    // Newest in jouleon.log, the one before in .1, older ones dropped.
    expect(
      File('${dir.path}/jouleon.log').readAsStringSync(),
      contains('entry 5'),
    );
    expect(
      File('${dir.path}/jouleon.log.1').readAsStringSync(),
      contains('entry 4'),
    );
    expect(
      File('${dir.path}/jouleon.log.2').readAsStringSync(),
      contains('entry 3'),
    );
    for (final f in dir.listSync().whereType<File>()) {
      expect(f.lengthSync(), lessThanOrEqualTo(100));
    }
  });

  test('a log without folder writes nothing and does not throw', () async {
    await ErrorLog().append('x');
    expect(ErrorLog().file, isNull);
  });

  test('a failed bridge call is logged; only a panic is shown', () async {
    final r = ErrorReporter(
      log: ErrorLog(directory: dir),
      version: '1.0.0',
    );
    await r.reportFfi('invalid project: x', StackTrace.current, 'Öffnen');
    expect(r.latest.value, isNull);
    await r.reportFfi(PanicException('boom'), null, 'Berechnung');
    expect(r.latest.value?.where, 'Rust: Berechnung');
    final text = File('${dir.path}/jouleon.log').readAsStringSync();
    expect(text, contains('Rust: Öffnen'));
    expect(text, contains('invalid project: x'));
    expect(text, contains('Jouleon 1.0.0'));
    expect(text, contains('boom'));
  });

  testWidgets('unexpected errors show a message with details to copy', (
    tester,
  ) async {
    // No log folder: file I/O does not complete inside the widget test's fake async zone
    // (the file is checked by the tests above).
    // The snack bar has no BuildContext: it reads the active language.
    setActiveLanguageCode('de');
    final r = ErrorReporter(log: ErrorLog(), version: '1.0.0');
    final saved = FlutterError.onError;
    final savedPlatform = PlatformDispatcher.instance.onError;
    final previousInstance = ErrorReporter.instance;
    addTearDown(() {
      FlutterError.onError = saved;
      PlatformDispatcher.instance.onError = savedPlatform;
      ErrorReporter.instance = previousInstance;
    });
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('de'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appSupportedLocales,
        scaffoldMessengerKey: r.messengerKey,
        navigatorKey: r.navigatorKey,
        home: const Scaffold(body: Text('app')),
      ),
    );
    r.install();
    expect(ErrorReporter.instance, same(r));
    // An uncaught asynchronous error reaches PlatformDispatcher.onError.
    expect(
      PlatformDispatcher.instance.onError!(
        StateError('kaputt'),
        StackTrace.current,
      ),
      isTrue,
    );
    await tester.pumpAndSettle();
    expect(find.text('Unerwarteter Fehler: Bad state: kaputt'), findsOneWidget);
    await tester.tap(find.byKey(const Key('error.details')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('error.dialog')), findsOneWidget);
    expect(find.text('Details kopieren'), findsOneWidget);
    expect(find.text('Schließen'), findsOneWidget);
    expect(find.byKey(const Key('error.logPath')), findsNothing);
    await tester.tap(find.byKey(const Key('error.copy')));
    await tester.pumpAndSettle();
    expect(copied, contains('PlatformDispatcher'));
    expect(copied, contains('Bad state: kaputt'));
    expect(copied, contains('Jouleon 1.0.0'));
  });

  testWidgets('the error message and its dialog are English in English', (
    tester,
  ) async {
    setActiveLanguageCode('en');
    final r = ErrorReporter(log: ErrorLog(), version: '1.0.0');
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appSupportedLocales,
        scaffoldMessengerKey: r.messengerKey,
        navigatorKey: r.navigatorKey,
        home: const Scaffold(body: Text('app')),
      ),
    );
    await r.report(StateError('broken'), null, where: 'test');
    await tester.pumpAndSettle();
    expect(find.text('Unexpected error: Bad state: broken'), findsOneWidget);
    await tester.tap(find.byKey(const Key('error.details')));
    await tester.pumpAndSettle();
    expect(find.text('Unexpected error'), findsOneWidget);
    expect(find.text('Copy details'), findsOneWidget);
    expect(find.text('Close'), findsOneWidget);
    expect(find.textContaining('did not expect'), findsOneWidget);
  });

  testWidgets('About shows the version and lists the bundled licences', (
    tester,
  ) async {
    await tester.pumpWidget(l10nApp(home: const Scaffold(body: AboutButton())));
    expect(find.text('Über Jouleon'), findsOneWidget);
    await tester.tap(find.byKey(const Key('about.open')));
    await tester.pumpAndSettle();
    expect(find.text('Jouleon'), findsWidgets);
    expect(find.textContaining('Version'), findsOneWidget);
    expect(find.textContaining('AGPL-3.0-or-later'), findsOneWidget);
    expect(find.byKey(const Key('about.licenseHint')), findsOneWidget);
    final packages = <String>{};
    await tester.runAsync(() async {
      await for (final l in LicenseRegistry.licenses) {
        packages.addAll(l.packages);
      }
    });
    expect(packages, containsAll(['Jouleon', 'llama.cpp']));
    expect(packages.any((p) => p.startsWith('Noto Sans')), isTrue);
  });

  testWidgets('every help page links to the user guide; help opens About', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    setActiveLanguageCode('de');
    for (final topic in HelpTopic.values) {
      await tester.pumpWidget(l10nApp(home: HelpPage(topic: topic)));
      expect(find.byKey(const Key('help.doc')), findsOneWidget);
      for (final s in helpPages[topic]!.$2.where((s) => s.doc != null)) {
        expect(find.byKey(Key('help.doc${s.doc}')), findsWidgets);
      }
    }
    // The guide's sections that the app links to exist.
    final guide = File('../docs/user/README.md').readAsStringSync();
    for (final (_, sections) in helpPages.values) {
      for (final s in sections.where((s) => s.doc != null)) {
        final heading = s.doc!.substring(1);
        final anchors = RegExp(r'^#+ (.+)$', multiLine: true)
            .allMatches(guide)
            .map(
              (m) => m
                  .group(1)!
                  .toLowerCase()
                  .replaceAll(RegExp(r'[^a-z0-9 -]'), '')
                  .replaceAll(' ', '-'),
            );
        expect(anchors, contains(heading), reason: s.heading);
      }
    }
    await tester.pumpWidget(
      l10nApp(home: const HelpPage(topic: HelpTopic.settings)),
    );
    expect(find.text('Fehlerprotokoll, Version und Lizenzen'), findsOneWidget);
    expect(find.text('Hilfe: Einstellungen'), findsOneWidget);
    await tester.tap(find.byKey(const Key('help.about')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('about.licenseHint')), findsOneWidget);
  });

  testWidgets('the help pages are English in English', (tester) async {
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    setActiveLanguageCode('en');
    await tester.pumpWidget(
      l10nApp(
        locale: const Locale('en'),
        home: const HelpPage(topic: HelpTopic.settings),
      ),
    );
    expect(find.text('Help: Settings'), findsOneWidget);
    expect(find.text('Error log, version and licenses'), findsOneWidget);
    expect(find.text('About Jouleon'), findsOneWidget);
    expect(find.textContaining('Full user guide'), findsOneWidget);
    // No German text is left on any page: every heading and line differs from German.
    final en = lookupAppLocalizations(const Locale('en'));
    final de = lookupAppLocalizations(const Locale('de'));
    final enPages = buildHelpPages(en);
    final dePages = buildHelpPages(de);
    for (final topic in HelpTopic.values) {
      final enSections = enPages[topic]!.$2;
      final deSections = dePages[topic]!.$2;
      expect(enSections.length, deSections.length);
      for (var i = 0; i < enSections.length; i++) {
        if (enSections[i].heading != 'Transient (F5)') {
          // Same in both languages: a proper name with a version tag.
          expect(enSections[i].heading, isNot(deSections[i].heading));
        }
        expect(enSections[i].lines.length, deSections[i].lines.length);
        for (var j = 0; j < enSections[i].lines.length; j++) {
          expect(
            enSections[i].lines[j],
            isNot(deSections[i].lines[j]),
            reason: '${topic.name} section $i line $j',
          );
        }
      }
    }
  });
}

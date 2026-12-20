// Crash report of the previous run (Android exit info read by CrashReports.kt), the pre-filled
// GitHub issue and the report buttons in the error dialog and in About. No Rust library needed.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:jouleon/src/about.dart';
import 'package:jouleon/src/crash_report.dart';
import 'package:jouleon/src/error_log.dart';
import 'package:material_ui/material_ui.dart';

import '../support/l10n.dart';

/// A previous exit as CrashReports.kt sends it: a native crash with a logcat tail.
Map<String, Object?> nativeCrash() => {
  'reason': 'crash_native',
  'description': 'crash',
  'timeMs': DateTime.utc(2026, 12, 12, 12).millisecondsSinceEpoch,
  'status': 11,
  'importance': 100,
  'pssKb': 812000,
  'rssKb': 900000,
  'device': 'Google Pixel 10 Pro (arm64-v8a)',
  'sdkInt': 36,
  'logcat': [
    '12-12 13:00:00.000  4242  4242 I flutter : app start',
    '12-12 13:00:01.000  4242  4300 D jouleon : solving',
    '12-12 13:00:02.000  4242  4300 F libc    : Fatal signal 11 (SIGSEGV), code 1 in tid 4300',
    '12-12 13:00:02.100  4400  4400 F DEBUG   : #00 pc 0001234 libjouleon_ffi.so',
    '12-12 13:00:02.200  4242  4242 E flutter : something failed',
  ].join('\n'),
};

void main() {
  test('a native crash is read, shortened for the dialog and kept in full for the log', () {
    final e = PreviousExit.fromMap(nativeCrash())!;
    expect(e.reason, 'crash_native');
    expect(e.status, 11);
    expect(e.time, DateTime.utc(2026, 12, 12, 12).toLocal());
    final short = e.excerpt();
    expect(short, contains('Previous run ended abnormally: crash_native'));
    expect(short, contains('Google Pixel 10 Pro'));
    expect(short, contains('Fatal signal 11'));
    expect(short, contains('libjouleon_ffi.so'));
    expect(short, contains('something failed'));
    // Info and debug lines only in the full text.
    expect(short, isNot(contains('solving')));
    final full = e.fullText();
    expect(full, contains('solving'));
    expect(full, contains('--- logcat (end) ---'));
    expect(PreviousExit.fromMap(null), isNull);
  });

  test(
    'an uncaught Kotlin exception without exit record counts as a crash',
    () {
      final e = PreviousExit.fromMap({
        'javaCrash': 'java.lang.IllegalStateException: boom\n\tat X.y(X.kt:1)',
      })!;
      expect(e.reason, 'crash');
      expect(e.excerpt(), contains('IllegalStateException: boom'));
      expect(
        e.reasonText(lookupAppLocalizations(const Locale('de'))),
        contains('Kotlin'),
      );
      expect(
        PreviousExit(reason: 'other_13')
            .reasonText(lookupAppLocalizations(const Locale('en'))),
        'other reason (other_13)',
      );
    },
  );

  test('the issue link fills the form and stays short enough', () {
    final short = issueUrl(
      title: 'Crash: crash_native',
      details: 'Fatal signal 11',
      version: '2.14.0',
      platform: 'android 16',
    );
    expect(short.host, 'github.com');
    expect(short.path, '/$issueRepository/issues/new');
    expect(short.queryParameters['template'], issueTemplate);
    expect(short.queryParameters['title'], 'Crash: crash_native');
    expect(short.queryParameters['version'], '2.14.0');
    expect(short.queryParameters['platform'], 'android 16');
    expect(short.queryParameters['details'], 'Fatal signal 11');
    // Without a title the user writes it; a long log is cut and marked.
    final long = issueUrl(details: 'Zeile mit Ümlaut\n' * 2000);
    expect(long.queryParameters.containsKey('title'), isFalse);
    expect(long.toString().length, lessThanOrEqualTo(maxIssueUrlLength));
    expect(long.queryParameters['details'], startsWith('Zeile mit Ümlaut'));
    expect(
      long.queryParameters['details'],
      endsWith('please attach the log file)'),
    );
  });

  // test/shared/bug_report.yml is a copy of .github/ISSUE_TEMPLATE/bug_report.yml of the
  // umbrella repo jouleon/jouleon ([issueRepository]); scripts/test-data.sh there keeps it equal.
  test('the issue form has the fields the app fills in', () {
    expect(issueTemplate, 'bug_report.yml');
    final form = File('test/shared/$issueTemplate').readAsStringSync();
    for (final id in ['version', 'platform', 'details']) {
      expect(form, contains('id: $id'), reason: id);
    }
  });

  test('readAll returns all log files, oldest first', () async {
    final dir = Directory.systemTemp.createTempSync('jouleon_log');
    addTearDown(() => dir.deleteSync(recursive: true));
    final log = ErrorLog(directory: dir, maxBytes: 40, keep: 2);
    for (var k = 0; k < 3; k++) {
      await log.append('entry $k ${'x' * 20}');
    }
    final all = await log.readAll();
    expect(all.indexOf('entry 0'), lessThan(all.indexOf('entry 2')));
    expect(await log.readAll(maxChars: 10), hasLength(10));
    expect(await ErrorLog().readAll(), isEmpty);
  });

  testWidgets(
    'a crash of the previous run is shown at start with the report buttons',
    (tester) async {
      final r = ErrorReporter(log: ErrorLog(), version: '2.14.0');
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
      final exit = await checkPreviousExit(r, read: () async => nativeCrash());
      expect(exit?.reason, 'crash_native');
      await tester.pumpAndSettle();
      expect(find.text('Jouleon wurde unerwartet beendet'), findsOneWidget);
      expect(find.textContaining('Absturz im nativen Code'), findsOneWidget);
      expect(find.textContaining('Fatal signal 11'), findsOneWidget);
      expect(find.byKey(const Key('error.report')), findsOneWidget);
      expect(find.byKey(const Key('error.reportHint')), findsOneWidget);
      // Nothing to report: no dialog.
      await tester.tap(find.text('Schließen'));
      await tester.pumpAndSettle();
      expect(await checkPreviousExit(r, read: () async => null), isNull);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('error.dialog')), findsNothing);
    },
  );

  testWidgets('About offers to report a problem on GitHub', (tester) async {
    await tester.pumpWidget(
      l10nApp(
        home: const Scaffold(body: AboutButton()),
        locale: const Locale('en'),
      ),
    );
    await tester.tap(find.byKey(const Key('about.open')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('about.reportHint')), findsOneWidget);
    expect(find.text('Report on GitHub'), findsOneWidget);
  });
}

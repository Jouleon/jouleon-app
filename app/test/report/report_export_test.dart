// Export button in the results screen with fake bridge and fake file dialog (no Rust): the
// report gets the Rust balance, the last sweep of the same inputs, and lands at a .pdf path.
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/report/report_data.dart';
import 'package:jouleon/src/features/report/report_export.dart';
import 'package:jouleon/src/features/report/report_pdf.dart';
import 'package:jouleon/src/features/results/results_providers.dart';
import 'package:jouleon/src/features/results/results_view.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:material_ui/material_ui.dart';

import '../results/fixtures.dart';
import 'pdf_text.dart';
import '../support/l10n.dart';

class FakeReportApi extends ReportApi {
  FakeReportApi({this.path = '/reports/out'});

  final String? path;
  final suggested = <String>[];
  final written = <String, Uint8List>{};
  ReportData? data;

  @override
  String version() => '0.1.0';

  @override
  List<ComponentInfo> components() => const [];

  @override
  DateTime now() => DateTime(2026, 11, 28, 9, 30);

  @override
  Future<String?> pickSavePath(String suggestedName) async {
    suggested.add(suggestedName);
    return path;
  }

  @override
  Future<Uint8List> build(ReportData data) {
    this.data = data;
    return buildReportPdf(data, compress: false);
  }

  @override
  Future<void> write(String path, Uint8List bytes) async =>
      written[path] = bytes;
}

Future<void> pump(WidgetTester tester, FakeReportApi report) async {
  tester.view.physicalSize = const Size(1400, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        resultsApiProvider.overrideWithValue(FakeResultsApi()),
        reportApiProvider.overrideWithValue(report),
      ],
      child: l10nApp(
        home: Scaffold(body: ResultsView(project: buckProject)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> export(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('report.export')));
  await tester.pumpAndSettle();
}

void main() {
  // The report follows the interface language; the tests read German text.
  setUp(() => setActiveLanguageCode('de'));
  testWidgets('exports the balance as PDF and adds .pdf to the path', (
    tester,
  ) async {
    final report = FakeReportApi();
    await pump(tester, report);
    await export(tester);

    expect(report.suggested, ['Test-Buck – Bericht.pdf']);
    final bytes = report.written['/reports/out.pdf']!;
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    expect(report.data!.balance, buckBalance);
    expect(report.data!.sweep, isNull);
    final text = pdfText(bytes);
    expect(text, contains('Gesamtverluste 4,72 W'));
    expect(text, contains('Jouleon 0.1.0'));
    expect(find.text('Bericht gespeichert: /reports/out.pdf'), findsOneWidget);
  });

  testWidgets('includes the last sweep of the same inputs', (tester) async {
    final report = FakeReportApi();
    await pump(tester, report);
    await tester.enterText(find.byKey(const Key('sweep.from')), '10');
    await tester.enterText(find.byKey(const Key('sweep.to')), '50');
    await tester.enterText(find.byKey(const Key('sweep.n')), '5');
    await tester.tap(find.byKey(const Key('sweep.run')));
    await tester.pumpAndSettle();
    await export(tester);

    final sweep = report.data!.sweep!;
    expect(sweep.param.param, SweepParam.loadCurrent);
    expect([for (final p in sweep.points) p.value], [10, 20, 30, 40, 50]);
    expect(
      pdfText(report.written['/reports/out.pdf']!),
      contains('Parameter-Sweep'),
    );
  });

  testWidgets('cancelled dialog writes nothing', (tester) async {
    final report = FakeReportApi(path: null);
    await pump(tester, report);
    await export(tester);
    expect(report.written, isEmpty);
    expect(find.byType(SnackBar), findsNothing);
  });

  test('suggested name replaces characters not allowed in file names', () {
    expect(suggestedReportName('a/b: c'), 'a_b_ c – Bericht.pdf');
    expect(suggestedReportName('  '), 'Jouleon – Bericht.pdf');
  });
}

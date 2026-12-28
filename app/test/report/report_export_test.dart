// Export button in the results screen with fake bridge and fake file dialog (Rust only for the
// open project of the shared sweep panel): the report gets the Rust balance, the last sweep of the same inputs, and lands at a .pdf path.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/report/report_data.dart';
import 'package:jouleon/src/features/report/report_export.dart';
import 'package:jouleon/src/features/report/report_pdf.dart';
import 'package:jouleon/src/features/results/results_providers.dart';
import 'package:jouleon/src/features/results/results_view.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/project/project_edit.dart';
import 'package:jouleon/src/features/sweep/sweep_model.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/optimizer.dart';
import 'package:jouleon/src/rust/params.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:material_ui/material_ui.dart';

import '../results/fixtures.dart';
import 'pdf_text.dart';
import '../support/l10n.dart';
import '../support/rust_library.dart';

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

  /// Files that are there before the export.
  final existing = <String>{};

  @override
  Future<bool> exists(String path) async => existing.contains(path);

  @override
  Future<Uint8List> build(ReportData data) {
    this.data = data;
    return buildReportPdf(data, compress: false);
  }

  @override
  Future<void> write(String path, Uint8List bytes) async =>
      written[path] = bytes;
}

/// Pumps the results of [buckProject]; with [open], of the open project made from it (as the
/// app shows the calculated open project).
Future<ProviderContainer> pump(
  WidgetTester tester,
  FakeReportApi report, {
  bool open = false,
}) async {
  tester.view.physicalSize = const Size(1400, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [
      resultsApiProvider.overrideWithValue(FakeResultsApi()),
      reportApiProvider.overrideWithValue(report),
      // The panel's run: an empty result is enough, the report takes its balance sweep.
      sweepApiProvider.overrideWithValue(const _NoSweepApi()),
    ],
  );
  addTearDown(container.dispose);
  var shown = buckProject;
  if (open) {
    container.read(projectProvider.notifier).update(buckProject);
    shown = container.read(projectProvider).project;
  }
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: l10nApp(
        home: Scaffold(body: ResultsView(project: shown)),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

class _NoSweepApi extends SweepApi {
  const _NoSweepApi();

  @override
  Future<ProjectSweepOutput> run(
    ProjectFileDto file,
    ProjectSweepDto sweep,
    OptimizerSettingsDto? optimizer,
    FieldControl control,
  ) async {
    final x = [
      for (var k = 0; k < sweep.axes.single.points; k++) 10.0 * (k + 1),
    ];
    return ProjectSweepOutput(
      axisNames: const ['I_out'],
      axisUnits: const ['A'],
      axisValues: [Float64List.fromList(x)],
      outputs: const [],
      points: [
        for (final v in x)
          ProjectSweepPointDto(x: Float64List.fromList([v]), values: const []),
      ],
      failed: BigInt.zero,
    );
  }

  @override
  String? check(ProjectFileDto file, ProjectSweepDto sweep) => null;
}

Future<void> export(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('report.export')));
  await tester.pumpAndSettle();
}

void main() {
  // The results screen holds the shared sweep panel, which reads the open project (Rust).
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });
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

  testWidgets('asks before it replaces a PDF whose extension was left out', (
    tester,
  ) async {
    final report = FakeReportApi()..existing.add('/reports/out.pdf');
    await pump(tester, report);
    // The button shows a spinner while the question is open, so nothing settles.
    Future<void> exportUntilAsked() async {
      await tester.tap(find.byKey(const Key('report.export')));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await exportUntilAsked();
    expect(find.byKey(const Key('dialog.replaceFile')), findsOneWidget);
    await tester.tap(find.byKey(const Key('dialog.replaceFile.cancel')));
    await tester.pumpAndSettle();
    expect(report.written, isEmpty);

    await exportUntilAsked();
    await tester.tap(find.byKey(const Key('dialog.replaceFile.ok')));
    await tester.pumpAndSettle();
    expect(report.written.keys, ['/reports/out.pdf']);
  });

  testWidgets('includes the last sweep of the same inputs', (tester) async {
    final report = FakeReportApi();
    final container = await pump(tester, report, open: true);
    // A 1-D linear load-current sweep set up in the panel after the calculation.
    container
        .read(projectProvider.notifier)
        .setSweep(
          ProjectSweepDto(
            axes: [
              SweepAxisDto(
                parameter: ProjectParameterDto.loadCurrent,
                symbol: '',
                key: '',
                lower: 10,
                upper: 50,
                points: 5,
                spacing: SpacingDto.linear,
              ),
            ],
            outputs: const [],
          ),
        );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('sweep.run')));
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

  testWidgets('a sweep at another ESR is not reported', (tester) async {
    late WidgetRef ref;
    final container = ProviderContainer(
      overrides: [
        resultsApiProvider.overrideWithValue(FakeResultsApi()),
        reportApiProvider.overrideWithValue(FakeReportApi()),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (_, r, _) {
            ref = r;
            return const SizedBox();
          },
        ),
      ),
    );
    container.read(projectProvider.notifier).update(buckProject);
    final open = container.read(projectProvider);
    final at5m = open.simulation.copyWith(esr: () => 0.005);
    container.read(lastSweepRequestProvider.notifier).set((
      project: open.project,
      param: SweepParam.loadCurrent,
      from: 10,
      to: 50,
      n: 5,
      esr: 0.005,
    ));
    Future<ReportData> collect(SimulationDto s) async =>
        (await tester.runAsync(() => collectReportData(ref, open.project, s)))!;

    expect((await collect(at5m)).sweep, isNotNull);
    expect(
      (await collect(at5m.copyWith(esr: () => 0.006))).sweep,
      isNull,
      reason: 'other ESR, other losses at every point',
    );
    expect((await collect(at5m.copyWith(esr: () => null))).sweep, isNull);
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

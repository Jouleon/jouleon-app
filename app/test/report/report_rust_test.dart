// PDF report from the real Rust library: for the default project of every topology the report
// holds the total loss of project_evaluate, the core version, and the example-part marker for
// every example-* part. Needs `cargo build -p jouleon-ffi` first (see test/support/rust_library.dart).
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/report/report_data.dart';
import 'package:jouleon/src/features/report/report_pdf.dart';
import 'package:jouleon/src/features/results/results_format.dart';
import 'package:jouleon/src/features/project/project_edit.dart'
    show topologyAvailable;
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/features/project/template_registry.dart';
import 'package:jouleon/src/units.dart';

import '../support/rust_library.dart';
import 'pdf_text.dart';

Future<void> main() async {
  // The report follows the interface language; the tests read German text.
  setUp(() => setActiveLanguageCode('de'));
  TestWidgetsFlutterBinding.ensureInitialized();
  // Initialised before the tests are declared: which templates exist and are calculated
  // comes from the template registry of Rust (`topologyAvailable`).
  await RustLib.init(externalLibrary: ExternalLibrary.open(rustLibraryPath()));

  // Every template the registry marks as calculated (`topologyAvailable`).
  for (final topology in Topology.values.where(
    (t) => t != Topology.circuit && topologyAvailable(t),
  )) {
    test('$topology: report of the default project', () async {
      final project = projectNew(topology: topology);
      final balance = await projectEvaluate(project: project);
      final param = sweepParamsFor(topology).first;
      final points = await projectSweep(
        project: project,
        param: param.param,
        from: 1,
        to: 10,
        n: 5,
      );
      final text = pdfText(
        await buildReportPdf(
          ReportData(
            project: project,
            balance: balance,
            version: coreVersion(),
            date: DateTime(2026),
            components: listComponents(),
            sweep: ReportSweep(param: param, points: points),
          ),
          compress: false,
        ),
      );
      expect(text, contains('Gesamtverluste ${formatSi(balance.totalW, 'W')}'));
      expect(text, contains('Jouleon ${coreVersion()}'));
      expect(text, contains('Parameter-Sweep'));
      final examples = project.parts
          .where((p) => isExamplePart(p.libraryId))
          .length;
      expect(examples, greaterThan(0));
      expect(
        RegExp(RegExp.escape(examplePartMarker)).allMatches(text).length,
        examples,
      );
    });
  }

  test(
    'flyback: the report has the clamp row and its operating point',
    () async {
      final project = projectNew(topology: Topology.flyback);
      final balance = await projectEvaluate(project: project);
      expect(balance.clampW, greaterThan(0));
      final text = pdfText(
        await buildReportPdf(
          ReportData(
            project: project,
            balance: balance,
            version: coreVersion(),
            date: DateTime(2026),
            components: listComponents(),
          ),
          compress: false,
        ),
      );
      expect(text, contains('Klemmschaltung'));
      expect(text, contains(formatSi(balance.clampW!, 'W')));
      // Operating-point rows come from the registry labels; an optional input without a value has none.
      final info = templateInfoOf(Topology.flyback)!;
      for (final p in info.parameters) {
        expect(
          text,
          p.key == 'c_oss'
              ? isNot(contains(templateText(p.labelKey)))
              : contains(templateText(p.labelKey)),
          reason: p.key,
        );
      }
    },
  );

  test('DAB: the report has no clamp row', () async {
    final project = projectNew(topology: Topology.dab);
    final balance = await projectEvaluate(project: project);
    final text = pdfText(
      await buildReportPdf(
        ReportData(
          project: project,
          balance: balance,
          version: coreVersion(),
          date: DateTime(2026),
          components: listComponents(),
        ),
        compress: false,
      ),
    );
    expect(text, isNot(contains('Klemmschaltung')));
    expect(text, contains('Gesamtverluste ${formatSi(balance.totalW, 'W')}'));
  });
}

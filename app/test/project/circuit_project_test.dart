// Own-circuit projects (project format v9) with the real Rust library: a project made from the
// schematic editor, from a SPICE file and empty; the editor linked to the project (edits and
// run settings go into the project, Ctrl+S / Speichern saves the project); calculate runs the
// circuit; save and reopen keep the schematic. Needs the native library, see
// test/support/rust_library.dart.
//
// Expected power of the RC step (V = 10 V, R = 1 kΩ, C = 1 µF, τ = 1 ms, averaged over 5 ms),
// written out independently: P_R = (C·V²/2)·(1 − e^(−10)) / 5 ms ≈ 9.9995 mW.
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/app.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/project/project_io.dart';
import 'package:jouleon/src/features/report/report_data.dart';
import 'package:jouleon/src/features/report/report_export.dart';
import 'package:jouleon/src/features/report/report_pdf.dart';
import 'package:jouleon/src/features/schematic/schematic_api.dart';
import 'package:jouleon/src/features/schematic/schematic_controller.dart';
import 'package:jouleon/src/features/schematic/schematic_project.dart';
import 'package:jouleon/src/features/schematic/schematic_run.dart';
import 'package:jouleon/src/features/sweep/sweep_model.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/shell/app_view.dart';
import 'package:jouleon/src/units.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/rust/optimizer.dart';
import 'package:jouleon/src/rust/schematic.dart';
import 'package:material_ui/material_ui.dart';

import '../report/pdf_text.dart';
import '../support/layout.dart';
import '../support/rust_library.dart';
import 'project_workspace_test.dart' show MemoryFileSystem, MemoryRecentStore;

const rcSpice =
    'RC step\n'
    'V1 in 0 DC 10\n'
    'R1 in out 1k\n'
    'C1 out 0 1uF IC=0\n'
    '.end\n';

class FakeSchematicFiles implements SchematicFileSystem {
  final files = <String, String>{};
  String? nextOpen;

  @override
  Future<String?> pickOpen(SchematicFileKind kind) async => nextOpen;

  @override
  Future<String?> pickSave(
    SchematicFileKind kind, {
    required String suggestedName,
  }) async => null;

  @override
  Future<String> read(String path) async => files[path]!;

  @override
  Future<void> write(String path, String contents) async =>
      files[path] = contents;
}

/// Report side effects with fixed date and an in-memory file; the PDF is uncompressed so that
/// the test reads its text.
class FakeCircuitReportApi extends ReportApi {
  final written = <String, Uint8List>{};
  CircuitReportData? data;

  @override
  DateTime now() => DateTime(2026, 12, 1, 10, 0);

  @override
  Future<String?> pickSavePath(String suggestedName) async =>
      '/r/$suggestedName';

  @override
  Future<Uint8List> buildCircuit(CircuitReportData data) {
    this.data = data;
    return buildCircuitReportPdf(data, compress: false);
  }

  @override
  Future<void> write(String path, Uint8List bytes) async =>
      written[path] = bytes;
}

void main() {
  // The report follows the interface language; the tests read German text.
  setUp(() => setActiveLanguageCode('de'));
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  late MemoryFileSystem fs;
  late FakeSchematicFiles sfs;
  late FakeCircuitReportApi report;

  Future<ProviderContainer> pumpApp(WidgetTester tester) async {
    fs = MemoryFileSystem();
    sfs = FakeSchematicFiles();
    report = FakeCircuitReportApi();
    tester.view.physicalSize = const Size(1800, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          projectFileSystemProvider.overrideWithValue(fs),
          recentFilesStoreProvider.overrideWithValue(MemoryRecentStore()),
          schematicFileSystemProvider.overrideWithValue(sfs),
          reportApiProvider.overrideWithValue(report),
        ],
        child: const JouleonApp(),
      ),
    );
    await tester.pumpAndSettle();
    return appContainer(tester);
  }

  Future<void> shortcut(
    WidgetTester tester,
    LogicalKeyboardKey key, {
    bool shift = false,
  }) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(key);
    if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
  }

  Future<void> commitField(WidgetTester tester, String key, String text) async {
    final f = find.byKey(Key(key));
    await tester.ensureVisible(f);
    await tester.enterText(
      find.descendant(of: f, matching: find.byType(TextField)),
      text,
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
  }

  Future<void> newProject(WidgetTester tester, String option) async {
    await openView(tester, AppView.project);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('menu.file')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('menu.new')));
    await tester.pumpAndSettle();
    if (find.byKey(const Key('dialog.unsaved')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key('dialog.unsaved.discard')));
      await tester.pumpAndSettle();
    }
    await tester.ensureVisible(find.byKey(Key('dialog.new.$option')));
    await tester.tap(find.byKey(Key('dialog.new.$option')));
    await tester.pumpAndSettle();
    // An own circuit brings its schematic to the front.
    await openView(tester, AppView.project);
  }

  Future<void> waitFor(WidgetTester tester, Finder f) async {
    for (var i = 0; i < 200 && f.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(f, findsOneWidget);
  }

  testWidgets(
    'editor drawing → project → calculate → edit linked → save → reopen',
    (tester) async {
      final c = await pumpApp(tester);
      c
          .read(schematicProvider.notifier)
          .load(schematicFromSpice(text: rcSpice));
      c
          .read(schematicRunProvider.notifier)
          .set(
            c
                .read(schematicRunProvider)
                .withSettings(
                  const SchematicSimDto(
                    analysis: SchematicAnalysis.transient,
                    tStop: 5e-3,
                    hMax: 10e-6,
                    dcStart: false,
                  ),
                ),
          );

      await newProject(tester, 'fromEditor');
      final p = c.read(projectProvider);
      expect(p.project.study.topology, Topology.circuit);
      expect(p.project.name, 'RC step');
      expect(p.project.study.circuit!.analysis.tStop, 5e-3);
      expect(p.dirty, isTrue);
      expect(c.read(schematicLinkedProvider), isTrue);
      expect(find.byKey(const Key('project.circuit')), findsOneWidget);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('project.circuit.summary')))
            .data,
        contains('3 Bauelemente'),
      );
      // Template sections are not shown for an own circuit.
      expect(find.byKey(const Key('project.thermal.tAmbient')), findsNothing);

      // Calculate: Rust runs the circuit; the resistor's average power is the closed form.
      await tester.tap(find.byKey(const Key('project.calculate')));
      await waitFor(tester, find.byKey(const Key('schematic.power.R1')));
      final run = c.read(projectCircuitRunProvider).result!;
      final pR = run.elementPower.firstWhere((e) => e.element == 'R1').pW;
      final want = 1e-6 * 100 / 2 * (1 - math.exp(-10)) / 5e-3;
      expect(pR, closeTo(want, 1e-3 * want));

      // Edit in the linked editor: the project follows.
      await openView(tester, AppView.project);
      await tester.tap(find.byKey(const Key('project.circuit.edit')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('schematic.linked')), findsOneWidget);
      await tester.tap(find.byKey(const Key('schematic.file')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('schematic.toProject')), findsNothing);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      c.read(schematicProvider.notifier).setTitle('RC neu');
      await tester.pumpAndSettle();
      expect(
        c.read(projectProvider).project.study.circuit!.schematic.title,
        'RC neu',
      );
      c
          .read(schematicRunProvider.notifier)
          .set(c.read(schematicRunProvider).copyWith(tStop: 2e-3));
      await tester.pumpAndSettle();
      expect(
        c.read(projectProvider).project.study.circuit!.analysis.tStop,
        2e-3,
      );

      // "Speichern" in the editor saves the project (format v9, circuit study).
      fs.savePaths.add('/p/rc.jouleon');
      await tester.tap(find.byKey(const Key('schematic.file')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('schematic.save')));
      await tester.pumpAndSettle();
      final saved = fs.files['/p/rc.jouleon']!;
      expect(saved, contains('"format_version": 15'));
      expect(saved, contains('"type": "circuit"'));
      expect(c.read(projectProvider).dirty, isFalse);

      // Another project unlinks the editor; reopening the file gives the circuit back.
      await newProject(tester, 'buck');
      expect(c.read(schematicLinkedProvider), isFalse);
      fs.openPaths.add('/p/rc.jouleon');
      await tester.tap(find.byKey(const Key('menu.file')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('menu.open')));
      await tester.pumpAndSettle();
      final q = c.read(projectProvider).project;
      expect(q.study.circuit!.schematic.title, 'RC neu');
      expect(q.study.circuit!.analysis.tStop, 2e-3);
      expect(
        q.study.circuit!.schematic.symbols,
        hasLength(schematicFromSpice(text: rcSpice).symbols.length),
      );
      expect(find.byKey(const Key('project.circuit')), findsOneWidget);
    },
  );

  testWidgets(
    'library MOSFETs in an own buck: losses, junction temperatures and a sweep',
    (tester) async {
      final c = await pumpApp(tester);
      final buck = schematicFromJson(
        json: File(
          '../jouleon-ffi/tests/shared/jouleon-io/data/schematic_buck.jsch.json',
        ).readAsStringSync(),
      );
      c.read(schematicProvider.notifier).load(buck);
      await newProject(tester, 'fromEditor');
      final ctl = c.read(projectProvider.notifier);
      ctl.setCircuitAnalysis(
        const SchematicSimDto(
          analysis: SchematicAnalysis.periodicShooting,
          tStop: 1e-3,
          hMax: 1e-7,
          period: 1e-5,
          dcStart: false,
        ),
      );
      await tester.pumpAndSettle();
      // Both MOSFET symbols are offered; pick the example part for both.
      expect(find.byKey(const Key('circuit.part.1')), findsOneWidget);
      expect(find.byKey(const Key('circuit.part.2')), findsOneWidget);
      final fet = c
          .read(partChoicesProvider)
          .firstWhere((x) => x.id == 'example-si-100v');
      ctl.setCircuitSymbolPart(1, fet);
      ctl.setCircuitSymbolPart(2, fet);
      await tester.pumpAndSettle();
      final p = c.read(projectProvider).project;
      expect(p.parts.map((x) => x.id), ['HS', 'LS']);
      expect(p.thermal.devices.map((d) => d.part_), ['HS', 'LS']);
      expect(p.study.circuit!.schematic.symbols[1].part_, 'HS');
      expect(c.read(projectProvider).validationError, isNull);
      expect(find.byKey(const Key('circuit.tj.mode')), findsOneWidget);

      await tester.tap(find.byKey(const Key('project.calculate')));
      await waitFor(tester, find.byKey(const Key('circuit.devices')));
      final x = c.read(projectCircuitRunProvider).project!;
      expect(x.devices.map((d) => d.name), ['HS', 'LS']);
      for (final d in x.devices) {
        // Hotter than ambient (25 °C), by R_th,ja = 0.5 + 1.0 K/W times its loss.
        final p = d.conductionW + d.switchingW + d.reverseRecoveryW;
        expect(p, greaterThan(0));
        expect(d.tJ, closeTo(25 + 1.5 * p, 0.01));
      }
      expect(x.thermalIterations, greaterThan(0));

      // Back to the ideal element: the part placement and its thermal entry go away.
      ctl.setCircuitSymbolPart(2, null);
      await tester.pumpAndSettle();
      final q = c.read(projectProvider).project;
      expect(q.parts.map((x) => x.id), ['HS']);
      expect(q.thermal.devices.map((d) => d.part_), ['HS']);

      // Sweep of the ambient temperature: one junction temperature per point.
      ctl.setSweep(
        ProjectSweepDto(
          axes: [
            SweepAxisDto(
              symbol: '',
              key: 't_ambient',
              values: Float64List.fromList([25, 45]),
              lower: 25,
              upper: 45,
              points: 2,
              spacing: SpacingDto.linear,
            ),
          ],
          outputs: const [],
        ),
      );
      await openView(tester, AppView.project);
      await tester.tap(find.byKey(const Key('project.calculate')));
      await tester.pump();
      await tester.pump();
      await waitFor(tester, find.byKey(const Key('circuit.devices')));
      // The sweep of an own circuit is on the project page.
      await openView(tester, AppView.project);
      await tester.ensureVisible(find.byKey(const Key('sweep.run')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('sweep.run')));
      await tester.pump();
      await waitFor(tester, find.byKey(const Key('sweep.result')));
      final r = c.read(projectSweepRunProvider).result!.out;
      expect(r.points, hasLength(2));
      final tj = r.outputs.indexWhere((o) => o.key == 't_j:HS');
      expect(
        r.points[1].values[tj]! - r.points[0].values[tj]!,
        greaterThan(20),
      );

      // PDF report of the run and the sweep: parts with the example marker, losses, T_j.
      await openView(tester, AppView.results);
      final export = find.byKey(const Key('report.export'));
      await waitFor(tester, export);
      await tester.ensureVisible(export);
      await tester.tap(export);
      await tester.runAsync(() async {
        while (report.written.isEmpty) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
      await tester.pumpAndSettle();
      final d = report.data!;
      expect(d.devices.map((x) => x.name), ['HS']);
      expect(d.sweep!.unit, '°C');
      final pdf = report.written.values.single;
      final text = pdfText(pdf);
      final hs = d.devices.single;
      for (final part in [
        'Schaltungsbericht · 2026-12-01 10:00',
        'Eingeschwungen (Shooting)',
        'HS MOSFET example-si-100v',
        examplePartMarker,
        'Je Bauteil',
        'Bauteilverluste',
        'T_amb 25,0 °C', // German decimal comma, see test/flutter_test_config.dart
        'HS example-si-100v',
        formatCelsius(hs.tJ),
        'Mittlere Leistung je Element',
        'Parameter-Sweep',
        'Umgebungstemperatur T_amb [°C]',
        '2 Punkte',
      ]) {
        expect(text, contains(part), reason: 'missing "$part"');
      }
    },
  );

  testWidgets('new project from a SPICE netlist and an empty one', (
    tester,
  ) async {
    final c = await pumpApp(tester);
    // The editor is empty, so "from the editor" is offered but disabled.
    await openView(tester, AppView.project);
    await tester.pumpAndSettle();
    await shortcut(tester, LogicalKeyboardKey.keyN);
    final fromEditor = tester.widget<SimpleDialogOption>(
      find.byKey(const Key('dialog.new.fromEditor')),
    );
    expect(fromEditor.onPressed, isNull);
    await tester.ensureVisible(find.byKey(const Key('dialog.new.fromSpice')));
    await tester.tap(find.byKey(const Key('dialog.new.fromSpice')));
    await tester.pumpAndSettle();
    // Cancelled file dialog: nothing changes.
    expect(c.read(projectProvider).project.study.topology, Topology.buck);

    sfs.files['/n/rc.cir'] = rcSpice;
    sfs.nextOpen = '/n/rc.cir';
    await newProject(tester, 'fromSpice');
    final p = c.read(projectProvider).project;
    expect(p.study.topology, Topology.circuit);
    expect(p.study.circuit!.schematic.symbols.length, greaterThanOrEqualTo(3));
    // The editor had no unsaved drawing: it shows the circuit of the project.
    expect(c.read(schematicLinkedProvider), isTrue);

    await newProject(tester, 'circuit');
    final e = c.read(projectProvider).project;
    expect(e.study.circuit!.schematic.symbols, isEmpty);
    expect(
      tester
          .widget<Text>(find.byKey(const Key('project.circuit.summary')))
          .data,
      'Der Schaltplan ist noch leer.',
    );
    // Analysis settings on the project page go into the project.
    await commitField(tester, 'project.circuit.hMax', '2u');
    expect(c.read(projectProvider).project.study.circuit!.analysis.hMax, 2e-6);
  });

  testWidgets('"Als Projekt übernehmen" in the editor', (tester) async {
    final c = await pumpApp(tester);
    await openView(tester, AppView.schematic);
    await tester.pumpAndSettle();
    // The default (template) project shows its schematic read-only: open the free editor.
    await tester.tap(find.byKey(const Key('schematic.template.freeEditor')));
    await tester.pumpAndSettle();
    c.read(schematicProvider.notifier).load(schematicFromSpice(text: rcSpice));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('schematic.file')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('schematic.toProject')));
    await tester.pumpAndSettle();
    // The default project was clean, so no question; the shell opens the project.
    await openView(tester, AppView.project);
    expect(c.read(projectProvider).project.study.topology, Topology.circuit);
    expect(find.byKey(const Key('project.circuit')), findsOneWidget);
    expect(c.read(schematicLinkedProvider), isTrue);
  });
}

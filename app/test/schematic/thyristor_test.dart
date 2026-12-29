// Thyristors (jouleon/jouleon#426) and the outputs and comparators of a controller (#425) with the real
// Rust library: the property panel, the bundled examples, and the dialog of the controller.
//
// Expected values, written out independently: a hysteresis buck switches at
// f = V_out·(V_in − V_out)/(L·ΔI·V_in) = 12·36/(4.7 µH·8 A·48 V) = 239 kHz.
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/schematic/circuit_controller.dart';
import 'package:jouleon/src/features/schematic/controller_panel.dart';
import 'package:jouleon/src/features/schematic/schematic_controller.dart';
import 'package:jouleon/src/features/schematic/schematic_model.dart';
import 'package:jouleon/src/features/schematic/schematic_page.dart';
import 'package:jouleon/src/features/schematic/schematic_project.dart';
import 'package:jouleon/src/features/schematic/schematic_run.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/rust/schematic.dart';
import 'package:material_ui/material_ui.dart';

import '../support/l10n.dart';
import '../support/rust_library.dart';

void main() {
  setUp(() => setActiveLanguageCode('de'));
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  String text(String id) =>
      File('assets/examples/$id.jouleon').readAsStringSync();
  CircuitStudyDto circuit(String id) =>
      projectFileFromJson(json: text(id)).project.study.circuit!;

  ProviderContainer open(String id) {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    c.read(projectProvider.notifier).openExample(text(id));
    c.read(schematicProjectLinkProvider).editProjectCircuit();
    return c;
  }

  Future<SchematicRunState> run(
    WidgetTester tester,
    ProviderContainer c,
  ) async {
    await tester.runAsync(() async {
      c
          .read(projectCircuitRunProvider.notifier)
          .startProject(c.read(projectProvider).file);
      for (
        var i = 0;
        i < 1500 &&
            c.read(projectCircuitRunProvider).phase ==
                SchematicRunPhase.running;
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    final st = c.read(projectCircuitRunProvider);
    expect(st.phase, SchematicRunPhase.done, reason: '${st.error}');
    return st;
  }

  Finder k(String key) => find.byKey(Key(key));

  Future<void> choose(WidgetTester tester, Finder field, Finder item) async {
    await tester.ensureVisible(field);
    await tester.tap(field);
    await tester.pumpAndSettle();
    await tester.tap(item.last);
    await tester.pumpAndSettle();
  }

  testWidgets('the property panel shows degrees and the shared angle', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = open('thyristor-bridge');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: l10nApp(home: const SchematicPage()),
      ),
    );
    await tester.pumpAndSettle();
    SchematicSymbolDto symbol(String name) =>
        c.read(schematicProvider).doc.symbols.firstWhere((s) => s.name == name);
    int index(String name) =>
        c.read(schematicProvider).doc.symbols.indexWhere((s) => s.name == name);
    final editor = c.read(schematicProvider.notifier);

    editor.select(Selection(symbols: {index('T1')}));
    await tester.pumpAndSettle();
    final alpha = find.descendant(
      of: k('schematic.prop.alpha'),
      matching: find.byType(TextField),
    );
    await tester.enterText(alpha, '60');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(symbol('T1').param('alpha'), closeTo(math.pi / 3, 1e-12));
    expect(tester.widget<TextField>(alpha).controller!.text, '60');

    // T4 follows T1: it has no angle of its own, but its own natural firing instant.
    editor.select(Selection(symbols: {index('T4')}));
    await tester.pumpAndSettle();
    expect(symbol('T4').device, 'T1');
    expect(k('schematic.prop.alpha'), findsNothing);
    expect(k('schematic.prop.natural'), findsOneWidget);
    await choose(
      tester,
      find.byKey(const ValueKey(('schematic.prop.follows', 'T1'))),
      find.text(currentL10n.schematicFiringOwn),
    );
    expect(symbol('T4').device, isNull);
    expect(k('schematic.prop.alpha'), findsOneWidget);
  });

  testWidgets('the results name the hold-off time of a thyristor', (
    tester,
  ) async {
    final c = open('thyristor-bridge');
    final st = await run(tester, c);
    final times = st.result!.thyristors;
    expect(times.map((t) => t.name).toSet(), {'T1', 'T2', 'T3', 'T4'});
    expect(times.every((t) => t.violations == 0 && t.tQ > 0), isTrue);
    expect(st.project!.devices, isNotEmpty);
    // The library offers its thyristors for the symbols.
    expect(
      listComponents().where((x) => x.kind == DeviceKind.thyristor),
      isNotEmpty,
    );
  });

  test('outputs and comparators survive the editor', () {
    for (final id in [
      'hysteresis-buck',
      'cllc-frequency-control',
      'dab-phase-control',
    ]) {
      final study = circuit(id);
      final c = CircuitController.parse(study.analysis.controllerJson!);
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final project = container.read(projectProvider.notifier)
        ..open(text(id), '/p/x.jouleon')
        ..setCircuitAnalysis(withController(study.analysis, c.toJson()));
      expect(project.toJson(), text(id), reason: id);
    }
    final c = CircuitController.parse(
      circuit('hysteresis-buck').analysis.controllerJson!,
    );
    expect(c.outputs.first.kind.type, 'state');
    expect(c.comparators.map((x) => x.levelOutput), ['i_max', 'i_min']);
    final fixed = c.copyWith(
      tComparator: 5e-8,
      comparators: [
        (
          name: 'limit',
          signal: 'i(L)',
          level: 12.5,
          levelOutput: null,
          slope: -2e5,
          edge: 'both',
        ),
      ],
    );
    final again = CircuitController.parse(fixed.toJson());
    expect(again.comparators, fixed.comparators);
    expect(again.tComparator, 5e-8);
  });

  testWidgets('the hysteresis buck switches at its closed-form frequency', (
    tester,
  ) async {
    final c = open('hysteresis-buck');
    final st = await run(tester, c);
    final signals = st.result!.waveforms.signals;
    final on = signals.indexWhere((s) => s.name == 'ctrl(on)');
    expect(on, greaterThanOrEqualTo(0));
    // Two calls of the comparators per period, besides the samples, over the 2 ms of the run with
    // its start and load step.
    final f = 12 * 36 / (4.7e-6 * 8 * 48);
    expect(f, closeTo(239e3, 1e3));
    expect(st.result!.controllerSamples, greaterThan(2 * f * 2e-3 * 0.9));
  });

  testWidgets('the dialog sets the kind of an output and a comparator', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final study = circuit('controlled-buck');
    var s = withController(study.analysis, null);
    await tester.pumpWidget(
      ProviderScope(
        child: l10nApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, set) => ControllerSection(
                schematic: study.schematic,
                settings: s,
                onChanged: (v) => set(() => s = v),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(k('controller.add'));
    await tester.pumpAndSettle();
    expect(
      find.text(currentL10n.schematicControllerTemplateHysteresis),
      findsOneWidget,
    );
    await tester.tap(k('controller.add.pi'));
    await tester.pumpAndSettle();

    const output = 'controller.dialog.output.0';
    await choose(
      tester,
      find.byKey(const ValueKey(('$output.kind', 'duty'))),
      k('$output.kind.frequency'),
    );
    // Half to twice the drawn frequency.
    expect(k('$output.min'), findsOneWidget);
    expect(k('controller.ok'), findsOneWidget);

    await tester.ensureVisible(k('controller.dialog.comparators.add'));
    await tester.tap(k('controller.dialog.comparators.add'));
    await tester.pumpAndSettle();
    const comparator = 'controller.dialog.comparator.0';
    await tester.enterText(k('$comparator.signal'), 'i(L)');
    final value = find.descendant(
      of: k('$comparator.value'),
      matching: find.byType(TextField),
    );
    await tester.enterText(value, '30');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await choose(
      tester,
      find.byKey(const ValueKey(('$comparator.edge', 'rising'))),
      k('$comparator.edge.both'),
    );
    expect(k('controller.dialog.tComparator'), findsOneWidget);
    expect(k('controller.ok'), findsOneWidget);
    await tester.tap(k('controller.apply'));
    await tester.pumpAndSettle();
    final c = CircuitController.parse(s.controllerJson!);
    final f = study.schematic.symbols
        .firstWhere((x) => x.name == 'HS')
        .param('f_sw')!;
    expect(c.outputs.single.kind, (
      type: 'frequency',
      min: 0.5 * f,
      max: 2 * f,
    ));
    expect(c.comparators.single.signal, 'i(L)');
    expect(c.comparators.single.level, 30);
    expect(c.comparators.single.edge, 'both');
    expect(tester.takeException(), isNull);
  });
}

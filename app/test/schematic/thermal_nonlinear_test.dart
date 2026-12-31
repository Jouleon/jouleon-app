// Non-linear parts, the drawn thermal network and temperatures over time (v3.16.0) with the real Rust
// library: edits of a symbol keep its characteristic and its device, the dialog of a characteristic, and
// the bundled inverter leg from the project page to the load profile.
//
// Expected values, written out independently: a drawn heat sink of 0.25 K/W at 40 °C is at
// 40 + 0.25·ΣP; an inductor of 100 µH that loses 30 % at 20 A has 70 µH there.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:jouleon/src/app.dart';
import 'package:jouleon/src/features/schematic/circuit_controller.dart';
import 'package:jouleon/src/features/schematic/schematic_project.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/project/project_io.dart';
import 'package:jouleon/src/features/schematic/characteristic_section.dart';
import 'package:jouleon/src/features/schematic/schematic_api.dart';
import 'package:jouleon/src/features/schematic/schematic_controller.dart';
import 'package:jouleon/src/features/schematic/schematic_model.dart';
import 'package:jouleon/src/features/schematic/schematic_run.dart';
import 'package:jouleon/src/features/start/start_panel.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/rust/nonlinear.dart';
import 'package:jouleon/src/rust/schematic.dart';
import 'package:jouleon/src/shell/app_view.dart';
import 'package:material_ui/material_ui.dart';

import '../project/project_workspace_test.dart' show MemoryRecentStore;
import '../support/l10n.dart';
import '../support/layout.dart';
import '../support/rust_library.dart';

const _example = 'assets/examples/inverter-leg-temperature.jouleon';

CharacteristicDto _softKnee(double iSat) => CharacteristicDto(
  kind: CharacteristicKind.softKnee,
  iSat: iSat,
  drop: 0.3,
  lMin: 5e-6,
  x: Float64List(0),
  y: Float64List(0),
);

void main() {
  final api = SchematicApi();
  setUp(() => setActiveLanguageCode('de'));
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  SchematicDto exampleSchematic() =>
      projectFileFromJson(json: File(_example).readAsStringSync())
          .project
          .study
          .circuit!
          .schematic;

  SchematicSymbolDto inductor() => api
      .newSymbol(SchematicSymbolKind.inductor, 0, 0, const [])
      .withParam('l', 100e-6);

  Finder key(String k) => find.byKey(Key(k));

  test('edits of a symbol keep its characteristic and its device', () {
    final l = symbolWithCharacteristic(
      symbol: inductor(),
      characteristic: _softKnee(20),
    );
    for (final edited in [
      l.copyWith(name: 'L9'),
      l.moved(gp(2, 3)),
      l.rotated(),
      l.mirrored(),
      l.withParam('i0', 1),
      l.withPwl(const [0], const [1]),
    ]) {
      final c = symbolCharacteristic(symbol: edited)!;
      expect(c.kind, CharacteristicKind.softKnee);
      expect(c.iSat, 20);
    }
    final heat = exampleSchematic().symbols.firstWhere(
      (s) => s.kind == SchematicSymbolKind.deviceHeat,
    );
    expect(heat.device, 'S1');
    expect(heat.rotated().withParam('x', 1).device, 'S1');
  });

  test('a new name of a semiconductor follows into the thermal network', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final ctl = c.read(schematicProvider.notifier)..load(exampleSchematic());
    final doc = c.read(schematicProvider).doc;
    final at = doc.symbols.indexWhere((s) => s.name == 'S1');
    ctl.updateSymbol(at, doc.symbols[at].copyWith(name: 'Q7'));
    final devices = [
      for (final s in c.read(schematicProvider).doc.symbols)
        if (s.kind == SchematicSymbolKind.deviceHeat) s.device,
    ];
    expect(devices, ['Q7', 'Q7.diode', 'S2', 'S2.diode']);
    ctl.undo();
    expect(
      c.read(schematicProvider).doc.symbols.map((s) => s.device),
      contains('S1.diode'),
    );
  });

  test('a pasted semiconductor heats the pasted thermal network', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final ctl = c.read(schematicProvider.notifier)..load(exampleSchematic());
    final n = c.read(schematicProvider).doc.symbols.length;
    ctl
      ..selectAll()
      ..copy()
      ..paste();
    final pasted = c.read(schematicProvider).doc.symbols.sublist(n);
    final names = {for (final s in pasted) s.name};
    final devices = [
      for (final s in pasted)
        if (s.kind == SchematicSymbolKind.deviceHeat) s.device!,
    ];
    expect(devices, hasLength(4));
    for (final d in devices) {
      expect(names, contains(d.replaceFirst('.diode', '')));
    }
    expect(devices, isNot(contains('S1')));
  });

  test('every parameter that a sweep can change has its unit', () {
    final l = symbolWithCharacteristic(
      symbol: inductor(),
      characteristic: _softKnee(20),
    );
    final units = Map.fromIterables(
      schematicSweepParameters(symbol: l),
      schematicSweepUnits(symbol: l),
    );
    expect(units['i_sat'], 'A');
    expect(units['l_min'], 'H');
    expect(units['drop'], '');
    expect(units['i0'], 'A');
  });

  testWidgets('the dialog sets, checks and removes a characteristic', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var symbol = inductor();
    await tester.pumpWidget(
      ProviderScope(
        child: l10nApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, set) => CharacteristicSection(
                symbol: symbol,
                onChanged: (s) => set(() => symbol = s),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(key('schematic.characteristic.remove'), findsNothing);
    await tester.tap(key('schematic.characteristic.edit'));
    await tester.pumpAndSettle();
    FilledButton apply() =>
        tester.widget(key('schematic.characteristic.apply'));
    expect(apply().onPressed, isNull);

    // Rust refuses a residual inductance above L; the dialog says so and does not apply it.
    await tester.enterText(key('schematic.characteristic.iSat'), '20');
    await tester.enterText(key('schematic.characteristic.lMin'), '200u');
    await tester.pumpAndSettle();
    expect(key('schematic.characteristic.error'), findsOneWidget);
    expect(apply().onPressed, isNull);
    await tester.enterText(key('schematic.characteristic.lMin'), '5u');
    await tester.pumpAndSettle();
    expect(key('schematic.characteristic.error'), findsNothing);
    expect(key('schematic.characteristic.preview'), findsOneWidget);
    await tester.tap(key('schematic.characteristic.apply'));
    await tester.pumpAndSettle();

    final c = symbolCharacteristic(symbol: symbol)!;
    expect((c.iSat, c.drop, c.lMin), (20, 0.3, 5e-6));
    // 30 % less at the saturation current, between the two neighbouring points of the curve.
    final curve = symbolCharacteristicCurve(symbol: symbol, points: 2000)!;
    final k = curve.x.indexWhere((x) => x >= 20);
    expect(curve.incremental[k], closeTo(70e-6, 1e-6));

    await tester.tap(key('schematic.characteristic.remove'));
    await tester.pumpAndSettle();
    expect(symbolCharacteristic(symbol: symbol), isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('inverter leg: temperatures over time, settings, load profile', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          recentFilesStoreProvider.overrideWithValue(MemoryRecentStore()),
        ],
        child: const JouleonApp(),
      ),
    );
    await tester.pumpAndSettle();
    final c = appContainer(tester);

    // The example is calculated when it opens.
    final card = key('start.example.inverter-leg-temperature');
    await tester.ensureVisible(card);
    await tester.tap(card);
    for (
      var i = 0;
      i < 1500 && c.read(projectCircuitRunProvider).result == null;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(
      c.read(projectProvider).project.name,
      exampleById('inverter-leg-temperature')!.title(currentL10n),
    );
    final extras = c.read(projectCircuitRunProvider).project!;
    final sum = extras.devices.fold(
      0.0,
      (p, d) => p + d.conductionW + d.switchingW + d.reverseRecoveryW,
    );
    final sink = extras.thermalNodes.firstWhere((n) => n.name == 'sink');
    expect(sink.t, closeTo(40 + 0.25 * sum, 0.5));
    for (final d in extras.devices) {
      expect(d.tJPeak!, greaterThan(d.tJ + 2));
    }
    final waves = c.read(projectCircuitRunProvider).result!.waveforms;
    final signals = [for (final s in waves.signals) s.name];
    expect(signals, containsAll(['T(S1)', 'P(S1)', 'T(S1.diode)']));
    expect(tester.takeException(), isNull);

    // The settings go into the project.
    await openView(tester, AppView.project);
    JunctionOverTimeDto? overTime() => c
        .read(projectProvider)
        .project
        .study
        .circuit!
        .analysis
        .junctionOverTime;
    expect(overTime()!.start, JunctionStartKind.steadyState);
    await tester.ensureVisible(key('circuit.overTime.start'));
    await tester.tap(key('circuit.overTime.start'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.text(currentL10n.projectOverTimeStartTemperature).last,
    );
    await tester.pumpAndSettle();
    expect(overTime()!.start, JunctionStartKind.temperature);
    await tester.enterText(key('circuit.overTime.tStart'), '55');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(overTime()!.tStart, 55);
    // Another analysis and back keeps them.
    final link = c.read(schematicProjectLinkProvider);
    SchematicSimDto analysis() =>
        c.read(projectProvider).project.study.circuit!.analysis;
    for (final a in [
      SchematicAnalysis.periodicShooting,
      SchematicAnalysis.transient,
    ]) {
      link.setAnalysis(analysis().copyWith(analysis: a));
      await tester.pumpAndSettle();
    }
    expect(overTime()!.tStart, 55);
    await tester.ensureVisible(key('circuit.overTime'));
    await tester.tap(key('circuit.overTime'));
    await tester.pumpAndSettle();
    expect(overTime(), isNull);
    expect(key('circuit.overTime.start'), findsNothing);

    // The load profile of an own circuit has a value of the schematic as its column.
    await openView(tester, AppView.mission);
    await tester.tap(key('mission.create'));
    await tester.pumpAndSettle();
    final profile = c.read(projectProvider).project.loadProfile!;
    expect(profile.channels.length + profile.circuitChannels.length, 1);
    expect(key('mission.table'), findsOneWidget);
    await tester.ensureVisible(key('mission.addChannel'));
    await tester.tap(key('mission.addChannel'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Rth5'), findsNothing);
    expect(find.textContaining('R1'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  // 40 W on a plate (20 J/K, 0.3 K/W) and a heat sink (400 J/K, 1.2 K/W): 85 °C and 73 °C in the steady
  // state at 25 °C, all of it moves with the ambient temperature. On a phone.
  testWidgets('thermal network alone: project page and editor on a phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          recentFilesStoreProvider.overrideWithValue(MemoryRecentStore()),
        ],
        child: const JouleonApp(),
      ),
    );
    await tester.pumpAndSettle();
    final c = appContainer(tester);
    final file = projectFileFromJson(
      json: File('assets/examples/heatsink-warm-up.jouleon').readAsStringSync(),
    );
    final doc = file.project.study.circuit!.schematic;
    expect(api.thermalUse(doc), ThermalNetworkUse.alone);
    expect(api.heatingEndTime(doc), 5000);

    Future<void> finish(SchematicRunState Function() run) async {
      for (var i = 0; i < 500 && run().result == null; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(run().error, isNull);
    }

    // The project page has only what counts here: the start and the ambient temperature.
    c.read(projectProvider.notifier).newFromFile(file);
    await openView(tester, AppView.project);
    expect(key('circuit.overTime.alone'), findsOneWidget);
    expect(key('circuit.overTime.start'), findsOneWidget);
    expect(key('circuit.overTime.cSink'), findsNothing);
    expect(key('thermal.kind'), findsNothing);
    await tester.ensureVisible(key('project.calculate'));
    await tester.tap(key('project.calculate'));
    await tester.pump();
    await finish(() => c.read(projectCircuitRunProvider));
    final project = c.read(projectCircuitRunProvider);
    expect(
      {for (final n in project.project!.thermalNodes) n.name: n.t.round()},
      {'plate': 85, 'sink': 73},
    );
    await openView(tester, AppView.results);
    expect(
      tester.widget<Text>(key('circuit.thermalNodes')).data,
      startsWith(currentL10n.projectThermalNodesAlone('')),
    );

    // In the editor without a project: the ambient temperature is a field, the end time a proposal.
    // The start temperature of the last drawing does not stay behind.
    final run = c.read(schematicRunProvider.notifier);
    final old = c.read(schematicRunProvider).copyWith(tStop: 1e-3);
    run.set(
      old.withSettings(
        old.settings.copyWith(
          junctionOverTime: () => const JunctionOverTimeDto(
            start: JunctionStartKind.temperature,
            tStart: 95,
          ),
        ),
      ),
    );
    c.read(schematicProvider.notifier).load(doc);
    expect(c.read(schematicRunProvider).settings.junctionOverTime, isNull);
    await openView(tester, AppView.schematic);
    await tester.tap(find.text(currentL10n.schematicTouchSimulation));
    await tester.pumpAndSettle();
    expect(key('schematic.run.tAmbient'), findsOneWidget);
    expect(key('schematic.heatingTime'), findsOneWidget);
    await tester.ensureVisible(key('schematic.heatingTime.use'));
    await tester.tap(key('schematic.heatingTime.use'));
    await tester.pumpAndSettle();
    expect(c.read(schematicRunProvider).tStop, 5000);
    expect(key('schematic.heatingTime'), findsNothing);
    await tester.enterText(key('schematic.run.tAmbient'), '35');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.ensureVisible(key('schematic.run.start'));
    await tester.tap(key('schematic.run.start'));
    await tester.pump();
    await finish(() => c.read(schematicRunProvider));
    final waves = c.read(schematicRunProvider).result!.waveforms;
    expect([for (final s in waves.signals) s.name], ['T(plate)', 'T(sink)']);
    // The plot starts with both temperatures; there is no table of powers.
    expect(key('schematic.results'), findsOneWidget);
    expect(key('schematic.power'), findsNothing);
    final source = c.read(schematicRunProvider).waveforms!;
    double last(int k) => source.decimate(k, 0, 5000, 400).y.last;
    expect(last(0), closeTo(95, 0.01));
    expect(last(1), closeTo(83, 0.01));
    // A project made of the drawing keeps the ambient temperature.
    c.read(schematicProjectLinkProvider).adoptEditorAsProject();
    await tester.pumpAndSettle();
    expect(c.read(projectProvider).project.thermal.tAmbient, 35);
    expect(tester.takeException(), isNull);
  });
}

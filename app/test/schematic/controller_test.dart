// The digital controller of an own circuit against the real Rust library: add a ready-made one,
// edit the script with a live check, run it, tune it from the project page; the bundled example,
// and the files of the example "C over Python".
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/schematic/circuit_controller.dart';
import 'package:jouleon/src/features/schematic/controller_panel.dart';
import 'package:jouleon/src/features/schematic/schematic_api.dart';
import 'package:jouleon/src/features/schematic/schematic_run.dart';
import 'package:jouleon/src/features/start/c_controller_example.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/rust/schematic.dart';
import 'package:material_ui/material_ui.dart';

import '../support/l10n.dart';
import '../support/rust_library.dart';

const _example = 'assets/examples/controlled-buck.jouleon';

void main() {
  setUp(() => setActiveLanguageCode('de'));
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  CircuitStudyDto exampleCircuit() =>
      projectFileFromJson(json: File(_example).readAsStringSync())
          .project
          .study
          .circuit!;

  /// Shows the section with [settings]; the returned function reads the current settings.
  Future<SchematicSimDto Function()> pumpSection(
    WidgetTester tester,
    SchematicSimDto settings, {
    Size size = const Size(1400, 1000),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var s = settings;
    final schematic = exampleCircuit().schematic;
    await tester.pumpWidget(
      ProviderScope(
        child: l10nApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, set) => ControllerSection(
                schematic: schematic,
                settings: s,
                onChanged: (v) => set(() => s = v),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return () => s;
  }

  Finder k(String key) => find.byKey(Key(key));

  testWidgets('a ready-made controller is added, edited and removed', (
    tester,
  ) async {
    final open = withController(exampleCircuit().analysis, null);
    final settings = await pumpSection(tester, open);
    CircuitController current() =>
        CircuitController.parse(settings().controllerJson!);

    await tester.tap(k('controller.add'));
    await tester.pumpAndSettle();
    await tester.tap(k('controller.add.pi'));
    await tester.pumpAndSettle();
    // Connected to the output voltage, the inductor and both switches of the PWM.
    expect(k('controller.dialog'), findsOneWidget);
    expect(k('controller.ok'), findsOneWidget);
    expect(find.text('v(out)'), findsOneWidget);
    bool gate(String g) => tester
        .widget<FilterChip>(k('controller.dialog.output.0.gate.$g'))
        .selected;
    expect([gate('HS'), gate('LS'), gate('S_step')], [true, true, false]);

    // A mistake is shown with its line, while typing.
    await tester.enterText(
      k('controller.script'),
      'fn control(m, p) {\n    let e = p.v_ref - m.v_out\n    e\n}',
    );
    await tester.pump();
    expect(
      tester.widget<Text>(k('controller.issue')).data,
      startsWith('Zeile 3: '),
    );
    // A signal that is not in the circuit.
    await tester.enterText(
      k('controller.script'),
      'fn control(m, p) {\n    0.25 + p.kp * (p.v_ref - m.v_out)\n}',
    );
    await tester.enterText(k('controller.dialog.input.0.signal'), 'v(nowhere)');
    await tester.pump();
    expect(
      tester.widget<Text>(k('controller.issue')).data,
      contains('keinen Netznamen'),
    );
    await tester.enterText(k('controller.dialog.input.0.signal'), 'v(out)');
    await tester.pump();
    expect(k('controller.ok'), findsOneWidget);
    // Second gate list entry off, a new parameter, a sampling period.
    await tester.tap(k('controller.dialog.output.0.gate.LS'));
    await tester.tap(k('controller.dialog.parameters.add'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(k('controller.dialog.tSample'));
    await tester.enterText(
      find.descendant(
        of: k('controller.dialog.tSample'),
        matching: find.byType(TextField),
      ),
      '10µ',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.tap(k('controller.apply'));
    await tester.pumpAndSettle();
    expect(current().outputs.single.gates, ['HS']);
    expect(current().parameters.last, (name: 'k', value: 1.0));
    expect(current().tSample, closeTo(1e-5, 1e-18));
    expect(current().script, contains('0.25 + p.kp'));

    // Tuned in the panel, switched off, removed after a question.
    await tester.enterText(
      find.descendant(
        of: k('controller.parameter.kp'),
        matching: find.byType(TextField),
      ),
      '5m',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(current().parameters.firstWhere((p) => p.name == 'kp').value, 5e-3);
    await tester.tap(k('controller.enabled'));
    await tester.pumpAndSettle();
    expect(current().enabled, isFalse);
    expect(k('controller.parameter.kp'), findsNothing);
    await tester.tap(k('controller.remove'));
    await tester.pumpAndSettle();
    await tester.tap(k('controller.remove.confirm'));
    await tester.pumpAndSettle();
    expect(settings(), open);
  });

  testWidgets('"Cancel" keeps the controller, Tab indents', (tester) async {
    final settings = await pumpSection(tester, exampleCircuit().analysis);
    final before = settings();
    await tester.tap(k('controller.edit'));
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(k('controller.script'));
    final text = field.controller!.text;
    await tester.tap(k('controller.script'));
    await tester.pump();
    field.controller!.selection = const TextSelection.collapsed(offset: 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(field.controller!.text, '    $text');
    await tester.tap(k('controller.cancel'));
    await tester.pumpAndSettle();
    expect(settings(), before);
  });

  testWidgets('the dialog fills a phone, the hint names the analysis', (
    tester,
  ) async {
    final a = exampleCircuit().analysis;
    await pumpSection(
      tester,
      SchematicSimDto(
        analysis: SchematicAnalysis.periodicShooting,
        tStop: a.tStop,
        hMax: a.hMax,
        dcStart: false,
        controllerJson: a.controllerJson,
      ),
      size: const Size(360, 720),
    );
    expect(k('controller.transientOnly'), findsOneWidget);
    await tester.tap(k('controller.edit'));
    await tester.pumpAndSettle();
    expect(tester.getSize(k('controller.dialog')).width, 360);
    expect(k('controller.ok'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('the JSON of the example survives the editor', () {
    final json = exampleCircuit().analysis.controllerJson!;
    final c = CircuitController.parse(json);
    final again = CircuitController.parse(c.toJson());
    expect(again.toJson(), c.toJson());
    expect(c.outputs.single.gates, ['HS', 'LS']);
    // Rust reads the edited text as the same controller.
    expect(
      SchematicApi().checkController(exampleCircuit().schematic, c.toJson()),
      isNull,
    );
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final project = container.read(projectProvider.notifier)
      ..open(File(_example).readAsStringSync(), '/p/x.jouleon')
      ..setCircuitAnalysis(
        withController(exampleCircuit().analysis, c.toJson()),
      );
    final edited = project.toJson();
    expect(edited, File(_example).readAsStringSync());
  });

  testWidgets('the example runs in closed loop and shows its signals', (
    tester,
  ) async {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    c
        .read(projectProvider.notifier)
        .openExample(File(_example).readAsStringSync());
    final run = c.read(projectCircuitRunProvider.notifier);
    await tester.runAsync(() async {
      run.startProject(c.read(projectProvider).file);
      for (
        var i = 0;
        i < 500 &&
            c.read(projectCircuitRunProvider).phase ==
                SchematicRunPhase.running;
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    final st = c.read(projectCircuitRunProvider);
    expect(st.phase, SchematicRunPhase.done, reason: '${st.error}');
    // 4 ms at one sample per 5 µs.
    expect(st.result!.controllerSamples, inInclusiveRange(800, 801));
    final signals = st.result!.waveforms.signals;
    final names = signals.map((s) => s.name).toList();
    expect(
      names,
      containsAll(['ctrl(v_out)', 'ctrl(i_l)', 'ctrl(duty)', 'ctrl(error)']),
    );
    expect(
      signals.firstWhere((s) => s.name == 'ctrl(duty)').kind,
      SignalKind.controller,
    );
  });

  test('the C example is saved, an existing folder is kept', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final tmp = Directory.systemTemp.createTempSync('jouleon-c');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final first = await saveCControllerExample(tmp.path);
    File('$first/pi_controller.c').writeAsStringSync('mine');
    final second = await saveCControllerExample(tmp.path);
    expect(second, isNot(first));
    expect(File('$first/pi_controller.c').readAsStringSync(), 'mine');
    for (final f in Directory('assets/examples/c-controller').listSync()) {
      final name = f.uri.pathSegments.last;
      expect(cControllerFiles, contains(name));
      expect(
        File('$second/$name').readAsStringSync(),
        File(f.path).readAsStringSync(),
      );
    }
  });
}

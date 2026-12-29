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
import 'package:jouleon/src/features/report/report_data.dart';
import 'package:jouleon/src/features/report/report_pdf.dart';
import 'package:jouleon/src/features/schematic/circuit_controller.dart';
import 'package:jouleon/src/features/schematic/controller_panel.dart';
import 'package:jouleon/src/features/schematic/schematic_api.dart';
import 'package:jouleon/src/features/schematic/schematic_controller.dart';
import 'package:jouleon/src/features/schematic/schematic_project.dart';
import 'package:jouleon/src/features/schematic/schematic_run.dart';
import 'package:jouleon/src/features/start/c_controller_example.dart';
import 'package:jouleon/src/messages.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/rust/schematic.dart';
import 'package:material_ui/material_ui.dart';

import '../support/l10n.dart';
import '../support/rust_library.dart';

const _example = 'assets/examples/controlled-buck.jouleon';

/// The editor's run that only notes the controllers it was started with.
class _IdleRun extends SchematicRunController {
  final started = <String?>[];

  @override
  Future<void> start() async => started.add(state.controllerJson);
}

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

  Finder field(String key) =>
      find.descendant(of: k(key), matching: find.byType(TextField));

  testWidgets('"Apply" takes a number that is still being typed', (
    tester,
  ) async {
    final settings = await pumpSection(tester, exampleCircuit().analysis);
    final before = settings();
    // Nothing changed: no edit, so no undo step.
    await tester.tap(k('controller.edit'));
    await tester.pumpAndSettle();
    await tester.tap(k('controller.apply'));
    await tester.pumpAndSettle();
    expect(k('controller.dialog'), findsNothing);
    expect(identical(settings(), before), isTrue);

    await tester.tap(k('controller.edit'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(k('controller.dialog.value.kp'));
    await tester.enterText(field('controller.dialog.value.kp'), '7m');
    await tester.tap(k('controller.apply'));
    await tester.pumpAndSettle();
    final c = CircuitController.parse(settings().controllerJson!);
    expect(c.parameters.firstWhere((p) => p.name == 'kp').value, 7e-3);
  });

  testWidgets('Tab moves the selected lines, Esc leaves the script', (
    tester,
  ) async {
    final text = TextEditingController(text: 'a\n  b\n\nc\nd');
    addTearDown(text.dispose);
    await tester.pumpWidget(
      l10nApp(
        home: Scaffold(
          body: Column(
            children: [
              SizedBox(height: 300, child: ScriptField(controller: text)),
              TextButton(onPressed: () {}, child: const Text('x')),
            ],
          ),
        ),
      ),
    );
    await tester.tap(k('controller.script'));
    await tester.pump();
    Future<void> tab({bool shift = false}) async {
      if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
    }

    // From "a" to the end of "c".
    text.selection = const TextSelection(baseOffset: 0, extentOffset: 8);
    await tab();
    expect(text.text, '    a\n      b\n\n    c\nd');
    await tab(shift: true);
    expect(text.text, 'a\n  b\n\nc\nd');
    // Without a selection Shift+Tab takes the indent of the line.
    text.selection = const TextSelection.collapsed(offset: 5);
    await tab(shift: true);
    expect(text.text, 'a\nb\n\nc\nd');
    expect(text.selection, const TextSelection.collapsed(offset: 3));

    final focus = tester
        .state<EditableTextState>(find.byType(EditableText))
        .widget
        .focusNode;
    expect(focus.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(focus.hasFocus, isFalse);
  });

  test('another drawing does not keep the controller', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final x = exampleCircuit();
    final editor = c.read(schematicProvider.notifier);
    c.listen(schematicRunProvider, (_, _) {});
    final run = c.read(schematicRunProvider.notifier);
    editor.load(x.schematic);
    run.set(c.read(schematicRunProvider).withSettings(x.analysis));
    expect(c.read(schematicRunProvider).controllerJson, isNotNull);
    editor.newDocument();
    expect(c.read(schematicRunProvider).controllerJson, isNull);
    // The other settings stay, as before.
    expect(c.read(schematicRunProvider).tStop, x.analysis.tStop);
    // The own circuit of a project brings its controller.
    c
        .read(projectProvider.notifier)
        .openExample(File(_example).readAsStringSync());
    c.read(schematicProjectLinkProvider).editProjectCircuit();
    expect(c.read(schematicRunProvider).controllerJson, isNotNull);
  });

  testWidgets('"Simulate" takes a gain that is still being typed', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = ProviderContainer(
      overrides: [schematicRunProvider.overrideWith(_IdleRun.new)],
    );
    addTearDown(c.dispose);
    final x = exampleCircuit();
    c.read(schematicProvider.notifier).load(x.schematic);
    c
        .read(schematicRunProvider.notifier)
        .set(c.read(schematicRunProvider).withSettings(x.analysis));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: l10nApp(
          home: const Scaffold(
            body: SingleChildScrollView(child: SchematicRunPanel()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // A drawing without a project says that the controller is not saved.
    expect(k('controller.hint'), findsOneWidget);
    await tester.enterText(field('controller.parameter.kp'), '7m');
    await tester.tap(k('schematic.run.start'));
    await tester.pumpAndSettle();
    final run = c.read(schematicRunProvider.notifier) as _IdleRun;
    final started = CircuitController.parse(run.started.single!);
    expect(started.parameters.firstWhere((p) => p.name == 'kp').value, 7e-3);
  });

  test('every message of a refused controller is German in German', () {
    // Texts of jouleon-core and jouleon-io.
    for (final (text, german) in [
      ('t_delay = 1 s must be in [0, 1000·t_sample]', 'höchstens 1000'),
      ('t_delay = -1 s must be finite and at least 0', 'nicht negativ'),
      ('t_offset = 1 s must be in [0, t_sample)', 'ersten Abtastzeit'),
      ('HS is set twice', 'mehr als einer Stellgröße'),
      ('HS has no gate signal', 'keine Ansteuerung'),
      ('HS has sine modulation, its duty is not free', 'Sinusmodulation'),
      (
        'a controller only runs in the transient analysis: choose the '
            'transient, or switch the controller off',
        'nur in der Transientenanalyse',
      ),
      ('the script runs too long (endless loop?)', 'zu lange'),
      ('the state (this) is too large', 'zu groß'),
      ('a value is too large', 'zu groß'),
      ('arrays and maps are nested too deep', 'verschachtelt'),
      (
        'a variable can hold numbers, texts, arrays and maps only',
        'nur Zahlen',
      ),
      ('index 7 is not in an array of 3 values', 'Stelle 7'),
      // Outputs, comparators and junction temperatures (jouleon/jouleon#425).
      (
        'output d: L1 is not a switch whose gate can be set (an ideal '
            'synchronous rectifier and a gate with sine modulation cannot)',
        'L1 lässt sich nicht stellen',
      ),
      (
        'output f: the frequency limits 0 and 100000 Hz need 0 < min <= max',
        'Frequenzgrenzen',
      ),
      (
        'output f: the upper frequency limit 1e25 Hz has more than 1000000 '
            'switching periods per sampling period of 0.00001 s',
        'zu hoch',
      ),
      (
        'output p: the limits -2 and 1 periods of the phase shift need '
            '-1 <= min <= max <= 1',
        'zwischen -1 und 1 Perioden',
      ),
      (
        'output f: the initial value 5 Hz is not in 10 to 20',
        'Startwert 5 Hz liegt nicht zwischen 10 und 20',
      ),
      ('output i: a threshold sets no switch', 'keinen Schalter'),
      ('comparator "a" exists twice', 'Komparator „a“ ist doppelt'),
      ('comparator a: the slope inf is not finite', 'Steigung'),
      (
        'comparator a: there is no output "i" of the kind level',
        'keine Stellgröße „i“',
      ),
      (
        'comparator a: "x" is no signal; write v(net), v(net, net), '
            'i(element) or t(semiconductor)',
        't(Halbleiter)',
      ),
      (
        'input t_j: there is no semiconductor "S1" with a library part, '
            'which a junction temperature needs',
        'Halbleiter „S1“',
      ),
      ('t_comparator = -1 s must be finite and at least 0', 'Komparator'),
    ]) {
      expect(localizedControllerError(text), contains(german));
    }
    for (final (text, german) in [
      (
        'frequency_response needs 0 < f_min < f_max, got 100000 and 90000 Hz',
        'unter der höchsten',
      ),
      ('frequency_response needs 2 to 1000 points, got 5000', '2 bis 1000'),
      ('frequency_response: HS is not a switch with a gate signal', 'HS ist'),
      (
        'T2: the firing angle follows "T9", which is not a thyristor with a '
            'firing angle of its own',
        'T2: Der Zündwinkel kommt von „T9“',
      ),
    ]) {
      final shown = localizedError(text);
      expect(shown, contains(german));
      expect(shown, isNot(contains('Rechenkern')));
    }
  });

  test('the report names the controller and its parameters', () {
    final project = projectFileFromJson(json: File(_example).readAsStringSync())
        .project;
    final sections = circuitReportSections(
      CircuitReportData(
        project: project,
        devices: const [],
        elementPower: const [],
        pSourcesW: 0,
        windowStart: 0,
        windowEnd: 1e-3,
        version: '',
        date: DateTime(2026),
        components: const [],
      ),
    );
    String? value(String name) => sections.first.rows
        .where((r) => r.first == name)
        .map((r) => r.last)
        .firstOrNull;
    expect(value('Regler'), 'ja');
    expect(value('Abtastzeit des Reglers'), isNotEmpty);
    expect(value('Parameter des Reglers'), contains('kp = '));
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

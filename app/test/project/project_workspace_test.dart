// Widget tests of the project workspace (P2-APP-03) with the real Rust library and an
// in-memory file system. Needs the native library, see test/support/rust_library.dart.
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/app.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/project/project_edit.dart';
import 'package:jouleon/src/features/project/project_io.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/shell/app_view.dart';
import 'package:material_ui/material_ui.dart';

import '../support/layout.dart';
import '../support/rust_library.dart';

/// Files in memory; the dialogs return the paths queued in [openPaths] / [savePaths].
class MemoryFileSystem implements ProjectFileSystem {
  final files = <String, String>{};
  final openPaths = <String>[];
  final savePaths = <String>[];
  final suggestedNames = <String>[];

  @override
  Future<String?> pickOpenPath() async =>
      openPaths.isEmpty ? null : openPaths.removeAt(0);

  @override
  Future<String?> pickSavePath({required String suggestedName}) async {
    suggestedNames.add(suggestedName);
    return savePaths.isEmpty ? null : savePaths.removeAt(0);
  }

  @override
  Future<bool> exists(String path) async => files.containsKey(path);

  @override
  Future<String> read(String path) async =>
      files[path] ?? (throw 'no such file: $path');

  @override
  Future<void> write(String path, String contents) async =>
      files[path] = contents;
}

class MemoryRecentStore implements RecentFilesStore {
  List<String> paths = [];

  @override
  Future<List<String>> load() async => paths;

  @override
  Future<void> save(List<String> p) async => paths = List.of(p);
}

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  late MemoryFileSystem fs;
  late MemoryRecentStore recent;

  Future<void> pumpApp(WidgetTester tester) async {
    fs = MemoryFileSystem();
    recent = MemoryRecentStore();
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          projectFileSystemProvider.overrideWithValue(fs),
          recentFilesStoreProvider.overrideWithValue(recent),
        ],
        child: const JouleonApp(),
      ),
    );
    await tester.pumpAndSettle();
    await openView(tester, AppView.project);
  }

  ProjectState state(WidgetTester tester) =>
      appContainer(tester).read(projectProvider);

  String title(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const Key('project.title'))).data!;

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

  bool calculateEnabled(WidgetTester tester) =>
      tester
          .widget<ButtonStyleButton>(find.byKey(const Key('project.calculate')))
          .onPressed !=
      null;

  Future<void> enter(WidgetTester tester, String field, String text) async {
    final f = find.byKey(Key('project.$field'));
    await tester.ensureVisible(f);
    await tester.enterText(f, text);
    await tester.pumpAndSettle();
  }

  testWidgets(
    '"Save as" asks before it replaces a file whose extension was left out',
    (tester) async {
      await pumpApp(tester);
      fs.files['/p/foo.jouleon'] = 'another project';

      // The system dialog asked about "/p/foo", which does not exist.
      fs.savePaths.add('/p/foo');
      await shortcut(tester, LogicalKeyboardKey.keyS, shift: true);
      expect(find.byKey(const Key('dialog.replaceFile')), findsOneWidget);
      expect(find.textContaining('/p/foo.jouleon'), findsOneWidget);
      await tester.tap(find.byKey(const Key('dialog.replaceFile.cancel')));
      await tester.pumpAndSettle();
      expect(fs.files['/p/foo.jouleon'], 'another project');
      expect(state(tester).path, isNull);

      fs.savePaths.add('/p/foo');
      await shortcut(tester, LogicalKeyboardKey.keyS, shift: true);
      await tester.tap(find.byKey(const Key('dialog.replaceFile.ok')));
      await tester.pumpAndSettle();
      expect(fs.files['/p/foo.jouleon'], contains('format_version'));
      expect(state(tester).path, '/p/foo.jouleon');

      // With the extension the system dialog has asked already.
      fs.files['/p/bar.jouleon'] = 'another project';
      fs.savePaths.add('/p/bar.jouleon');
      await shortcut(tester, LogicalKeyboardKey.keyS, shift: true);
      expect(find.byKey(const Key('dialog.replaceFile')), findsNothing);
      expect(fs.files['/p/bar.jouleon'], contains('format_version'));
    },
  );

  testWidgets('starts with a clean default buck project', (tester) async {
    await pumpApp(tester);
    expect(state(tester).project.study.topology, Topology.buck);
    expect(title(tester), isNot(startsWith('•')));
    expect(title(tester), endsWith('nicht gespeichert'));
    expect(calculateEnabled(tester), isTrue);
    // The plot screen is reachable; nothing is calculated yet, so it shows a hint.
    await openView(tester, AppView.plot);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('plot.noData')), findsOneWidget);
  });

  testWidgets('the SI prefix hint stands once under the operating point', (
    tester,
  ) async {
    await pumpApp(tester);
    expect(find.byKey(const Key('project.siPrefixHint')), findsOneWidget);
    expect(find.text('SI-Präfixe: 200k, 4.7µ, 10m'), findsOneWidget);
    final vIn = tester.widget<TextField>(
      find.byKey(const Key('project.buck.vIn')),
    );
    expect(vIn.decoration!.helperText, isNull);
  });

  testWidgets('a released version is locked until it is edited as a copy', (
    tester,
  ) async {
    await pumpApp(tester);
    final json = projectFileToJson(
      file: projectFileNew(topology: Topology.buck),
    );
    fs.files['/w/projects/buck.jouleon'] = json;
    final ctl = appContainer(tester).read(projectProvider.notifier);
    ctl.openVersion(json, '1.0.0', origin: '/w/projects/buck.jouleon');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('project.readOnly')), findsOneWidget);
    expect(title(tester), endsWith('Version 1.0.0 (nur lesen)'));
    expect(calculateEnabled(tester), isTrue);

    // Neither a tap nor the keyboard reaches a field, and "Save" writes nothing.
    final vIn = find.byKey(const Key('project.buck.vIn'));
    await tester.tap(vIn, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(tester.testTextInput.hasAnyClients, isFalse);
    await shortcut(tester, LogicalKeyboardKey.keyS);
    expect(fs.files, {'/w/projects/buck.jouleon': json});
    expect(state(tester).readOnly, isTrue);

    // An edit from another page (here: the assistant's proposal) is refused with a message.
    ctl.applyFile(projectFileNew(topology: Topology.halfBridge));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('project.readOnly.refused')), findsOneWidget);
    expect(state(tester).project.study.topology, Topology.buck);

    await tester.tap(find.byKey(const Key('project.readOnly.back')));
    await tester.pumpAndSettle();
    expect(state(tester).readOnly, isFalse);
    expect(state(tester).path, '/w/projects/buck.jouleon');

    ctl.openVersion(json, '1.0.0');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('project.readOnly.back')), findsNothing);
    await tester.tap(find.byKey(const Key('project.editCopy')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('project.readOnly')), findsNothing);
    await enter(tester, 'buck.vIn', '36');
    expect(state(tester).project.study.buck!.vIn, 36);
    expect(state(tester).path, isNull);
  });

  testWidgets('segment labels of the form stay on one line', (tester) async {
    await pumpApp(tester);
    void oneLine(Finder f) {
      final p = tester.renderObject<RenderParagraph>(f);
      final fontSize = p.text.style?.fontSize ?? 14;
      expect(p.size.height, lessThan(1.8 * fontSize), reason: '$f');
    }

    for (final m in ['analytic', 'switching', 'shooting']) {
      final f = find.byKey(Key('sim.mode.$m'));
      await tester.ensureVisible(f);
      oneLine(f);
    }
    final shared = find.descendant(
      of: find.byKey(const Key('thermal.kind')),
      matching: find.text('Gemeinsamer Kühlkörper'),
    );
    await tester.ensureVisible(shared);
    oneLine(shared);
  });

  testWidgets('shortcuts work after returning from another page', (
    tester,
  ) async {
    await pumpApp(tester);
    for (final page in [AppView.plot, AppView.schematic]) {
      await openView(tester, page);
      await openView(tester, AppView.project);
      await tester.pumpAndSettle();
      // No click into the page: Ctrl+Enter calculates, Ctrl+N asks for the topology.
      final before = state(tester).calculation;
      // (No pumpAndSettle: the results show a progress indicator while Rust evaluates.)
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(state(tester).calculation, before + 1, reason: page.name);
      for (var i = 0; i < 100; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
        if (find.byType(CircularProgressIndicator).evaluate().isEmpty) break;
      }
      await shortcut(tester, LogicalKeyboardKey.keyN);
      expect(find.byKey(const Key('dialog.new.buck')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('dialog.new.buck')), findsNothing);
    }
  });

  testWidgets('new → edit → save → reopen gives the same project', (
    tester,
  ) async {
    await pumpApp(tester);

    await shortcut(tester, LogicalKeyboardKey.keyN);
    await tester.ensureVisible(find.byKey(const Key('dialog.new.b6')));
    await tester.tap(find.byKey(const Key('dialog.new.b6')));
    await tester.pumpAndSettle();
    expect(state(tester).project.study.topology, Topology.b6);
    expect(find.byKey(const Key('part.diode_c_lower')), findsOneWidget);

    await enter(tester, 'name', 'Mein B6');
    await enter(tester, 'b6.fSw', '8k');
    await enter(tester, 'b6.cosPhi', '0,85');
    await enter(tester, 'thermal.tAmbient', '55');
    await enter(tester, 'thermal.rSinkAmbient', '120m');
    expect(title(tester), startsWith('• Mein B6'));

    fs.savePaths.add('/p/mein');
    await shortcut(tester, LogicalKeyboardKey.keyS, shift: true);
    expect(fs.suggestedNames, ['Mein B6.jouleon']);
    expect(fs.files.keys, ['/p/mein.jouleon']);
    expect(title(tester), 'Mein B6 — mein.jouleon');
    expect(recent.paths, ['/p/mein.jouleon']);
    final saved = fs.files['/p/mein.jouleon']!;

    // Start over without saving the next edit, then reopen the file.
    await enter(tester, 'b6.fSw', '1k');
    await shortcut(tester, LogicalKeyboardKey.keyN);
    expect(find.byKey(const Key('dialog.unsaved')), findsOneWidget);
    await tester.tap(find.byKey(const Key('dialog.unsaved.discard')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('dialog.new.buck')));
    await tester.tap(find.byKey(const Key('dialog.new.buck')));
    await tester.pumpAndSettle();
    expect(state(tester).project.study.topology, Topology.buck);

    fs.openPaths.add('/p/mein.jouleon');
    await shortcut(tester, LogicalKeyboardKey.keyO);
    final p = state(tester).project;
    expect(projectToJson(project: p), saved);
    expect(p.name, 'Mein B6');
    expect(p.study.b6!.fSw, 8e3);
    expect(p.study.b6!.cosPhi, 0.85);
    expect(p.thermal.tAmbient, 55);
    expect(p.thermal.rSinkAmbient, 0.12);
    expect(title(tester), 'Mein B6 — mein.jouleon');
    // The form shows the loaded values.
    expect(find.widgetWithText(TextField, '8k'), findsOneWidget);
    expect(find.widgetWithText(TextField, '120m'), findsOneWidget);

    // Ctrl+S now saves in place without a dialog.
    await enter(tester, 'b6.m', '0.8');
    await shortcut(tester, LogicalKeyboardKey.keyS);
    expect(fs.suggestedNames, hasLength(1));
    expect(
      projectFromJson(json: fs.files['/p/mein.jouleon']!).study.b6!.m,
      0.8,
    );
    expect(title(tester), isNot(startsWith('•')));
  });

  testWidgets('mode selector and solver options are stored in the v6 file', (
    tester,
  ) async {
    await pumpApp(tester);
    expect(state(tester).simulation.mode, SimulationModeDto.analytic);
    // The output capacitor belongs to every mode (voltage ripple, ESR loss).
    expect(find.byKey(const Key('project.sim.cOut')), findsOneWidget);

    Future<void> mode(String name) async {
      final f = find.byKey(Key('sim.mode.$name'));
      await tester.ensureVisible(f);
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await mode('shooting');
    expect(state(tester).simulation.mode, SimulationModeDto.shooting);
    expect(title(tester), startsWith('•'));
    await enter(tester, 'sim.cOut', '100µ');
    // Advanced section: solver options, empty = default.
    final adv = find.byKey(const Key('sim.advanced'));
    await tester.ensureVisible(adv);
    await tester.tap(adv);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('project.sim.tStop')), findsNothing);
    await enter(tester, 'sim.hMax', '20n');
    await enter(tester, 'sim.hMax', '');
    expect(state(tester).simulation.hMax, isNull);
    await enter(tester, 'sim.relTol', '1e-5');
    // Switching mode adds its own options; max periods must be an integer.
    await mode('switching');
    // parseSi reads `100µ` as the decimal 100e-6, exactly 1e-4.
    expect(state(tester).simulation.cOut, 1e-4, reason: 'kept across modes');
    await tester.ensureVisible(adv);
    await tester.tap(adv);
    await tester.pumpAndSettle();
    await enter(tester, 'sim.maxPeriods', '2.5');
    expect(find.text('Ganzzahl ≥ 1'), findsOneWidget);
    expect(calculateEnabled(tester), isFalse);
    await enter(tester, 'sim.maxPeriods', '2k');
    expect(calculateEnabled(tester), isTrue);
    await mode('shooting');

    fs.savePaths.add('/p/mode.jouleon');
    await shortcut(tester, LogicalKeyboardKey.keyS);
    final json = fs.files['/p/mode.jouleon']!;
    expect(json, contains('"mode": "shooting"'));
    expect(json, contains('"format_version": 21'));
    final f = projectFileFromJson(json: json);
    expect(f.simulation.mode, SimulationModeDto.shooting);
    expect(f.simulation.cOut, closeTo(1e-4, 1e-18));
    expect(f.simulation.relTol, 1e-5);
    expect(f.simulation.hMax, isNull);
    expect(f.simulation.maxPeriods, BigInt.from(2000));

    // Reopening restores the mode; Calculate hands the file with its mode to the results.
    await shortcut(tester, LogicalKeyboardKey.keyN);
    await tester.ensureVisible(find.byKey(const Key('dialog.new.buck')));
    await tester.tap(find.byKey(const Key('dialog.new.buck')));
    await tester.pumpAndSettle();
    expect(state(tester).simulation.mode, SimulationModeDto.analytic);
    fs.openPaths.add('/p/mode.jouleon');
    await shortcut(tester, LogicalKeyboardKey.keyO);
    expect(state(tester).simulation, f.simulation);
    expect(title(tester), isNot(startsWith('•')));
    expect(find.widgetWithText(TextField, '100µ'), findsOneWidget);
    // (No pumpAndSettle: the run's progress bar animates until Rust is done.)
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(
      state(tester).calculated!.simulation.mode,
      SimulationModeDto.shooting,
    );
    expect(find.byKey(const Key('run.cancel')), findsOneWidget);
    await tester.tap(find.byKey(const Key('run.cancel')));
    await tester.pump();
    expect(find.byKey(const Key('run.cancelled')), findsOneWidget);
  });

  testWidgets('an empty C_out blocks Calculate in modes 2 and 3 only', (
    tester,
  ) async {
    await pumpApp(tester);
    Future<void> mode(String name) async {
      final f = find.byKey(Key('sim.mode.$name'));
      await tester.ensureVisible(f);
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    String? cOutError() => tester
        .widget<TextField>(find.byKey(const Key('project.sim.cOut')))
        .decoration!
        .errorText;

    expect(calculateEnabled(tester), isTrue);
    await mode('switching');
    expect(state(tester).simulation.cOut, isNull);
    expect(cOutError(), 'Pflichtfeld für „Schaltzyklus“ und „Eingeschwungen“');
    expect(calculateEnabled(tester), isFalse);
    expect(find.byKey(const Key('project.missingInputs')), findsOneWidget);
    // Ctrl+Enter does not start a run either.
    await shortcut(tester, LogicalKeyboardKey.enter);
    expect(state(tester).calculated, isNull);

    await enter(tester, 'sim.cOut', '100µ');
    expect(cOutError(), isNull);
    expect(calculateEnabled(tester), isTrue);
    expect(find.byKey(const Key('project.missingInputs')), findsNothing);
    // Emptied again: blocked again.
    await enter(tester, 'sim.cOut', '');
    expect(cOutError(), 'Pflichtfeld für „Schaltzyklus“ und „Eingeschwungen“');
    expect(calculateEnabled(tester), isFalse);

    // Analytic mode needs no C_out.
    await mode('analytic');
    expect(calculateEnabled(tester), isTrue);
    await mode('shooting');
    expect(calculateEnabled(tester), isFalse);

    // Another project clears it.
    await shortcut(tester, LogicalKeyboardKey.keyN);
    final buck = find.byKey(const Key('dialog.new.buck'));
    if (buck.evaluate().isEmpty) {
      // The unsaved prompt first.
      await tester.tap(find.byKey(const Key('dialog.unsaved.discard')));
      await tester.pumpAndSettle();
    }
    await tester.ensureVisible(find.byKey(const Key('dialog.new.buck')));
    await tester.tap(find.byKey(const Key('dialog.new.buck')));
    await tester.pumpAndSettle();
    expect(state(tester).simulation.mode, SimulationModeDto.analytic);
    expect(calculateEnabled(tester), isTrue);
  });

  testWidgets('invalid input shows the error and disables Calculate', (
    tester,
  ) async {
    await pumpApp(tester);

    // Not a number: caught while parsing, Rust is not involved.
    await enter(tester, 'buck.iOut', 'zwanzig');
    expect(find.text('Keine Zahl'), findsOneWidget);
    expect(calculateEnabled(tester), isFalse);
    await enter(tester, 'buck.iOut', '25');
    expect(calculateEnabled(tester), isTrue);

    // Parsable but not finite: outside the field's range (> 0, finite), marked at the field
    // like a text that is no number; the project keeps its last valid value.
    await enter(tester, 'buck.fSw', '1e999');
    expect(find.text('Außerhalb des gültigen Bereichs: > 0'), findsOneWidget);
    expect(calculateEnabled(tester), isFalse);
    expect(state(tester).project.study.buck!.fSw, 200e3);
    await enter(tester, 'buck.fSw', '200k');
    expect(calculateEnabled(tester), isTrue);

    // A value the field cannot catch (here set from outside the form, as an open file or the
    // assistant could): rejected by projectValidate, its text is shown in German.
    final p = state(tester).project;
    final b = p.study.buck!;
    appContainer(tester)
        .read(projectProvider.notifier)
        .update(
          p.copyWith(
            study: StudyDto(
              topology: Topology.buck,
              buck: b.copyWith(fSw: double.infinity),
              schematic: p.study.schematic,
            ),
          ),
        );
    await tester.pumpAndSettle();
    final msg = find.byKey(const Key('project.validation'));
    expect(msg, findsOneWidget);
    final text = tester.widget<Text>(msg).data!;
    expect(
      text,
      'Ungültige Eingabe: study.operating_point.f_sw = inf ist keine '
      'endliche Zahl.',
    );
    expect(
      () => projectValidate(project: state(tester).project),
      throwsA(contains('f_sw = inf is not a finite number')),
    );
    expect(calculateEnabled(tester), isFalse);

    appContainer(tester).read(projectProvider.notifier).update(p);
    await tester.pumpAndSettle();
    expect(msg, findsNothing);
    expect(calculateEnabled(tester), isTrue);
  });

  testWidgets('shared heat sink needs R_th,sa before it validates', (
    tester,
  ) async {
    await pumpApp(tester);
    expect(state(tester).project.thermal.kind, ThermalKind.perDevice);
    await tester.tap(find.text('Gemeinsamer Kühlkörper'));
    await tester.pumpAndSettle();
    expect(state(tester).project.thermal.kind, ThermalKind.sharedHeatsink);
    expect(find.byKey(const Key('project.thermal.rSinkAmbient')), findsOne);
    expect(find.byKey(const Key('project.validation')), findsOneWidget);
    expect(calculateEnabled(tester), isFalse);

    await enter(tester, 'thermal.rSinkAmbient', '0.5');
    expect(find.byKey(const Key('project.validation')), findsNothing);
    expect(state(tester).project.thermal.rSinkAmbient, 0.5);
    expect(find.textContaining('R_th,cs'), findsWidgets);
  });

  testWidgets('cancel in the unsaved prompt keeps the edits', (tester) async {
    await pumpApp(tester);
    await enter(tester, 'buck.vIn', '60');
    await shortcut(tester, LogicalKeyboardKey.keyO);
    await tester.tap(find.byKey(const Key('dialog.unsaved.cancel')));
    await tester.pumpAndSettle();
    expect(state(tester).project.study.buck!.vIn, 60);
    expect(state(tester).dirty, isTrue);

    // Undoing the edit by hand makes the project clean again (JSON comparison).
    await enter(tester, 'buck.vIn', '48');
    expect(state(tester).dirty, isFalse);
  });

  testWidgets('part pickers offer only parts of the placement kind', (
    tester,
  ) async {
    await pumpApp(tester);
    final library = listComponents();
    await tester.tap(find.byKey(const Key('part.high_side')));
    await tester.pumpAndSettle();
    for (final c in library) {
      expect(
        find.textContaining('${c.id} · '),
        c.kind == DeviceKind.mosfet ? findsWidgets : findsNothing,
        reason: c.id,
      );
    }
  });

  testWidgets('Calculate shows the results of the Rust evaluation', (
    tester,
  ) async {
    await pumpApp(tester);
    await tester.tap(find.byKey(const Key('project.calculate')));
    for (
      var i = 0;
      i < 50 && find.byKey(const Key('results.totalW')).evaluate().isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(find.byKey(const Key('results.totalW')), findsOneWidget);
  });

  testWidgets('B6 from one IGBT + one diode sets all 12 placements', (
    tester,
  ) async {
    await pumpApp(tester);
    await shortcut(tester, LogicalKeyboardKey.keyN);
    await tester.ensureVisible(find.byKey(const Key('dialog.new.b6')));
    await tester.tap(find.byKey(const Key('dialog.new.b6')));
    await tester.pumpAndSettle();
    final igbts = [
      for (final c in listComponents())
        if (c.kind == DeviceKind.igbt) c.id,
    ];
    final igbt = igbts.last, diode = igbts.first;

    await tester.tap(find.byKey(const Key('parts.b6Uniform')));
    await tester.pumpAndSettle();
    Future<void> choose(String key, String id) async {
      await tester.tap(find.byKey(Key(key)));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('$id · ').last);
      await tester.pumpAndSettle();
    }

    await choose('dialog.b6Uniform.igbt', igbt);
    await choose('dialog.b6Uniform.diode', diode);
    await tester.tap(find.byKey(const Key('dialog.b6Uniform.apply')));
    await tester.pumpAndSettle();

    final parts = state(tester).project.parts;
    expect(parts, hasLength(12));
    for (final p in parts) {
      expect(
        p.libraryId,
        p.kind == DeviceKind.igbt ? igbt : diode,
        reason: p.id,
      );
    }
    expect(state(tester).validationError, isNull);
    // Each placement stays editable on its own afterwards.
    await tester.ensureVisible(find.byKey(const Key('part.igbt_b_lower')));
    await tester.tap(find.byKey(const Key('part.igbt_b_lower')));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('$diode · ').last);
    await tester.pumpAndSettle();
    final edited = state(tester).project.parts;
    expect(edited.firstWhere((p) => p.id == 'igbt_b_lower').libraryId, diode);
    expect(edited.firstWhere((p) => p.id == 'igbt_a_lower').libraryId, igbt);
  });

  testWidgets('L as input of the buck study; the ripple is a Rust result', (
    tester,
  ) async {
    await pumpApp(tester);
    final b = state(tester).project.study.buck!;
    expect((b.vIn, b.vOut, b.fSw), (48.0, 12.0, 200e3));
    final mode = find.byKey(const Key('buck.rippleMode'));
    await tester.ensureVisible(mode);
    await tester.tap(find.text('L vorgeben'));
    await tester.pumpAndSettle();
    // Empty L: Calculate waits for the input.
    expect(calculateEnabled(tester), isFalse);
    await enter(tester, 'buck.l', '11.25µ');
    expect(state(tester).project.study.buck!.l, closeTo(11.25e-6, 1e-12));
    expect(calculateEnabled(tester), isTrue);
    // ΔI = (V_in − V_out)·D/(L·f_sw) = 36 V · 0.25 / (11.25 µH · 200 kHz) = 4 A
    // (examples/projects/README.md).
    expect(
      tester.widget<Text>(find.byKey(const Key('buck.rippleFromL'))).data,
      'ΔI_L aus L (Rechenkern): 4 A',
    );
    // Back to ΔI_L: L is removed again.
    await tester.ensureVisible(mode);
    await tester.pumpAndSettle();
    await tester.tap(find.text('ΔI_L vorgeben'));
    await tester.pumpAndSettle();
    expect(state(tester).project.study.buck!.l, isNull);
  });

  testWidgets('Ctrl+Z undoes form edits, typing in one field is one step', (
    tester,
  ) async {
    await pumpApp(tester);
    final vIn0 = state(tester).project.study.buck!.vIn;
    final fSw0 = state(tester).project.study.buck!.fSw;
    // Two changes of the same field while it has the focus: one undo step.
    await enter(tester, 'buck.vIn', '5');
    await enter(tester, 'buck.vIn', '50');
    await enter(tester, 'buck.fSw', '300k');
    expect(state(tester).project.study.buck!.vIn, 50);
    expect(state(tester).project.study.buck!.fSw, 300e3);
    expect(state(tester).canUndo, isTrue);

    await shortcut(tester, LogicalKeyboardKey.keyZ);
    expect(state(tester).project.study.buck!.fSw, fSw0);
    expect(state(tester).project.study.buck!.vIn, 50);
    await shortcut(tester, LogicalKeyboardKey.keyZ);
    expect(state(tester).project.study.buck!.vIn, vIn0);
    expect(state(tester).canUndo, isFalse);
    expect(state(tester).dirty, isFalse);
    // The field shows the restored value.
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('project.buck.vIn')))
          .controller!
          .text,
      isNot('50'),
    );

    // Redo with Ctrl+Shift+Z and Ctrl+Y.
    await shortcut(tester, LogicalKeyboardKey.keyZ, shift: true);
    expect(state(tester).project.study.buck!.vIn, 50);
    await shortcut(tester, LogicalKeyboardKey.keyY);
    expect(state(tester).project.study.buck!.fSw, 300e3);
    expect(state(tester).canRedo, isFalse);

    // File › Undo does the same.
    await tester.tap(find.byKey(const Key('menu.file')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('menu.undo')));
    await tester.pumpAndSettle();
    expect(state(tester).project.study.buck!.fSw, fSw0);
  });

  testWidgets('shortcuts still work after a click on an empty area', (
    tester,
  ) async {
    await pumpApp(tester);
    final vIn0 = state(tester).project.study.buck!.vIn;
    await enter(tester, 'buck.vIn', '50');
    // On desktop a click outside the text field drops the field's focus and
    // leaves it on the enclosing scope (simulated by unfocus()); the click
    // (here on the title) must give it back to the workspace so Ctrl+Z works.
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.tap(find.byKey(const Key('project.title')));
    await tester.pumpAndSettle();
    await shortcut(tester, LogicalKeyboardKey.keyZ);
    expect(state(tester).project.study.buck!.vIn, vIn0);
  });

  testWidgets('opening another project clears the undo history', (
    tester,
  ) async {
    await pumpApp(tester);
    await enter(tester, 'buck.vIn', '50');
    expect(state(tester).canUndo, isTrue);
    await shortcut(tester, LogicalKeyboardKey.keyN);
    await tester.tap(find.byKey(const Key('dialog.unsaved.discard')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('dialog.new.b6')));
    await tester.tap(find.byKey(const Key('dialog.new.b6')));
    await tester.pumpAndSettle();
    expect(state(tester).canUndo, isFalse);
  });

  testWidgets(
    'the new-project dialog shows template tiles and can be cancelled',
    (tester) async {
      await pumpApp(tester);
      await shortcut(tester, LogicalKeyboardKey.keyN);
      expect(find.byKey(const Key('dialog.new')), findsOneWidget);
      // Each template tile has a picture and a short description.
      expect(find.byKey(const Key('dialog.new.preview.buck')), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const Key('dialog.new.desc.buck'))).data,
        contains('Tiefsetzsteller'),
      );
      expect(
        tester.getSize(find.byKey(const Key('dialog.new.preview.buck'))).width,
        greaterThan(200),
      );
      await tester.tap(find.byKey(const Key('dialog.new.cancel')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('dialog.new')), findsNothing);
      expect(state(tester).project.study.topology, Topology.buck);
    },
  );
}

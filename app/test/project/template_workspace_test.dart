// V23-APP-05: the new-project dialog lists all ten templates by group with a schematic
// preview, and the generic study form and part pickers follow the Rust template registry.
// Real Rust library, see test/support/rust_library.dart.
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/app.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/project/project_edit.dart';
import 'package:jouleon/src/features/project/template_registry.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:material_ui/material_ui.dart';

import '../support/rust_library.dart';

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  Future<ProviderContainer> pumpApp(
    WidgetTester tester, {
    String language = 'de',
  }) async {
    tester.platformDispatcher.localesTestValue = [Locale(language)];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const ProviderScope(child: JouleonApp()));
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(tester.element(find.byType(HomeShell)));
  }

  Future<void> openNewDialog(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('dialog.new')), findsOneWidget);
  }

  Future<void> scrollTo(WidgetTester tester, Finder f) async {
    await tester.scrollUntilVisible(
      f,
      200,
      scrollable: find
          .descendant(
            of: find.byKey(const Key('dialog.new')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
  }

  for (final (language, groups) in [
    ('de', ['Nicht isoliert', 'Isoliert', 'Resonant', 'Wechselrichter']),
    ('en', ['Non-isolated', 'Isolated', 'Resonant', 'Inverter']),
  ]) {
    testWidgets('the new-project dialog lists every template ($language)', (
      tester,
    ) async {
      await pumpApp(tester, language: language);
      await openNewDialog(tester);
      for (final info in templateRegistryEntries) {
        final entry = find.byKey(Key('dialog.new.${info.topology.name}'));
        await scrollTo(tester, entry);
        expect(entry, findsOneWidget, reason: info.key);
        final option = tester.widget<SimpleDialogOption>(entry);
        // The registry decides which templates can be calculated.
        expect(option.onPressed != null, info.implemented, reason: info.key);
        expect(
          find.descendant(
            of: entry,
            matching: find.text(templateText(info.labelKey)),
          ),
          info.implemented ? findsOneWidget : findsNothing,
          reason: info.key,
        );
      }
      for (final group in TemplateGroupDto.values) {
        final heading = find.byKey(Key('dialog.new.group.${group.name}'));
        await scrollTo(tester, heading);
        expect(heading, findsOneWidget, reason: group.name);
      }
      final texts = [
        for (final g in TemplateGroupDto.values)
          tester
              .widget<Text>(find.byKey(Key('dialog.new.group.${g.name}')))
              .data,
      ];
      expect(texts, groups);
    });
  }

  testWidgets('every template with a layout has a schematic preview', (
    tester,
  ) async {
    await pumpApp(tester);
    await openNewDialog(tester);
    // Push-pull and the resonant converters have no stored schematic yet (no preview picture
    // but the dialog entry stays).
    for (final t in [
      Topology.buck,
      Topology.halfBridge,
      Topology.b6,
      Topology.boost,
      Topology.dab,
      Topology.fullBridge,
      Topology.flyback,
    ]) {
      final preview = find.byKey(Key('dialog.new.preview.${t.name}'));
      await scrollTo(tester, preview);
      expect(preview, findsOneWidget, reason: t.name);
    }
    for (final t in [Topology.pushPull, Topology.cllc]) {
      expect(
        find.byKey(Key('dialog.new.preview.${t.name}')),
        findsNothing,
        reason: t.name,
      );
    }
  });

  testWidgets('a template of the dialog opens with its form and part pickers', (
    tester,
  ) async {
    final c = await pumpApp(tester);
    await openNewDialog(tester);
    final entry = find.byKey(const Key('dialog.new.dab'));
    await scrollTo(tester, entry);
    await tester.tap(entry);
    await tester.pumpAndSettle();
    final p = c.read(projectProvider).project;
    expect(p.study.topology, Topology.dab);
    final info = templateInfoOf(Topology.dab)!;
    // One input per registry parameter, one part picker per placement.
    for (final param in info.parameters) {
      final field = find.byKey(Key('project.${info.key}.${param.key}'));
      await tester.ensureVisible(field);
      expect(field, findsOneWidget, reason: param.key);
    }
    for (final role in info.roles) {
      for (final id in p.study.template!.partsOf(role.key)) {
        final picker = find.byKey(Key('part.$id'));
        await tester.ensureVisible(picker);
        expect(picker, findsOneWidget, reason: id);
      }
    }
    expect(find.textContaining('Phasenverschiebung'), findsOneWidget);
    expect(find.textContaining('Primärbrücke · Zweig A oben'), findsOneWidget);
  });

  testWidgets('the form is English in English', (tester) async {
    final c = await pumpApp(tester, language: 'en');
    c.read(projectProvider.notifier).newProject(Topology.dab);
    await tester.pumpAndSettle();
    expect(find.textContaining('Phase shift'), findsOneWidget);
    expect(find.textContaining('Primary bridge · Leg A upper'), findsOneWidget);
    expect(find.textContaining('Phasenverschiebung'), findsNothing);
  });

  testWidgets('editing an input changes the study and marks it unsaved', (
    tester,
  ) async {
    final c = await pumpApp(tester);
    c.read(projectProvider.notifier).newProject(Topology.dab);
    await tester.pumpAndSettle();
    final field = find.byKey(const Key('project.dab.f_sw'));
    await tester.ensureVisible(field);
    await tester.enterText(field, '150k');
    await tester.pumpAndSettle();
    final t = c.read(projectProvider).project.study.template!;
    expect(t.valueOf('f_sw'), 150e3);
    expect(c.read(projectProvider).dirty, isTrue);
    // The same project calculates in Rust.
    final r = (await tester.runAsync(
      () => projectEvaluate(project: c.read(projectProvider).project),
    ))!;
    expect(r.totalW, greaterThan(0));
  });

  testWidgets('CLLC offers the power direction as a choice', (tester) async {
    final c = await pumpApp(tester);
    c.read(projectProvider.notifier).newProject(Topology.cllc);
    await tester.pumpAndSettle();
    final choice = find.byKey(const Key('project.cllc.direction'));
    await tester.ensureVisible(choice);
    expect(choice, findsOneWidget);
    expect(
      c.read(projectProvider).project.study.template!.choiceOf('direction') ??
          'forward',
      'forward',
    );
    final reverse = find.byKey(const Key('project.cllc.direction.reverse'));
    expect(find.textContaining('Rückwärts'), findsOneWidget);
    await tester.tap(reverse);
    await tester.pumpAndSettle();
    expect(
      c.read(projectProvider).project.study.template!.choiceOf('direction'),
      'reverse',
    );
    // Back to the default: the file does not carry it.
    await tester.tap(find.byKey(const Key('project.cllc.direction.forward')));
    await tester.pumpAndSettle();
    expect(
      c.read(projectProvider).project.study.template!.choiceOf('direction'),
      isIn([null, 'forward']),
    );
  });

  testWidgets('the boost rectifier is a MOSFET or a diode', (tester) async {
    final c = await pumpApp(tester);
    final ctl = c.read(projectProvider.notifier);
    ctl.newProject(Topology.boost);
    await tester.pumpAndSettle();
    final kind = find.byKey(const Key('part.high_side.kind'));
    await tester.ensureVisible(kind);
    expect(kind, findsOneWidget);
    // The low side has one kind only: no switch.
    expect(find.byKey(const Key('part.low_side.kind')), findsNothing);
    final before = c.read(projectProvider).project;
    expect(
      before.parts.firstWhere((x) => x.id == 'high_side').kind,
      DeviceKind.mosfet,
    );
    // Choose the diode segment.
    await tester.tap(
      find.descendant(of: kind, matching: find.text('Diode')).first,
    );
    await tester.pumpAndSettle();
    final after = c.read(projectProvider).project;
    expect(
      after.parts.firstWhere((x) => x.id == 'high_side').kind,
      DeviceKind.diode,
    );
    expect(c.read(projectProvider).validationError, isNull);
    final r = (await tester.runAsync(() => projectEvaluate(project: after)))!;
    expect(r.totalW, greaterThan(0));
    expect(r.devices.map((d) => d.role), contains('high_side'));
  });

  testWidgets('a template that is not calculated yet says so', (tester) async {
    final c = await pumpApp(tester);
    c.read(projectProvider.notifier).newProject(Topology.bidirectionalCll);
    await tester.pumpAndSettle();
    final info = templateInfoOf(Topology.bidirectionalCll)!;
    expect(info.implemented, isFalse);
    final button = find.byKey(const Key('project.calculate'));
    await tester.ensureVisible(button);
    await tester.tap(button);
    for (
      var i = 0;
      i < 50 && find.textContaining(info.task!).evaluate().isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    // The error of the library names the open task.
    expect(find.textContaining(info.task!), findsWidgets);
  });
}

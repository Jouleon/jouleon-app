// V23-APP-05: the new-project dialog lists all ten templates by group with a schematic
// preview, and the generic study form and part pickers follow the Rust template registry.
// Real Rust library, see test/support/rust_library.dart.
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/app.dart';
import 'package:jouleon/src/features/project/new_project_templates.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/project/project_edit.dart';
import 'package:jouleon/src/features/project/template_registry.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/shell/app_view.dart';
import 'package:material_ui/material_ui.dart';

import '../support/l10n.dart';
import '../support/layout.dart';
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
    await tester.pumpWidget(ProviderScope(child: const JouleonApp()));
    await tester.pumpAndSettle();
    await openView(tester, AppView.project);
    return appContainer(tester);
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
        final option = tester.widget<InkWell>(entry);
        // The registry decides which templates can be calculated.
        expect(option.onTap != null, info.implemented, reason: info.key);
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
    // Every template has a layout, hence a preview picture (the case without one is covered
    // with a made-up entry below).
    for (final info in templateRegistryEntries) {
      final preview = find.byKey(
        Key('dialog.new.preview.${info.topology.name}'),
      );
      await scrollTo(tester, preview);
      expect(preview, findsOneWidget, reason: info.key);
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
    // The part picker and the thermal setup name the placement alike.
    final first = p.study.template!.partsOf(info.roles.first.key).first;
    expect(
      find.descendant(
        of: find.byKey(Key('part.$first')),
        matching: find.textContaining('Primärbrücke · Zweig A oben'),
      ),
      findsOneWidget,
    );
    final thermal = find.byKey(const Key('project.thermal.rTh.0'));
    await tester.ensureVisible(thermal);
    expect(
      tester.widget<TextField>(thermal).decoration!.labelText,
      'Primärbrücke · Zweig A oben: R_th,ca',
    );
  });

  testWidgets('the form is English in English', (tester) async {
    final c = await pumpApp(tester, language: 'en');
    c.read(projectProvider.notifier).newProject(Topology.dab);
    await tester.pumpAndSettle();
    expect(find.textContaining('Phase shift'), findsOneWidget);
    // Part picker and thermal setup.
    expect(
      find.textContaining('Primary bridge · Leg A upper'),
      findsNWidgets(2),
    );
    expect(find.text('Primary bridge · Leg A upper: R_th,ca'), findsOneWidget);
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

  testWidgets('every template is calculated and the app can calculate it', (
    tester,
  ) async {
    final c = await pumpApp(tester);
    for (final info in templateRegistryEntries) {
      expect(info.implemented, isTrue, reason: info.key);
      expect(info.task, isNull, reason: info.key);
      expect(topologyAvailable(info.topology), isTrue, reason: info.key);
      c.read(projectProvider.notifier).newProject(info.topology);
      final r = (await tester.runAsync(
        () => projectEvaluate(project: c.read(projectProvider).project),
      ))!;
      expect(r.totalW, greaterThan(0), reason: info.key);
    }
  });

  // No template is unimplemented any more, so the dialog's handling of one that is (not
  // selectable, "not available" text, no preview) is checked with a made-up registry entry.
  testWidgets(
    'a template that is not calculated or has no layout is disabled',
    (tester) async {
      final real = templateInfoOf(Topology.cllc)!;
      final fake = TemplateInfoDto(
        topology: real.topology,
        key: real.key,
        group: real.group,
        labelKey: real.labelKey,
        groupLabelKey: real.groupLabelKey,
        defaultName: real.defaultName,
        implemented: false,
        task: 'V23-FAKE-01',
        modes: real.modes,
        parameters: real.parameters,
        roles: real.roles,
      );
      late BuildContext ctx;
      await tester.pumpWidget(
        ProviderScope(
          child: l10nApp(
            home: Scaffold(
              body: Builder(
                builder: (c) {
                  ctx = c;
                  return ListView(
                    children: newProjectTemplateOptions(
                      c,
                      entries: [fake],
                      previewOf: (_) => null,
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final entry = find.byKey(const Key('dialog.new.cllc'));
      expect(entry, findsOneWidget);
      expect(tester.widget<InkWell>(entry).onTap, isNull);
      expect(
        find.descendant(
          of: entry,
          matching: find.text(
            ctx.l10n.projectNewNotAvailable(templateText(fake.labelKey)),
          ),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('dialog.new.preview.cllc')), findsNothing);
    },
  );

  testWidgets('the power direction of the resonant templates calculates', (
    tester,
  ) async {
    final c = await pumpApp(tester);
    for (final t in [Topology.cllc, Topology.bidirectionalCll]) {
      c.read(projectProvider.notifier).newProject(t);
      final p = c.read(projectProvider).project;
      ProjectDto with_(TemplateStudyDto tpl) => p.copyWith(
        study: StudyDto(
          topology: t,
          template: tpl,
          schematic: p.study.schematic,
        ),
      );
      Future<LossBalance> run(ProjectDto x) async =>
          (await tester.runAsync(() => projectEvaluate(project: x)))!;
      final tpl = p.study.template!;
      final byDefault = await run(with_(tpl));
      final forward = await run(with_(tpl.withChoice('direction', 'forward')));
      expect(forward.totalW, byDefault.totalW, reason: '$t');
      expect(forward.totalW, greaterThan(0), reason: '$t');
      // The reverse gain is V_1/(n·V_2) (core). The defaults have no first-harmonic operating
      // point that way round (CLLC: M = 1.053, CLL: M = 1 at the end of the gain range; Rust
      // says so as an error), so the reverse run lowers the gain: CLLC with the two voltages
      // exchanged, CLL with V_1 = 400 V (M = 0.889).
      var reverseTpl = tpl.withChoice('direction', 'reverse');
      final error = await tester.runAsync<Object?>(() async {
        try {
          await projectEvaluate(project: with_(reverseTpl));
          return null;
        } catch (e) {
          return e;
        }
      });
      expect(error, isNotNull, reason: '$t: no operating point at the default');
      reverseTpl = t == Topology.cllc
          ? reverseTpl
                .withValue('v_in', tpl.valueOf('v_out'))
                .withValue('v_out', tpl.valueOf('v_in'))
          : reverseTpl.withValue('v_in', 400);
      final reverse = await run(with_(reverseTpl));
      expect(reverse.totalW, greaterThan(0), reason: '$t');
      expect(reverse.devices, isNotEmpty, reason: '$t');
      // The direction is an input of the calculation: it changes the loss of the CLL, whose
      // two sides differ (450 V and 36 V), and the losses by device role.
      if (t == Topology.bidirectionalCll) {
        expect(reverse.totalW, isNot(forward.totalW), reason: '$t');
      }
    }
  });
}

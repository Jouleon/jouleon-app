// V23-IO-01: the Schaltplan page shows the stored schematic of a template project read-only,
// and "Als eigene Schaltung weiterbearbeiten" makes an own-circuit project of it. Real Rust
// library (see test/support/rust_library.dart); the layout and the circuit conversion are
// Rust's, these tests only check what the app does with them.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/project/project_edit.dart';
import 'package:jouleon/src/features/project/template_registry.dart';
import 'package:jouleon/src/features/schematic/schematic_canvas.dart';
import 'package:jouleon/src/features/schematic/schematic_controller.dart';
import 'package:jouleon/src/features/schematic/schematic_model.dart';
import 'package:jouleon/src/features/schematic/schematic_page.dart';
import 'package:jouleon/src/features/schematic/schematic_project.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/rust/schematic.dart';
import 'package:material_ui/material_ui.dart';

import '../support/l10n.dart';
import '../support/rust_library.dart';

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  Future<ProviderContainer> pumpPage(
    WidgetTester tester, {
    Topology? topology,
  }) async {
    tester.view.physicalSize = const Size(1600, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // Several pages in one test: drop the previous container's widgets first.
    await tester.pumpWidget(const SizedBox());
    final container = ProviderContainer();
    addTearDown(container.dispose);
    if (topology != null) {
      container.read(projectProvider.notifier).newProject(topology);
    }
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: l10nApp(home: const SchematicPage()),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('template projects show their stored schematic read-only', (
    tester,
  ) async {
    for (final t in [
      Topology.buck,
      Topology.halfBridge,
      Topology.b6,
      Topology.boost,
      Topology.dab,
      Topology.fullBridge,
      Topology.flyback,
    ]) {
      final c = await pumpPage(tester, topology: t);
      final s = c.read(projectProvider).project.study.schematic;
      expect(s, isNotNull, reason: '$t');
      expect(find.byKey(const Key('schematic.template.hint')), findsOneWidget);
      // The hint names the template in German, not with Rust's English schematic title.
      expect(
        tester
            .widget<Text>(find.byKey(const Key('schematic.template.hint')))
            .data,
        allOf(contains('„${topologyLabel(t)}“'), isNot(contains(s!.title))),
        reason: '$t',
      );
      expect(find.byKey(const Key('schematic.template.edit')), findsOneWidget);
      final canvas = find.byType(SchematicCanvas);
      expect(canvas, findsOneWidget);
      expect(tester.widget<SchematicCanvas>(canvas).readOnly, isTrue);
      // The canvas shows the stored document (in the view's own scope), the editor's own
      // document is untouched.
      final inner = ProviderScope.containerOf(tester.element(canvas));
      expect(sameDoc(inner.read(schematicProvider).doc, s), isTrue);
      expect(c.read(schematicProvider).doc.symbols, isEmpty);
    }
  });

  testWidgets('the schematic follows an edit of the operating point', (
    tester,
  ) async {
    final c = await pumpPage(tester, topology: Topology.buck);
    final ctl = c.read(projectProvider.notifier);
    final p = c.read(projectProvider).project;
    final before = p.study.schematic!;
    ctl.update(
      p.copyWith(
        study: StudyDto(
          topology: Topology.buck,
          buck: p.study.buck!.copyWith(fSw: 100e3),
          schematic: before,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final after = c.read(projectProvider).project.study.schematic!;
    expect(sameDoc(after, before), isFalse);
    final canvas = find.byType(SchematicCanvas);
    final inner = ProviderScope.containerOf(tester.element(canvas));
    expect(sameDoc(inner.read(schematicProvider).doc, after), isTrue);
  });

  testWidgets(
    '"Als eigene Schaltung weiterbearbeiten" makes a circuit project',
    (tester) async {
      final c = await pumpPage(tester, topology: Topology.b6);
      final stored = c.read(projectProvider).project.study.schematic!;
      await tester.tap(find.byKey(const Key('schematic.template.edit')));
      await tester.pumpAndSettle();
      final st = c.read(projectProvider);
      expect(st.project.study.topology, Topology.circuit);
      expect(sameDoc(st.project.study.circuit!.schematic, stored), isTrue);
      expect(st.path, isNull);
      expect(st.dirty, isTrue);
      expect(st.validationError, isNull);
      // The editor shows it linked to the project and is editable.
      expect(c.read(schematicLinkedProvider), isTrue);
      expect(find.byKey(const Key('schematic.linked')), findsOneWidget);
      expect(find.byKey(const Key('schematic.template.hint')), findsNothing);
    },
  );

  testWidgets('the free editor stays reachable', (tester) async {
    final c = await pumpPage(tester, topology: Topology.buck);
    await tester.tap(find.byKey(const Key('schematic.template.freeEditor')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('schematic.templateBanner')), findsOneWidget);
    expect(find.byKey(const Key('schematic.template.hint')), findsNothing);
    expect(c.read(projectProvider).project.study.topology, Topology.buck);
    await tester.tap(find.byKey(const Key('schematic.template.back')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('schematic.template.hint')), findsOneWidget);
  });

  testWidgets('transformer templates show the transformer symbol', (
    tester,
  ) async {
    for (final (t, kind) in [
      (Topology.dab, SchematicSymbolKind.transformer),
      (Topology.fullBridge, SchematicSymbolKind.transformer),
      (Topology.flyback, SchematicSymbolKind.transformer),
      // Centre-tapped primary and secondary.
      (Topology.pushPull, SchematicSymbolKind.transformer4),
    ]) {
      final c = await pumpPage(tester, topology: t);
      final s = c.read(projectProvider).project.study.schematic!;
      final transformers = s.symbols.where((x) => x.kind == kind);
      expect(transformers, isNotEmpty, reason: '$t');
      // The painter draws it without a framework error and the page stays read-only.
      expect(tester.takeException(), isNull, reason: '$t');
      expect(find.byKey(const Key('schematic.template.hint')), findsOneWidget);
      // The Rust layout sets the winding data of every transformer.
      for (final x in transformers) {
        expect(x.params, isNotEmpty, reason: '$t ${x.name}');
      }
    }
  });

  testWidgets(
    'every template has a layout, a project without one shows the editor',
    (tester) async {
      for (final info in templateRegistryEntries) {
        final c = await pumpPage(tester, topology: info.topology);
        expect(
          c.read(projectProvider).project.study.schematic,
          isNotNull,
          reason: info.key,
        );
        expect(
          find.byKey(const Key('schematic.template.hint')),
          findsOneWidget,
          reason: info.key,
        );
      }
      // No template lacks a layout any more, so the case is made up: the layout of an operating
      // point the core rejects (V_1 < 0) is dropped by the controller, and the page then opens
      // the editor as usual.
      final c = await pumpPage(tester, topology: Topology.cllc);
      final p = c.read(projectProvider).project;
      c
          .read(projectProvider.notifier)
          .update(
            p.copyWith(
              study: StudyDto(
                topology: Topology.cllc,
                template: p.study.template!.withValue('v_in', -1),
                schematic: p.study.schematic,
              ),
            ),
          );
      await tester.pumpAndSettle();
      expect(c.read(projectProvider).project.study.schematic, isNull);
      expect(find.byKey(const Key('schematic.template.hint')), findsNothing);
      expect(find.byKey(const Key('schematic.templateBanner')), findsNothing);
    },
  );

  test('every bundled example carries a schematic, an old file gets one', () {
    final dir = Directory('assets/examples');
    final files = dir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.jouleon'))
        .toList();
    expect(files, isNotEmpty);
    for (final f in files) {
      final file = projectFileFromJson(json: f.readAsStringSync());
      final study = file.project.study;
      expect(
        study.schematic ?? study.circuit?.schematic,
        isNotNull,
        reason: f.path,
      );
    }
    // A file without the stored schematic (format 10) is given one when it is opened.
    final f = projectFileNew(topology: Topology.buck);
    final json = projectFileToJson(
      file: ProjectFileDto(
        project: f.project.copyWith(
          study: StudyDto(topology: Topology.buck, buck: f.project.study.buck),
        ),
        simulation: f.simulation,
      ),
    );
    expect(json.contains('"schematic"'), isFalse);
    final c = ProviderContainer();
    addTearDown(c.dispose);
    c.read(projectProvider.notifier).open(json, 'x.jouleon');
    expect(c.read(projectProvider).project.study.schematic, isNotNull);
  });
}

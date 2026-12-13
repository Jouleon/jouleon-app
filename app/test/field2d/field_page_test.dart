// Widget tests of the "Feld 2D" page with a fake field bridge (fixtures.dart) and the real
// Rust library for the open project (needs `cargo build -p jouleon-ffi`, see
// test/support/rust_library.dart): template inputs, the field image with legend and zoom,
// the R_ac(f) plots and "In Projekt übernehmen" into the buck inductor.
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/field2d/field_controller.dart';
import 'package:jouleon/src/features/field2d/field_page.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/widgets/field_map_view.dart';
import 'package:jouleon/src/widgets/log_frequency_plot.dart';
import 'package:material_ui/material_ui.dart';

import '../support/rust_library.dart';
import 'fixtures.dart';
import '../support/l10n.dart';

late ProviderContainer container;

Future<FakeFieldApi> pumpPage(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1600, 1800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final api = FakeFieldApi();
  container = ProviderContainer(
    overrides: [fieldApiProvider.overrideWithValue(api)],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: l10nApp(home: Scaffold(body: FieldPage())),
    ),
  );
  return api;
}

String text(WidgetTester tester, String key) =>
    tester.widget<Text>(find.byKey(Key(key))).data!;

Future<void> selectTemplate(WidgetTester tester, String name) async {
  await tester.tap(find.byKey(const Key('field.template')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(Key('field.template.$name')).last);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  testWidgets('inputs go to Rust in SI units; the map is drawn with legend', (
    tester,
  ) async {
    final api = await pumpPage(tester);
    expect(find.byKey(const Key('field.empty')), findsOneWidget);
    // Lengths are shown and typed in mm; the value goes to Rust in m.
    final radius = tester.widget<TextField>(
      find.byKey(const Key('field.radius')),
    );
    expect(radius.controller!.text, '0,5');
    expect(radius.decoration!.suffixText, 'mm');
    // Defaults of the round wire, edited with SI prefixes; lengths in mm.
    await tester.enterText(find.byKey(const Key('field.radius')), '0,8');
    await tester.enterText(find.byKey(const Key('field.frequency')), '50k');
    await tester.pump();
    await tester.tap(find.byKey(const Key('field.compute')));
    await tester.pumpAndSettle();

    final (t, f, q) = api.mapRequests.single;
    expect(t.kind, EddyTemplateKind.roundWire);
    expect(t.radius, closeTo(0.8e-3, 1e-15));
    expect(t.rReturn, 5e-3);
    expect(t.sigma, 5.8e7);
    expect(t.layers, isNull);
    expect(f, 50e3);
    expect(q, FieldQuantityDto.currentDensity);

    expect(find.byKey(const Key('field.image')), findsOneWidget);
    expect(text(tester, 'field.legend.unit'), '|J| in A/m²');
    // gridMap(4): 32 triangles, values 0 … 31.
    expect(text(tester, 'field.legend.tick.0'), '31 A/m²');
    expect(text(tester, 'field.legend.tick.4'), '0 A/m²');
    expect(
      text(tester, 'field.info'),
      contains('32 Dreiecke angezeigt (128 gerechnet)'),
    );
    // Flux lines from Rust are not preselected over the current density (they would hide
    // it) and can be switched on.
    FieldMapViewState view() =>
        tester.state<FieldMapViewState>(find.byKey(const Key('field.view')));
    expect(view().widget.isoLines, isEmpty);
    await tester.tap(find.byKey(const Key('field.isoLines')));
    await tester.pumpAndSettle();
    expect(view().widget.isoLines, hasLength(2));

    // An invalid input disables the calculation.
    await tester.enterText(find.byKey(const Key('field.radius')), 'abc');
    await tester.pump();
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('field.compute')))
          .onPressed,
      isNull,
    );
  });

  testWidgets('mouse wheel zooms around the pointer, double click resets', (
    tester,
  ) async {
    await pumpPage(tester);
    await tester.tap(find.byKey(const Key('field.compute')));
    await tester.pumpAndSettle();
    final view = find.byKey(const Key('field.view'));
    final state = tester.state<FieldMapViewState>(view);
    final image = find.byKey(const Key('field.image'));
    final c = tester.getCenter(image);
    final mouse = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(mouse.hover(c));
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, -200)));
    await tester.pump();
    expect(state.zoom, greaterThan(1.3));
    // The readout shows the value under the pointer.
    expect(find.byKey(const Key('field.readout')), findsOneWidget);
    await tester.drag(image, const Offset(40, 0));
    await tester.pump();
    expect(state.pan.dx, greaterThan(10));
    await tester.tap(image);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(image);
    await tester.pumpAndSettle();
    expect(state.zoom, 1);
    expect(state.pan, Offset.zero);
  });

  testWidgets('sweep over log f and "In Projekt übernehmen" as F_R table', (
    tester,
  ) async {
    final api = await pumpPage(tester);
    await tester.enterText(find.byKey(const Key('field.fMin')), '1k');
    await tester.enterText(find.byKey(const Key('field.fMax')), '1M');
    await tester.enterText(find.byKey(const Key('field.points')), '4');
    await tester.pump();
    await tester.tap(find.byKey(const Key('field.sweep')));
    await tester.pumpAndSettle();
    final freqs = api.sweepRequests.single.$2;
    expect(freqs, hasLength(4));
    expect(freqs.first, 1e3);
    expect(freqs.last, 1e6);
    expect(text(tester, 'field.rDc'), startsWith("R'_dc = 20 mΩ/m"));
    final fr = tester.widget<LogFrequencyPlot>(
      find.byKey(const Key('field.plot.fr')),
    );
    expect(fr.points.map((p) => p.f), freqs);
    expect(fr.points.last.y, 2.0);

    // The default project is a buck without inductor: applying adds the default inductor
    // with the sweep's F_R table.
    expect(
      container.read(projectProvider).project.study.buck!.inductor,
      isNull,
    );
    await tester.tap(find.byKey(const Key('field.apply.table')));
    await tester.pump();
    expect(
      find.text('F_R-Tabelle in die Drossel des Projekts übernommen.'),
      findsOne,
    );
    final ind = container.read(projectProvider).project.study.buck!.inductor!;
    final ac = ind.winding.acFactor;
    expect(ac.kind, AcFactorKind.table);
    expect(ac.frequencies, freqs);
    expect(ac.factors, [for (final f in freqs) 1 + f / 1e6]);
    expect(ind.core.material, 'example-ferrite');
    // It survives the round trip through the project file (Rust).
    final json = container.read(projectProvider.notifier).toJson();
    final back = projectFileFromJson(json: json).project.study.buck!.inductor!;
    expect(back.winding.acFactor.factors, ac.factors);
    expect(container.read(projectProvider).dirty, isTrue);
    // Only the foil winding offers the field-solver specification.
    expect(find.byKey(const Key('field.apply.fem2d')), findsNothing);
  });

  testWidgets('foil winding is applied as field-solver specification', (
    tester,
  ) async {
    final api = await pumpPage(tester);
    await selectTemplate(tester, 'foilWinding');
    await tester.enterText(find.byKey(const Key('field.layers')), '6');
    await tester.pump();
    await tester.tap(find.byKey(const Key('field.sweep')));
    await tester.pumpAndSettle();
    expect(api.sweepRequests.single.$1.layers, 6);
    expect(api.sweepRequests.single.$1.thickness, 0.1e-3);
    await tester.tap(find.byKey(const Key('field.apply.fem2d')));
    await tester.pump();
    final ac = container
        .read(projectProvider)
        .project
        .study
        .buck!
        .inductor!
        .winding
        .acFactor;
    expect(ac.kind, AcFactorKind.fem2D);
    expect(ac.fem2D!.model.layers, 6);
    expect(ac.fem2D!.model.gap, 20e-6);
    expect(ac.fem2D!.frequencies, api.sweepRequests.single.$2);
    // Valid for Rust.
    projectFileValidate(file: container.read(projectProvider).file);
  });

  testWidgets('apply is disabled for a project that is not a buck', (
    tester,
  ) async {
    await pumpPage(tester);
    container.read(projectProvider.notifier).newProject(Topology.halfBridge);
    await tester.tap(find.byKey(const Key('field.sweep')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('field.apply.table')))
          .onPressed,
      isNull,
    );
    expect(
      container.read(fieldProvider.notifier).apply(ApplyKind.table),
      isFalse,
    );
  });

  testWidgets(
    'coax and microstrip show C\' (and Z0); a late result is dropped',
    (tester) async {
      final api = await pumpPage(tester);
      await selectTemplate(tester, 'microstrip');
      await tester.tap(find.byKey(const Key('field.compute')));
      await tester.pumpAndSettle();
      expect(api.esRequests.single.width, 3e-3);
      expect(text(tester, 'field.cPerM'), '120 pF/m');
      expect(text(tester, 'field.z0'), '50 Ω');
      // Microstrip now has a field image (half model) with equipotentials.
      expect(find.byKey(const Key('field.image')), findsOneWidget);
      expect(find.byKey(const Key('field.halfModel')), findsOneWidget);
      expect(find.text('Äquipotentiallinien'), findsOneWidget);
      expect(find.byKey(const Key('field.sweep')), findsNothing);

      await selectTemplate(tester, 'coax');
      await tester.tap(find.byKey(const Key('field.compute')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('field.image')), findsOneWidget);

      // Cancel: the result of a running request is ignored when it comes.
      await selectTemplate(tester, 'roundWire');
      final pending = api.pendingMap = Completer<FieldMapDto>();
      await tester.tap(find.byKey(const Key('field.compute')));
      await tester.pump();
      expect(find.byKey(const Key('field.busy')), findsOneWidget);
      // Progress is polled from the control.
      await tester.pump(const Duration(milliseconds: 250));
      expect(
        tester.widget<Text>(find.byKey(const Key('field.progressText'))).data,
        '50 % · Iteration 7',
      );
      await tester.tap(find.byKey(const Key('field.cancel')));
      await tester.pump();
      // The Rust solve itself is asked to stop.
      expect(api.controls.last.cancelled, isTrue);
      pending.complete(gridMap(3));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('field.busy')), findsNothing);
      expect(find.byKey(const Key('field.image')), findsNothing);
    },
  );
}

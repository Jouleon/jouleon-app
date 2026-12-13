// Widget tests of the V12 tabs of the "Feld 2D" page with a fake field bridge
// (fixtures.dart): thermal (inputs in SI, source choice, results, cancel), transient (drive,
// limits per platform, waveform plot) and the geometry editor (add, edit, delete shapes,
// inline validation, save/load, solve) with the Gmsh import.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:jouleon/src/device_limits.dart';
import 'package:jouleon/src/features/field2d/field_controller.dart';
import 'package:jouleon/src/features/field2d/field_page.dart';
import 'package:jouleon/src/features/field2d/geometry_controller.dart';
import 'package:jouleon/src/features/field2d/geometry_files.dart';
import 'package:jouleon/src/features/field2d/geometry_model.dart';
import 'package:jouleon/src/features/field2d/geometry_tab.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/widgets/field_map_view.dart';
import 'package:material_ui/material_ui.dart';

import '../support/rust_library.dart';
import 'fixtures.dart';
import '../support/l10n.dart';

late ProviderContainer container;
late MemoryGeometryFiles files;

Future<FakeFieldApi> pumpTab(WidgetTester tester, String tab) async {
  tester.view.physicalSize = const Size(1600, 1800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final api = FakeFieldApi();
  files = MemoryGeometryFiles();
  container = ProviderContainer(
    overrides: [
      fieldApiProvider.overrideWithValue(api),
      geometryFileSystemProvider.overrideWithValue(files),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: l10nApp(home: Scaffold(body: FieldPage())),
    ),
  );
  await tester.tap(find.byKey(Key('field.tab.$tab')));
  await tester.pumpAndSettle();
  return api;
}

String text(WidgetTester tester, String key) =>
    tester.widget<Text>(find.byKey(Key(key))).data!;

Future<void> tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

Future<void> tapKey(WidgetTester tester, String key) =>
    tap(tester, find.byKey(Key(key)));

/// Opens dropdown [key] and picks the item showing [label].
Future<void> pick(WidgetTester tester, String key, String label) async {
  await tapKey(tester, key);
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

Future<void> enter(WidgetTester tester, String key, String value) async {
  final f = find.byKey(Key(key));
  await tester.ensureVisible(f);
  await tester.enterText(f, value);
  await tester.pump();
}

bool enabled(WidgetTester tester, String key) =>
    tester.widget<ButtonStyleButton>(find.byKey(Key(key))).onPressed != null;

/// Lets the debounced Rust check of the geometry editor run.
Future<void> settleCheck(WidgetTester tester) async {
  await tester.pump(geometryCheckDelay + const Duration(milliseconds: 50));
  await tester.pumpAndSettle();
}

Map<String, dynamic> lastModel(FakeFieldApi api) =>
    jsonDecode(api.checkRequests.last) as Map<String, dynamic>;

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  group('thermal tab', () {
    testWidgets('inputs go to Rust in SI units and results are shown', (
      tester,
    ) async {
      final api = await pumpTab(tester, 'thermal');
      expect(find.byKey(const Key('thermal.empty')), findsOneWidget);
      await pick(tester, 'thermal.template', 'Stromschiene auf Platte');
      await enter(tester, 'field.thermal.width', '12'); // mm
      await enter(tester, 'field.thermal.h', '25');
      await enter(tester, 'field.thermal.tAmb', '-5');
      await pick(tester, 'thermal.source', 'Aus Verlusten (Wirbelstrom)');
      await enter(tester, 'field.thermal.frequency', '50k');
      await tapKey(tester, 'thermal.compute');

      final (t, src, refinement) = api.thermalRequests.single;
      expect(t.kind, ThermalTemplateKind.busbarOnPlate);
      expect(t.width, closeTo(12e-3, 1e-15));
      expect(t.plateWidth, 30e-3);
      expect(t.tSinkC, 40);
      expect(t.rWire, isNull);
      expect(t.lambdaWire, isNull);
      expect((t.h, t.tAmbC), (25, -5));
      expect(src.kind, ThermalSourceKind.losses);
      expect(src.fHz, 50e3);
      expect(src.currentRms, 10);
      expect(src.sigma, 5.8e7);
      expect(src.alpha, isNull);
      expect(src.qWPerM3, isNull);
      expect(refinement, 1);

      expect(text(tester, 'thermal.tMax'), '81,3 °C');
      expect(text(tester, 'thermal.tMin'), '40,5 °C');
      expect(
        text(tester, 'thermal.boundary.0'),
        startsWith('Kühlkörper (T = 40,0 °C): 2'),
      );
      expect(
        text(tester, 'thermal.boundary.1'),
        startsWith('Konvektion (h = 10'),
      );
      expect(find.byKey(const Key('thermal.rPerM')), findsOneWidget);
      FieldMapViewState view() => tester.state<FieldMapViewState>(
        find.byKey(const Key('thermal.view')),
      );
      expect(view().widget.isoLines, hasLength(2));
      await tapKey(tester, 'thermal.isoLines');
      expect(view().widget.isoLines, isEmpty);

      // An invalid input shows an error and disables the calculation.
      await enter(tester, 'field.thermal.h', 'abc');
      expect(find.text('Keine Zahl'), findsOneWidget);
      expect(enabled(tester, 'thermal.compute'), isFalse);
    });

    testWidgets('the uniform source sends q; "Abbrechen" cancels in Rust', (
      tester,
    ) async {
      final api = await pumpTab(tester, 'thermal');
      api.pendingThermal = Completer();
      await enter(tester, 'field.thermal.q', '2M');
      await tester.ensureVisible(find.byKey(const Key('thermal.compute')));
      await tester.tap(find.byKey(const Key('thermal.compute')));
      await tester.pump();
      final (t, src, _) = api.thermalRequests.single;
      expect(t.kind, ThermalTemplateKind.insulatedRoundWire);
      expect((t.rWire, t.rInsulation), (1e-3, 1.5e-3));
      expect(t.width, isNull);
      expect(src.kind, ThermalSourceKind.uniform);
      expect(src.qWPerM3, 2e6);
      expect(src.currentRms, isNull);
      expect(find.byKey(const Key('field.busy')), findsOneWidget);
      await tester.tap(find.byKey(const Key('thermal.cancel')));
      await tester.pump();
      expect(api.controls.single.cancelled, isTrue);
      api.pendingThermal!.complete();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('thermal.empty')), findsOneWidget);
      expect(find.byKey(const Key('thermal.error')), findsNothing);
      expect(enabled(tester, 'thermal.compute'), isTrue);
    });
  });

  group('transient tab', () {
    testWidgets('voltage step on a phone uses the mobile limits', (
      tester,
    ) async {
      // flutter test runs as Android by default.
      final api = await pumpTab(tester, 'transient');
      expect(find.byKey(const Key('transient.mobileLimit')), findsOneWidget);
      await enter(tester, 'field.transient.rSeries', '200m');
      await enter(tester, 'field.transient.amplitude', '-2');
      await tapKey(tester, 'transient.compute');
      final (t, d, limits) = api.transientRequests.single;
      expect(t.kind, TransientTemplateKind.strandedCoaxLoop);
      expect((t.rInner, t.rOuterInner, t.rOuterOuter), (1e-3, 3e-3, 4e-3));
      expect((t.turns, t.rDc, t.lengthZ), (10, 0.01, 0.5));
      expect(t.radius, isNull);
      expect(d.kind, TransientDriveKind.voltageStep);
      expect(d.amplitude, -2);
      expect(d.rSeriesOhm, closeTo(0.2, 1e-15));
      expect(d.fHz, isNull);
      expect((d.tStop, d.h), (500e-6, 5e-6));
      expect(limits, mobileTransientLimits);

      expect(text(tester, 'transient.iEnd'), '9,5 A');
      expect(text(tester, 'transient.info'), startsWith('100 Zeitschritte'));
      expect(find.byKey(const Key('waveform.plot')), findsOneWidget);
      for (final s in ['i(t)', 'v(t)', 'P(t)', 'W_mag(t)']) {
        expect(find.byKey(Key('waveform.signal.$s')), findsOneWidget);
      }
      // P(t) has another unit: it replaces i(t) in the plot.
      await tapKey(tester, 'waveform.signal.P(t)');

      // A current sine on the solid wire replaces (and frees) the first run.
      await pick(tester, 'transient.template', 'Massiver Runddraht');
      expect(api.transientSources.single.disposed, isTrue);
      await pick(tester, 'transient.drive', 'Strom: Sinus');
      await enter(tester, 'field.transient.frequency', '20k');
      await tapKey(tester, 'transient.compute');
      final (t2, d2, _) = api.transientRequests.last;
      expect(t2.kind, TransientTemplateKind.solidRoundWire);
      expect(
        (t2.radius, t2.rReturn, t2.sigma, t2.fMesh),
        (1e-3, 5e-3, 5.8e7, 10e3),
      );
      expect(t2.rInner, isNull);
      expect(d2.kind, TransientDriveKind.currentSine);
      expect(d2.fHz, 20e3);
      expect(d2.rSeriesOhm, isNull);
    });

    testWidgets('a phone limits by device and blocks a run over the limit', (
      tester,
    ) async {
      // 8 GiB, 4 GiB free, 8 cores: 20 000 steps, 65 000 triangles (device_limits_test).
      DeviceResources.current = const DeviceResources(
        totalMemory: 8 << 30,
        availableMemory: 4 << 30,
        cores: 8,
      );
      addTearDown(() => DeviceResources.current = null);
      final api = await pumpTab(tester, 'transient');
      expect(
        text(tester, 'transient.mobileLimit'),
        contains('20000 Zeitschritte und 65000 Dreiecke'),
      );
      // 500 µs / 5 µs = 100 steps: estimate shown, run allowed.
      expect(
        text(tester, 'transient.estimate'),
        startsWith('100 Zeitschritte'),
      );
      expect(find.byKey(const Key('transient.overLimit')), findsNothing);
      // 1 s / 5 µs = 200 000 steps: over the limit, the run button is disabled.
      await enter(tester, 'field.transient.tStop', '1');
      expect(
        text(tester, 'transient.overLimit'),
        startsWith('Diese Rechnung braucht 200000 Zeitschritte'),
      );
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('transient.compute')))
            .onPressed,
        isNull,
      );
      expect(api.transientRequests, isEmpty);
    });

    testWidgets('the desktop runs with the desktop limits', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        final api = await pumpTab(tester, 'transient');
        expect(find.byKey(const Key('transient.mobileLimit')), findsNothing);
        await pick(tester, 'transient.drive', 'Strom: Sprung');
        await tapKey(tester, 'transient.compute');
        final (_, d, limits) = api.transientRequests.single;
        expect(d.kind, TransientDriveKind.currentStep);
        expect(d.fHz, isNull);
        expect(limits, desktopTransientLimits);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });

  group('geometry editor', () {
    testWidgets('add, edit and delete a shape; validation errors inline', (
      tester,
    ) async {
      final api = await pumpTab(tester, 'geometry');
      await settleCheck(tester);
      // The example coax, checked by Rust once.
      expect(api.checkRequests, hasLength(1));
      expect(text(tester, 'geo.valid'), contains('700 Dreiecke'));
      for (final id in [0, 1, 2]) {
        expect(find.byKey(Key('geo.shape.$id')), findsOneWidget);
      }
      GeometryPreviewPainter painter() =>
          tester
                  .widget<CustomPaint>(find.byKey(const Key('geo.preview')))
                  .painter
              as GeometryPreviewPainter;
      expect(painter().model.shapes, hasLength(3));

      // Add a rectangle: a new row, the preview draws it, Rust checks the new model.
      await tapKey(tester, 'geo.shape.add.rectangle');
      expect(find.byKey(const Key('geo.shape.3')), findsOneWidget);
      expect(painter().model.shapes.last.name, 'Rechteck 1');
      expect(painter().selected, 3);
      await enter(tester, 'field.geo.shape.3.x1', '5'); // mm
      await enter(tester, 'field.geo.shape.3.y0', '-2');
      await settleCheck(tester);
      final shape = (lastModel(api)['shapes'] as List).last as Map;
      expect(shape['name'], 'Rechteck 1');
      expect(shape['type'], 'rectangle');
      expect(shape['x1'], closeTo(5e-3, 1e-15));
      expect(shape['y0'], closeTo(-2e-3, 1e-15));
      expect(shape['material'], 'Kupfer');

      // A rename that Rust rejects: the message appears at the shape and above.
      api.checkError =
          "invalid parameter: shapes 'Gehäuse' and 'Schirm' partly overlap";
      await enter(tester, 'geo.shape.3.name', 'Gehäuse');
      await settleCheck(tester);
      expect(text(tester, 'geo.error'), contains("'Gehäuse'"));
      expect(find.byKey(const Key('geo.shape.3.error')), findsOneWidget);
      expect(find.byKey(const Key('geo.shape.2.error')), findsOneWidget);
      expect(find.byKey(const Key('geo.shape.0.error')), findsNothing);
      expect(enabled(tester, 'geo.solve'), isFalse);

      // Deleting it makes the model valid again.
      api.checkError = null;
      await tapKey(tester, 'geo.shape.3.delete');
      expect(find.byKey(const Key('geo.shape.3')), findsNothing);
      await settleCheck(tester);
      expect(find.byKey(const Key('geo.valid')), findsOneWidget);
      expect(
        [for (final s in lastModel(api)['shapes'] as List) (s as Map)['name']],
        ['Innenleiter', 'Isolation', 'Schirm'],
      );
      expect(enabled(tester, 'geo.solve'), isTrue);

      // A polygon with malformed vertices: inline input error, no solve.
      await tapKey(tester, 'geo.shape.add.polygon');
      await enter(tester, 'field.geo.shape.4.vertices', '0, 0; 1');
      expect(find.text('Format: x, y; x, y; …'), findsOneWidget);
      expect(enabled(tester, 'geo.solve'), isFalse);
      await enter(tester, 'field.geo.shape.4.vertices', '0, 0; 1, 0; 0, 1');
      await settleCheck(tester);
      final poly = (lastModel(api)['shapes'] as List).last as Map;
      expect(poly['vertices'], [
        [0, 0],
        [1e-3, 0],
        [0, 1e-3],
      ]);
      expect(enabled(tester, 'geo.solve'), isTrue);
    });

    testWidgets('roles become conductors and electrodes; solve F4', (
      tester,
    ) async {
      final api = await pumpTab(tester, 'geometry');
      await settleCheck(tester);
      final m = lastModel(api);
      expect(m['conductors'], [
        {
          'name': 'Innenleiter',
          'coil': 'Spule',
          'shapes': ['Innenleiter'],
          'direction': 'positive',
          'kind': 'solid',
        },
        {
          'name': 'Schirm',
          'coil': 'Spule',
          'shapes': ['Schirm'],
          'direction': 'negative',
          'kind': 'solid',
        },
      ]);
      expect(m['boundary_conditions'], [
        {
          'name': outerBoundaryName,
          'on': {'shape': 'Schirm'},
          'condition': {'type': 'dirichlet', 'value': 0.0},
        },
      ]);
      // The insulation becomes a second electrode at 5 V.
      await pick(tester, 'geo.shape.1.electrode', 'Elektrode (U)');
      await enter(tester, 'field.geo.shape.1.voltage', '5');
      await settleCheck(tester);
      expect(lastModel(api)['electrodes'], [
        {
          'name': 'Innenleiter',
          'shapes': ['Innenleiter'],
          'voltage': 1.0,
        },
        {
          'name': 'Isolation',
          'shapes': ['Isolation'],
          'voltage': 5.0,
        },
        {
          'name': 'Schirm',
          'shapes': ['Schirm'],
          'ground': true,
        },
      ]);

      await pick(tester, 'geo.solveKind', "Kapazität C'");
      await tapKey(tester, 'geo.solve');
      final (json, req) = api.solveRequests.single;
      expect(req.kind, CustomSolveKind.electrostatic);
      expect(req.quantity, FieldQuantityDto.electricField);
      expect(req.fHz, isNull);
      expect(jsonDecode(json), lastModel(api));
      expect(find.byKey(const Key('geo.l')), findsOneWidget);
      expect(find.byKey(const Key('geo.view')), findsOneWidget);
    });

    testWidgets('save and load as JSON file', (tester) async {
      final api = await pumpTab(tester, 'geometry');
      await settleCheck(tester);
      files.nextPath = '/tmp/coax.json';
      await tapKey(tester, 'geo.save');
      final saved = jsonDecode(files.files['/tmp/coax.json']!);
      expect(saved, exampleGeoModel().toJson());
      expect(find.text('Geometrie gespeichert.'), findsOneWidget);

      // A file with a two-shape conductor and an extra condition: loaded, with notes.
      files.files['/tmp/two.json'] = jsonEncode({
        'version': 1,
        'model_kind': {'kind': 'planar', 'length_z': 2.0},
        'materials': [
          {'name': 'cu', 'sigma': 5.8e7},
          {'name': 'air'},
        ],
        'shapes': [
          {
            'name': 'a',
            'material': 'cu',
            'type': 'circle',
            'center': [-2e-3, 0],
            'radius': 1e-3,
          },
          {
            'name': 'b',
            'material': 'cu',
            'type': 'rectangle',
            'x0': 1e-3,
            'y0': -1e-3,
            'x1': 3e-3,
            'y1': 1e-3,
          },
        ],
        'outer_boundary': {
          'kind': 'air_box',
          'name': 'box',
          'material': 'air',
          'factor': 4.0,
        },
        'boundary_conditions': [
          {
            'name': 'side',
            'on': {
              'segment': {
                'from': [0, 0],
                'to': [1, 0],
              },
            },
            'condition': {'type': 'neumann'},
          },
        ],
        'conductors': [
          {
            'name': 'loop',
            'shapes': ['a', 'b'],
            'direction': 'positive',
            'kind': 'solid',
          },
        ],
      });
      files.nextPath = '/tmp/two.json';
      await tapKey(tester, 'geo.open');
      await settleCheck(tester);
      expect(files.openRequests.last, ['json']);
      final m = container.read(geometryProvider).model;
      expect(m.lengthZ, 2);
      expect([for (final s in m.shapes) s.name], ['a', 'b']);
      // The two-shape conductor stays one conductor; the segment condition is kept.
      expect(m.conductors.single.shapes, ['a', 'b']);
      expect(m.conductors.single.coilName, 'loop');
      expect(find.text('loop → loop (+)'), findsNWidgets(2));
      expect((m.airBox, m.airMaterial, m.airFactor), (true, 'air', 4.0));
      expect(find.textContaining('Hinweis:'), findsNothing);
      expect(find.byKey(const Key('geo.boundary.0')), findsOneWidget);
      final sent = lastModel(api);
      expect(sent['outer_boundary'], {
        'kind': 'air_box',
        'name': airBoxName,
        'material': 'air',
        'factor': 4.0,
      });
      expect(sent['conductors'], [
        {
          'name': 'loop',
          'shapes': ['a', 'b'],
          'direction': 'positive',
          'kind': 'solid',
        },
      ]);
      expect((sent['boundary_conditions'] as List).last, {
        'name': 'side',
        'on': {
          'segment': {
            'from': [0.0, 0.0],
            'to': [1.0, 0.0],
          },
        },
        'condition': {'type': 'neumann'},
      });

      // An axisymmetric model loads as such; an unknown kind shows the reason.
      files.files['/tmp/axi.json'] =
          '{"version": 1, "model_kind": {"kind": "axisymmetric"}}';
      files.nextPath = '/tmp/axi.json';
      await tapKey(tester, 'geo.open');
      expect(container.read(geometryProvider).model.axisymmetric, isTrue);
      expect(find.byKey(const Key('geo.axisymmetricHint')), findsOneWidget);
      files.files['/tmp/sphere.json'] =
          '{"version": 1, "model_kind": {"kind": "spherical"}}';
      files.nextPath = '/tmp/sphere.json';
      await tapKey(tester, 'geo.open');
      expect(text(tester, 'geo.fileError'), contains('Unbekannte Modellart'));
      await settleCheck(tester);
    });

    testWidgets('Gmsh import: preview, regions and an electrostatic solve', (
      tester,
    ) async {
      final api = await pumpTab(tester, 'geometry');
      await settleCheck(tester);
      files.files['/tmp/plates.msh'] = r'$MeshFormat ...';
      files.nextPath = '/tmp/plates.msh';
      await tapKey(tester, 'gmsh.import');
      expect(files.openRequests.last, ['msh']);
      expect(api.gmshRequests.single, (r'$MeshFormat ...', 1e-3));
      expect(text(tester, 'gmsh.info'), contains('MSH 4.1 · 6 Dreiecke'));
      for (final id in [1, 2, 3]) {
        expect(find.byKey(Key('gmsh.region.$id')), findsOneWidget);
      }
      expect(text(tester, 'gmsh.boundary.4'), 'bottom (Tag 4): 3 Kanten');
      expect(find.byKey(const Key('gmsh.preview')), findsOneWidget);

      await pick(tester, 'gmsh.region.1.role', 'Elektrode');
      await enter(tester, 'field.gmsh.region.1.voltage', '5');
      await pick(tester, 'gmsh.region.3.role', 'Masse');
      await enter(tester, 'field.gmsh.region.2.epsR', '4');
      await tapKey(tester, 'gmsh.solve');
      final setup = api.gmshSolves.single;
      expect(
        [for (final r in setup) (r.id, r.role)],
        [
          (1, GmshRegionRole.electrode),
          (2, GmshRegionRole.dielectric),
          (3, GmshRegionRole.ground),
        ],
      );
      expect(setup[0].voltage, 5);
      expect(setup[1].epsR, 4);
      expect(find.byKey(const Key('gmsh.c')), findsOneWidget);

      // Another unit parses the file again with the new scale.
      await pick(tester, 'gmsh.scale', 'µm');
      expect(api.gmshRequests.last.$2, 1e-6);

      // A file that is not a mesh: the reason is shown.
      files.files['/tmp/bad.msh'] = 'hello';
      files.nextPath = '/tmp/bad.msh';
      await tapKey(tester, 'gmsh.import');
      expect(text(tester, 'gmsh.error'), contains('no mesh'));
    });
  });

  test('the geometry JSON round-trips through the editor model', () {
    final m = exampleGeoModel();
    final (back, notes) = GeoModel.fromJsonText(m.toJsonText());
    expect(notes, isEmpty);
    expect(back.toJson(), m.toJson());
    // Vertices are typed in mm (decimal comma in German).
    setActiveLanguageCode('de');
    expect(parseVertices('1, 2; -0,003, 4000'), [
      [1e-3, 2e-3],
      [-3e-6, 4],
    ]);
    expect(parseVertices('1, 2, 3'), isNull);
    expect(parseVertices('1m, 2'), isNull);
  });
}

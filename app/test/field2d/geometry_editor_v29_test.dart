// Geometry editor of v2.9.0 (#279, #280, #281) with a fake field bridge (fixtures.dart):
// multi-shape conductors, boundary conditions on shapes and segments, B-H curves with CSV
// import, the planar/axisymmetric switch, L(I), F6 with the heat flux map, F5 on the free
// geometry, the DXF import and the Gmsh F2/F6 setup; the model JSON round trip; and the
// editor at phone width (360 dp) without overflow.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/field2d/field_controller.dart';
import 'package:jouleon/src/features/field2d/geometry_controller.dart';
import 'package:jouleon/src/features/field2d/geometry_files.dart';
import 'package:jouleon/src/features/field2d/geometry_model.dart';
import 'package:jouleon/src/features/field2d/geometry_tab.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/units.dart';
import 'package:material_ui/material_ui.dart';

import '../support/l10n.dart';
import '../support/rust_library.dart';
import 'fixtures.dart';

late ProviderContainer container;
late MemoryGeometryFiles files;

Future<FakeFieldApi> pumpGeometry(
  WidgetTester tester, {
  Size size = const Size(1600, 1800),
}) async {
  tester.view.physicalSize = size;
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
      child: l10nApp(home: const Scaffold(body: GeometryTab())),
    ),
  );
  await settleCheck(tester);
  return api;
}

Future<void> settleCheck(WidgetTester tester) async {
  await tester.pump(geometryCheckDelay + const Duration(milliseconds: 50));
  await tester.pumpAndSettle();
}

Future<void> tapKey(WidgetTester tester, String key) async {
  final f = find.byKey(Key(key));
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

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

String text(WidgetTester tester, String key) =>
    tester.widget<Text>(find.byKey(Key(key))).data!;

bool enabled(WidgetTester tester, String key) =>
    tester.widget<ButtonStyleButton>(find.byKey(Key(key))).onPressed != null;

Map<String, dynamic> lastModel(FakeFieldApi api) =>
    jsonDecode(api.checkRequests.last) as Map<String, dynamic>;

GeoModel model() => container.read(geometryProvider).model;

/// A model with every part the editor keeps (generic test data).
const fullModelJson = {
  'version': 1,
  'model_kind': {'kind': 'axisymmetric'},
  'materials': [
    {'name': 'air'},
    {
      'name': 'ferrite',
      'mu_r': 2000.0,
      'lambda': 4.0,
      'alpha': 0.004,
      'rho_c': 3e6,
      'bh_curve': [
        [0.0, 0.0],
        [100.0, 0.3],
        [1000.0, 0.45],
      ],
    },
    {'name': 'cu', 'sigma': 5.8e7, 'lambda': 400.0, 'q': 1e5},
  ],
  'shapes': [
    {
      'name': 'box',
      'material': 'air',
      'type': 'rectangle',
      'x0': 0.0,
      'y0': -0.05,
      'x1': 0.05,
      'y1': 0.05,
    },
    {
      'name': 'w1',
      'material': 'cu',
      'type': 'circle',
      'center': [0.01, 0.0],
      'radius': 0.001,
      'segments': 32,
    },
    {
      'name': 'w2',
      'material': 'cu',
      'type': 'polygon',
      'vertices': [
        [0.012, 0.0],
        [0.014, 0.0],
        [0.014, 0.002],
      ],
    },
  ],
  'outer_boundary': {'kind': 'outermost_shape'},
  'boundary_conditions': [
    {
      'name': 'wall',
      'on': {'shape': 'box'},
      'condition': {'type': 'dirichlet', 'value': 0.0},
    },
    {
      'name': 'axis',
      'on': {
        'segment': {
          'from': [0.0, -0.05],
          'to': [0.0, 0.05],
        },
      },
      'condition': {'type': 'neumann'},
    },
    {
      'name': 'top',
      'on': {
        'segment': {
          'from': [0.0, 0.05],
          'to': [0.05, 0.05],
        },
      },
      'condition': {'type': 'convection', 'h': 15.0, 't_amb': 30.0},
    },
    {
      'name': 'sink',
      'on': {'shape': 'w2'},
      'condition': {'type': 'fixed_temperature', 't': 60.0},
    },
    {
      'name': 'flux',
      'on': {
        'segment': {
          'from': [0.05, -0.05],
          'to': [0.05, 0.05],
        },
      },
      'condition': {'type': 'dirichlet', 'value': 0.5},
    },
  ],
  'conductors': [
    {
      'name': 'coil-a',
      'coil': 'L1',
      'shapes': ['w1', 'w2'],
      'direction': 'negative',
      'kind': 'stranded',
      'turns': 12.0,
    },
  ],
  'electrodes': <Object>[],
  'mesh': {
    'fineness': 2.0,
    'max_element_size': 0.002,
    'min_angle_deg': 28.0,
    'refinements': 1,
  },
};

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  group('model', () {
    test('every part of a model file round-trips through the editor', () {
      final (m, notes) = GeoModel.fromJsonText(jsonEncode(fullModelJson));
      expect(notes, isEmpty);
      expect(m.axisymmetric, isTrue);
      expect(m.conductors.single.shapes, ['w1', 'w2']);
      expect(m.conductors.single.turns, 12);
      expect(m.dirichletShape, 'box');
      expect(m.dirichletName, 'wall');
      expect(m.materials[1].bhCurve, [
        (h: 0.0, b: 0.0),
        (h: 100.0, b: 0.3),
        (h: 1000.0, b: 0.45),
      ]);
      expect(
        [for (final b in m.boundaries) b.kind],
        [
          GeoBoundaryKind.neumann,
          GeoBoundaryKind.convection,
          GeoBoundaryKind.fixedTemperature,
          GeoBoundaryKind.dirichlet,
        ],
      );
      expect(m.boundaries.first.onSegment, isTrue);
      expect(jsonDecode(m.toJsonText()), fullModelJson);
    });

    test('planar models write l_z; an air box renames its conditions', () {
      final (m, _) = GeoModel.fromJsonText(
        jsonEncode({
          'version': 1,
          'model_kind': {'kind': 'planar', 'length_z': 0.25},
          'materials': [
            {'name': 'air'},
          ],
          'shapes': [
            {
              'name': 'a',
              'material': 'air',
              'type': 'circle',
              'center': [0, 0],
              'radius': 1e-3,
            },
          ],
          'outer_boundary': {
            'kind': 'air_box',
            'name': 'box',
            'material': 'air',
            'factor': 3.0,
          },
          'boundary_conditions': [
            {
              'name': 'outside',
              'on': {'shape': 'box'},
              'condition': {'type': 'convection', 'h': 5, 't_amb': 20},
            },
          ],
        }),
      );
      expect(m.axisymmetric, isFalse);
      expect(m.lengthZ, 0.25);
      expect(m.boundaries.single.shape, airBoxName);
      final json = m.toJson();
      expect(json['model_kind'], {'kind': 'planar', 'length_z': 0.25});
      expect((json['boundary_conditions'] as List).last, {
        'name': 'outside',
        'on': {'shape': airBoxName},
        'condition': {'type': 'convection', 'h': 5.0, 't_amb': 20.0},
      });
    });

    test('renaming and deleting a shape follows conductors and boundaries', () {
      final (m, _) = GeoModel.fromJsonText(jsonEncode(fullModelJson));
      final r = m.renameShapeRefs('w2', 'back');
      expect(r.conductors.single.shapes, ['w1', 'back']);
      expect(r.boundaries[2].shape, 'back');
      final d = r.dropShapeRefs('back');
      expect(d.conductors.single.shapes, ['w1']);
      expect(d.boundaries.where((b) => b.name == 'sink'), isEmpty);
      expect(d.dropShapeRefs('w1').conductors, isEmpty);
      expect(m.dropShapeRefs('box').dirichletShape, isNull);
    });

    test('B-H CSV: separators, header, decimal comma, errors', () {
      expect(parseBhCsv('H;B\n0;0\n100;0,3\n\n1000;0,45\n'), [
        (h: 0.0, b: 0.0),
        (h: 100.0, b: 0.3),
        (h: 1000.0, b: 0.45),
      ]);
      expect(parseBhCsv('0,0\r\n1e3,1.2\r\n'), [
        (h: 0.0, b: 0.0),
        (h: 1000.0, b: 1.2),
      ]);
      expect(parseBhCsv('H [A/m]\tB [T]\n50\t0,1\n'), [(h: 50.0, b: 0.1)]);
      expect(
        () => parseBhCsv('0;0\n100;abc\n'),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('"100;abc"'),
          ),
        ),
      );
      // With a comma as column separator a decimal comma is ambiguous: rejected.
      expect(() => parseBhCsv('0,0\n1,5,0,3\n'), throwsFormatException);
      expect(() => parseBhCsv('H;B\n'), throwsFormatException);
    });

    test('solve requests: L(I) currents and the quantities per model kind', () {
      final s = GeometryState(
        model: const GeoModel(axisymmetric: true),
        solveKind: CustomSolveKind.inductanceCurve,
        curveMax: 6,
        curvePoints: 3,
      );
      final dto = customSolveDto(s);
      expect(dto.bhCurrents, [2.0, 4.0, 6.0]);
      expect(dto.quantity, FieldQuantityDto.fluxDensity);
      expect(
        customSolveDto(GeometryState(model: const GeoModel())).bhCurrents,
        isEmpty,
      );
      expect(
        customQuantities(CustomSolveKind.magnetostatic, axisymmetric: true),
        [FieldQuantityDto.fluxDensity, FieldQuantityDto.magneticFlux],
      );
      expect(customQuantities(CustomSolveKind.magnetostatic), [
        FieldQuantityDto.fluxDensity,
        FieldQuantityDto.vectorPotential,
      ]);
      // A map quantity of the other model kind falls back to the first one.
      expect(
        customSolveDto(
          GeometryState(
            model: const GeoModel(),
            quantity: FieldQuantityDto.magneticFlux,
          ),
        ).quantity,
        FieldQuantityDto.fluxDensity,
      );
      expect(
        customSolveAllowed(CustomSolveKind.eddyCurrent, axisymmetric: true),
        isFalse,
      );
      expect(
        customSolveAllowed(CustomSolveKind.thermal, axisymmetric: true),
        isTrue,
      );
      expect(
        customSolveAllowed(CustomSolveKind.electrostatic, axisymmetric: true),
        isTrue,
      );
    });

    test('Gmsh material and boundary lists cover every region and group', () {
      const regions = [
        GmshRegionDto(id: 1, name: 'core', triangles: 4),
        GmshRegionDto(id: 2, triangles: 4),
      ];
      final mats = gmshMaterialDtos(regions, {
        1: const GmshRegionSetup(muR: 500, lambda: 4, q: 1e4),
        2: const GmshRegionSetup(coil: ' L1 ', turns: 20, positive: false),
      });
      expect(mats[0].coil, isNull);
      expect((mats[0].muR, mats[0].lambda, mats[0].qWPerM3), (500.0, 4.0, 1e4));
      expect(
        (mats[1].coil, mats[1].turns, mats[1].positive),
        ('L1', 20.0, false),
      );
      final bcs = gmshBoundaryDtos(
        const [
          GmshBoundaryDto(tag: 7, edges: 3),
          GmshBoundaryDto(tag: 8, edges: 3),
        ],
        {
          7: const GmshBoundarySetup(
            role: GmshBoundaryRole.convection,
            h: 25,
            tC: 35,
          ),
        },
      );
      expect(
        [for (final b in bcs) (b.tag, b.role)],
        [(7, GmshBoundaryRole.convection), (8, GmshBoundaryRole.adiabatic)],
      );
      expect((bcs[0].h, bcs[0].tC), (25.0, 35.0));
    });
  });

  group('editor', () {
    testWidgets('a conductor of two shapes, edited in its card', (
      tester,
    ) async {
      final api = await pumpGeometry(tester);
      expect(find.byKey(const Key('geo.conductor.0')), findsOneWidget);
      expect(find.byKey(const Key('geo.conductor.1')), findsOneWidget);
      // The shield joins the conductor of the inner conductor; its own one goes.
      await tapKey(tester, 'geo.conductor.1.delete');
      await tapKey(tester, 'geo.conductor.0.shape.Schirm');
      await tapKey(tester, 'geo.conductor.0.stranded');
      await enter(tester, 'field.geo.conductor.0.turns', '25');
      await enter(tester, 'geo.conductor.0.coil', 'L1');
      await settleCheck(tester);
      expect(lastModel(api)['conductors'], [
        {
          'name': 'Innenleiter',
          'coil': 'L1',
          'shapes': ['Innenleiter', 'Schirm'],
          'direction': 'positive',
          'kind': 'stranded',
          'turns': 25.0,
        },
      ]);
      // Renaming a shape renames it in the conductor.
      await enter(tester, 'geo.shape.2.name', 'Mantel');
      await settleCheck(tester);
      expect((lastModel(api)['conductors'] as List).single['shapes'], [
        'Innenleiter',
        'Mantel',
      ]);
      // The shape chip removes the shape from its conductor.
      await tapKey(tester, 'geo.shape.0.conductor');
      expect(model().conductors.single.shapes, ['Mantel']);
      await tapKey(tester, 'geo.shape.0.conductor');
      expect(model().conductors, hasLength(2));
    });

    testWidgets('boundary conditions on a shape and on a segment', (
      tester,
    ) async {
      final api = await pumpGeometry(tester);
      await tapKey(tester, 'geo.boundary.add');
      await tapKey(tester, 'geo.boundary.add');
      await pick(tester, 'geo.boundary.1.kind', 'Feste Temperatur');
      await tester.tap(find.text('Strecke').last);
      await tester.pumpAndSettle();
      await enter(tester, 'field.geo.boundary.1.x0', '-3,8'); // mm
      await enter(tester, 'field.geo.boundary.1.x1', '3,8');
      await enter(tester, 'field.geo.boundary.1.t', '70');
      await pick(tester, 'geo.boundary.0.kind', 'Dirichlet A (magnetisch)');
      await settleCheck(tester);
      final bcs = lastModel(api)['boundary_conditions'] as List;
      expect(bcs, hasLength(3));
      expect(bcs[1], {
        'name': 'Rand_1',
        'on': {'shape': 'Innenleiter'},
        'condition': {'type': 'dirichlet', 'value': 0.0},
      });
      expect(bcs[2]['on']['segment']['from'][0], closeTo(-3.8e-3, 1e-15));
      expect(bcs[2]['on']['segment']['to'][0], closeTo(3.8e-3, 1e-15));
      expect(bcs[2]['condition'], {'type': 'fixed_temperature', 't': 70.0});
      await tapKey(tester, 'geo.boundary.0.delete');
      expect(model().boundaries.single.name, 'Rand_2');
      expect(find.byKey(const Key('geo.boundary.1')), findsNothing);
    });

    testWidgets('B-H curve: rows, CSV import with errors, clear', (
      tester,
    ) async {
      final api = await pumpGeometry(tester);
      const k = 'geo.material.0.bh';
      expect(find.text('B-H-Kurve: keine (linear mit μ_r)'), findsNWidgets(2));
      await tapKey(tester, '$k.toggle');
      await tapKey(tester, '$k.add');
      await tapKey(tester, '$k.add');
      await enter(tester, 'field.$k.1.b', '1,2');
      await settleCheck(tester);
      expect(lastModel(api)['materials'][0]['bh_curve'], [
        [0.0, 0.0],
        [100.0, 1.2],
      ]);
      // A CSV file replaces the table.
      files.files['/tmp/bh.csv'] = 'H;B\n0;0\n80;0,5\n800;1,4\n8000;1,8\n';
      files.nextPath = '/tmp/bh.csv';
      await tapKey(tester, '$k.csv');
      expect(files.openRequests.last, ['csv', 'txt']);
      expect(find.text('B-H-Kurve: 4 Punkte (nichtlinear)'), findsOneWidget);
      expect(find.byKey(const Key('$k.3')), findsOneWidget);
      await settleCheck(tester);
      expect(lastModel(api)['materials'][0]['bh_curve'][2], [800.0, 1.4]);
      // Removing a row re-creates the inputs with the remaining values.
      await tapKey(tester, '$k.0.delete');
      expect(model().materials[0].bhCurve!.first, (h: 80.0, b: 0.5));
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('field.$k.0.h')))
            .controller!
            .text,
        '80',
      );
      // A bad file keeps the curve and says why.
      files.files['/tmp/bad.csv'] = '0;0\nx;y\n';
      files.nextPath = '/tmp/bad.csv';
      await tapKey(tester, '$k.csv');
      expect(text(tester, '$k.error'), contains('CSV-Zeile 2'));
      expect(model().materials[0].bhCurve, hasLength(3));
      await tapKey(tester, '$k.clear');
      expect(model().materials[0].bhCurve, isNull);
      await settleCheck(tester);
      expect(
        (lastModel(api)['materials'][0] as Map).containsKey('bh_curve'),
        isFalse,
      );
    });

    testWidgets('axisymmetric: F3 disabled, F2 in H with the flux map', (
      tester,
    ) async {
      final api = await pumpGeometry(tester);
      await tapKey(tester, 'geo.modelKind.axisymmetric');
      await settleCheck(tester);
      expect(lastModel(api)['model_kind'], {'kind': 'axisymmetric'});
      expect(find.byKey(const Key('field.geo.lengthZ')), findsNothing);
      expect(find.byKey(const Key('geo.planarOnly')), findsOneWidget);
      expect(find.text('+φ'), findsWidgets);
      // F3 cannot be picked.
      await tapKey(tester, 'geo.solveKind');
      await tester.tap(find.text("Wirbelstrom R', L'").last);
      await tester.pumpAndSettle();
      // The disabled item leaves the menu open; Escape closes it.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(
        container.read(geometryProvider).solveKind,
        CustomSolveKind.magnetostatic,
      );
      await pick(tester, 'geo.quantity', 'Magnetischer Fluss Φ');
      await tapKey(tester, 'geo.solve');
      final (_, req) = api.solveRequests.single;
      expect(req.kind, CustomSolveKind.magnetostatic);
      expect(req.quantity, FieldQuantityDto.magneticFlux);
      expect(
        find.text('L (Induktivität des Rotationskörpers)'),
        findsOneWidget,
      );
      expect(find.textContaining('nH'), findsWidgets);
      // The 3D view revolves the result about the axis.
      await tapKey(tester, 'geo.dim.3d');
      expect(find.byKey(const Key('geo.view3d')), findsOneWidget);
      expect(text(tester, 'geo.view3d.info'), contains('Rotationskörper'));
    });

    testWidgets('L(I): currents to Rust, table and plot', (tester) async {
      final api = await pumpGeometry(tester);
      await pick(tester, 'geo.solveKind', 'Nichtlineare L(I) (B-H-Kurve)');
      await enter(tester, 'field.geo.curveMax', '20');
      await enter(tester, 'field.geo.curvePoints', '4');
      await tapKey(tester, 'geo.solve');
      final (_, req) = api.solveRequests.single;
      expect(req.kind, CustomSolveKind.inductanceCurve);
      expect(req.bhCurrents, [5.0, 10.0, 15.0, 20.0]);
      expect(find.byKey(const Key('geo.curve.0')), findsOneWidget);
      expect(
        find.text('L(I) von Spule · 12 Newton-Iterationen'),
        findsOneWidget,
      );
      expect(find.text('15 A'), findsOneWidget);
      expect(find.text('L_app'), findsWidgets);
    });

    testWidgets('another solve kind shows the values of its own fields', (
      tester,
    ) async {
      final api = await pumpGeometry(tester);
      String shown(String key) => tester
          .widget<TextField>(find.byKey(Key('field.geo.$key')))
          .controller!
          .text;
      expect(shown('current'), '1');
      await pick(tester, 'geo.solveKind', 'Nichtlineare L(I) (B-H-Kurve)');
      // The defaults of GeometryState, not the coil current of the row before.
      expect(shown('curveMax'), '10');
      expect(shown('curvePoints'), '8');
      expect(find.textContaining('L(I) an 8 '), findsOneWidget);
      // More points than the solver takes are an error, not silently 64.
      await enter(tester, 'field.geo.curvePoints', '65');
      expect(find.text('Muss ≤ 64 sein'), findsOneWidget);
      expect(enabled(tester, 'geo.solve'), isFalse);
      await enter(tester, 'field.geo.curvePoints', '64');
      expect(enabled(tester, 'geo.solve'), isTrue);
      // An invalid number goes with its field and does not block the next calculation.
      await enter(tester, 'field.geo.curvePoints', '0');
      expect(enabled(tester, 'geo.solve'), isFalse);
      await pick(tester, 'geo.solveKind', "Wirbelstrom R', L'");
      expect(shown('current'), '1');
      expect(shown('frequency'), '100k');
      expect(enabled(tester, 'geo.solve'), isTrue);
      await tapKey(tester, 'geo.solve');
      expect(api.solveRequests.single.$2.kind, CustomSolveKind.eddyCurrent);
    });

    testWidgets('an invalid number does not outlive its closed page', (
      tester,
    ) async {
      await pumpGeometry(tester);
      await enter(tester, 'field.geo.current', 'x');
      expect(container.read(geometryProvider).valid, isFalse);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: l10nApp(home: const SizedBox()),
        ),
      );
      await tester.pump();
      expect(container.read(geometryProvider).valid, isTrue);
    });

    testWidgets('another transient drive shows the values of its own fields', (
      tester,
    ) async {
      await pumpGeometry(tester);
      String shown(String key) => tester
          .widget<TextField>(find.byKey(Key('field.geo.transient.$key')))
          .controller!
          .text;
      final start = container.read(geoTransientProvider);
      expect(start.drive, TransientDriveKind.voltageStep);
      expect(start.rSeries, isNot(start.frequency));
      final r = shown('rSeries');
      final notifier = container.read(geoTransientProvider.notifier);
      notifier.setDrive(TransientDriveKind.currentSine);
      await tester.pumpAndSettle();
      expect(shown('frequency'), isNot(r));
      expect(parseSi(shown('frequency')), start.frequency);
      notifier.setDrive(TransientDriveKind.voltageStep);
      await tester.pumpAndSettle();
      expect(shown('rSeries'), r);
    });

    testWidgets('F6: heat flux map, T_max/T_min and heat flow per boundary', (
      tester,
    ) async {
      final api = await pumpGeometry(tester);
      await pick(tester, 'geo.solveKind', 'Wärmeleitung T');
      await pick(tester, 'geo.quantity', 'Wärmestromdichte |q|');
      await tapKey(tester, 'geo.solve');
      final (_, req) = api.solveRequests.single;
      expect(req.kind, CustomSolveKind.thermal);
      expect(req.quantity, FieldQuantityDto.heatFluxDensity);
      expect(find.byKey(const Key('geo.tMax')), findsOneWidget);
      expect(find.byKey(const Key('geo.tMin')), findsOneWidget);
      expect(text(tester, 'geo.heat.0'), 'Kühlkörper: 12 W/m');
    });

    testWidgets('F5 on the free geometry: drive, R_dc and waveforms', (
      tester,
    ) async {
      final api = await pumpGeometry(tester);
      await enter(tester, 'field.geo.transient.rDc', '50m');
      await pick(tester, 'geo.transient.drive', 'Strom: Sprung');
      await enter(tester, 'field.geo.transient.amplitude', '4');
      await tapKey(tester, 'geo.transient.compute');
      final (json, coil, rDc, drive) = api.customTransientRequests.single;
      expect(jsonDecode(json), lastModel(api));
      expect(coil, 'Spule');
      expect(rDc, closeTo(0.05, 1e-15));
      expect(drive.kind, TransientDriveKind.currentStep);
      expect(drive.amplitude, 4);
      expect(drive.rSeriesOhm, isNull);
      expect(find.byKey(const Key('geo.transient.iEnd')), findsOneWidget);
      expect(find.byKey(const Key('geo.transient.info')), findsOneWidget);
    });

    testWidgets('DXF import: automatic unit, names per layer, info', (
      tester,
    ) async {
      final api = await pumpGeometry(tester);
      files.files['/tmp/core.dxf'] = 'DXF text';
      files.nextPath = '/tmp/core.dxf';
      await tapKey(tester, 'geo.dxf');
      expect(files.openRequests.last, ['dxf']);
      // Automatic: a first read for $INSUNITS, then the import in mm.
      expect(api.dxfRequests, [('DXF text', 1.0), ('DXF text', 1e-3)]);
      final shapes = model().shapes;
      expect(
        [for (final s in shapes.skip(3)) s.name],
        ['dxf_CORE_1', 'dxf_CORE_2'],
      );
      expect(shapes[3].rect, [0, 0, 10e-3, 5e-3]);
      expect(shapes[4].segments, 48);
      expect(shapes.skip(3).every((s) => s.material == 'Kupfer'), isTrue);
      expect(text(tester, 'geo.dxfInfo'), contains('2 Formen übernommen'));
      expect(text(tester, 'geo.dxfInfo'), contains('1 offene Linienzüge'));
      expect(text(tester, 'geo.dxfInfo'), contains('TEXT: 2'));
      await settleCheck(tester);
      expect((lastModel(api)['shapes'] as List).last['segments'], 48);

      // A chosen unit reads once; names stay unique.
      await pick(tester, 'geo.dxfScale', 'µm');
      await tapKey(tester, 'geo.dxf');
      expect(api.dxfRequests.last, ('DXF text', 1e-6));
      expect(api.dxfRequests, hasLength(3));
      expect(model().shapes.last.name, 'dxf_CORE_4');
      expect(model().shapes.last.radius, closeTo(1e-6, 1e-18));
    });

    testWidgets('Gmsh: F6 with λ, q and a convection group; F2 with a coil', (
      tester,
    ) async {
      final api = await pumpGeometry(tester);
      files.files['/tmp/m.msh'] = r'$MeshFormat ...';
      files.nextPath = '/tmp/m.msh';
      await tapKey(tester, 'gmsh.import');
      await pick(tester, 'gmsh.mode', 'Wärmeleitung T');
      await enter(tester, 'field.gmsh.region.1.lambda', '4');
      await enter(tester, 'field.gmsh.region.1.q', '1M');
      await pick(tester, 'gmsh.boundary.4.role', 'Konvektion');
      await enter(tester, 'field.gmsh.boundary.4.h', '20');
      await enter(tester, 'field.gmsh.boundary.4.t', '35');
      await tapKey(tester, 'gmsh.axisymmetric');
      await tapKey(tester, 'gmsh.solve');
      var req = api.gmshSolveRequests.single;
      expect(req.kind, GmshSolveKind.thermal);
      expect(req.axisymmetric, isTrue);
      expect(req.quantity, FieldQuantityDto.temperature);
      expect([for (final r in req.regions) r.id], [1, 2, 3]);
      expect((req.regions[0].lambda, req.regions[0].qWPerM3), (4.0, 1e6));
      final b = req.boundaries.single;
      expect(
        (b.tag, b.role, b.h, b.tC),
        (4, GmshBoundaryRole.convection, 20.0, 35.0),
      );
      expect(text(tester, 'gmsh.heat.0'), 'bottom: 3 W');

      await pick(tester, 'gmsh.mode', 'Induktivität L');
      await enter(tester, 'gmsh.region.2.coil', 'L1');
      await enter(tester, 'field.gmsh.region.2.turns', '30');
      await enter(tester, 'field.gmsh.region.1.muR', '2000');
      await pick(tester, 'gmsh.quantity', 'Magnetischer Fluss Φ');
      await tapKey(tester, 'gmsh.solve');
      req = api.gmshSolveRequests.last;
      expect(req.kind, GmshSolveKind.magnetostatic);
      expect(req.boundaries, isEmpty);
      expect(req.quantity, FieldQuantityDto.magneticFlux);
      expect((req.regions[1].coil, req.regions[1].turns), ('L1', 30.0));
      expect(req.regions[0].muR, 2000);
      expect(req.regions[0].coil, isNull);
      expect(find.byKey(const Key('gmsh.l')), findsOneWidget);
    });

    testWidgets('the editor fits a 360 dp phone with every part open', (
      tester,
    ) async {
      final api = await pumpGeometry(tester, size: const Size(360, 780));
      await tapKey(tester, 'geo.material.0.bh.toggle');
      await tapKey(tester, 'geo.material.0.bh.add');
      await tapKey(tester, 'geo.material.0.bh.add');
      await tapKey(tester, 'geo.conductor.0.stranded');
      await tapKey(tester, 'geo.boundary.add');
      await tester.tap(find.text('Strecke').last);
      await tester.pumpAndSettle();
      await tapKey(tester, 'geo.modelKind.axisymmetric');
      await settleCheck(tester);
      await pick(tester, 'geo.solveKind', 'Nichtlineare L(I) (B-H-Kurve)');
      await tapKey(tester, 'geo.solve');
      await tapKey(tester, 'geo.transient.compute');
      files.files['/tmp/m.msh'] = r'$MeshFormat ...';
      files.nextPath = '/tmp/m.msh';
      await tapKey(tester, 'gmsh.import');
      await pick(tester, 'gmsh.mode', 'Wärmeleitung T');
      await pick(tester, 'gmsh.boundary.4.role', 'Konvektion');
      await tapKey(tester, 'gmsh.solve');
      await pick(tester, 'gmsh.mode', 'Induktivität L');
      await enter(tester, 'gmsh.region.1.coil', 'L1');
      await tester.pumpAndSettle();
      expect(api.solveRequests, hasLength(1));
      expect(tester.takeException(), isNull);
      // Scroll through the whole column: every part lays out without overflow.
      final scroll = find.byType(Scrollable).first;
      for (var i = 0; i < 60; i++) {
        await tester.drag(scroll, const Offset(0, -500));
        await tester.pump();
      }
      expect(tester.takeException(), isNull);
    });
  });
}

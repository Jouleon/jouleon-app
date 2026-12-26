// Geometry editor with a winding: one shape and one conductor per turn and side. The page stays
// short enough for a phone (entries as rows that open into their card), shows the preview first
// and has an outline of its sections. Field bridge: fake (fixtures.dart).
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/field2d/field_controller.dart';
import 'package:jouleon/src/features/field2d/geometry_controller.dart';
import 'package:jouleon/src/features/field2d/geometry_files.dart';
import 'package:jouleon/src/features/field2d/geometry_tab.dart';
import 'package:material_ui/material_ui.dart';

import '../support/l10n.dart';
import 'fixtures.dart';

/// Conductors of the winding (generic test data).
const _wires = 74;

final _winding = jsonEncode({
  'version': 1,
  'model_kind': {'kind': 'planar', 'length_z': 0.03},
  'materials': [
    {'name': 'air'},
    {'name': 'cu', 'sigma': 5.8e7},
  ],
  'shapes': [
    for (var i = 0; i < _wires; i++)
      {
        'name': 'turn_$i',
        'material': 'cu',
        'type': 'circle',
        'center': [0.005 * i, 0.0],
        'radius': 0.002,
      },
  ],
  'conductors': [
    for (var i = 0; i < _wires; i++)
      {
        'name': 'wire_$i',
        'shapes': ['turn_$i'],
        'direction': i.isEven ? 'positive' : 'negative',
        'coil': 'L',
      },
  ],
});

late ProviderContainer _container;

Future<void> _pump(
  WidgetTester tester, {
  Size size = const Size(412, 780),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final files = MemoryGeometryFiles()
    ..files['/w.json'] = _winding
    ..nextPath = '/w.json';
  _container = ProviderContainer(
    overrides: [
      fieldApiProvider.overrideWithValue(FakeFieldApi()),
      geometryFileSystemProvider.overrideWithValue(files),
    ],
  );
  addTearDown(_container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: _container,
      child: l10nApp(home: const Scaffold(body: GeometryTab())),
    ),
  );
  await _settle(tester);
  await _container.read(geometryProvider.notifier).open();
  await _settle(tester);
  expect(_state().fileError, isNull);
  expect(_state().model.shapes, hasLength(_wires));
  expect(_state().model.conductors, hasLength(_wires));
}

GeometryState _state() => _container.read(geometryProvider);

Future<void> _settle(WidgetTester tester) async {
  await tester.pump(geometryCheckDelay + const Duration(milliseconds: 50));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String key) async {
  final f = find.byKey(Key(key));
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await _settle(tester);
}

Finder _rows(String prefix) => find.byWidgetPredicate((w) {
  final k = w.key;
  return k is ValueKey<String> &&
      k.value.startsWith('$prefix.') &&
      k.value.endsWith('.open');
});

void main() {
  testWidgets('a winding stays a short page with the preview on top', (
    tester,
  ) async {
    await _pump(tester);
    final page = tester
        .stateList<ScrollableState>(find.byType(Scrollable))
        .firstWhere((s) => s.position.axis == Axis.vertical);
    // All 148 entries open were more than 400 screens.
    expect(page.position.maxScrollExtent, lessThan(8 * 780));
    expect(tester.allElements.length, lessThan(10000));
    expect(_rows('geo.shape'), findsNWidgets(8));
    expect(_rows('geo.conductor'), findsNWidgets(8));
    expect(find.text('Formen (74)'), findsOneWidget);
    expect(find.text('Leiter und Spulen (74)'), findsOneWidget);
    final preview = tester.getRect(find.byKey(const Key('geo.preview')));
    expect(preview.bottom, lessThan(780));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the outline jumps to the conductors', (tester) async {
    await _pump(tester);
    await tester.drag(find.byType(GeometryTab), const Offset(0, -60));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tapAt(
      tester.getCenter(find.byKey(const Key('outline.marks'))),
    );
    await tester.pumpAndSettle();
    final card = find.byKey(const Key('outline.card'));
    expect(
      [
        for (final t in tester.widgetList<Text>(
          find.descendant(of: card, matching: find.byType(Text)),
        ))
          t.data,
      ],
      containsAllInOrder([
        'Freie Geometrie',
        'Vorschau',
        'Formen (74)',
        'Leiter und Spulen (74)',
        'Rechnen',
        'Gmsh-Import',
      ]),
    );
    const title = 'Leiter und Spulen (74)';
    await tester.tap(find.descendant(of: card, matching: find.text(title)));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text(title)).dy, closeTo(8, 1));
  });

  testWidgets('a row opens into its card, is selected, and closes again', (
    tester,
  ) async {
    await _pump(tester);
    expect(find.byKey(const Key('geo.shape.3')), findsNothing);
    await _tap(tester, 'geo.shape.3.open');
    expect(find.byKey(const Key('geo.shape.3')), findsOneWidget);
    expect(_state().selected, 3);
    await tester.enterText(find.byKey(const Key('field.geo.shape.3.r')), '1.5');
    await _settle(tester);
    expect(_state().model.shapes[3].radius, closeTo(1.5e-3, 1e-12));
    await _tap(tester, 'geo.shape.3.close');
    expect(find.byKey(const Key('geo.shape.3')), findsNothing);
    expect(find.byKey(const Key('geo.shape.3.open')), findsOneWidget);
  });

  testWidgets('an entry with an invalid input cannot be closed', (
    tester,
  ) async {
    await _pump(tester);
    await _tap(tester, 'geo.shape.3.open');
    final r = find.byKey(const Key('field.geo.shape.3.r'));
    await tester.enterText(r, 'x');
    await _settle(tester);
    expect(_state().valid, isFalse);
    expect(find.byKey(const Key('geo.shape.3.close')), findsNothing);
    await tester.enterText(r, '1');
    await _settle(tester);
    expect(_state().valid, isTrue);
    expect(r, findsOneWidget, reason: 'stays open while typing');
    expect(find.byKey(const Key('geo.shape.3.close')), findsOneWidget);
  });

  testWidgets('"show all" and "show fewer"', (tester) async {
    await _pump(tester);
    await _tap(tester, 'geo.conductor.all');
    expect(_rows('geo.conductor'), findsNWidgets(_wires));
    await _tap(tester, 'geo.conductor.all');
    expect(_rows('geo.conductor'), findsNWidgets(8));
    // Back at the start of the list, not somewhere below it.
    final first = tester.getRect(find.byKey(const Key('geo.conductor.0.open')));
    expect(first.top, inInclusiveRange(0, 780));
  });

  testWidgets('a conductor shows its own shapes, the others on demand', (
    tester,
  ) async {
    await _pump(tester);
    await _tap(tester, 'geo.conductor.2.open');
    final card = find.byKey(const Key('geo.conductor.2'));
    Finder chips() => find.descendant(
      of: card,
      matching: find.byWidgetPredicate(
        (w) =>
            w is FilterChip &&
            '${w.key}'.contains('geo.conductor.2.shape.turn_'),
      ),
    );
    expect(chips(), findsOneWidget);
    await _tap(tester, 'geo.conductor.2.shapes.all');
    expect(chips(), findsNWidgets(_wires));
    await _tap(tester, 'geo.conductor.2.shape.turn_5');
    expect(_state().model.conductors[2].shapes, ['turn_2', 'turn_5']);
  });

  testWidgets('a new shape or conductor is open; deleting one keeps the '
      'others closed', (tester) async {
    await _pump(tester);
    await _tap(tester, 'geo.shape.add.circle');
    expect(find.byKey(const Key('geo.shape.$_wires')), findsOneWidget);
    await _tap(tester, 'geo.conductor.add');
    expect(find.byKey(const Key('geo.conductor.$_wires')), findsOneWidget);
    await _tap(tester, 'geo.conductor.1.open');
    await _tap(tester, 'geo.conductor.1.delete');
    expect(_state().model.conductors[1].name, 'wire_2');
    expect(find.byKey(const Key('geo.conductor.1')), findsNothing);
    expect(find.byKey(const Key('geo.conductor.1.open')), findsOneWidget);
  });

  testWidgets('open conductors stay open when another one is deleted', (
    tester,
  ) async {
    await _pump(tester);
    await _tap(tester, 'geo.conductor.5.open');
    await _tap(tester, 'geo.conductor.1.open');
    await _tap(tester, 'geo.conductor.1.delete');
    expect(_state().model.conductors[4].name, 'wire_5');
    expect(find.byKey(const Key('geo.conductor.4')), findsOneWidget);
    expect(find.byKey(const Key('geo.conductor.1')), findsNothing);
    expect(find.byKey(const Key('geo.conductor.5')), findsNothing);
  });

  testWidgets('an invalid text that is gone does not block the calculation', (
    tester,
  ) async {
    await _pump(tester);
    await _tap(tester, 'geo.shape.add.polygon');
    for (final (key, text) in [
      ('field.geo.shape.$_wires.vertices', '0, 0; 1'),
      // Input of an optional number.
      ('field.geo.material.1.sigma', 'x'),
    ]) {
      final input = find.byKey(Key(key));
      await tester.ensureVisible(input);
      await tester.enterText(input, text);
      await _settle(tester);
      expect(_state().valid, isFalse, reason: key);
      // Takes a conductor with it, so all cards are built again with the last valid values.
      final id = _state().model.shapes.first.id;
      _container.read(geometryProvider.notifier).deleteShape(id);
      await _settle(tester);
      expect(_state().fieldErrors, isEmpty, reason: key);
      expect(_state().valid, isTrue, reason: key);
    }
  });

  testWidgets('added entries do not pile up as open cards', (tester) async {
    await _pump(tester);
    await _tap(tester, 'geo.shape.2.open');
    for (var i = 0; i < 4; i++) {
      await _tap(tester, 'geo.shape.add.circle');
    }
    Finder card(int id) => find.byKey(Key('geo.shape.$id'));
    expect(card(2), findsOneWidget, reason: 'opened by the user');
    expect(card(_wires + 2), findsNothing);
    expect(card(_wires + 3), findsOneWidget);
    // A conductor made on a shape's card is far below it and stays closed.
    final name = _state().model.shapes.last.name;
    _container.read(geometryProvider.notifier).setShapeConductor(name, true);
    await _settle(tester);
    expect(_state().model.conductors, hasLength(_wires + 1));
    expect(find.byKey(const Key('geo.conductor.$_wires')), findsNothing);
  });

  testWidgets('a list built by hand closes its cards beyond eight', (
    tester,
  ) async {
    await _pump(tester);
    await _tap(tester, 'geo.new');
    while (_state().model.shapes.length < 12) {
      await _tap(tester, 'geo.shape.add.circle');
    }
    final ids = [for (final s in _state().model.shapes) s.id];
    expect(
      [
        for (final id in ids)
          if (find.byKey(Key('geo.shape.$id')).evaluate().isNotEmpty) id,
      ],
      [ids.last],
    );
  });

  testWidgets('another model starts with its few entries open', (tester) async {
    await _pump(tester);
    await _tap(tester, 'geo.new');
    expect(_rows('geo.shape'), findsNothing);
    final id = _state().model.shapes.first.id;
    expect(find.byKey(Key('geo.shape.$id')), findsOneWidget);
    expect(find.text('Formen'), findsOneWidget);
  });

  testWidgets('desktop: inputs left, preview right, rows as well', (
    tester,
  ) async {
    await _pump(tester, size: const Size(1600, 1000));
    expect(_rows('geo.shape'), findsNWidgets(8));
    expect(find.byKey(const Key('outline.marks')), findsNothing);
    final preview = tester.getRect(find.byKey(const Key('geo.preview')));
    expect(preview.left, greaterThan(340));
    expect(tester.takeException(), isNull);
  });
}

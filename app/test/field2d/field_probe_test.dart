// Field probe of the 2D field results (v2.14.0) with a fake field bridge (fixtures.dart): a
// click in the 2D image adds a probe with its values from "Rust", probes are numbered,
// removed one by one or all at once, a point outside the model shows the error, the panel
// sits next to the image on the desktop and below it on a phone, and a result without
// probe (F6) says so.
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/field2d/field_controller.dart';
import 'package:jouleon/src/features/field2d/field_page.dart';
import 'package:jouleon/src/features/field2d/geometry_controller.dart';
import 'package:jouleon/src/features/field2d/geometry_files.dart';
import 'package:jouleon/src/features/field2d/geometry_tab.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/widgets/field_map_view.dart';
import 'package:material_ui/material_ui.dart';

import '../support/l10n.dart';
import '../support/rust_library.dart';
import 'fixtures.dart';

late ProviderContainer container;

Future<FakeFieldApi> pumpTemplates(
  WidgetTester tester, {
  Size size = const Size(1600, 1800),
}) async {
  tester.view.physicalSize = size;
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
      child: l10nApp(home: const Scaffold(body: FieldTemplatesTab())),
    ),
  );
  await tester.ensureVisible(find.byKey(const Key('field.compute')));
  await tester.tap(find.byKey(const Key('field.compute')));
  await tester.pumpAndSettle();
  return api;
}

String text(WidgetTester tester, String key) =>
    tester.widget<Text>(find.byKey(Key(key))).data!;

/// Clicks the 2D image of [prefix] at [offset] from its centre (px) and waits for the probe
/// (a single click waits out the double-click timeout of the zoom reset).
Future<void> clickImage(
  WidgetTester tester,
  Offset offset, {
  String prefix = 'field',
}) async {
  final image = find.descendant(
    of: find.byKey(Key('$prefix.view')),
    matching: find.byKey(const Key('field.image')),
  );
  await tester.ensureVisible(image);
  await tester.pumpAndSettle();
  await tester.tapAt(tester.getCenter(image) + offset);
  await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 20));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  testWidgets('clicks add numbered probes; remove one, then clear all', (
    tester,
  ) async {
    final api = await pumpTemplates(tester);
    expect(find.byKey(const Key('field.probe.panel')), findsOneWidget);
    expect(find.byKey(const Key('field.markers')), findsNothing);

    // The grid map is 1 mm wide; 100 px left of the centre lies in its left half.
    await clickImage(tester, const Offset(-100, 0));
    expect(api.probeOpens, ['eddy']);
    final h = api.probeHandles.single;
    final (x, y) = h.points.single;
    expect(x, inInclusiveRange(0, 0.5e-3));
    expect(y, closeTo(0.5e-3, 0.05e-3));
    expect(text(tester, 'field.probe.1.point'), startsWith('1: x = '));
    expect(text(tester, 'field.probe.1.region'), 'Region 0');
    // Eddy currents: peak phasors as Re + j·Im, |B̂| as Rust gives it.
    expect(text(tester, 'field.probe.1.value.0'), endsWith('− j·2 µWb/m'));
    expect(text(tester, 'field.probe.1.value.1'), 'B̂_x = 3 mT + j·1 mT');
    expect(text(tester, 'field.probe.1.value.2'), 'B̂_y = 4 mT + j·0 T');
    expect(text(tester, 'field.probe.1.value.3'), '|B̂| = 5 mT');
    expect(find.byKey(const Key('field.markers')), findsOneWidget);

    // A second probe at the centre: same session, region with name and material.
    await clickImage(tester, Offset.zero);
    expect(api.probeOpens, ['eddy']);
    expect(h.points, hasLength(2));
    expect(text(tester, 'field.probe.2.region'), 'Region: Kern (Ferrit)');
    var markers = tester
        .widget<FieldMapView>(find.byKey(const Key('field.view')))
        .markers;
    expect([for (final m in markers) m.label], ['1', '2']);

    await tester.tap(find.byKey(const Key('field.probe.1.remove')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('field.probe.1')), findsNothing);
    expect(find.byKey(const Key('field.probe.2')), findsOneWidget);
    markers = tester
        .widget<FieldMapView>(find.byKey(const Key('field.view')))
        .markers;
    expect([for (final m in markers) m.label], ['2']);

    await tester.tap(find.byKey(const Key('field.probe.clear')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('field.probe.2')), findsNothing);
    expect(find.byKey(const Key('field.markers')), findsNothing);
    // Numbering starts again.
    await clickImage(tester, Offset.zero);
    expect(find.byKey(const Key('field.probe.1')), findsOneWidget);

    // A new solve gets new probes: the old session is freed.
    await tester.tap(find.byKey(const Key('field.compute')));
    await tester.pumpAndSettle();
    expect(h.disposed, isTrue);
    expect(find.byKey(const Key('field.probe.1')), findsNothing);
  });

  testWidgets('a point outside the model shows the error and adds nothing', (
    tester,
  ) async {
    await pumpTemplates(tester);
    // The top edge of the image lies above the 1 mm square.
    final image = find.descendant(
      of: find.byKey(const Key('field.view')),
      matching: find.byKey(const Key('field.image')),
    );
    final half = tester.getSize(image).height / 2;
    await clickImage(tester, Offset(0, -half + 2));
    expect(text(tester, 'field.probe.error'), startsWith('Feldsonde: '));
    expect(find.byKey(const Key('field.probe.1')), findsNothing);
    // The next probe inside works and clears the error.
    await clickImage(tester, Offset.zero);
    expect(find.byKey(const Key('field.probe.error')), findsNothing);
    expect(find.byKey(const Key('field.probe.1')), findsOneWidget);
  });

  testWidgets('desktop: panel beside the image; phone: below it', (
    tester,
  ) async {
    await pumpTemplates(tester);
    final view = find.byKey(const Key('field.view'));
    final panel = find.byKey(const Key('field.probe.panel'));
    expect(
      tester.getTopLeft(panel).dx,
      greaterThan(tester.getRect(view).right),
    );

    await pumpTemplates(tester, size: const Size(390, 2400));
    await clickImage(tester, Offset.zero);
    expect(find.byKey(const Key('field.probe.1')), findsOneWidget);
    expect(
      tester.getTopLeft(panel).dy,
      greaterThan(tester.getRect(view).bottom),
    );
    expect(tester.takeException(), isNull);
  });

  group('geometry tab', () {
    Future<FakeFieldApi> pumpGeometry(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1600, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = FakeFieldApi();
      container = ProviderContainer(
        overrides: [
          fieldApiProvider.overrideWithValue(api),
          geometryFileSystemProvider.overrideWithValue(MemoryGeometryFiles()),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: l10nApp(home: const Scaffold(body: GeometryTab())),
        ),
      );
      await tester.pump(geometryCheckDelay + const Duration(milliseconds: 50));
      await tester.pumpAndSettle();
      return api;
    }

    Future<void> tapKey(WidgetTester tester, String key) async {
      final f = find.byKey(Key(key));
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    testWidgets('F2 result is probed with the model of its solve', (
      tester,
    ) async {
      final api = await pumpGeometry(tester);
      await tapKey(tester, 'geo.solve');
      await clickImage(tester, Offset.zero, prefix: 'geo');
      expect(api.probeOpens, ['custom']);
      expect(text(tester, 'geo.probe.1.value.0'), startsWith('A_z = '));
      expect(text(tester, 'geo.probe.1.value.3'), '|B| = 5 mT');
      await tester.tap(find.byKey(const Key('geo.probe.1.remove')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('geo.probe.1')), findsNothing);
    });

    testWidgets('F6 result has no probe and says so', (tester) async {
      final api = await pumpGeometry(tester);
      await tapKey(tester, 'geo.solveKind');
      await tester.tap(find.text('Wärmeleitung T (F6)').last);
      await tester.pumpAndSettle();
      await tapKey(tester, 'geo.solve');
      expect(find.byKey(const Key('geo.probe.unsupported')), findsOneWidget);
      expect(find.byKey(const Key('geo.probe.panel')), findsNothing);
      await clickImage(tester, Offset.zero, prefix: 'geo');
      expect(api.probeOpens, isEmpty);
    });
  });
}

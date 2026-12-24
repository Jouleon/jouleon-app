// The view of the switching edge against the real Rust library: an edge picked in the plot of a
// schematic run, the double-pulse test, and the devices of the user. The physics is verified in
// `jouleon-core`; here the numbers must reach the page.
//
// Needs the native library built first, see test/support/rust_library.dart.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/plot/plot_controller.dart';
import 'package:jouleon/src/features/plot/plot_page.dart';
import 'package:jouleon/src/features/schematic/schematic_run.dart';
import 'package:jouleon/src/features/switching/detailed_devices.dart';
import 'package:jouleon/src/features/switching/switching_controller.dart';
import 'package:jouleon/src/features/switching/switching_page.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/rust/schematic.dart';
import 'package:jouleon/src/shell/app_view.dart';
import 'package:jouleon/src/widgets/line_plot.dart';
import 'package:material_ui/material_ui.dart';

import '../support/l10n.dart';
import '../support/rust_library.dart';

class _Store implements DetailedDeviceStore {
  String? json;

  @override
  Future<String?> load() async => json;

  @override
  Future<void> save(String json) async => this.json = json;
}

const _example = 'example-detailed-sic-1200v';

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  Future<(ProviderContainer, _Store)> pump(
    WidgetTester tester, {
    String? json,
    Widget home = const SwitchingPage(),
  }) async {
    tester.view.physicalSize = const Size(1200, 1900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = _Store()..json = json;
    final container = ProviderContainer(
      overrides: [detailedDeviceStoreProvider.overrideWithValue(store)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: l10nApp(home: home),
      ),
    );
    await tester.pumpAndSettle();
    return (container, store);
  }

  /// Lets the calculation in Rust finish.
  Future<void> finish(WidgetTester tester, ProviderContainer c) async {
    for (var i = 0; i < 1000; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      if (!c.read(switchingProvider).running) break;
    }
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final f = find.byKey(Key(key));
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pump();
  }

  Future<void> enter(WidgetTester tester, String key, String text) async {
    final f = find.descendant(
      of: find.byKey(Key(key), skipOffstage: false),
      matching: find.byType(TextField, skipOffstage: false),
      matchRoot: true,
      skipOffstage: false,
    );
    await tester.ensureVisible(f);
    await tester.enterText(f, text);
    await tester.pump();
  }

  /// Simulates the example schematic with the editor's run.
  Future<void> simulate(WidgetTester tester, ProviderContainer c) async {
    final doc = schematicFromJson(
      json: File(
        '../jouleon-ffi/tests/shared/jouleon-io/data/schematic_buck.jsch.json',
      ).readAsStringSync(),
    );
    await tester.runAsync(
      () => c
          .read(schematicRunProvider.notifier)
          .startWith(
            doc,
            const SchematicSimDto(
              analysis: SchematicAnalysis.transient,
              tStop: 20e-6,
              hMax: 0.1e-6,
              dcStart: false,
            ),
          ),
    );
    expect(c.read(schematicRunProvider).phase, SchematicRunPhase.done);
    await tester.pumpAndSettle();
  }

  testWidgets('a tap in the plot looks closer at the next edge', (
    tester,
  ) async {
    final views = <AppView>[];
    final (c, _) = await pump(
      tester,
      home: ViewHost(
        open: views.add,
        openHelp: (_) {},
        child: const Row(
          children: [
            Expanded(child: PlotPage()),
            SizedBox(width: 560, child: SwitchingPage()),
          ],
        ),
      ),
    );
    // Nothing simulated yet.
    expect(find.byKey(const Key('switching.noEdge')), findsOneWidget);
    expect(find.byKey(const Key('plot.pickEdge')), findsNothing);
    await simulate(tester, c);
    c.read(plotControllerProvider.notifier).setSource(PlotSourceKind.schematic);
    await tester.pumpAndSettle();

    await tap(tester, 'plot.pickEdge');
    await tester.pumpAndSettle();
    final plot = find.byType(LinePlot).first;
    await tester.tapAt(tester.getCenter(plot));
    // A tap waits for a possible double tap.
    await tester.pump(const Duration(milliseconds: 500));
    expect(views, [AppView.switching]);
    await finish(tester, c);
    final s = c.read(switchingProvider);
    expect(s.error, isNull);
    final edge = s.edgeResult!.edge;
    expect(edge.t, inInclusiveRange(0, 20e-6));
    expect(find.byKey(const Key('switching.edgeResult')), findsOneWidget);
    expect(find.byKey(const Key('switching.outdated')), findsNothing);
    for (final q in ['V_DS', 'I_D', 'V_GS']) {
      final p = tester.widget<LinePlot>(find.byKey(Key('switching.plot.$q')));
      expect(p.series, isNotEmpty, reason: q);
      expect(p.xStart, lessThan(0));
    }

    // Next edge: calculated at once.
    await tap(tester, 'switching.next');
    await finish(tester, c);
    expect(c.read(switchingProvider).edgeResult!.edge.index, edge.index + 1);

    // A new run: the picked edge is gone, the old curves are marked.
    await simulate(tester, c);
    expect(find.byKey(const Key('switching.outdated')), findsOneWidget);
  });

  testWidgets('double pulse: energies, curves of both edges, errors', (
    tester,
  ) async {
    final (c, _) = await pump(tester);
    await tester.tap(find.text('Doppelpuls-Test'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('switching.noEdge')), findsNothing);
    await tap(tester, 'switching.start');
    await finish(tester, c);
    expect(c.read(switchingProvider).error, isNull);
    final r = c.read(switchingProvider).pulseResult!.test;
    expect(r.figuresOn.energy, inExclusiveRange(20e-6, 2e-3));
    expect(r.figuresOff.vDsPeak, greaterThan(800));
    expect(find.byKey(const Key('switching.energies')), findsOneWidget);
    LinePlot vds() =>
        tester.widget<LinePlot>(find.byKey(const Key('switching.plot.V_DS')));
    double last() =>
        vds().series.first.decimate(vds().xStart, vds().xEnd, 100).y.last;
    expect(last(), lessThan(10));
    await tester.ensureVisible(find.byKey(const Key('switching.pulseEdge')));
    await tester.tap(find.text('Ausschalten').last);
    await tester.pumpAndSettle();
    expect(last(), greaterThan(700));

    // Another input: the result is marked; a value that cannot be calculated clears it.
    await enter(tester, 'switching.lLoop', '0');
    await tap(tester, 'switching.start');
    await finish(tester, c);
    expect(
      tester.widget<Text>(find.byKey(const Key('switching.error'))).data,
      contains('l_loop muss größer als 0 sein'),
    );
    expect(find.byKey(const Key('switching.pulseResult')), findsNothing);
  });

  testWidgets('a device is added, changed and deleted', (tester) async {
    final (c, store) = await pump(tester);
    expect(
      tester
          .widget<Text>(find.byKey(const Key('switching.device.source')))
          .data,
      contains('erfundenen Werten'),
    );
    expect(find.byKey(const Key('switching.device.edit')), findsNothing);
    await tap(tester, 'switching.device.new');
    await tester.pumpAndSettle();

    String error() => tester
        .widget<Text>(find.byKey(const Key('switching.device.error')))
        .data!;
    Future<void> save() async {
      await tester.tap(find.byKey(const Key('switching.device.save')));
      await tester.pumpAndSettle();
    }

    await enter(tester, 'switching.device.id', 'part-1');
    await enter(tester, 'switching.device.r_g_int', 'x');
    await save();
    expect(error(), 'In den markierten Feldern fehlt eine Zahl.');
    await enter(tester, 'switching.device.r_g_int', '1,5');
    await save();
    // The datasheet is required for a real part.
    expect(error(), isNot(contains('markierten')));
    for (final k in ['title', 'manufacturer', 'revision', 'page', 'by']) {
      await enter(tester, 'switching.device.$k', 'x');
    }
    // V_DS of the first row above that of the second.
    await enter(tester, 'switching.device.cap.0.0', '20');
    await save();
    expect(
      error(),
      'Kapazitäten: Die Spannungen müssen von Zeile zu Zeile steigen.',
    );
    expect(store.json, isNull);
    await enter(tester, 'switching.device.cap.0.0', '0');
    await save();
    expect(find.byKey(const Key('switching.device.save')), findsNothing);
    expect(store.json, contains('"part-1"'));
    expect(c.read(switchingProvider).deviceId, 'part-1');
    final d = c.read(detailedDevicesProvider).value!.single;
    expect(d.rGInt, 1.5);
    expect(d.body!.recovery, isNotNull);

    // A name that is taken.
    await tap(tester, 'switching.device.new');
    await tester.pumpAndSettle();
    await enter(tester, 'switching.device.id', _example);
    await save();
    expect(error(), 'Die ID „$_example“ gibt es schon.');
    await tester.tap(find.byKey(const Key('switching.device.cancel')));
    await tester.pumpAndSettle();

    await tap(tester, 'switching.device.edit');
    await tester.pumpAndSettle();
    await tap(tester, 'switching.device.hasBody');
    await save();
    expect(c.read(detailedDevicesProvider).value!.single.body, isNull);

    await tap(tester, 'switching.device.delete');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('switching.device.deleteConfirm')));
    await tester.pumpAndSettle();
    expect(c.read(detailedDevicesProvider).value, isEmpty);
  });

  testWidgets('the view and the dialog fit a phone', (tester) async {
    await pump(tester);
    tester.view.physicalSize = const Size(360, 740);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Doppelpuls-Test'));
    await tester.pumpAndSettle();
    await tap(tester, 'switching.device.new');
    await tester.pumpAndSettle();
    await tap(tester, 'switching.device.more');
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const Key('switching.device.r_f_tc')),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a file that cannot be read is not overwritten', (tester) async {
    final (_, store) = await pump(tester, json: '{"format_version": 9}');
    expect(
      find.byKey(const Key('switching.device.unreadable')),
      findsOneWidget,
    );
    final add = find.byKey(const Key('switching.device.new'));
    expect(tester.widget<TextButton>(add).onPressed, isNull);
    expect(store.json, '{"format_version": 9}');
  });
}

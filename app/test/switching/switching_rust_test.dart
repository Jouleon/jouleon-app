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
import 'package:jouleon/src/rust/detail.dart';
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

/// Invented datasheet values as a German user types them.
const _values = {
  'v_ds_max': '1,2k',
  'r_ds_on_25': '40m',
  'v_gs_on': '15',
  'r_ds_on_tc': '0,005',
  'v_gs_1': '8',
  'i_d_1': '35',
  'v_gs_2': '11',
  'i_d_2': '105',
  'cap.0.0': '20',
  'cap.0.1': '2,4n',
  'cap.0.2': '1,9n',
  'cap.0.3': '400p',
  'cap.1.0': '10',
  'cap.1.1': '2,1n',
  'cap.1.2': '900p',
  'cap.1.3': '100p',
  'r_g_int': 'x',
  'v_f0': '2,5',
  'r_f': '20m',
  'i_f': '30',
  'di_dt': '2G',
  'q_rr': '100n',
  'i_rm': '12',
  'l_d': '3n',
  'l_s': '5n',
  'l_g': '5n',
};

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
    Locale locale = const Locale('de'),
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
        child: l10nApp(home: home, locale: locale),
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

    // Next edge: at another time, calculated at once.
    await tap(tester, 'switching.next');
    await finish(tester, c);
    final next = c.read(switchingProvider).edgeResult!.edge;
    expect(next.t, greaterThan(edge.t + 1e-9));

    // Cancelled: the old curves stay, a late result is dropped.
    await tap(tester, 'switching.previous');
    expect(c.read(switchingProvider).running, isTrue);
    final cancel = find.byKey(const Key('switching.cancel'));
    await tester.ensureVisible(cancel);
    await tester.pump();
    await tester.tap(cancel);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 500)),
    );
    await tester.pumpAndSettle();
    expect(c.read(switchingProvider).running, isFalse);
    expect(c.read(switchingProvider).edgeResult!.edge, next);
    expect(find.byKey(const Key('switching.outdated')), findsOneWidget);

    // A setting that changes while a run is in progress: the result has the old one.
    await tap(tester, 'switching.start');
    expect(c.read(switchingProvider).running, isTrue);
    c
        .read(switchingProvider.notifier)
        .set(c.read(switchingProvider).copyWith(lStray: 20e-9));
    await finish(tester, c);
    expect(c.read(switchingProvider).edgeResult!.edge.t, closeTo(edge.t, 1e-9));
    expect(find.byKey(const Key('switching.outdated')), findsOneWidget);
    await tap(tester, 'switching.start');
    await finish(tester, c);
    expect(find.byKey(const Key('switching.outdated')), findsNothing);

    // A new run: the curves are marked, also when the edge looks the same.
    await tap(tester, 'switching.next');
    await finish(tester, c);
    final chosen = c.read(chosenEdgeProvider)!;
    await simulate(tester, c);
    final now = c.read(chosenEdgeProvider)!;
    expect(identical(now.source, chosen.source), isFalse);
    expect(find.byKey(const Key('switching.outdated')), findsOneWidget);

    // An error clears the curves.
    await enter(tester, 'switching.tAfter', '0');
    await tap(tester, 'switching.start');
    await finish(tester, c);
    expect(
      tester.widget<Text>(find.byKey(const Key('switching.error'))).data,
      'Fenster danach muss größer als 0 sein.',
    );
    expect(find.byKey(const Key('switching.edgeResult')), findsNothing);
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
    // More than turn-on and recovery alone; the other MOSFET goes above its rating here.
    expect(r.loss, greaterThan(r.figuresOn.energy + r.eRec));
    expect(
      find.textContaining('Anderer MOSFET: Die Spannungsspitze'),
      findsOneWidget,
    );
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
      contains('Streuinduktivität der Schleife muss größer als 0 sein'),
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

    // No value of another part gets the new name: the fields are empty.
    await enter(tester, 'switching.device.id', 'part-1');
    await save();
    expect(error(), 'In den markierten Feldern fehlt eine Zahl.');
    for (final MapEntry(:key, :value) in _values.entries) {
      await enter(tester, 'switching.device.$key', value);
    }
    await save();
    expect(error(), 'In den markierten Feldern fehlt eine Zahl.');
    await enter(tester, 'switching.device.r_g_int', '1,5');
    await save();
    // The datasheet is required for a real part.
    expect(error(), 'Titel des Datenblatts: Bitte ausfüllen.');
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
    expect(d.body!.recovery!.qRr, 100e-9);
    // Two of the five offered rows are filled in.
    expect(d.capacitances.map((r) => r.cOss), [1.9e-9, 900e-12]);

    // A name that is taken.
    await tap(tester, 'switching.device.new');
    await tester.pumpAndSettle();
    for (final k in ['title', 'manufacturer', 'v_ds_max']) {
      final f = find.byKey(Key('switching.device.$k'));
      expect(tester.widget<TextField>(f).controller!.text, isEmpty, reason: k);
    }
    for (final MapEntry(:key, :value) in _values.entries) {
      await enter(tester, 'switching.device.$key', value);
    }
    await enter(tester, 'switching.device.r_g_int', '1,5');
    await enter(tester, 'switching.device.cap.0.0', '0');
    await enter(tester, 'switching.device.id', _example);
    await save();
    expect(error(), 'Die ID „$_example“ gibt es schon.');
    await tester.tap(find.byKey(const Key('switching.device.cancel')));
    await tester.pumpAndSettle();

    await tap(tester, 'switching.device.edit');
    await tester.pumpAndSettle();
    await tap(tester, 'switching.device.hasBody');
    // A wrong value among the hidden ones opens them.
    await tap(tester, 'switching.device.more');
    await tester.pumpAndSettle();
    await enter(tester, 'switching.device.alpha', 'x');
    final more = find.text('Weitere Werte');
    await tester.ensureVisible(more);
    await tester.pumpAndSettle();
    await tester.tap(more);
    await tester.pumpAndSettle();
    final alpha = find.byKey(const Key('switching.device.alpha'));
    expect(alpha.hitTestable(), findsNothing);
    await save();
    expect(error(), 'In den markierten Feldern fehlt eine Zahl.');
    await tester.ensureVisible(alpha);
    await tester.pumpAndSettle();
    expect(alpha.hitTestable(), findsOneWidget);
    await enter(tester, 'switching.device.alpha', '1,6');
    await save();
    expect(c.read(detailedDevicesProvider).value!.single.body, isNull);

    await tap(tester, 'switching.device.delete');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('switching.device.deleteConfirm')));
    await tester.pumpAndSettle();
    expect(c.read(detailedDevicesProvider).value, isEmpty);
  });

  testWidgets('a built-in real part shows its limits in German', (
    tester,
  ) async {
    final (c, _) = await pump(tester);
    final limits = find.byKey(const Key('switching.device.limits'));
    expect(limits, findsNothing);
    final parts = c
        .read(detailedDeviceChoicesProvider)
        .where((d) => d.source != null)
        .toList();
    expect(parts.map((d) => d.id), containsAll(['G3R40MT12K', 'G3F25MT06K']));
    for (final d in parts) {
      final ctl = c.read(switchingProvider.notifier);
      ctl.set(c.read(switchingProvider).copyWith(deviceId: d.id));
      await tester.pumpAndSettle();
      final text = tester.widget<Text>(limits).data!;
      expect(text, startsWith('SiC-MOSFET von GeneSiC'), reason: d.id);
      expect(text, contains('zu niedrig'), reason: d.id);
      expect(find.byKey(const Key('switching.device.edit')), findsNothing);
    }
  });

  testWidgets(
    'an own device takes the place of a built-in one of the same name',
    (tester) async {
      final builtin = detailedDevicesBuiltin().firstWhere(
        (d) => d.id == 'G3R40MT12K',
      );
      // Stored before the library had the part.
      final (c, store) = await pump(
        tester,
        json: detailedDevicesToJson(devices: [builtin]),
      );
      expect(
        c.read(detailedDeviceChoicesProvider).where((d) => d.id == builtin.id),
        hasLength(1),
      );
      final ctl = c.read(switchingProvider.notifier);
      ctl.set(c.read(switchingProvider).copyWith(deviceId: builtin.id));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('switching.device.limits')), findsNothing);
      await tap(tester, 'switching.device.edit');
      await tester.pumpAndSettle();
      await enter(tester, 'switching.device.r_g_int', '7,5');
      await tester.tap(find.byKey(const Key('switching.device.save')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('switching.device.save')), findsNothing);
      expect(c.read(detailedDevicesProvider).value!.single.rGInt, 7.5);

      // Another name of a built-in part is still taken.
      await tap(tester, 'switching.device.edit');
      await tester.pumpAndSettle();
      await enter(tester, 'switching.device.id', 'G3F25MT06K');
      await tester.tap(find.byKey(const Key('switching.device.save')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Text>(find.byKey(const Key('switching.device.error')))
            .data,
        'Die ID „G3F25MT06K“ gibt es schon.',
      );
      await tester.tap(find.byKey(const Key('switching.device.cancel')));
      await tester.pumpAndSettle();

      // Deleted: the built-in one is back.
      await c.read(detailedDevicesProvider.notifier).remove(builtin.id);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('switching.device.limits')), findsOneWidget);
      expect(store.json, isNot(contains(builtin.id)));
    },
  );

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

  testWidgets('the double pulse in English', (tester) async {
    final (c, _) = await pump(tester, locale: const Locale('en'));
    expect(find.text('$_example (example)'), findsWidgets);
    await tester.tap(find.text('Double-pulse test'));
    await tester.pumpAndSettle();
    await enter(tester, 'switching.iLoad', '20.5');
    await tap(tester, 'switching.start');
    await finish(tester, c);
    expect(c.read(switchingProvider).error, isNull);
    expect(c.read(switchingProvider).iLoad, 20.5);
    expect(find.textContaining('Loss per period'), findsOneWidget);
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

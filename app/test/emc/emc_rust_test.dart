import 'dart:convert';
// The EMC view against the real Rust library: insert an artificial network, calculate, compare
// with limits and a measured file, and keep the settings with the project. The levels are
// verified in `jouleon-core` and `jouleon-io` (ngspice); here they must reach the page.
//
// Needs the native library built first, see test/support/rust_library.dart.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:jouleon/src/features/emc/emc_controller.dart';
import 'package:jouleon/src/features/emc/emc_page.dart';
import 'package:jouleon/src/features/emc/emc_trade_off.dart';
import 'package:jouleon/src/features/emc/emission_chart.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/schematic/circuit_controller.dart'
    show withEmc;
import 'package:jouleon/src/features/schematic/schematic_api.dart';
import 'package:jouleon/src/features/schematic/schematic_controller.dart';
import 'package:jouleon/src/features/schematic/schematic_model.dart';
import 'package:jouleon/src/features/schematic/schematic_project.dart';
import 'package:jouleon/src/features/schematic/schematic_run.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/emc.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/rust/passive_loss.dart';
import 'package:jouleon/src/rust/schematic.dart';
import 'package:jouleon/src/shell/app_view.dart';
import 'package:jouleon/src/shell/side_tabs.dart';
import 'package:jouleon/src/widgets/line_plot.dart';
import 'package:material_ui/material_ui.dart';

import '../support/l10n.dart';
import '../support/rust_library.dart';

class _Files implements SchematicFileSystem {
  final written = <String, String>{};

  @override
  Future<String?> pickOpen(SchematicFileKind kind) async => null;

  @override
  Future<String?> pickSave(
    SchematicFileKind kind, {
    required String suggestedName,
  }) async => suggestedName;

  @override
  Future<String> read(String path) async => written[path]!;

  @override
  Future<void> write(String path, String contents) async =>
      written[path] = contents;
}

/// Shows a given result.
class _GivenResult extends EmcController {
  void show(EmissionResultDto result) => state = EmcState(result: result);
}

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  // Readable pictures, see [shot].
  setUpAll(() async {
    final dir = Platform.environment['JOULEON_FONTS'];
    if (dir == null) return;
    for (final (family, file) in const [
      ('Roboto', 'Roboto-Regular.ttf'),
      ('MaterialIcons', 'MaterialIcons-Regular.otf'),
    ]) {
      final bytes = File('$dir/$file').readAsBytesSync();
      final loader = FontLoader(family)
        ..addFont(Future.value(ByteData.sublistView(bytes)));
      await loader.load();
    }
  });

  late _Files files;
  EmcFile? picked;

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    Size size = const Size(1100, 3600),
    Locale locale = const Locale('de'),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    files = _Files();
    picked = null;
    final c = ProviderContainer(
      overrides: [
        schematicFileSystemProvider.overrideWithValue(files),
        emcFilePickerProvider.overrideWithValue(() async => picked),
        emcProvider.overrideWith(_GivenResult.new),
      ],
    );
    addTearDown(c.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: l10nApp(
          home: const RepaintBoundary(key: Key('test.shot'), child: EmcPage()),
          locale: locale,
        ),
      ),
    );
    await tester.pumpAndSettle();
    return c;
  }

  Future<void> openExample(WidgetTester tester, ProviderContainer c) async {
    c
        .read(projectProvider.notifier)
        .open(
          File('assets/examples/emc-half-bridge.jouleon').readAsStringSync(),
          'emc-half-bridge.jouleon',
        );
    expect(c.read(schematicProjectLinkProvider).followProject(), isTrue);
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final f = find.byKey(Key(key));
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pump();
  }

  /// Types [text] into the field [key] and leaves it.
  Future<void> enter(WidgetTester tester, String key, String text) async {
    final f = find.descendant(
      of: find.byKey(Key(key)),
      matching: find.byType(EditableText),
    );
    await tester.ensureVisible(f);
    await tester.enterText(f, text);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
  }

  Future<void> finish(WidgetTester tester, ProviderContainer c) async {
    await tester.pump();
    for (var i = 0; i < 3000; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      if (!c.read(emcProvider).running) break;
    }
    await tester.pumpAndSettle();
  }

  Future<void> calculate(WidgetTester tester, ProviderContainer c) async {
    await tap(tester, 'emc.start');
    await finish(tester, c);
  }

  /// `JOULEON_SHOTS=<folder>` writes pictures of the page for a look by eye.
  Future<void> shot(WidgetTester tester, String name) async {
    final dir = Platform.environment['JOULEON_SHOTS'];
    if (dir == null) return;
    final b = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const Key('test.shot')),
    );
    await tester.runAsync(() async {
      final image = await b.toImage(pixelRatio: 1.5);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$dir/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  EmcSettingsDto stored(ProviderContainer c) => emcSettingsFromJson(
    json: c.read(projectProvider).project.study.circuit!.analysis.emcJson,
  );

  testWidgets('example: curve, limits, notes and a measured curve', (
    tester,
  ) async {
    final c = await pump(tester);
    expect(find.byKey(const Key('emc.noCircuit')), findsOneWidget);
    await openExample(tester, c);
    expect(find.textContaining('LISN1 mit 50 µH'), findsOneWidget);
    expect(stored(c).edges!.device!.id, 'example-detailed-sic-1200v');

    // Ideal switches are quick; the choice is stored with the project.
    await tester.tap(find.text('Ideale Schalter'));
    await tester.pumpAndSettle();
    expect(stored(c).edges, isNull);
    await calculate(tester, c);
    final s = c.read(emcProvider);
    expect(s.error, isNull);
    final r = s.result!;
    expect(r.f0, closeTo(100e3, 1));
    final chart = tester.widget<LinePlot>(find.byType(LinePlot));
    // Two lines and the two detectors of class A.
    expect(chart.series, hasLength(4));
    expect(
      [
        for (final x in chart.series)
          if (x.dashed) x.label,
      ],
      [
        'CISPR 11 (EN 55011), Gruppe 1, Klasse A, Quasi-Spitze',
        'CISPR 11 (EN 55011), Gruppe 1, Klasse A, Mittelwert',
      ],
    );
    // The chart shows the level of Rust at its frequency.
    final shown = chart.series.first.decimate(chart.xStart, chart.xEnd, 800);
    expect(math.pow(10, shown.x[0]), closeTo(r.f[0], 1e-3));
    expect(shown.y[0], r.line1[0]);
    for (final d in ['quasiPeak', 'average']) {
      expect(
        find.byKey(Key('emc.margins.cispr11-group1-class-a.$d')),
        findsOneWidget,
      );
    }
    expect(find.byKey(const Key('emc.note.ideal_edges')), findsOneWidget);
    expect(find.byKey(const Key('emc.calculatedOnly')), findsOneWidget);
    expect(find.byKey(const Key('emc.outdated')), findsNothing);

    // The modes as further curves, class B in place of class A: the result is out of date.
    await tap(tester, 'emc.trace.common');
    await tap(tester, 'emc.limit.cispr11-group1-class-b');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('emc.outdated')), findsOneWidget);
    expect(stored(c).limits, hasLength(2));

    // A file without a unit asks for it.
    picked = (name: 'receiver.csv', text: '0.15;60,5\n1;55\n30;40\n');
    await tap(tester, 'emc.measurement.load');
    await tester.pumpAndSettle();
    await tap(tester, 'emc.unit.MHz');
    await tester.pumpAndSettle();
    final m = c.read(emcProvider).measurement!;
    expect(m.curves.single.f, [150e3, 1e6, 30e6]);
    expect(find.text('receiver.csv'), findsOneWidget);
    await shot(tester, 'emc-ideal');
    await tester.tap(find.byTooltip('Messkurve entfernen'));
    await tester.pumpAndSettle();
    expect(c.read(emcProvider).measurement, isNull);

    // An own limit is stored with the project; its file names no level.
    picked = (name: 'house.csv', text: 'f (MHz);QP (dBµV)\n0,15;60\n30;50\n');
    await tap(tester, 'emc.limit.own');
    await tester.pumpAndSettle();
    expect(stored(c).ownLimits.single.name, 'house');

    await tap(tester, 'emc.spice');
    await tester.pumpAndSettle();
    expect(files.written.values.single, contains('.end'));
    expect(files.written.keys.single, endsWith('-emc.cir'));
  });

  testWidgets('readings of a receiver: one curve per detector', (tester) async {
    final c = await pump(tester);
    await openExample(tester, c);
    Float64List levels(double level) => Float64List.fromList([level, level]);
    EmissionReadingDto reading(double level) => EmissionReadingDto(
      line1: levels(level),
      line2: levels(level),
      common: levels(level),
      differential: levels(level),
    );
    EmissionResultDto result({required bool receiver}) => EmissionResultDto(
      f0: receiver ? 50 : 100e3,
      f: Float64List.fromList([150e3, 30e6]),
      line1: levels(70),
      line2: levels(70),
      common: levels(70),
      differential: levels(70),
      quasiPeak: receiver ? reading(60) : null,
      average: receiver ? reading(40) : null,
      limits: const [],
      margins: const [],
      notes: const [],
      devices: const [],
      passives: const [],
      lossW: 0,
    );
    final ctl = c.read(emcProvider.notifier) as _GivenResult
      ..show(result(receiver: false));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('emc.detector')), findsNothing);
    ctl.show(result(receiver: true));
    await tester.pumpAndSettle();
    double shown() {
      final chart = tester.widget<LinePlot>(find.byKey(const Key('emc.chart')));
      return chart.series.first.decimate(chart.xStart, chart.xEnd, 9).y.first;
    }

    expect(shown(), 70);
    await tap(tester, 'emc.detector');
    for (final (name, level) in [
      ('Quasi-Spitzenwert', 60),
      ('Mittelwert', 40),
    ]) {
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
      expect(shown(), level);
    }
    expect(find.byKey(const Key('emc.receiver')), findsOneWidget);
  });

  testWidgets('real edges reach the page', (tester) async {
    final c = await pump(tester);
    await openExample(tester, c);
    await calculate(tester, c);
    expect(c.read(emcProvider).error, isNull);
    expect(find.byKey(const Key('emc.note.ideal_edges')), findsNothing);
    await tap(tester, 'emc.trace.common');
    await tap(tester, 'emc.trace.differential');
    await tester.pumpAndSettle();
    await shot(tester, 'emc-real');
  }, timeout: const Timeout(Duration(minutes: 3)));

  testWidgets('limits of another network, unknown limits, own MOSFET values', (
    tester,
  ) async {
    final c = await pump(tester);
    final project = jsonDecode(
      File(
        '../jouleon-ffi/tests/shared/jouleon-io/data/v16_emc_half_bridge.jouleon',
      ).readAsStringSync(),
    );
    final emc = project['study']['analysis']['emc'] as Map<String, dynamic>;
    // The limits are for 50 µH, the network has 5 µH. The third comes from a newer version.
    emc['limits'] = [
      'cispr11-group1-class-a',
      'cispr11-group1-class-b',
      'cispr99-class-z',
    ];
    final device = emc['edges']['device'];
    emc['edges']['devices'] = [
      {'element': 'Q1', 'device': device},
      {'element': 'gone', 'device': device},
    ];
    c.read(projectProvider.notifier).open(jsonEncode(project), 'emc.jouleon');
    expect(c.read(schematicProjectLinkProvider).followProject(), isTrue);
    await tester.pumpAndSettle();

    await calculate(tester, c);
    expect(c.read(emcProvider).result, isNull);
    expect(find.textContaining('kennt den Grenzwert'), findsOneWidget);
    Future<void> remove(String key) async {
      final chip = find.byKey(Key(key));
      await tester.ensureVisible(chip);
      tester.widget<InputChip>(chip).onDeleted!();
      await tester.pumpAndSettle();
      expect(chip, findsNothing);
    }

    await remove('emc.limit.cispr99-class-z');
    await tap(tester, 'emc.edges.values');
    await tester.pumpAndSettle();
    await remove('emc.ownDevice.gone');
    expect(stored(c).edges!.ownDevices, ['Q1']);

    await tester.tap(find.text('Ideale Schalter'));
    await tester.pumpAndSettle();
    await calculate(tester, c);
    expect(c.read(emcProvider).error, isNull);
    expect(
      find.textContaining('für eine Netznachbildung mit 50 µH'),
      findsNWidgets(2),
    );
  });

  testWidgets('a drawing gets its network here, and the tab shows up', (
    tester,
  ) async {
    final c = await pump(tester, size: const Size(420, 900));
    c
        .read(schematicProvider.notifier)
        .load(
          schematicFromJson(
            json: File(
              '../jouleon-ffi/tests/shared/jouleon-io/data/schematic_buck.jsch.json',
            ).readAsStringSync(),
          ),
        );
    c.read(sideTabsProvider);
    await tester.pumpAndSettle();
    expect(c.read(sideTabsProvider).open, isNot(contains(AppView.emc)));
    await tester.tap(find.text('5 µH (Fahrzeug)'));
    await tap(tester, 'emc.insert.do');
    await tester.pumpAndSettle();
    final an = c
        .read(schematicProvider)
        .doc
        .symbols
        .singleWhere((s) => s.kind == SchematicSymbolKind.lisn);
    expect(an.param('l'), 5e-6);
    await tester.drag(find.byKey(const Key('emc.page')), const Offset(0, 5000));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('emc.network')), findsOneWidget);
    expect(c.read(sideTabsProvider).open, contains(AppView.emc));
    await tester.tap(find.text('Reale Flanken'));
    await tester.pumpAndSettle();
    expect(c.read(emcSettingsProvider).edges, isNotNull);
    expect(tester.takeException(), isNull);
    await shot(tester, 'emc-phone');
    // The editor takes the network back.
    c.read(schematicProvider.notifier).undo();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('emc.insert')), findsOneWidget);
  });

  testWidgets(
    'the assistant designs a filter, draws it and keeps the comparison',
    (tester) async {
      final c = await pump(tester, size: const Size(1100, 5200));
      await openExample(tester, c);
      await tester.tap(find.text('Ideale Schalter'));
      await tester.pumpAndSettle();
      final drawn = c.read(schematicProvider).doc.symbols.length;

      // Without a limit there is nothing to design for, and no edges: no comparison.
      await tap(tester, 'emc.limit.cispr11-group1-class-a');
      await tester.pumpAndSettle();
      FilledButton button(String key) => tester.widget(find.byKey(Key(key)));
      expect(button('emc.design.start').onPressed, isNull);
      expect(find.byKey(const Key('emc.tradeOff.needs')), findsOneWidget);
      await tap(tester, 'emc.limit.cispr11-group1-class-a');
      await tester.pumpAndSettle();

      // The largest Y capacitance instead of the leakage current.
      await tester.tap(find.text('Größte Y-Kapazität'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('emc.design.leakageI')), findsNothing);
      await enter(tester, 'emc.design.cYMax', '40n');
      expect(c.read(emcProvider).design!.cYMax, closeTo(40e-9, 1e-15));

      await tap(tester, 'emc.design.start');
      await finish(tester, c);
      expect(c.read(emcProvider).error, isNull);
      final p = c.read(emcProvider).proposal!.value;
      // Nothing is drawn before the user takes it over.
      expect(c.read(schematicProvider).doc.symbols, hasLength(drawn));
      expect(
        p.after.smallestMargin!,
        greaterThan(p.before.smallestMargin! + 10),
      );
      expect(p.cY * p.stages, lessThanOrEqualTo(40e-9));
      expect(find.byKey(const Key('emc.proposal.margins')), findsOneWidget);
      expect(p.cYElsewhere, ['Q2']);
      expect(find.textContaining('zum Bezug von Q2'), findsOneWidget);
      // Both modes without and with the filter, quasi-peak and average limit.
      final chart = tester.widget<LinePlot>(
        find.descendant(
          of: find.byKey(const Key('emc.proposal')),
          matching: find.byType(LinePlot),
        ),
      );
      expect(chart.series, hasLength(6));
      await shot(tester, 'emc-design');

      // Settings of the simulation that change after the design stay.
      final run = c.read(schematicRunProvider);
      c.read(schematicRunProvider.notifier).set(run.copyWith(tStop: 3e-3));
      await tester.pumpAndSettle();
      await tap(tester, 'emc.proposal.adopt');
      await tester.pumpAndSettle();
      CircuitStudyDto circuit() =>
          c.read(projectProvider).project.study.circuit!;
      expect(circuit().analysis.tStop, 3e-3);
      expect(c.read(schematicRunProvider).tStop, 3e-3);
      // One undo step of the project takes the drawing and its marks back.
      final project = c.read(projectProvider.notifier);
      project.undo();
      expect(circuit().schematic.symbols, hasLength(drawn));
      expect(stored(c).filter, isNull);
      project.redo();
      expect(stored(c).filter, isNotNull);

      final doc = c.read(schematicProvider).doc;
      expect(doc.symbols.length, greaterThan(drawn));
      expect(
        doc.symbols.where((s) => s.kind == SchematicSymbolKind.cmChoke),
        hasLength(p.stages),
      );
      final s = c.read(emcProvider);
      expect(s.proposal, isNull);
      expect(s.before, isNotNull);
      expect(s.result, p.after);
      // The shown result belongs to the circuit as it is now, in the project too.
      expect(find.byKey(const Key('emc.outdated')), findsNothing);
      expect(find.byKey(const Key('emc.filter.outdated')), findsNothing);
      expect(find.byKey(const Key('emc.filter.loss')), findsOneWidget);
      expect(stored(c).filter!.line1, isNotEmpty);
      expect(find.byKey(const Key('emc.losses')), findsOneWidget);
      await shot(tester, 'emc-filter');

      // The response over again is the one of the assistant.
      final first = s.response!.value;
      await tap(tester, 'emc.filter.start');
      await finish(tester, c);
      final again = c.read(emcProvider).response!.value;
      expect(again.f, first.f);
      // The operating point is now that of the calculation with the filter, a little different.
      expect(again.stabilityMargin, closeTo(first.stabilityMargin!, 1e-3));
      for (var i = 0; i < first.f.length; i++) {
        expect(again.differential[i], closeTo(first.differential[i], 1e-6));
      }
      await tap(tester, 'emc.filter.csv');
      await tester.pumpAndSettle();
      expect(files.written.keys.single, endsWith('-filter.csv'));
      expect(
        const LineSplitter().convert(files.written.values.single).length,
        greaterThan(first.f.length),
      );

      // The response follows the operating point of the last calculation: without one it says so.
      expect(find.byKey(const Key('emc.filter.outdated')), findsNothing);
      await tap(tester, 'emc.limit.cispr11-group1-class-b');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('emc.filter.outdated')), findsOneWidget);
      await tap(tester, 'emc.filter.start');
      await finish(tester, c);
      expect(c.read(emcProvider).response!.value.stabilityMargin, isNull);
      expect(find.textContaining('Berechnen Sie zuerst'), findsOneWidget);
      // Calculated again after the change, the levels without the filter no longer belong to it.
      expect(c.read(emcProvider).before, isNotNull);
      await calculate(tester, c);
      expect(c.read(emcProvider).before, isNull);
      expect(find.byKey(const Key('emc.filter.outdated')), findsOneWidget);

      // The same net twice is no filter; deleted nets are named.
      final line1 = stored(c).filter!.line1;
      expect(emissionNets(schematic: doc), isNot(contains('LISN1.1.m')));
      tester
          .widget<DropdownButtonFormField<String>>(
            find.byKey(
              ValueKey<(String, String?)>((
                'emc.filter.line2',
                stored(c).filter!.line2,
              )),
            ),
          )
          .onChanged!(line1);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('emc.filter.sameNet')), findsOneWidget);
      expect(stored(c).filter!.line2, isNot(line1));
      c.read(schematicProvider.notifier).undo();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('emc.filter.gone')), findsOneWidget);
      expect(button('emc.filter.start').onPressed, isNull);
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  testWidgets('levels against losses, and a point goes into the circuit', (
    tester,
  ) async {
    final c = await pump(tester, size: const Size(1100, 4200));
    await openExample(tester, c);
    await enter(tester, 'emc.tradeOff.rGOn', '5; -1');
    expect(find.textContaining('getrennt durch Strichpunkte'), findsOneWidget);
    await enter(tester, 'emc.tradeOff.rGOn', '5; 20');
    await tap(tester, 'emc.tradeOff.start');
    await finish(tester, c);
    expect(c.read(emcProvider).error, isNull);
    final points = c.read(emcProvider).tradeOff!.value;
    expect([for (final p in points) p.rGOn], [5, 20]);
    // The gate drive of the example has equal resistors; both change alike.
    expect([for (final p in points) p.rGOff], [5, 20]);
    expect(points[1].pDevices, greaterThan(points[0].pDevices));
    expect(find.byKey(const Key('emc.tradeOff.chart')), findsOneWidget);
    await shot(tester, 'emc-trade-off');

    await tap(tester, 'emc.tradeOff.1.adopt');
    await tester.pumpAndSettle();
    expect(stored(c).edges!.drive.rGOn, 20);
    expect(find.byKey(const Key('emc.tradeOff.outdated')), findsOneWidget);
    // The point is the single calculation.
    await calculate(tester, c);
    final r = c.read(emcProvider).result!;
    expect(r.smallestMargin, closeTo(points[1].worst!.margin, 1e-6));
    expect(
      r.devices.fold<double>(0, (a, d) => a + d.pW),
      closeTo(points[1].pDevices, 1e-6),
    );
  }, timeout: const Timeout(Duration(minutes: 5)));

  testWidgets('a released version takes no filter', (tester) async {
    final c = await pump(tester, size: const Size(1100, 5200));
    c
        .read(projectProvider.notifier)
        .openVersion(
          File('assets/examples/emc-half-bridge.jouleon').readAsStringSync(),
          'v1.0',
        );
    expect(c.read(schematicProjectLinkProvider).followProject(), isTrue);
    await tester.pumpAndSettle();
    final run = c.read(schematicRunProvider);
    final s = c.read(emcSettingsProvider).with_(edges: () => null);
    final json = emcSettingsToJson(settings: s, base: run.emcJson);
    c
        .read(schematicRunProvider.notifier)
        .set(run.withSettings(withEmc(run.settings, json)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Größte Y-Kapazität'));
    await tester.pumpAndSettle();
    await tap(tester, 'emc.design.start');
    await finish(tester, c);
    expect(c.read(emcProvider).proposal, isNotNull);
    expect(find.byKey(const Key('emc.proposal.outdated')), findsNothing);
    final adopt = find.byKey(const Key('emc.proposal.adopt'));
    expect(tester.widget<FilledButton>(adopt).onPressed, isNull);
  }, timeout: const Timeout(Duration(minutes: 3)));

  testWidgets('loss data of the passive parts', (tester) async {
    final c = await pump(tester, size: const Size(1100, 5200));
    c
        .read(projectProvider.notifier)
        .open(
          File('assets/examples/emc-half-bridge-filter.jouleon')
              .readAsStringSync(),
          'filter.jouleon',
        );
    expect(c.read(schematicProjectLinkProvider).followProject(), isTrue);
    await tester.pumpAndSettle();
    List<PassivePartDto> parts() => passiveParts(
      json: c
          .read(projectProvider)
          .project
          .study
          .circuit!
          .analysis
          .passivesJson,
    );
    final before = parts();
    expect(before, isNotEmpty);
    await tap(tester, 'emc.passives');
    await tester.pumpAndSettle();
    // C1 is a capacitor without data in the example.
    expect(before.any((p) => p.symbol == 'C1'), isFalse);
    await tap(tester, 'passives.C1');
    await tester.pumpAndSettle();
    await enter(tester, 'passives.C1.esr', '25m');
    final p = parts().singleWhere((p) => p.symbol == 'C1');
    expect((p.kind, p.esr), (PassiveKind.capacitor, 0.025));
    expect(parts(), hasLength(before.length + 1));
    await shot(tester, 'emc-passives');

    // A deleted symbol leaves its data, which the user can remove.
    final doc = c.read(schematicProvider).doc;
    c
        .read(schematicProvider.notifier)
        .commit(
          SchematicDto(
            title: doc.title,
            symbols: [
              for (final s in doc.symbols)
                if (s.name != 'C1') s,
            ],
            wires: doc.wires,
            junctions: doc.junctions,
          ),
        );
    await tester.pumpAndSettle();
    expect(find.text('C1 ist nicht mehr im Schaltplan'), findsOneWidget);
    await tap(tester, 'passives.C1.remove');
    await tester.pumpAndSettle();
    expect(parts(), before);
  });

  test('a list of values', () {
    setActiveLanguageCode('de');
    expect(parseList('5; 10 20;1,5', 'Ω'), [5, 10, 20, 1.5]);
    expect(parseList('100k; 200k', 'Hz'), [100e3, 200e3]);
    expect(parseList('', 'Hz'), isEmpty);
    expect(parseList('5; 0', 'Ω'), isNull);
    expect(parseList('5; x', 'Ω'), isNull);
  });

  test('the axis is logarithmic', () {
    double at(double f) => math.log(f) / math.ln10;
    List<double> f(double lo, double hi, int target) => [
      for (final x in logTicks(at(lo), at(hi), target))
        double.parse(math.pow(10, x).toStringAsPrecision(6)),
    ];
    expect(f(150e3, 30e6, 8), [200e3, 500e3, 1e6, 2e6, 5e6, 10e6, 20e6]);
    expect(f(150e3, 30e6, 2), [1e6, 10e6]);
    expect(f(0.99e6, 2.01e6, 6), [1e6, 1.2e6, 1.4e6, 1.6e6, 1.8e6, 2e6]);
  });

  test('a limit is a straight line over log f, with its steps', () {
    // Class B, quasi-peak: 66 to 56 dBµV up to 500 kHz, then 56 and from 5 MHz 60 dBµV.
    final l = emissionLimitsBuiltin().singleWhere(
      (l) => l.id == 'cispr11-group1-class-b',
    );
    final s = limitSamples(l.quasiPeak!)(math.log(200e3) / math.ln10, 7, 500);
    expect(math.pow(10, s.x.first), closeTo(200e3, 1e-3));
    // 66 − 10·lg(200/150)/lg(500/150).
    expect(s.y.first, closeTo(63.611, 1e-3));
    expect(s.x.last, closeTo(7, 1e-9));
    expect(s.y.last, 60);
    expect((s.yMin, s.yMax), (56, s.y.first));
    for (var i = 1; i < s.x.length; i++) {
      expect(s.x[i], greaterThanOrEqualTo(s.x[i - 1]));
    }
  });

  test('measured files may be Latin-1', () {
    expect(decodeMeasurement([0x66, 0xB5, 0x56]), 'fµV');
    expect(decodeMeasurement([0x66, 0xC2, 0xB5, 0x56]), 'fµV');
  });
}

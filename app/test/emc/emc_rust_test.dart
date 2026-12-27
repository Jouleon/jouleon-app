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
import 'package:jouleon/src/features/emc/emc_controller.dart';
import 'package:jouleon/src/features/emc/emc_page.dart';
import 'package:jouleon/src/features/emc/emission_chart.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/schematic/schematic_api.dart';
import 'package:jouleon/src/features/schematic/schematic_controller.dart';
import 'package:jouleon/src/features/schematic/schematic_model.dart';
import 'package:jouleon/src/features/schematic/schematic_project.dart';
import 'package:jouleon/src/rust/emc.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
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
    Size size = const Size(1100, 2200),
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

  Future<void> calculate(WidgetTester tester, ProviderContainer c) async {
    await tap(tester, 'emc.start');
    for (var i = 0; i < 3000; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      if (!c.read(emcProvider).running) break;
    }
    await tester.pumpAndSettle();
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
    expect(stored(c).edges!.device.id, 'example-detailed-sic-1200v');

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

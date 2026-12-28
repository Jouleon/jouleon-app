// Spectrum and power of the plot screen against the real Rust library. The signal is the demo waveform
// (0 … 20 ms, 50 Hz sine of 1 V plus a 20 kHz ripple of 0.1 V and two spikes of one sample); the
// expected values are hand values of that definition.
//
// Needs the native library built first, see test/support/rust_library.dart.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:jouleon/src/features/plot/plot_controller.dart';
import 'package:jouleon/src/features/plot/plot_data_source.dart';
import 'package:jouleon/src/features/plot/plot_export.dart';
import 'package:jouleon/src/features/plot/plot_page.dart';
import 'package:jouleon/src/features/plot/plot_power.dart';
import 'package:jouleon/src/features/schematic/schematic_run.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/rust/schematic.dart';
import 'package:jouleon/src/rust/spectrum.dart';
import 'package:jouleon/src/widgets/line_plot.dart';
import 'package:material_ui/material_ui.dart';

import '../support/l10n.dart';
import '../support/rust_library.dart';

class _FakeExport extends PlotExportApi {
  final files = <String, Uint8List>{};

  @override
  Future<String?> pickSavePath(
    String suggestedName, {
    required String label,
    required String extension,
    required String mimeType,
  }) async => suggestedName;

  @override
  Future<void> write(
    String path,
    Uint8List bytes, {
    required String mimeType,
  }) async => files[path] = bytes;
}

/// The demo waveform as voltage `V(demo)` and as current `I(demo)`.
class _VoltageAndCurrent extends DemoPlotSource {
  _VoltageAndCurrent(this.w) : super(w);

  final Waveform w;

  @override
  List<SignalInfo> get signals => [
    ...super.signals,
    const SignalInfo(
      name: 'I(demo)',
      unit: 'A',
      kind: SignalKind.elementCurrent,
    ),
  ];

  @override
  ComputedSignal computeSignal(String expr) => expr == 'I(demo)'
      ? w.computeSignal(expr: expr, name: expr, unit: 'A')
      : super.computeSignal(expr);
}

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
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

  Future<(ProviderContainer, _FakeExport)> pump(
    WidgetTester tester, {
    Size size = const Size(1400, 1100),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final export = _FakeExport();
    final wave = Waveform.demo(n: demoSampleCount);
    addTearDown(wave.dispose);
    final c = ProviderContainer(
      overrides: [
        plotExportApiProvider.overrideWithValue(export),
        for (final kind in [PlotSourceKind.demo, PlotSourceKind.schematic])
          plotSourceStatusProvider(kind).overrideWithValue(
            PlotSourceStatus(
              PlotSourcePhase.ready,
              data: _VoltageAndCurrent(wave),
            ),
          ),
      ],
    );
    addTearDown(c.dispose);
    c.read(plotControllerProvider.notifier).setSource(PlotSourceKind.demo);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: l10nApp(
          home: const RepaintBoundary(key: Key('test.shot'), child: PlotPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return (c, export);
  }

  /// `JOULEON_SHOTS=<folder>` writes pictures of the page for a look by eye.
  Future<void> shot(WidgetTester tester, String name) async {
    final dir = Platform.environment['JOULEON_SHOTS'];
    if (dir == null) return;
    final b = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const Key('test.shot')),
    );
    await tester.runAsync(() async {
      final image = await b.toImage();
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$dir/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester, String field, String item) async {
    await tap(tester, find.byKey(Key(field)));
    await tap(tester, find.byKey(Key(item)).last);
  }

  Future<String> csv(WidgetTester tester, _FakeExport export, String n) async {
    await tap(tester, find.byKey(const Key('plot.export')));
    await tap(tester, find.byKey(const Key('plot.export.csv')));
    return utf8.decode(export.files[n]!);
  }

  testWidgets('spectrum of the shown signal: lines, distortion, dB, CSV', (
    tester,
  ) async {
    final (c, export) = await pump(tester);
    await tap(tester, find.text('Spektrum'));
    // No fundamental: the 20 ms of the signal are one period.
    expect(find.textContaining('Grundfrequenz 50 Hz, 1 Periode'), findsOne);
    final orders = find.descendant(
      of: find.byKey(const Key('plot.orders')),
      matching: find.byType(TextField),
    );
    await tester.enterText(orders, '0.5');
    await tester.pumpAndSettle();
    expect(c.read(plotControllerProvider).orders, 40);
    await tester.enterText(orders, '400');
    await tester.pumpAndSettle();

    LinePlot chart() =>
        tester.widget<LinePlot>(find.byKey(const Key('plot.spectrum.V')));
    PlotSamples lines() =>
        chart().series.single.decimate(chart().xStart, chart().xEnd, 800);
    expect(chart().series.single.stemsFrom, 0);
    expect(lines().x, hasLength(400));
    // 1 V and 0.1 V as RMS values, the ripple at 20 kHz.
    expect(lines().y[0], closeTo(math.sqrt1_2, 1e-3));
    expect(lines().x[399], closeTo(20e3, 1e-6));
    expect(lines().y[399], closeTo(0.1 * math.sqrt1_2, 1e-3));
    final thd = tester.widget<Text>(
      find.byKey(const Key('plot.spectrum.V(demo).thdF')),
    );
    expect(thd.data, startsWith('10,0'));
    await shot(tester, 'plot-spectrum');

    await tap(tester, find.text('dB'));
    // The ripple is 20 dB below the fundamental.
    expect(lines().y[0] - lines().y[399], closeTo(20, 0.05));
    await shot(tester, 'plot-spectrum-db');

    final text = await csv(tester, export, 'jouleon-spectrum.csv');
    final rows = text.trimRight().split('\n');
    expect(rows.where((r) => !r.startsWith('#')), hasLength(401));
    expect(text, contains('order,f (Hz),V(demo) (V),V(demo) (dBV)'));

    // Between the cursors: half a period of the entered fundamental is not enough.
    final ctl = c.read(plotControllerProvider.notifier)
      ..setFundamental(50)
      ..setCursor(true, 0)
      ..setCursor(false, 10e-3);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('plot.spectrum.error')), findsOne);
    ctl.setFundamental(100);
    await tester.pumpAndSettle();
    expect(find.textContaining('Grundfrequenz 100 Hz, 1 Periode'), findsOne);
  });

  testWidgets('the fundamental is that of the run, not of the edited drawing', (
    tester,
  ) async {
    final (c, _) = await pump(tester);
    c
        .read(schematicRunProvider.notifier)
        .set(
          SchematicRunState(
            runDoc: schematicFromSpice(
              text: '* sine\nV1 a 0 SIN(0 10 100)\nR1 a 0 1k\n.end\n',
            ),
          ),
        );
    c.read(plotControllerProvider.notifier).setSource(PlotSourceKind.schematic);
    await tester.pumpAndSettle();
    await tap(tester, find.text('Spektrum'));
    expect(find.textContaining('Grundfrequenz 100 Hz, 2 Perioden'), findsOne);
  });

  testWidgets('power of voltage and current with limits, CSV', (tester) async {
    final (c, export) = await pump(tester, size: const Size(1400, 2000));
    await tap(tester, find.text('Leistung'));
    expect(find.byKey(const Key('plot.power.choose')), findsOne);
    await choose(tester, 'plot.power.v0', 'plot.power.v0.V(demo)');
    await choose(tester, 'plot.power.i0', 'plot.power.i0.I(demo)');
    // The same curve as voltage and current: a power factor of 1. The power is that of 1 V and 0.1 V,
    // 0.505 W, and of the two spikes of one sample, below 1e-4 W.
    final row = tester.widget<Table>(find.byKey(const Key('plot.power.table')));
    expect(row.children, hasLength(10));
    expect(find.text('505 mW'), findsOne);
    expect(find.text('1,000'), findsNWidgets(2));
    await choose(
      tester,
      'plot.power.limit',
      'plot.power.limit.iec61000-3-12-three-phase',
    );
    expect(find.byKey(const Key('plot.power.rSce')), findsOne);
    expect(find.byKey(const Key('plot.power.note.lowest_ratio')), findsOne);
    expect(
      find.byKey(const Key('plot.power.note.other_current_range')),
      findsOne,
    );
    expect(find.byKey(const Key('plot.power.calculatedOnly')), findsOne);
    await choose(
      tester,
      'plot.power.limit',
      'plot.power.limit.iec61000-3-2-class-a',
    );
    expect(find.byKey(const Key('plot.power.rSce')), findsNothing);
    // Limit of the third harmonic in class A.
    // The margin is the same, there is no harmonic.
    expect(find.text('2,3 A'), findsNWidgets(2));
    await shot(tester, 'plot-power');
    final text = await csv(tester, export, 'jouleon-power.csv');
    expect(text, contains('# limit: IEC 61000-3-2, class A'));
    expect(text, contains('\n1,THC,'));

    // The current counted the other way: the same power, given back.
    await tap(tester, find.byKey(const Key('plot.power.reverse0')));
    expect(find.text('-505 mW'), findsOne);

    // A second phase has to be chosen first; another source starts again.
    await tap(tester, find.byKey(const Key('plot.power.add')));
    expect(find.byKey(const Key('plot.power.choose')), findsOne);
    await tap(tester, find.byKey(const Key('plot.power.remove1')));
    expect(find.byKey(const Key('plot.power.table')), findsOne);
    c.read(plotControllerProvider.notifier).setSource(PlotSourceKind.schematic);
    expect(c.read(plotControllerProvider).power.phases, [emptyPhase]);
  });

  testWidgets('the views fit on a phone', (tester) async {
    final (c, _) = await pump(tester, size: const Size(360, 780));
    final ctl = c.read(plotControllerProvider.notifier)
      ..setMode(PlotMode.spectrum);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await shot(tester, 'plot-spectrum-phone');
    ctl
      ..setPower(
        const PowerSettings(
          phases: [(v: 'V(demo)', i: 'I(demo)', reverse: false)],
          limit: 'iec61000-3-2-class-d',
        ),
      )
      ..setMode(PlotMode.power);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await shot(tester, 'plot-power-phone');
  });

  test('every limit has a German name and a use, every note a text', () {
    final l = lookupAppLocalizations(const Locale('de'));
    final limits = harmonicLimitsBuiltin();
    expect(limits, hasLength(6));
    for (final x in limits) {
      expect(harmonicLimitUse(l, x), isNot(x.note));
    }
    for (final (kind, values) in [
      ('other_current_range', [20.0, 0.0, 16.0]),
      ('lowest_ratio', [33.0]),
      ('not_settled', [0.05]),
      ('distorted_supply', [0.08]),
    ]) {
      final n = MainsNoteDto(
        kind: kind,
        values: Float64List.fromList(values),
        text: '?',
      );
      expect(mainsNoteText(l, n), isNot('?'));
    }
  });
}

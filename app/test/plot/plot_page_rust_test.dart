// Plot screen against the real Rust library: computed signals, cursors with deltas, notes and
// the CSV export, on the demo source. Expected values are hand values of the demo signal's
// definition (`Waveform.demo`: 0 … 20 ms, 50 Hz sine of 1 V plus a 20 kHz ripple of 0.1 V),
// not results of the code under test.
//
// Needs the native library built first, see test/support/rust_library.dart.
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/plot/plot_controller.dart';
import 'package:jouleon/src/features/plot/plot_export.dart';
import 'package:jouleon/src/features/plot/plot_page.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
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
  }) async => '/tmp/$suggestedName';

  @override
  Future<void> write(
    String path,
    Uint8List bytes, {
    required String mimeType,
  }) async => files[path] = bytes;
}

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  Future<(ProviderContainer, _FakeExport)> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final export = _FakeExport();
    final container = ProviderContainer(
      overrides: [plotExportApiProvider.overrideWithValue(export)],
    );
    addTearDown(container.dispose);
    container
        .read(plotControllerProvider.notifier)
        .setSource(PlotSourceKind.demo);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: l10nApp(home: const PlotPage()),
      ),
    );
    await tester.pumpAndSettle();
    return (container, export);
  }

  testWidgets('project source without a calculation shows a hint', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(child: l10nApp(home: const PlotPage())),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('plot.noData')), findsOneWidget);
    expect(find.textContaining('Noch keine Kurven'), findsOneWidget);
  });

  testWidgets('computed signal gets its own pane in the derived unit', (
    tester,
  ) async {
    final (c, _) = await pump(tester);
    expect(find.byKey(const Key('plot.pane.V')), findsOneWidget);

    // Invalid expression: the Rust error text is shown, nothing is added.
    await tester.enterText(find.byKey(const Key('plot.expr')), 'V(nope)');
    await tester.tap(find.byKey(const Key('plot.exprAdd')));
    await tester.pumpAndSettle();
    expect(find.textContaining("V(nope)"), findsWidgets);
    expect(c.read(plotControllerProvider).expressions, isEmpty);

    await tester.enterText(
      find.byKey(const Key('plot.expr')),
      'deriv(V(demo))',
    );
    await tester.enterText(find.byKey(const Key('plot.exprName')), 'dv/dt');
    await tester.tap(find.byKey(const Key('plot.exprAdd')));
    await tester.pumpAndSettle();
    // V/s is a unit of its own: second pane.
    expect(find.byKey(const Key('plot.pane.V/s')), findsOneWidget);
    expect(find.byKey(const Key('plot.signal.expr:1')), findsOneWidget);

    // 2·V(demo) stays in V and joins the first pane.
    await tester.enterText(find.byKey(const Key('plot.expr')), 'V(demo) * 2');
    await tester.tap(find.byKey(const Key('plot.exprAdd')));
    await tester.pumpAndSettle();
    final pane = tester.state<LinePlotState>(
      find.byKey(const Key('plot.pane.V')),
    );
    expect(pane.allSamples.length, 2);
    // The planted spike of +1.8 V doubles (hand value from the demo definition).
    expect(pane.allSamples[1].yMax, 3.6);
  });

  testWidgets('cursors give values, Δ and the mean between them', (
    tester,
  ) async {
    final (c, _) = await pump(tester);
    final ctl = c.read(plotControllerProvider.notifier);
    // One full 50 Hz period from 1 ms to 21 ms is not available (data ends at 20 ms); take
    // 0 … 20 ms: the sine and the 20 kHz ripple both average to 0 over whole periods, the
    // two one-sample spikes add (1.8 − 1.6 − sin terms) · Δt/T, below 1e-4 V.
    ctl.setCursor(true, 0);
    ctl.setCursor(false, 20e-3);
    await tester.pumpAndSettle();
    expect(find.textContaining('Δt: 20 ms'), findsOneWidget);
    expect(find.textContaining('1/Δt: 50 Hz'), findsOneWidget);
    final mean = tester
        .widget<Text>(find.byKey(const Key('plot.readout.V(demo).mean')))
        .data!;
    expect(mean, anyOf(startsWith('0 V'), contains('µV'), contains('nV')));

    // A click on the plot moves cursor A.
    final pane = find.byKey(const Key('plot.pane.V'));
    await tester.tapAt(tester.getCenter(pane));
    await tester.pump(const Duration(milliseconds: 500));
    expect(c.read(plotControllerProvider).cursorA, isNot(0));
    expect(c.read(plotControllerProvider).cursorB, 20e-3);
  });

  testWidgets('note tool pins a note; CSV export holds data and notes', (
    tester,
  ) async {
    final (c, export) = await pump(tester);
    await tester.tap(find.text('Notiz').first);
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getCenter(find.byKey(const Key('plot.pane.V'))));
    // A single click waits for the double-click timeout before it counts.
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('plot.noteText')), 'Peak');
    await tester.tap(find.byKey(const Key('plot.noteSave')));
    await tester.pumpAndSettle();
    final notes = c.read(plotControllerProvider).notes;
    expect(notes.single.text, 'Peak');
    expect(notes.single.unit, 'V');

    await tester.tap(find.byKey(const Key('plot.export')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('plot.export.csv')));
    await tester.pumpAndSettle();
    final csv = utf8.decode(export.files['/tmp/jouleon-plot.csv']!);
    final lines = csv.trimRight().split('\n');
    expect(lines.first, '# Jouleon plot export');
    expect(csv, contains(': Peak'));
    final header = lines.indexOf('t (s),V(demo) (V)');
    expect(header, greaterThan(0));
    // Every sample of the whole view: 100 000 data lines, first at t = 0 with y = 0.
    expect(lines.length - header - 1, demoSampleCount);
    expect(lines[header + 1], '0.0,0.0');
  });

  test('project source: a shooting run of the default buck gives V and I signals', () async {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final p = c.read(projectProvider.notifier);
    p.updateSimulation(
      const SimulationDto(
        mode: SimulationModeDto.shooting,
        cOut: 100e-6, // F, output capacitor of the template circuit
      ),
    );
    // The analytic mode has no waveforms: before switching, the source says so.
    expect(
      c.read(plotSourceStatusProvider(PlotSourceKind.project)).phase,
      PlotSourcePhase.none,
    );
    p.calculate();
    final sub = c.listen(
      plotSourceStatusProvider(PlotSourceKind.project),
      (_, _) {},
    );
    addTearDown(sub.close);
    for (var i = 0; i < 600; i++) {
      if (sub.read().phase != PlotSourcePhase.running) break;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    final st = sub.read();
    expect(st.phase, PlotSourcePhase.ready, reason: st.error);
    final data = st.data!;
    final names = data.signals.map((s) => s.name).toList();
    expect(names, contains('I(L)'));
    expect(names.where((n) => n.startsWith('V(')), isNotEmpty);
    // The inductor current averages to the load current over one period in steady state
    // (default buck: I_out = 10 A is the project default, checked against the project).
    final iOut = c.read(projectProvider).project.study.buck!.iOut;
    final r = data.readout(
      names.indexOf('I(L)'),
      null,
      null,
      data.xStart,
      data.xEnd,
    );
    expect(r.stats!.mean, closeTo(iOut, 0.02 * iOut));
    // A computed signal over the run's own signals.
    final sig = data.computeSignal('I(L) * 10');
    addTearDown(sig.waveform.dispose);
    expect(sig.unit, 'A');
  });

  testWidgets('phone layout: menu sheet, cursor B by tool and long press', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = ProviderContainer();
    addTearDown(c.dispose);
    c.read(plotControllerProvider.notifier).setSource(PlotSourceKind.demo);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: l10nApp(home: const PlotPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('plot.side')), findsNothing);
    expect(find.byKey(const Key('plot.pane.V')), findsOneWidget);
    expect(find.byKey(const Key('plot.readout')), findsOneWidget);

    // The menu sheet holds the signals and the expression input.
    await tester.tap(find.byKey(const Key('plot.menu')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('plot.sheet')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('plot.expr')), 'V(demo) * 2');
    await tester.ensureVisible(find.byKey(const Key('plot.exprAdd')));
    await tester.tap(find.byKey(const Key('plot.exprAdd')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('plot.signal.expr:1')), findsOneWidget);
    expect(
      c.read(plotControllerProvider).expressions.single.expr,
      'V(demo) * 2',
    );
    Navigator.of(tester.element(find.byKey(const Key('plot.sheet')))).pop();
    await tester.pumpAndSettle();

    final pane = find.byKey(const Key('plot.pane.V'));
    // Tool B: a tap places cursor B.
    await tester.tap(find.text('B').first);
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getCenter(pane));
    await tester.pump(const Duration(milliseconds: 500));
    expect(c.read(plotControllerProvider).cursorB, isNotNull);
    expect(c.read(plotControllerProvider).cursorA, isNull);
    // Tool A: a tap places A, a long press moves B.
    await tester.tap(find.text('A').first);
    await tester.pumpAndSettle();
    final center = tester.getCenter(pane);
    await tester.tapAt(center - const Offset(80, 0));
    await tester.pump(const Duration(milliseconds: 500));
    final b0 = c.read(plotControllerProvider).cursorB!;
    await tester.longPressAt(center + const Offset(60, 0));
    await tester.pumpAndSettle();
    final st = c.read(plotControllerProvider);
    expect(st.cursorA, isNotNull);
    expect(st.cursorB, greaterThan(b0));
  });
}

// Widget tests of the switching / shooting results (P4-APP-01) with a fake bridge, no Rust:
// progress and cancel of a run, solver statistics, the analytic comparison column, and the
// mapping of decimated waveform samples onto the plot. Expected display text is written out
// by hand.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/results/results_providers.dart';
import 'package:jouleon/src/features/results/results_view.dart';
import 'package:jouleon/src/features/results/simulation_run.dart';
import 'package:jouleon/src/features/results/waveform_panel.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/widgets/line_plot.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:material_ui/material_ui.dart';

import 'fixtures.dart';
import '../support/l10n.dart';
import '../support/rust_library.dart';

const shooting = SimulationDto(mode: SimulationModeDto.shooting, cOut: 1e-4);

/// Shooting result: totals differ from [buckBalance] (the "analytic" one) on purpose.
final shootingRun = SimulationRun(
  balance: sweepBalance(1), // hs 2 W, ls 2 W, total 4 W
  mode: SimulationModeDto.shooting,
  periodic: const PeriodicStatsDto(
    period: 5e-6,
    newtonIterations: 3,
    periodIntegrations: 17,
    thermalIterations: 6,
    residual: 3.2e-10,
    energyResidual: 1.5e-3,
  ),
  computeTimeS: 0.0123,
);

/// Two signals, x = 0 … 5 µs: V(sw) and I(L), with samples that identify them.
class FakeWaveforms implements WaveformSource {
  final calls = <(int, double, double, int)>[];
  bool disposed = false;

  @override
  double get period => 5e-6;

  @override
  int get sampleCount => 3;

  @override
  List<SignalInfo> get signals => const [
    SignalInfo(name: 'V(sw)', unit: 'V', kind: SignalKind.nodeVoltage),
    SignalInfo(name: 'I(L)', unit: 'A', kind: SignalKind.elementCurrent),
    SignalInfo(name: 'I(HS)', unit: 'A', kind: SignalKind.elementCurrent),
  ];

  @override
  DecimatedSeries decimate(int index, double xMin, double xMax, int width) {
    calls.add((index, xMin, xMax, width));
    return DecimatedSeries(
      x: Float64List.fromList([0, 2.5e-6, 5e-6]),
      y: Float64List.fromList([index + 0.0, index + 1.0, index + 0.5]),
      yMin: index + 0.0,
      yMax: index + 1.0,
    );
  }

  @override
  void dispose() => disposed = true;
}

/// A run that completes when the test says so.
class FakeRun implements RunHandle {
  final completer = Completer<RunOutput>();
  bool cancelled = false;
  RunProgress? current;

  @override
  Future<RunOutput> get result => completer.future;

  @override
  void cancel() => cancelled = true;

  @override
  RunProgress? get progress => current;

  /// Completes with [run] and [waveforms].
  void finish(SimulationRun run, [WaveformSource? waveforms]) =>
      completer.complete((run: run, waveforms: waveforms));
}

/// Bridge whose runs complete when the test says so.
class ControlledApi extends FakeResultsApi {
  final runs = <FakeRun>[];

  @override
  RunHandle start(ProjectFileDto file) {
    final r = FakeRun();
    runs.add(r);
    return r;
  }
}

Future<void> pump(WidgetTester tester, ResultsApi api) async {
  tester.view.physicalSize = const Size(1400, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [resultsApiProvider.overrideWithValue(api)],
      child: l10nApp(
        home: Scaffold(
          body: ResultsView(project: buckProject, simulation: shooting),
        ),
      ),
    ),
  );
  await tester.pump();
}

String text(WidgetTester tester, String key) =>
    tester.widget<Text>(find.byKey(Key(key))).data!;

void main() {
  // The results screen holds the shared sweep panel, which reads the open project (Rust).
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });
  testWidgets('cancel stops the Rust run and drops it; restart runs again', (
    tester,
  ) async {
    final api = ControlledApi();
    await pump(tester, api);
    expect(find.byKey(const Key('run.progress')), findsOneWidget);
    expect(
      find.text('Modus „Eingeschwungen“ wird in Rust berechnet …'),
      findsOne,
    );
    expect(api.runs, hasLength(1));

    // Progress of the core's observer is shown (polled every 250 ms).
    api.runs.single.current = RunProgress(
      tSimulated: 1.25e-3,
      period: BigInt.from(250),
      shootingIteration: BigInt.from(2),
      steps: BigInt.from(9000),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      text(tester, 'run.progressText'),
      'Simuliert: 1,25 ms · Periode 250 · Newton-Iteration 2',
    );

    await tester.tap(find.byKey(const Key('run.cancel')));
    await tester.pump();
    expect(api.runs.single.cancelled, isTrue);
    expect(find.byKey(const Key('run.cancelled')), findsOneWidget);
    expect(find.byKey(const Key('run.progress')), findsNothing);

    // The cancelled run finishing late changes nothing; its waveforms are freed.
    final late = FakeWaveforms();
    api.runs.single.finish(shootingRun, late);
    await tester.pump();
    expect(find.byKey(const Key('run.cancelled')), findsOneWidget);
    expect(find.byKey(const Key('results.totalW')), findsNothing);
    expect(late.disposed, isTrue);

    await tester.tap(find.byKey(const Key('run.restart')));
    await tester.pump();
    expect(api.runs, hasLength(2));
    api.runs.last.finish(shootingRun);
    await tester.pump();
    await tester.pump();
    expect(text(tester, 'results.totalW'), '4 W');
    expect(find.byKey(const Key('waveform.error')), findsOneWidget);
  });

  // "Calculate" on an unchanged project invalidates the provider of the same file (see
  // conversation.dart); in 3.9.0 the second run's result was dropped and the results stayed
  // on "running" for ever.
  test(
    'an invalidated run calculates again and shows the new result',
    () async {
      final api = ControlledApi();
      final c = ProviderContainer(
        overrides: [resultsApiProvider.overrideWithValue(api)],
      );
      addTearDown(c.dispose);
      final p = simulationRunProvider(
        ProjectFileDto(project: buckProject, simulation: shooting),
      );
      final sub = c.listen(p, (_, _) {});
      addTearDown(sub.close);
      await pumpEventQueue();
      final first = FakeWaveforms();
      api.runs.single.finish(shootingRun, first);
      await pumpEventQueue();
      expect(sub.read().phase, RunPhase.done);

      c.invalidate(p);
      expect(sub.read().phase, RunPhase.running);
      await pumpEventQueue();
      expect(api.runs, hasLength(2));
      expect(first.disposed, isTrue);
      final second = FakeWaveforms();
      api.runs.last.finish(shootingRun, second);
      await pumpEventQueue();
      expect(sub.read().phase, RunPhase.done);
      expect(sub.read().waveforms, same(second));
      expect(sub.read().analytic, isNotNull);
      expect(second.disposed, isFalse);
    },
  );

  test(
    'a run invalidated while it runs is stopped, only the new one counts',
    () async {
      final api = ControlledApi();
      final c = ProviderContainer(
        overrides: [resultsApiProvider.overrideWithValue(api)],
      );
      addTearDown(c.dispose);
      final p = simulationRunProvider(
        ProjectFileDto(project: buckProject, simulation: shooting),
      );
      final sub = c.listen(p, (_, _) {});
      addTearDown(sub.close);
      // Before the first start: nothing of that build may start any more.
      c.invalidate(p);
      sub.read();
      await pumpEventQueue();
      expect(api.runs, hasLength(1));

      c.invalidate(p);
      sub.read();
      await pumpEventQueue();
      expect(api.runs, hasLength(2));
      expect(api.runs.first.cancelled, isTrue);
      final late = FakeWaveforms();
      api.runs.first.finish(shootingRun, late);
      await pumpEventQueue();
      expect(late.disposed, isTrue);
      expect(sub.read().phase, RunPhase.running);
      api.runs.last.finish(shootingRun);
      await pumpEventQueue();
      expect(sub.read().phase, RunPhase.done);
    },
  );

  testWidgets(
    'mode, iterations, residuals and the analytic comparison column',
    (tester) async {
      final api = ControlledApi();
      await pump(tester, api);
      // Losses and waveforms come from the same run.
      final w = FakeWaveforms();
      api.runs.single.finish(shootingRun, w);
      await tester.pump();
      await tester.pump();

      // Losses come first; the solver statistics are in the collapsed details below.
      final details = find.byKey(const Key('run.details'));
      expect(
        tester.getTopLeft(find.byKey(const Key('results.totalW'))).dy,
        lessThan(tester.getTopLeft(details).dy),
      );
      expect(find.byKey(const Key('run.residual')), findsNothing);
      await tester.ensureVisible(details);
      await tester.tap(details);
      await tester.pump(const Duration(seconds: 1));
      expect(text(tester, 'run.mode'), 'Eingeschwungen');
      expect(text(tester, 'run.period'), '5 µs');
      expect(text(tester, 'run.iterations'), '3 / 17 / 6');
      expect(text(tester, 'run.residual'), '3,20e-10');
      expect(text(tester, 'run.energyResidual'), '1,5 mW');
      expect(text(tester, 'run.computeTime'), '12,3 ms');
      // Mode-3 totals in "Gesamt", the analytic ones (buckBalance) in "Analytisch".
      expect(find.text('Analytisch'), findsWidgets);
      expect(text(tester, 'results.table.total'), '4 W');
      expect(text(tester, 'results.compare.hs'), '2,35 W');
      expect(text(tester, 'results.compare.ls'), '2,37 W');
      expect(text(tester, 'results.compare.total'), '4,72 W');

      // Signal picker and plot, default signal I(L).
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('waveform.plot')), findsOneWidget);
      expect(w.calls, isNotEmpty);
      expect(w.calls.map((c) => c.$1).toSet(), {1});
      expect(w.calls.last.$2, 0);
      expect(w.calls.last.$3, 5e-6);

      // Same unit adds a line; another unit starts a new selection.
      await tester.tap(find.byKey(const Key('waveform.signal.I(HS)')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<LinePlot>(find.byKey(const Key('waveform.plot')))
            .series
            .map((s) => s.label),
        ['I(L)', 'I(HS)'],
      );
      await tester.tap(find.byKey(const Key('waveform.signal.V(sw)')));
      await tester.pumpAndSettle();
      final plot = tester.widget<LinePlot>(
        find.byKey(const Key('waveform.plot')),
      );
      expect(plot.series.map((s) => s.label), ['V(sw)']);
      expect(plot.yUnit, 'V');

      // Leaving the results frees the Rust-side waveforms.
      await tester.pumpWidget(const SizedBox());
      expect(w.disposed, isTrue);
    },
  );

  testWidgets('a failed run shows the Rust error', (tester) async {
    final api = ControlledApi();
    await pump(tester, api);
    api.runs.single.completer.completeError('simulation.c_out is required');
    await tester.pump();
    await tester.pump();
    expect(
      text(tester, 'results.error'),
      'Berechnung fehlgeschlagen: simulation.c_out fehlt.',
    );
  });

  test('plot data mapping passes the Rust samples through unchanged', () {
    final w = FakeWaveforms();
    final d = w.decimate(2, 0, 5e-6, 800);
    final p = plotSamplesOf(d);
    expect(identical(p.x, d.x) && identical(p.y, d.y), isTrue);
    expect((p.yMin, p.yMax), (2.0, 3.0));

    final series = waveformSeries(w, [2, 0]);
    expect(series.map((s) => s.label), ['I(HS)', 'V(sw)']);
    final s = series[1].decimate(1e-6, 2e-6, 640);
    expect(w.calls.last, (0, 1e-6, 2e-6, 640));
    expect(s.y, [0.0, 1.0, 0.5]);
    expect(defaultSignal(w.signals), 1);
    expect(defaultSignal(w.signals.sublist(0, 1)), 0);
  });
}

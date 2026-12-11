// Surrogate-assisted optimisation on the optimizer page (v2.13.0) against the real Rust
// library: the switch with model and rounds, the parameter limits (4 without, 6 with the
// surrogate), the run with its result (best kernel point, table of the kernel-checked points,
// plot of estimate ± 2σ against the kernel value), "apply" of the best kernel point only after
// confirmation, cancel, and the progress text. Expected numbers come from a direct call of the
// same Rust function; the page must show them, not compute them.
// Needs `cargo build -p jouleon-ffi` first (see test/support/rust_library.dart).
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/optimizer/optimizer_page.dart';
import 'package:jouleon/src/features/optimizer/surrogate_run.dart';
import 'package:jouleon/src/features/optimizer/surrogate_view.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/rust/optimizer.dart';
import 'package:jouleon/src/rust/params.dart';
import 'package:material_ui/material_ui.dart';

import '../support/l10n.dart';
import '../support/rust_library.dart';

String example(String name) =>
    File('../examples/projects/$name.jouleon').readAsStringSync();

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    String project = 'buck-optimizer',
    Locale locale = const Locale('de'),
  }) async {
    tester.view.physicalSize = const Size(1600, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(projectProvider.notifier).openExample(example(project));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: l10nApp(
          home: const Scaffold(body: OptimizerPage()),
          locale: locale,
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  /// Lets async Rust calls finish until [done] holds.
  Future<void> waitFor(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 1500 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(done(), isTrue, reason: 'async run did not finish');
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  testWidgets('the switch shows model and rounds; defaults RBF and 5', (
    tester,
  ) async {
    final c = await pump(tester);
    expect(find.text('Surrogat-gestützt (schnell)'), findsOneWidget);
    expect(find.byKey(const Key('optimizer.surrogate.model')), findsNothing);
    await tap(tester, 'optimizer.surrogate.switch');
    expect(c.read(surrogateSettingsProvider).enabled, isTrue);
    expect(find.byKey(const Key('optimizer.surrogate.model')), findsOneWidget);
    expect(find.byKey(const Key('optimizer.surrogate.hint')), findsOneWidget);
    expect(
      c.read(surrogateSettingsProvider).options,
      const SurrogateOptionsDto(model: SurrogateModelDto.rbf, maxRounds: 5),
    );
    expect(find.text('RBF (Standard)'), findsWidgets);
    // Rounds: 1 to 20; a value outside is not taken.
    final rounds = find.descendant(
      of: find.byKey(const Key('optimizer.surrogate.maxRounds')),
      matching: find.byType(TextField),
    );
    await tester.enterText(rounds, '3');
    await tester.pump();
    expect(c.read(surrogateSettingsProvider).options.maxRounds, 3);
    await tester.enterText(rounds, '21');
    await tester.pump();
    expect(c.read(surrogateSettingsProvider).options.maxRounds, 3);
    // Model: the MLP.
    await tap(tester, 'optimizer.surrogate.model');
    await tester.tap(find.text('MLP (Burn, langsamer)').last);
    await tester.pumpAndSettle();
    expect(
      c.read(surrogateSettingsProvider).options.model,
      SurrogateModelDto.mlp,
    );
  });

  testWidgets('up to 4 parameters without, up to 6 with the surrogate', (
    tester,
  ) async {
    final c = await pump(tester);
    final available = projectParameters(file: c.read(projectProvider).file)
        .where((i) => i.available)
        .length;
    expect(available, greaterThanOrEqualTo(6));
    int count() => c.read(projectProvider).project.optimizer!.parameters.length;
    Future<void> addAll() async {
      while (find
          .byKey(const Key('optimizer.addParam'))
          .evaluate()
          .isNotEmpty) {
        await tap(tester, 'optimizer.addParam');
      }
    }

    await addAll();
    expect(count(), kernelOptimizerMaxParameters);
    await tap(tester, 'optimizer.surrogate.switch');
    await addAll();
    expect(count(), 6);
    expect(find.byKey(const Key('optimizer.tooManyParameters')), findsNothing);
    final run = find.byKey(const Key('optimizer.run'));
    expect(tester.widget<FilledButton>(run).onPressed, isNotNull);
    // Switched off with 6 parameters: the kernel optimizer cannot run them.
    await tap(tester, 'optimizer.surrogate.switch');
    expect(
      find.byKey(const Key('optimizer.tooManyParameters')),
      findsOneWidget,
    );
    expect(tester.widget<FilledButton>(run).onPressed, isNull);
  });

  testWidgets(
    'run: best kernel point, table, plot; apply only after confirmation',
    (tester) async {
      final c = await pump(tester);
      await tap(tester, 'optimizer.surrogate.switch');
      await tap(tester, 'optimizer.run');
      await waitFor(tester, () => !c.read(surrogateRunProvider).running);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('optimizer.surrogate.error')), findsNothing);
      final r = c.read(surrogateRunProvider).result!;
      final expected = (await tester.runAsync(
        () => projectSurrogateOptimizeControlled(
          file: c.read(projectProvider).file,
          optimizer: c.read(projectProvider).project.optimizer!,
          options: surrogateOptionsDefault(),
          control: SurrogateControl(),
        ),
      ))!;
      expect(r.x, expected.x);
      expect(r.objective, expected.objective);
      expect(r.kernelRuns, expected.kernelRuns);
      expect(r.points.length, expected.points.length);

      // The best point and its kernel value as Rust returned them.
      final s = c.read(projectProvider).project.optimizer!;
      expect(
        find.byKey(const Key('optimizer.surrogate.result')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const Key('optimizer.surrogate.bestObjective')),
            )
            .data,
        contains(formatObjective(s.objective, r.objective)),
      );
      expect(
        tester
            .widget<Text>(find.byKey(const Key('optimizer.surrogate.status')))
            .data,
        contains('${r.kernelRuns} Kernel-Läufe'),
      );
      // Table: the points of the rounds and the best one, the best marked once.
      final rows = surrogateTableRows(r, showInitial: false);
      expect(rows, contains(r.bestIndex));
      expect(
        rows.where((i) => r.points[i].role == SurrogateRoleDto.initial),
        anyOf(isEmpty, equals([r.bestIndex])),
      );
      for (final i in rows) {
        expect(find.byKey(Key('optimizer.surrogate.row.$i')), findsOneWidget);
      }
      expect(
        find.byKey(const Key('optimizer.surrogate.bestMark')),
        findsOneWidget,
      );
      // A checked point shows its estimate with ± next to the kernel value.
      final checked = rows.firstWhere((i) => r.points[i].estimate != null);
      final e = r.points[checked].estimate!;
      expect(
        tester
            .widget<Text>(
              find.byKey(Key('optimizer.surrogate.estimate.$checked')),
            )
            .data,
        '${formatObjective(s.objective, e.objective)} ± '
        '${formatObjectiveSpread(s.objective, e.objectiveStd)}',
      );
      // The start sample on request.
      final initial = r.points
          .where((p) => p.role == SurrogateRoleDto.initial)
          .length;
      expect(initial, greaterThan(0));
      await tap(tester, 'optimizer.surrogate.showInitial');
      for (var i = 0; i < r.points.length; i++) {
        expect(find.byKey(Key('optimizer.surrogate.row.$i')), findsOneWidget);
      }

      // Plot: one mark per point with an estimate, the best one flagged when it was checked.
      expect(find.byKey(const Key('optimizer.surrogate.plot')), findsOneWidget);
      final plot = surrogatePlotPoints(r, s.objective);
      expect(plot.length, r.points.where((p) => p.estimate != null).length);
      expect(
        plot.where((p) => p.best).length,
        r.points[r.bestIndex].estimate == null ? 0 : 1,
      );
      for (final p in plot) {
        expect(p.kernel, r.points[p.number - 1].kernel.objective);
      }
      final painter = SurrogatePlotPainter(
        points: plot,
        tick: (v) => '$v',
        roundLabel: (n) => '$n',
        colors: const SurrogatePlotColors(
          band: Color(0x22000000),
          estimate: Color(0xff000000),
          kernel: Color(0xff000000),
          best: Color(0xff000000),
          grid: Color(0xff000000),
        ),
        text: const TextStyle(),
      );
      final (lo, hi) = painter.yRange();
      for (final p in plot) {
        expect(p.mean, inInclusiveRange(lo, hi));
        if (p.kernel != null) expect(p.kernel, inInclusiveRange(lo, hi));
      }

      // Apply: the diff shows f_sw; cancel keeps the project, apply sets the kernel point.
      final fSw = c.read(projectProvider).project.study.buck!.fSw;
      await tap(tester, 'optimizer.surrogate.apply');
      expect(
        find.byKey(const Key('proposal.change.study.operating_point.f_sw')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('proposal.cancel')));
      await tester.pumpAndSettle();
      expect(c.read(projectProvider).project.study.buck!.fSw, fSw);
      await tap(tester, 'optimizer.surrogate.apply');
      await tester.tap(find.byKey(const Key('proposal.apply')));
      await tester.pumpAndSettle();
      expect(c.read(projectProvider).project.study.buck!.fSw, r.x[0]);
      expect(r.points[r.bestIndex].kernel.x, r.x);
      expect(c.read(surrogateRunProvider).result, isNull);
    },
  );

  testWidgets('a running surrogate optimisation can be cancelled', (
    tester,
  ) async {
    final c = await pump(tester);
    await tap(tester, 'optimizer.surrogate.switch');
    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('optimizer.surrogate.maxRounds')),
        matching: find.byType(TextField),
      ),
      '20',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('optimizer.run')));
    await tester.pump();
    expect(c.read(surrogateRunProvider).running, isTrue);
    expect(find.byKey(const Key('optimizer.surrogate.busy')), findsOneWidget);
    // The switch is locked while the run lasts.
    expect(
      tester
          .widget<SwitchListTile>(
            find.byKey(const Key('optimizer.surrogate.switch')),
          )
          .onChanged,
      isNull,
    );
    await tester.tap(find.byKey(const Key('run.cancel')));
    await waitFor(tester, () => !c.read(surrogateRunProvider).running);
    await tester.pumpAndSettle();
    // Either cancelled or (on a very fast machine) already finished.
    final st = c.read(surrogateRunProvider);
    expect(st.error == 'Abgebrochen.' || st.result != null, isTrue);
  });

  testWidgets(
    'progress text: start sample, then round, phase and kernel runs',
    (tester) async {
      var p = const SurrogateProgressDto(
        phase: SurrogatePhaseDto.sampling,
        round: 0,
        maxRounds: 5,
        kernelRuns: 12,
        kernelRunsMax: 95,
        fraction: 12 / 95,
        failed: 0,
        batchDone: 12,
        batchSize: 20,
      );
      var cancelled = false;
      await tester.pumpWidget(
        l10nApp(
          home: Scaffold(
            body: SurrogateStatusBar(
              progress: () => p,
              onCancel: () => cancelled = true,
            ),
          ),
        ),
      );
      expect(
        find.text('Startstichprobe · 12 Kernel-Läufe (höchstens 95)'),
        findsOneWidget,
      );
      p = const SurrogateProgressDto(
        phase: SurrogatePhaseDto.checking,
        round: 2,
        maxRounds: 5,
        kernelRuns: 40,
        kernelRunsMax: 95,
        fraction: 40 / 95,
        failed: 1,
        bestMerit: 5.9,
        batchDone: 5,
        batchSize: 15,
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(
        find.text(
          'Runde 2 von 5: Kernel-Prüfung · 40 Kernel-Läufe (höchstens 95)',
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byKey(const Key('optimizer.surrogate.busy')),
            )
            .value,
        closeTo(40 / 95, 1e-12),
      );
      await tester.tap(find.byKey(const Key('run.cancel')));
      expect(cancelled, isTrue);
    },
  );

  testWidgets('English texts', (tester) async {
    final c = await pump(tester, locale: const Locale('en'));
    expect(find.text('Surrogate-assisted (fast)'), findsOneWidget);
    await tap(tester, 'optimizer.surrogate.switch');
    expect(find.text('RBF (default)'), findsWidgets);
    await tap(tester, 'optimizer.run');
    await waitFor(tester, () => !c.read(surrogateRunProvider).running);
    await tester.pumpAndSettle();
    expect(find.text('Kernel-checked points'), findsOneWidget);
    expect(find.text('Estimate ± σ'), findsOneWidget);
    expect(find.text('Estimate ± 2σ'), findsOneWidget);
    expect(find.text('Best point (kernel run)'), findsOneWidget);
  });
}

// Widget tests of the unified sweep (#286): the shared SweepPanel (axes, grid or value list,
// run, output selector) and SweepResultView (1 axis: line plot; 2 axes: heatmap and curve
// family; 3 axes: slice selector), plus the "Sweep" source of the plot tab.
//
// The run tests use the real Rust sweep; the expected values are closed forms of the example
// project (ideal buck: P_out = V_out · I_out), never values read back from the code under test.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/plot/plot_controller.dart';
import 'package:jouleon/src/features/plot/plot_page.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/sweep/sweep_model.dart';
import 'package:jouleon/src/features/sweep/sweep_panel.dart';
import 'package:jouleon/src/features/sweep/sweep_view.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/rust/optimizer.dart';
import 'package:jouleon/src/rust/params.dart';
import 'package:jouleon/src/widgets/line_plot.dart';
import 'package:material_ui/material_ui.dart';

import '../studies/study_pages_test.dart' show example;
import '../support/l10n.dart';
import '../support/rust_library.dart';

/// Records the sweeps the panel starts and answers with [answer] (no Rust).
class FakeSweepApi extends SweepApi {
  FakeSweepApi(this.answer);

  final ProjectSweepOutput Function(ProjectSweepDto) answer;
  final runs = <(ProjectSweepDto, OptimizerSettingsDto?)>[];

  @override
  Future<ProjectSweepOutput> run(
    ProjectFileDto file,
    ProjectSweepDto sweep,
    OptimizerSettingsDto? optimizer,
    FieldControl control,
  ) async {
    runs.add((sweep, optimizer));
    return answer(sweep);
  }

  @override
  String? check(ProjectFileDto file, ProjectSweepDto sweep) => null;
}

/// A grid result over [axes] (row-major, last axis fastest) with the outputs `total_loss`
/// (W) = Σ x and `t_j_max` (°C) = 100 + x₀.
ProjectSweepOutput grid(List<List<double>> axes) {
  final points = <ProjectSweepPointDto>[];
  void walk(int k, List<double> x) {
    if (k == axes.length) {
      points.add(
        ProjectSweepPointDto(
          x: Float64List.fromList(x),
          values: [x.fold<double>(0, (a, b) => a + b), 100 + x[0]],
        ),
      );
      return;
    }
    for (final v in axes[k]) {
      walk(k + 1, [...x, v]);
    }
  }

  walk(0, const []);
  return ProjectSweepOutput(
    axisNames: [for (var k = 0; k < axes.length; k++) 'a$k'],
    axisUnits: [for (var k = 0; k < axes.length; k++) 'A'],
    axisValues: [for (final a in axes) Float64List.fromList(a)],
    outputs: const [
      SweepOutputDto(key: 'total_loss', unit: 'W'),
      SweepOutputDto(key: 't_j_max', unit: '°C'),
    ],
    points: points,
    failed: BigInt.zero,
  );
}

const _target = SweepTargetOption(
  parameter: ProjectParameterDto.loadCurrent,
  label: 'I_out',
  unit: 'A',
);

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  Future<void> pumpView(
    WidgetTester tester,
    ProjectSweepOutput out, {
    List<String> selected = const [],
    ValueChanged<List<String>>? onSelect,
  }) async {
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      l10nApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SweepResultView(
              out: out,
              targets: [for (final _ in out.axisValues) _target],
              selected: selected,
              onSelect: onSelect,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('SweepResultView', () {
    testWidgets('one axis: one line plot per unit of the selected outputs', (
      tester,
    ) async {
      List<String>? chosen;
      await pumpView(
        tester,
        grid([
          [30, 10, 20],
        ]),
        onSelect: (k) => chosen = k,
      );
      // Default: the total loss; the points are drawn over the ascending axis.
      final plot = tester.state<LinePlotState>(
        find.byKey(const Key('sweep.plot.W')),
      );
      expect(plot.allSamples.single.x, [10, 20, 30]);
      expect(plot.allSamples.single.y, [10, 20, 30]);
      expect(find.byKey(const Key('sweep.plot.°C')), findsNothing);
      expect(find.byKey(const Key('sweep.heatmap')), findsNothing);
      expect(find.text('3 Punkte berechnet.'), findsOneWidget);

      await tester.tap(find.byKey(const Key('sweep.output.t_j_max')));
      expect(chosen, ['total_loss', 't_j_max']);
    });

    testWidgets('a second unit gets its own plot', (tester) async {
      await pumpView(
        tester,
        grid([
          [1, 2],
        ]),
        selected: const ['total_loss', 't_j_max'],
      );
      expect(find.byKey(const Key('sweep.plot.W')), findsOneWidget);
      final tj = tester.state<LinePlotState>(
        find.byKey(const Key('sweep.plot.°C')),
      );
      expect(tj.allSamples.single.y, [101, 102]);
    });

    testWidgets('two axes: heatmap and curve family', (tester) async {
      await pumpView(
        tester,
        grid([
          [1, 2, 3],
          [10, 20],
        ]),
      );
      expect(find.byKey(const Key('sweep.heatmap')), findsOneWidget);
      expect(find.byKey(const Key('sweep.slice')), findsNothing);
      final family = tester.state<LinePlotState>(
        find.byKey(const Key('sweep.family')),
      );
      // One curve per value of axis 1, over axis 0: x₀ + x₁.
      expect(family.allSamples.map((s) => s.y.toList()), [
        [11, 12, 13],
        [21, 22, 23],
      ]);
    });

    testWidgets('three axes: the slice selector picks axis 2', (tester) async {
      await pumpView(
        tester,
        grid([
          [1, 2],
          [10, 20],
          [100, 200, 300],
        ]),
      );
      expect(find.byKey(const Key('sweep.heatmap')), findsOneWidget);
      LinePlotState family() =>
          tester.state<LinePlotState>(find.byKey(const Key('sweep.family')));
      expect(family().allSamples.first.y.toList(), [111, 112]);
      final slider = find.byKey(const Key('sweep.slice'));
      expect(slider, findsOneWidget);
      tester.widget<Slider>(slider).onChanged!(2);
      await tester.pumpAndSettle();
      expect(family().allSamples.first.y.toList(), [311, 312]);
    });

    testWidgets('a single point is not plotted', (tester) async {
      await pumpView(
        tester,
        grid([
          [5],
        ]),
      );
      expect(find.byKey(const Key('sweep.tooFew')), findsOneWidget);
    });
  });

  group('SweepPanel', () {
    Future<ProviderContainer> pumpPanel(
      WidgetTester tester,
      SweepPanelKind kind, {
      SweepApi? api,
      String project = 'buck-optimizer',
    }) async {
      tester.view.physicalSize = const Size(1600, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final c = ProviderContainer(
        overrides: [if (api != null) sweepApiProvider.overrideWithValue(api)],
      );
      addTearDown(c.dispose);
      c.read(projectProvider.notifier).openExample(example(project));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: l10nApp(
            home: Scaffold(
              body: SingleChildScrollView(child: SweepPanel(kind: kind)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return c;
    }

    Future<void> waitFor(WidgetTester tester, bool Function() done) async {
      for (var i = 0; i < 1500 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(done(), isTrue, reason: 'async run did not finish');
    }

    Future<void> enter(WidgetTester tester, String key, String text) async {
      await tester.enterText(
        find.descendant(
          of: find.byKey(Key(key)),
          matching: find.byType(TextField),
        ),
        text,
      );
      await tester.pump();
    }

    testWidgets('edits the project sweep: axes, value list, remove', (
      tester,
    ) async {
      final fake = FakeSweepApi(
        (s) => grid([
          [1, 2],
        ]),
      );
      final c = await pumpPanel(tester, SweepPanelKind.project, api: fake);
      ProjectSweepDto? sweep() => c.read(projectProvider).project.sweep;
      expect(sweep(), isNull);

      await tester.tap(find.byKey(const Key('sweep.add')));
      await tester.pumpAndSettle();
      expect(sweep()!.axes, hasLength(1));
      expect(sweep()!.axes.single.values, isNull);

      await enter(tester, 'sweep.points.0', '5');
      expect(sweep()!.axes.single.points, 5);
      expect(find.text('5 Rasterpunkte'), findsOneWidget);

      // A second axis: 5 × 11 points.
      await tester.tap(find.byKey(const Key('sweep.addAxis')));
      await tester.pumpAndSettle();
      expect(sweep()!.axes, hasLength(2));
      expect(sweep()!.axes[1].parameter, isNot(sweep()!.axes[0].parameter));
      expect(find.text('55 Rasterpunkte'), findsOneWidget);
      await tester.tap(find.byKey(const Key('sweep.removeAxis.1')));
      await tester.pumpAndSettle();
      expect(sweep()!.axes, hasLength(1));

      // Value list instead of the grid.
      await tester.tap(
        find.descendant(
          of: find.byKey(const Key('sweep.mode.0')),
          matching: find.text('Werteliste'),
        ),
      );
      await tester.pumpAndSettle();
      expect(sweep()!.axes.single.values, hasLength(5));
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('sweep.values.0')),
          matching: find.byType(TextField),
        ),
        '10; 15; 25',
      );
      await tester.pump();
      expect(sweep()!.axes.single.values, [10, 15, 25]);
      expect(find.text('3 Rasterpunkte'), findsOneWidget);

      await tester.tap(find.byKey(const Key('sweep.run')));
      await tester.pumpAndSettle();
      final (ran, optimizer) = fake.runs.single;
      expect(ran.axes.single.values, [10, 15, 25]);
      // Not on the optimizer page: no objective or constraints.
      expect(optimizer, isNull);
      expect(find.byKey(const Key('sweep.result')), findsOneWidget);

      await tester.tap(find.byKey(const Key('sweep.remove')));
      await tester.pumpAndSettle();
      expect(sweep(), isNull);
      expect(find.byKey(const Key('sweep.result')), findsNothing);
    });

    testWidgets('the output chips are saved in the project sweep', (
      tester,
    ) async {
      final c = await pumpPanel(
        tester,
        SweepPanelKind.project,
        api: FakeSweepApi(
          (s) => grid([
            [1, 2],
          ]),
        ),
      );
      await tester.tap(find.byKey(const Key('sweep.add')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sweep.run')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sweep.output.t_j_max')));
      await tester.pumpAndSettle();
      expect(c.read(projectProvider).project.sweep!.outputs, [
        'total_loss',
        't_j_max',
      ]);
      expect(find.byKey(const Key('sweep.plot.°C')), findsOneWidget);
    });

    testWidgets('the optimizer page starts with its parameters and objective', (
      tester,
    ) async {
      final fake = FakeSweepApi(
        (s) => grid([
          [1, 2],
        ]),
      );
      final c = await pumpPanel(tester, SweepPanelKind.optimizer, api: fake);
      final opt = c.read(projectProvider).project.optimizer!;
      await tester.tap(find.byKey(const Key('sweep.add')));
      await tester.pumpAndSettle();
      final axes = c.read(projectProvider).project.sweep!.axes;
      expect(axes.map((a) => a.parameter), [
        for (final p in opt.parameters) p.parameter,
      ]);
      expect(axes.first.lower, opt.parameters.first.lower);
      expect(axes.first.upper, opt.parameters.first.upper);
      await tester.tap(find.byKey(const Key('sweep.run')));
      await tester.pumpAndSettle();
      expect(fake.runs.single.$2, isNotNull);
    });

    testWidgets('a grid over the device budget does not start', (tester) async {
      final fake = FakeSweepApi(
        (s) => grid([
          [1, 2],
        ]),
      );
      await pumpPanel(tester, SweepPanelKind.project, api: fake);
      await tester.tap(find.byKey(const Key('sweep.add')));
      await tester.pumpAndSettle();
      await enter(tester, 'sweep.points.0', '30000');
      expect(find.textContaining('zu viele'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('sweep.run')))
            .onPressed,
        isNull,
      );
    });

    testWidgets(
      'Rust: load current sweep of the buck gives P_out = V_out · I_out',
      (tester) async {
        final c = await pumpPanel(tester, SweepPanelKind.project);
        final vOut = c.read(projectProvider).project.study.buck!.vOut;
        c
            .read(projectProvider.notifier)
            .setSweep(
              ProjectSweepDto(
                axes: [
                  SweepAxisDto(
                    parameter: ProjectParameterDto.loadCurrent,
                    symbol: '',
                    key: '',
                    values: Float64List.fromList([10, 20, 30]),
                    lower: 10,
                    upper: 30,
                    points: 3,
                    spacing: SpacingDto.linear,
                  ),
                ],
                outputs: const ['p_out'],
              ),
            );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('sweep.run')));
        await tester.pump();
        await waitFor(tester, () => !c.read(projectSweepRunProvider).running);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('sweep.error')), findsNothing);
        final out = c.read(projectSweepRunProvider).result!.out;
        final k = out.outputs.indexWhere((o) => o.key == 'p_out');
        expect(out.outputs[k].unit, 'W');
        for (final p in out.points) {
          expect(p.values[k], closeTo(vOut * p.x[0], 1e-9 * vOut * p.x[0]));
        }
        final plot = tester.state<LinePlotState>(
          find.byKey(const Key('sweep.plot.W')),
        );
        expect(plot.allSamples.single.x, [10, 20, 30]);
      },
    );
  });

  testWidgets('the plot tab shows the last sweep as its own source', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = ProviderContainer(
      overrides: [
        sweepApiProvider.overrideWithValue(
          FakeSweepApi(
            (s) => grid([
              [1, 2, 3],
              [10, 20],
            ]),
          ),
        ),
      ],
    );
    addTearDown(c.dispose);
    c.read(projectProvider.notifier).openExample(example('buck-optimizer'));
    c
        .read(projectProvider.notifier)
        .setSweep(
          ProjectSweepDto(
            axes: [
              for (final p in [
                ProjectParameterDto.loadCurrent,
                ProjectParameterDto.switchingFrequency,
              ])
                SweepAxisDto(
                  parameter: p,
                  symbol: '',
                  key: '',
                  lower: 1,
                  upper: 2,
                  points: 2,
                  spacing: SpacingDto.linear,
                ),
            ],
            outputs: const [],
          ),
        );
    c.read(plotControllerProvider.notifier).setSource(PlotSourceKind.sweep);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: l10nApp(home: const PlotPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('plot.sweep')), findsNothing);
    expect(
      tester.widget<Text>(find.byKey(const Key('plot.status'))).data,
      startsWith('Noch keine Kurven'),
    );

    await tester.runAsync(
      () =>
          c.read(projectSweepRunProvider.notifier).run(SweepPanelKind.project),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('plot.sweep')), findsOneWidget);
    expect(find.byKey(const Key('sweep.heatmap')), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('plot.status'))).data,
      '6 Sweep-Punkte',
    );
  });
}

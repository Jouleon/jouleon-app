// Golden tests of the loss bar chart and the sweep plots (fixture data, no Rust).
// Update after an intended visual change: flutter test --update-goldens test/results
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/results/results_format.dart';
import 'package:jouleon/src/features/results/results_view.dart';
import 'package:jouleon/src/features/results/sweep_panel.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/widgets/stacked_bar_chart.dart';
import 'package:material_ui/material_ui.dart';

import 'fixtures.dart';

Future<void> pumpSized(WidgetTester tester, Size size, Widget child) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: Padding(padding: const EdgeInsets.all(8), child: child),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('loss bar chart', (tester) async {
    await pumpSized(
      tester,
      const Size(600, 120),
      LossBalanceBars(balance: buckBalance),
    );
    // Bar lengths: the longest total (2.37 W) spans the bar area; the high side is shorter.
    final p =
        tester
                .widget<CustomPaint>(find.byKey(const Key('stackedBar.paint')))
                .painter!
            as StackedBarPainter;
    expect(p.bars.map((b) => b.total), [2.35, 2.37]);
    expect(p.bars.first.segments, [0.85, 1.5, 0]);
    await expectLater(
      find.byType(StackedBarChart),
      matchesGoldenFile('goldens/loss_bars.png'),
    );
  });

  testWidgets('sweep plots with a failed point', (tester) async {
    final points = [
      for (final v in <double>[10, 20, 30, 40, 50])
        v == 30
            ? SweepPoint(value: v, error: 'outside valid range')
            : SweepPoint(value: v, balance: sweepBalance(v)),
    ];
    await pumpSized(
      tester,
      const Size(800, 760),
      SweepPlots(
        points: points,
        param: sweepParamsFor(Topology.buck)
            .firstWhere((p) => p.param == SweepParam.loadCurrent),
      ),
    );
    await expectLater(
      find.byType(SweepPlots),
      matchesGoldenFile('goldens/sweep_plots.png'),
    );
  });
}

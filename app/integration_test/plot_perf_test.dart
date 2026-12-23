// Frame timing of the plot prototype in a real app (100 000 samples, Rust decimation).
//
// Run on a desktop in profile mode, from app/:
//   flutter drive --profile -d linux \
//     --driver=test_driver/perf_driver.dart --target=integration_test/plot_perf_test.dart
// The summary lands in build/plot_frame_timing.timeline_summary.json
// (average/90th/99th percentile frame build and rasterizer times, missed frame counts).
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:jouleon/src/app.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/shell/app_view.dart';
import 'package:material_ui/material_ui.dart';

import '../test/support/layout.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Real frame pacing instead of the test clock, so the timeline shows real frame times.
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('pan and zoom 100 000 samples', (tester) async {
    await RustLib.init();
    await tester.pumpWidget(const ProviderScope(child: JouleonApp()));
    await openView(tester, AppView.plot);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('plot.source')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Demo-Signal (100 000 Abtastwerte)').last);
    await tester.pumpAndSettle();
    final plot = find.byKey(const Key('plot.pane.V'));
    final center = tester.getCenter(plot);

    await binding.traceAction(() async {
      final mouse = TestPointer(1, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(mouse.hover(center));
      // Zoom in step by step around the centre, then pan, then zoom out again.
      for (var i = 0; i < 60; i++) {
        await tester.sendEventToBinding(mouse.scroll(const Offset(0, -20)));
        await tester.pump(const Duration(milliseconds: 16));
      }
      final drag = await tester.startGesture(center);
      for (var i = 0; i < 240; i++) {
        await drag.moveBy(Offset(i % 120 < 60 ? -8 : 8, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await drag.up();
      for (var i = 0; i < 60; i++) {
        await tester.sendEventToBinding(mouse.scroll(const Offset(0, 20)));
        await tester.pump(const Duration(milliseconds: 16));
      }
    }, reportKey: 'plot_frame_timing');
  });
}

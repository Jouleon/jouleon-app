// Frame timing of the field image with a 10 000-triangle map (P5-APP-02 acceptance 3).
//
// Run on a desktop in profile mode, from app/:
//   flutter drive --profile -d linux \
//     --driver=test_driver/perf_driver.dart --target=integration_test/field_perf_test.dart
// The summary lands in build/field_frame_timing.timeline_summary.json. The map is the field
// of the busbar template from Rust (jouleon-fem2d), decimated to at most 10 000 triangles;
// the test zooms, pans and zooms out like plot_perf_test.dart.
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/widgets/field_map_view.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('pan and zoom a 10 000-triangle field image', (tester) async {
    await RustLib.init();
    // Busbar 10 × 2 mm at 100 kHz, refinement 2, decimated to ≤ 10 000 triangles in Rust.
    final map = await field2DEddyFieldMap(
      template: const EddyTemplateDto(
        kind: EddyTemplateKind.busbar,
        width: 10e-3,
        thickness: 2e-3,
        rReturn: 30e-3,
        sigma: 5.8e7,
        muR: 1,
        fineness: 2,
      ),
      f: 100e3,
      quantity: FieldQuantityDto.currentDensity,
      currentPeak: 1,
      refinement: 2,
      maxTriangles: 10000,
    );
    // ignore: avoid_print
    print(
      'field map: ${map.values.length} triangles (${map.trianglesSolved} solved)',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 1200,
            height: 800,
            child: FieldMapView(key: const Key('field.view'), map: map),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final image = find.byKey(const Key('field.image'));
    final center = tester.getCenter(image);

    await binding.traceAction(() async {
      final mouse = TestPointer(1, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(mouse.hover(center));
      for (var i = 0; i < 60; i++) {
        await tester.sendEventToBinding(mouse.scroll(const Offset(0, -40)));
        await tester.pump(const Duration(milliseconds: 16));
      }
      final drag = await tester.startGesture(center);
      for (var i = 0; i < 240; i++) {
        await drag.moveBy(Offset(i % 120 < 60 ? -6 : 6, i % 60 < 30 ? 2 : -2));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await drag.up();
      for (var i = 0; i < 60; i++) {
        await tester.sendEventToBinding(mouse.scroll(const Offset(0, 40)));
        await tester.pump(const Duration(milliseconds: 16));
      }
    }, reportKey: 'field_frame_timing');
  });
}

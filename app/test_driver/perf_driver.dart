// Host side of the frame-timing tests in integration_test/ (plot_perf_test.dart,
// field_perf_test.dart): writes every reported timeline to
// build/<key>.timeline_summary.json (key e.g. plot_frame_timing, field_frame_timing).
import 'package:flutter_driver/flutter_driver.dart' as driver;
import 'package:integration_test/integration_test_driver.dart';

Future<void> main() => integrationDriver(
  responseDataCallback: (data) async {
    if (data == null) return;
    for (final MapEntry(:key, :value) in data.entries) {
      final timeline = driver.Timeline.fromJson(value as Map<String, dynamic>);
      await driver.TimelineSummary.summarize(timeline)
          .writeTimelineToFile(key, pretty: true);
    }
  },
);

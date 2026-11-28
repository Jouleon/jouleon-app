// Host side of integration_test/plot_perf_test.dart: writes the frame timing summary to
// build/plot_frame_timing.timeline_summary.json.
import 'package:flutter_driver/flutter_driver.dart' as driver;
import 'package:integration_test/integration_test_driver.dart';

Future<void> main() => integrationDriver(
  responseDataCallback: (data) async {
    if (data == null) return;
    final timeline = driver.Timeline.fromJson(
      data['plot_frame_timing'] as Map<String, dynamic>,
    );
    await driver.TimelineSummary.summarize(timeline)
        .writeTimelineToFile('plot_frame_timing', pretty: true);
  },
);

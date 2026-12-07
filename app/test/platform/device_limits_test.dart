// Run limits by device (issues #277, #278). Expected values are worked out by hand from the
// documented budgets in device_limits.dart, not by calling the code under test.
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/device_limits.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/units.dart';

const gib = 1 << 30;

void main() {
  tearDown(() {
    DeviceResources.current = null;
    debugDefaultTargetPlatformOverride = null;
    resetTransientThroughput();
  });

  group('transient limits', () {
    test('unknown or low-RAM device: the fixed mobile floor', () {
      expect(mobileTransientLimitsFor(null), mobileTransientLimits);
      expect(
        mobileTransientLimitsFor(
          const DeviceResources(
            totalMemory: 16 * gib,
            availableMemory: 8 * gib,
            cores: 8,
            lowRam: true,
          ),
        ),
        mobileTransientLimits,
      );
    });

    test('8 GiB, 4 GiB free, 8 cores', () {
      // Budget min(8/8, 4/2) GiB = 1 GiB; 2^30 / 16384 = 65 536 → 65 000 triangles.
      // Steps 8 · 2500 = 20 000.
      expect(
        mobileTransientLimitsFor(
          const DeviceResources(
            totalMemory: 8 * gib,
            availableMemory: 4 * gib,
            cores: 8,
          ),
        ),
        const TransientLimitsDto(maxSteps: 20000, maxTriangles: 65000),
      );
    });

    test('small phone stays at the floor, big tablet at the desktop cap', () {
      // 2 GiB, 512 MiB free: budget 256 MiB → 16 384 triangles < 20 000; 4 cores → 10 000.
      expect(
        mobileTransientLimitsFor(
          const DeviceResources(
            totalMemory: 2 * gib,
            availableMemory: gib ~/ 2,
            cores: 4,
          ),
        ),
        const TransientLimitsDto(maxSteps: 10000, maxTriangles: 20000),
      );
      // 64 GiB, 32 GiB free: budget 8 GiB → 524 288 > 200 000; 64 cores → 160 000 > 100 000.
      expect(
        mobileTransientLimitsFor(
          const DeviceResources(
            totalMemory: 64 * gib,
            availableMemory: 32 * gib,
            cores: 64,
          ),
        ),
        desktopTransientLimits,
      );
    });

    test('desktop ignores the device', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      DeviceResources.current = const DeviceResources(
        totalMemory: gib,
        availableMemory: gib,
        cores: 1,
      );
      expect(transientLimits(), desktopTransientLimits);
    });

    test('channel map', () {
      expect(DeviceResources.fromMap(null), isNull);
      expect(DeviceResources.fromMap({'totalMemory': 1}), isNull);
      final d = DeviceResources.fromMap({
        'totalMemory': 8 * gib,
        'availableMemory': 3 * gib,
        'cores': 0,
        'lowRam': true,
      })!;
      expect(
        (d.totalMemory, d.availableMemory, d.cores, d.lowRam),
        (8 * gib, 3 * gib, 1, true),
      );
    });
  });

  test('step count matches ceil(t_stop / h) with the Rust tolerance', () {
    expect(transientStepCount(500e-6, 5e-6), 100);
    expect(transientStepCount(1e-3, 3e-4), 4);
    expect(transientStepCount(1e-9, 1), 1);
    expect(transientStepCount(0, 1e-6), isNull);
    expect(transientStepCount(1e-3, double.nan), isNull);
  });

  test('duration estimate: default speed, then the measured one', () {
    // 1000 steps · 20 000 triangles / 2e6 per s = 10 s.
    expect(estimateTransientDuration(1000, 20000), const Duration(seconds: 10));
    // Measured: 500 steps · 10 000 triangles in 1 s = 5e6 per s → 4 s.
    recordTransientRun(500, 10000, const Duration(seconds: 1));
    expect(estimateTransientDuration(1000, 20000), const Duration(seconds: 4));
  });

  test('duration text', () {
    expect(formatDurationApprox(const Duration(milliseconds: 300)), '< 1 s');
    expect(formatDurationApprox(const Duration(seconds: 45)), '45 s');
    expect(formatDurationApprox(const Duration(seconds: 200)), '3 min');
    expect(formatDurationApprox(const Duration(minutes: 80)), '1 h 20 min');
    expect(formatDurationApprox(const Duration(hours: 2)), '2 h');
  });

  group('grid budget', () {
    test('desktop: only the per-axis cap', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      expect(gridPointBudget(), isNull);
      expect(maxGridPointsFor(3), maxGridPoints);
    });

    test('phone: n^parameters within the budget', () {
      // flutter test runs as Android. Unknown device: 500 points.
      expect(gridPointBudget(), 500);
      expect(maxGridPointsFor(1), 101);
      expect(maxGridPointsFor(2), 22); // 22² = 484, 23² = 529
      expect(maxGridPointsFor(3), 7); // 7³ = 343, 8³ = 512
      // 12 cores: 1500 points.
      DeviceResources.current = const DeviceResources(
        totalMemory: 12 * gib,
        availableMemory: 6 * gib,
        cores: 12,
      );
      expect(gridPointBudget(), 1500);
      expect(maxGridPointsFor(2), 38); // 38² = 1444, 39² = 1521
      expect(maxGridPointsFor(3), 11); // 11³ = 1331, 12³ = 1728
    });
  });
}

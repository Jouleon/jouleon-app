// Run limits of heavy calculations by device (issues #277, #278): the 2D field transient and
// the optimizer's grid sweep. On the desktop the fixed desktop limits apply; on phones and
// tablets the limits follow the memory and the core count that Android reports
// (MainActivity.kt "deviceInfo"), with the old fixed values as the floor.
//
// No physics here: the numbers are budgets for memory and run time, not model results. The
// Rust side checks the limits again and names them in its message.
import 'dart:math' as math;

import 'platform.dart';
import 'rust/api.dart';

/// Memory and processor of the device, as Android reports them.
class DeviceResources {
  const DeviceResources({
    required this.totalMemory,
    required this.availableMemory,
    required this.cores,
    this.lowRam = false,
  });

  /// Total memory of the device in bytes (`ActivityManager.MemoryInfo.totalMem`).
  final int totalMemory;

  /// Memory available to apps at app start in bytes (`MemoryInfo.availMem`).
  final int availableMemory;

  /// Number of processor cores (`Runtime.availableProcessors()`), at least 1.
  final int cores;

  /// `true` on a device Android marks as low-RAM (`ActivityManager.isLowRamDevice`).
  final bool lowRam;

  /// Resources of this device; set by `AndroidPlatform.init` on Android, `null` elsewhere
  /// (and when the query failed). Tests may set it.
  static DeviceResources? current;

  /// Reads the map of the platform channel; `null` if a value is missing.
  static DeviceResources? fromMap(Map<Object?, Object?>? m) {
    final total = m?['totalMemory'];
    final avail = m?['availableMemory'];
    final cores = m?['cores'];
    if (total is! int || avail is! int || cores is! int) return null;
    return DeviceResources(
      totalMemory: total,
      availableMemory: avail,
      cores: math.max(1, cores),
      lowRam: m?['lowRam'] == true,
    );
  }
}

/// Limits of a 2D field transient run on the desktop (strategy §6.7).
const desktopTransientLimits = TransientLimitsDto(
  maxSteps: 100000,
  maxTriangles: 200000,
);

/// Smallest limits on phones and tablets: used when the device is unknown or low on memory.
const mobileTransientLimits = TransientLimitsDto(
  maxSteps: 2000,
  maxTriangles: 20000,
);

/// Memory budget of a transient run per mesh triangle (bytes): system matrices, the
/// factorization and the field maps. A conservative estimate for P1 meshes.
const transientBytesPerTriangle = 16 * 1024;

/// Time steps allowed per processor core: the run time grows with the steps, faster devices
/// get more.
const transientStepsPerCore = 2500;

/// Memory budget of one heavy run in bytes: an eighth of the device memory, at most half of
/// what is available at app start.
int runMemoryBudget(DeviceResources d) =>
    math.min(d.totalMemory ~/ 8, d.availableMemory ~/ 2);

/// Limits of the 2D field transient on a phone or tablet with [d]: the mesh from the memory
/// budget ([runMemoryBudget] / [transientBytesPerTriangle]); the time steps from the core count
/// ([transientStepsPerCore]), since a run records only a few scalars per step and its run time
/// grows with the steps. Never below [mobileTransientLimits], never above
/// [desktopTransientLimits].
TransientLimitsDto mobileTransientLimitsFor(DeviceResources? d) {
  if (d == null || d.lowRam) return mobileTransientLimits;
  final triangles = (runMemoryBudget(d) ~/ transientBytesPerTriangle).clamp(
    mobileTransientLimits.maxTriangles,
    desktopTransientLimits.maxTriangles,
  );
  // Round down to whole thousands so the hint reads well.
  final maxTriangles = math.max(
    mobileTransientLimits.maxTriangles,
    triangles ~/ 1000 * 1000,
  );
  final steps = (d.cores * transientStepsPerCore).clamp(
    mobileTransientLimits.maxSteps,
    desktopTransientLimits.maxSteps,
  );
  return TransientLimitsDto(
    maxSteps: math.max(mobileTransientLimits.maxSteps, steps ~/ 100 * 100),
    maxTriangles: maxTriangles,
  );
}

/// Limits of the 2D field transient on this device ([isDesktopPlatform],
/// [DeviceResources.current]).
TransientLimitsDto transientLimits() => isDesktopPlatform
    ? desktopTransientLimits
    : mobileTransientLimitsFor(DeviceResources.current);

/// Number of time steps of a transient run from 0 to [tStop] with step [h] (both in s):
/// `ceil(tStop / h)`, at least 1, with the same round-off tolerance as the Rust side
/// (`step_count` in jouleon-ffi). `null` for invalid inputs.
int? transientStepCount(double tStop, double h) {
  if (!(tStop > 0 && tStop.isFinite && h > 0 && h.isFinite)) return null;
  final n = ((tStop / h) * (1 - 1e-12)).ceil();
  return math.max(1, n);
}

/// Measured speed of the transient solver on this device in triangle-steps per second, from
/// the last finished run ([recordTransientRun]); `null` before the first run.
double? _transientThroughput;

/// Speed assumed before the first run (triangle-steps per second): a mid-range phone core.
const defaultTransientThroughput = 2e6;

/// Records a finished run ([steps] time steps of [triangles] triangles in [elapsed]) for the
/// duration estimate.
void recordTransientRun(int steps, int triangles, Duration elapsed) {
  final s = elapsed.inMicroseconds / 1e6;
  if (s <= 0 || steps <= 0 || triangles <= 0) return;
  _transientThroughput = steps * triangles / s;
}

/// Forgets the measured speed (tests).
void resetTransientThroughput() => _transientThroughput = null;

/// Estimated duration of a run with [steps] time steps on a mesh of [triangles] triangles,
/// from the measured speed of the last run on this device (or [defaultTransientThroughput]).
Duration estimateTransientDuration(int steps, int triangles) {
  final rate = _transientThroughput ?? defaultTransientThroughput;
  final s = steps * triangles / rate;
  return Duration(milliseconds: (s * 1000).round());
}

/// Largest number of grid values per axis offered in the UI (the core caps the total).
const maxGridPoints = 101;

/// Grid points of one sweep per processor core on phones and tablets.
const mobileGridPointsPerCore = 125;

/// Total grid points of one sweep on phones and tablets: [mobileGridPointsPerCore] per core,
/// between 500 and 2000 (500 for an unknown or low-RAM device). `null` on the desktop (only the
/// per-axis limit [maxGridPoints] applies).
int? gridPointBudget() {
  if (isDesktopPlatform) return null;
  final d = DeviceResources.current;
  if (d == null || d.lowRam) return 500;
  return (d.cores * mobileGridPointsPerCore).clamp(500, 2000);
}

/// Largest number of values per axis for a sweep over [parameters] (1 to 3) parameters:
/// [maxGridPoints], and on phones the largest n with n^parameters ≤ [gridPointBudget].
int maxGridPointsFor(int parameters) {
  final budget = gridPointBudget();
  if (budget == null || parameters < 1) return maxGridPoints;
  var n = 2;
  while (n < maxGridPoints && _pow(n + 1, parameters) <= budget) {
    n++;
  }
  return n;
}

int _pow(int b, int e) {
  var r = 1;
  for (var i = 0; i < e; i++) {
    r *= b;
  }
  return r;
}

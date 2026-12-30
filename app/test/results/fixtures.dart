// Fixed inputs for the results tests (no Rust): a buck project and loss balances with values
// as Rust returns them. Expected display text in the tests is written out by hand.
import 'package:jouleon/src/features/results/results_providers.dart';
import 'package:jouleon/src/rust/api.dart';

const buckProject = ProjectDto(
  name: 'Test-Buck',
  componentsJson: '',
  parts: [
    PartDto(id: 'hs', libraryId: 'example-a', kind: DeviceKind.mosfet),
    PartDto(id: 'ls', libraryId: 'example-b', kind: DeviceKind.mosfet),
  ],
  thermal: ThermalDto(
    kind: ThermalKind.perDevice,
    tAmbient: 40,
    devices: [
      ThermalDeviceDto(part_: 'hs', rTh: 10),
      ThermalDeviceDto(part_: 'ls', rTh: 10),
    ],
  ),
  study: StudyDto(
    topology: Topology.buck,
    buck: BuckStudyDto(
      vIn: 48,
      vOut: 12,
      iOut: 20,
      iRipple: 4,
      fSw: 200e3,
      highSide: 'hs',
      lowSide: 'ls',
    ),
  ),
);

/// Buck balance: 2.35 W + 2.37 W = 4.72 W, per-device sink-less thermal setup.
const buckBalance = LossBalance(
  warnings: [],
  devices: [
    DeviceLoss(
      id: 'hs',
      role: 'high_side',
      kind: DeviceKind.mosfet,
      libraryId: 'example-a',
      conductionW: 0.85,
      switchingW: 1.5,
      reverseRecoveryW: 0,
      recovery: RecoveryPlace.ownValue,
      totalW: 2.35,
      tJ: 61.04,
    ),
    DeviceLoss(
      id: 'ls',
      role: 'low_side',
      kind: DeviceKind.mosfet,
      libraryId: 'example-b',
      conductionW: 2.25,
      switchingW: 0,
      reverseRecoveryW: 0.12,
      recovery: RecoveryPlace.ownValue,
      totalW: 2.37,
      tJ: 70.96,
    ),
  ],
  totalW: 4.72,
);

/// [buckBalance] with the recovery of the switch counted at [recovery] and a partner with or without a loss.
LossBalance recoveryBalance({
  required RecoveryPlace recovery,
  required DeviceKind partner,
  double recoveryW = 0,
}) => LossBalance(
  warnings: [],
  devices: [
    DeviceLoss(
      id: 'hs',
      role: 'high_side',
      kind: DeviceKind.mosfet,
      libraryId: 'example-a',
      conductionW: 1,
      switchingW: 1.5,
      reverseRecoveryW: 0,
      recovery: recovery,
      totalW: 2.5,
      tJ: 60,
    ),
    DeviceLoss(
      id: 'ls',
      role: 'low_side',
      kind: partner,
      libraryId: 'example-b',
      conductionW: 2,
      switchingW: 0,
      reverseRecoveryW: recoveryW,
      recovery: RecoveryPlace.ownValue,
      totalW: 2 + recoveryW,
      tJ: 70,
    ),
  ],
  totalW: 4.5 + recoveryW,
);

/// Balance at sweep value [v]: losses grow linearly with v (test data, not physics).
LossBalance sweepBalance(double v) => LossBalance(
  warnings: [],
  devices: [
    DeviceLoss(
      id: 'hs',
      role: 'high_side',
      kind: DeviceKind.mosfet,
      libraryId: 'example-a',
      conductionW: v,
      switchingW: 1,
      reverseRecoveryW: 0,
      recovery: RecoveryPlace.ownValue,
      totalW: v + 1,
      tJ: 40 + 2 * v,
    ),
    DeviceLoss(
      id: 'ls',
      role: 'low_side',
      kind: DeviceKind.mosfet,
      libraryId: 'example-b',
      conductionW: 2 * v,
      switchingW: 0,
      reverseRecoveryW: 0,
      recovery: RecoveryPlace.ownValue,
      totalW: 2 * v,
      tJ: 40 + 3 * v,
    ),
  ],
  totalW: 3 * v + 1,
);

/// Fake bridge: fixed balance; sweep values 10, 20, …; the value 30 fails.
class FakeResultsApi extends ResultsApi {
  FakeResultsApi({this.balance = buckBalance, this.evaluateError});

  final LossBalance balance;
  final String? evaluateError;
  final sweeps = <(SweepParam, double, double, int)>[];

  @override
  Future<LossBalance> evaluate(
    ProjectDto project, {
    double? esr,
    double? cOut,
  }) async {
    if (evaluateError != null) throw evaluateError!;
    return balance;
  }

  @override
  Future<List<SweepPoint>> sweep(
    ProjectDto project,
    SweepParam param,
    double from,
    double to,
    int n, {
    double? esr,
  }) async {
    sweeps.add((param, from, to, n));
    return [
      for (var i = 0; i < n; i++)
        if (from + i * (to - from) / (n - 1) case final v)
          v == 30
              ? SweepPoint(value: v, error: 'outside valid range')
              : SweepPoint(value: v, balance: sweepBalance(v)),
    ];
  }
}

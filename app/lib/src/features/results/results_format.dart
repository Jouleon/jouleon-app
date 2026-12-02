// Display text for the results screen: device role names, percentages and sweep parameters.
//
// Values are only scaled for display (fraction → %); SI formatting comes from units.dart.
import '../../rust/api.dart';
import '../../units.dart';
import '../../../l10n/l10n.dart';

/// Formats a fraction (0.25) as a percentage with one decimal (`25.0 %`); `–` if not finite.
String formatPercent(double fraction) =>
    fraction.isFinite ? '${formatFixedDecimals(fraction * 100, 1)} %' : '–';

/// Share of [part] in [total] for display (`part / total`), NaN when [total] is not positive.
double displayShare(double part, double total) =>
    total > 0 ? part / total : double.nan;

final RegExp _b6Role = RegExp(r'^(igbt|diode)_([abc])_(upper|lower)$');

/// Display name of a device role from Rust (`high_side`, `igbt_a_upper`, …).
String roleLabel(String role) {
  switch (role) {
    case 'high_side':
      return currentL10n.resultsRoleHighSide;
    case 'low_side':
      return currentL10n.resultsRoleLowSide;
  }
  final m = _b6Role.firstMatch(role);
  if (m == null) return role;
  final kind = m.group(1) == 'igbt' ? 'IGBT' : 'Diode';
  final phase = m.group(2)!.toUpperCase();
  return m.group(3) == 'upper'
      ? currentL10n.resultsRoleUpper(kind, phase)
      : currentL10n.resultsRoleLower(kind, phase);
}

/// Display data of a sweep parameter: label, SI unit and how its values are formatted.
class SweepParamInfo {
  const SweepParamInfo(this.param, this.label, this.unit);

  final SweepParam param;

  /// Label for the parameter picker and the x axis.
  final String label;

  /// SI unit (`A`, `Hz`, `V`, `°C`, or empty for dimensionless).
  final String unit;

  /// Formats a value of this parameter (°C with one decimal, others with SI prefix).
  String format(double v) =>
      unit == '°C' ? formatCelsius(v) : formatSi(v, unit);
}

/// Sweep parameters that [topology] supports, in picker order.
List<SweepParamInfo> sweepParamsFor(Topology topology) {
  final b6 = topology == Topology.b6;
  return [
    SweepParamInfo(
      SweepParam.loadCurrent,
      b6
          ? currentL10n.resultsSweepLoadCurrentPeak
          : currentL10n.studiesParamLoadCurrent,
      'A',
    ),
    SweepParamInfo(
      SweepParam.switchingFrequency,
      currentL10n.studiesParamSwitchingFrequency,
      'Hz',
    ),
    SweepParamInfo(
      SweepParam.inputVoltage,
      topology == Topology.buck
          ? currentL10n.studiesParamInputVoltage
          : currentL10n.resultsSweepDcLinkVoltage,
      'V',
    ),
    if (!b6) ...[
      SweepParamInfo(
        SweepParam.outputVoltage,
        currentL10n.studiesParamOutputVoltage,
        'V',
      ),
      SweepParamInfo(
        SweepParam.rippleCurrent,
        currentL10n.resultsSweepRippleCurrent,
        'A',
      ),
    ],
    if (b6) ...[
      SweepParamInfo(
        SweepParam.modulationIndex,
        currentL10n.studiesParamModulationIndex,
        '',
      ),
      SweepParamInfo(
        SweepParam.powerFactor,
        currentL10n.resultsSweepPowerFactorCosPhi,
        '',
      ),
    ],
    SweepParamInfo(
      SweepParam.ambientTemperature,
      currentL10n.studiesParamAmbientTemperature,
      '°C',
    ),
  ];
}

/// Current value of [param] in [project] (unit of the parameter), or null if the study does
/// not have it. Used only to suggest a sweep range.
double? currentSweepValue(ProjectDto project, SweepParam param) {
  final s = project.study;
  final bk = s.buck, hb = s.halfBridge, b6 = s.b6;
  return switch (param) {
    SweepParam.loadCurrent => bk?.iOut ?? hb?.iLAvg ?? b6?.iPeak,
    SweepParam.switchingFrequency => bk?.fSw ?? hb?.fSw ?? b6?.fSw,
    SweepParam.inputVoltage => bk?.vIn ?? hb?.vDc ?? b6?.vDc,
    SweepParam.outputVoltage => bk?.vOut ?? hb?.vOut,
    SweepParam.rippleCurrent => bk?.iRipple ?? hb?.iRipple,
    SweepParam.modulationIndex => b6?.m,
    SweepParam.powerFactor => b6?.cosPhi,
    SweepParam.ambientTemperature => project.thermal.tAmbient,
  };
}

/// Suggested sweep range around the project's current value: half to 1.5 times the value,
/// 0.1 … 1 for the dimensionless B6 parameters, and −20 °C … +40 °C around the ambient.
(double, double) defaultSweepRange(ProjectDto project, SweepParam param) {
  final v = currentSweepValue(project, param) ?? 1;
  return switch (param) {
    SweepParam.modulationIndex || SweepParam.powerFactor => (0.1, 1.0),
    SweepParam.ambientTemperature => (v - 20, v + 40),
    _ => (0.5 * v, 1.5 * v),
  };
}

// Display text for the results screen: device role names, percentages and sweep parameters.
//
// Values are only scaled for display (fraction → %); SI formatting comes from units.dart.
import 'dart:math' as math;

import '../../rust/api.dart';
import '../../rust/params.dart';
import '../project/project_edit.dart';
import '../../units.dart';
import '../../../l10n/l10n.dart';
import '../project/template_registry.dart';

/// Formats a fraction (0.25) as a percentage with one decimal (`25.0 %`); `–` if not finite.
String formatPercent(double fraction) =>
    fraction.isFinite ? '${formatFixedDecimals(fraction * 100, 1)} %' : '–';

/// Share of [part] in [total] for display (`part / total`), NaN when [total] is not positive.
double displayShare(double part, double total) =>
    total > 0 ? part / total : double.nan;

/// Device id of the output capacitor in the sweep outputs (`loss:capacitor`,
/// `jouleon_io::CAPACITOR_DEVICE`).
const capacitorDeviceId = 'capacitor';

/// Device id of the inductor in the per-device results of the load profile and the
/// sweep (`jouleon_io::INDUCTOR_DEVICE`).
const inductorDeviceId = 'inductor';

/// Readable name of the per-device result [id] of project [p] (load-profile results, sweep
/// outputs `loss:<id>`): the part placement as the part pickers name it ([partDisplayLabel],
/// e.g. "High-side switch (MOSFET)", "IGBT · Leg A upper"), "Inductor" for the inductor and
/// "Output capacitor" for the output capacitor.
/// An own circuit names its devices by their schematic part names, which stay as they are;
/// so does an id the project does not have (a result of an earlier topology).
String resultDeviceLabel(ProjectDto p, String id) {
  if (p.study.topology == Topology.circuit) return id;
  if (id == inductorDeviceId && !p.parts.any((x) => x.id == id)) {
    return currentL10n.missionInductorDevice;
  }
  if (id == capacitorDeviceId && !p.parts.any((x) => x.id == id)) {
    return currentL10n.reportCapacitorTitle;
  }
  return partDisplayLabel(p, id);
}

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
  if (m == null) return templateRoleIdLabel(role) ?? role;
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
  String format(double v) => switch (unit) {
    '°C' => formatCelsius(v),
    // An angle in rad, without SI prefix.
    'rad' => '${formatSiInput(v, prefix: false)} rad',
    _ => formatSi(v, unit),
  };
}

/// The sweep parameter of a project parameter that the registry links to an input; `null` for
/// the project parameters the sweep does not offer (inductor design, heat-sink resistance).
const Map<ProjectParameterDto, SweepParam> _sweepOf = {
  ProjectParameterDto.loadCurrent: SweepParam.loadCurrent,
  ProjectParameterDto.switchingFrequency: SweepParam.switchingFrequency,
  ProjectParameterDto.inputVoltage: SweepParam.inputVoltage,
  ProjectParameterDto.outputVoltage: SweepParam.outputVoltage,
  ProjectParameterDto.rippleCurrent: SweepParam.rippleCurrent,
  ProjectParameterDto.phaseShift: SweepParam.phaseShift,
  ProjectParameterDto.turnsRatio: SweepParam.turnsRatio,
  ProjectParameterDto.seriesInductance: SweepParam.seriesInductance,
  ProjectParameterDto.magnetizingInductance: SweepParam.magnetizingInductance,
  ProjectParameterDto.resonantCapacitance: SweepParam.resonantCapacitance,
};

/// The `project_sweep` parameter of [p] (for the report's 1-D sweep), `null` if it has none.
SweepParam? sweepParamOf(ProjectParameterDto p) => switch (p) {
  ProjectParameterDto.modulationIndex => SweepParam.modulationIndex,
  ProjectParameterDto.powerFactor => SweepParam.powerFactor,
  ProjectParameterDto.ambientTemperature => SweepParam.ambientTemperature,
  _ => _sweepOf[p],
};

/// The registry input of generic template [t] that [param] sweeps; `null` if it has none.
TemplateParameterDto? _templateInput(Topology t, SweepParam param) {
  final info = isGenericTemplate(t) ? templateInfoOf(t) : null;
  if (info == null) return null;
  for (final p in info.parameters) {
    if (p.parameter != null && _sweepOf[p.parameter] == param) return p;
  }
  return null;
}

/// Sweep parameters that [topology] supports, in picker order. A v2.3.0 template offers every
/// input that the registry links to a project parameter (label and unit from the registry),
/// then the ambient temperature.
List<SweepParamInfo> sweepParamsFor(Topology topology) {
  final info = isGenericTemplate(topology) ? templateInfoOf(topology) : null;
  if (info != null) {
    return [
      for (final p in info.parameters)
        if (_sweepOf[p.parameter] != null)
          SweepParamInfo(
            _sweepOf[p.parameter]!,
            templateText(p.labelKey),
            templateUnit(p),
          ),
      SweepParamInfo(
        SweepParam.ambientTemperature,
        currentL10n.studiesParamAmbientTemperature,
        '°C',
      ),
    ];
  }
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
  final input = _templateInput(s.topology, param);
  if (input != null) return s.template?.valueOf(input.key);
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
    // Only the v2.3.0 templates have these; they are read from the template study above.
    SweepParam.phaseShift ||
    SweepParam.turnsRatio ||
    SweepParam.seriesInductance ||
    SweepParam.magnetizingInductance ||
    SweepParam.resonantCapacitance => null,
  };
}

/// Suggested sweep range around the project's current value: half to 1.5 times the value,
/// 0.1 … 1 for the dimensionless B6 parameters, and −20 °C … +40 °C around the ambient.
(double, double) defaultSweepRange(ProjectDto project, SweepParam param) {
  final v = currentSweepValue(project, param) ?? 1;
  return switch (param) {
    SweepParam.modulationIndex || SweepParam.powerFactor => (0.1, 1.0),
    // The single phase shift of the DAB is valid up to π/2 rad.
    SweepParam.phaseShift => (0.5 * v, math.min(1.5 * v, 1.5)),
    SweepParam.ambientTemperature => (v - 20, v + 40),
    _ => (0.5 * v, 1.5 * v),
  };
}

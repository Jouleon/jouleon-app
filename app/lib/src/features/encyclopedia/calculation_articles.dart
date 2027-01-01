// Which articles describe a calculation that was made.
import '../../rust/api.dart';
import 'encyclopedia.dart';

/// Article of the closed-form calculation of [topology]; an own circuit has none and is simulated.
Article topologyArticle(Topology topology) => switch (topology) {
  Topology.buck => Article.buck,
  Topology.halfBridge => Article.halfBridge,
  Topology.b6 => Article.b6Inverter,
  Topology.circuit => Article.transient,
  Topology.boost => Article.boost,
  Topology.dab => Article.dab,
  Topology.fullBridge => Article.fullBridge,
  Topology.flyback => Article.flyback,
  Topology.pushPull => Article.pushPull,
  Topology.cllc || Topology.bidirectionalCll => Article.resonant,
};

/// Articles of the device losses of [balance]: one per device class in it.
List<Article> deviceArticles(LossBalance balance) => [
  if (balance.devices.any((d) => d.kind == DeviceKind.mosfet))
    Article.mosfetLosses,
  if (balance.devices.any((d) => d.kind != DeviceKind.mosfet))
    Article.igbtDiodeLosses,
];

/// The steps that led to the loss [balance] of a converter in the mode [mode], in their order.
List<Article> balanceArticles(
  Topology topology,
  SimulationModeDto mode,
  LossBalance balance,
) => [
  if (mode == SimulationModeDto.analytic)
    topologyArticle(topology)
  else ...[
    Article.steadyState,
    Article.lossesFromWaveforms,
  ],
  ...deviceArticles(balance),
  Article.switchingEnergy,
  Article.junctionTemperature,
  Article.efficiency,
];

/// Article of a solution on the geometry page.
Article fieldArticle(CustomSolveKind kind) => switch (kind) {
  CustomSolveKind.magnetostatic ||
  CustomSolveKind.eddyCurrent ||
  CustomSolveKind.inductanceCurve => Article.fieldMagnetic,
  CustomSolveKind.electrostatic => Article.fieldElectric,
  CustomSolveKind.thermal => Article.fieldThermal,
};

// The controller of an own circuit as the editor edits it: the JSON object `analysis.controller`
// of the project file (`jouleon_io::CircuitController`, format version 14), which crosses the
// bridge as text (`SchematicSimDto.controllerJson`). Data only; checks and runs are Rust's.
import 'dart:convert';

import '../../rust/schematic.dart';

/// A measured signal: [name] in the script, [signal] like `v(out)` or `i(L1)`.
typedef ControllerInput = ({String name, String signal});

/// A duty cycle: [name] in the script's result, [gates] that follow it, [initial] duty cycle
/// (0 to 1) until the first result acts (`null`: the one drawn at the switch).
typedef ControllerOutput = ({String name, List<String> gates, double? initial});

/// A number of the script, `p.<name>`.
typedef ControllerParameter = ({String name, double value});

class CircuitController {
  const CircuitController({
    this.enabled = true,
    this.tSample,
    this.tOffset = 0,
    this.tDelay,
    this.inputs = const [],
    this.outputs = const [],
    this.parameters = const [],
    this.script = '',
  });

  /// Reads [json]; throws a [FormatException] or [TypeError] for another text.
  factory CircuitController.parse(String json) {
    final m = jsonDecode(json) as Map<String, dynamic>;
    double? number(Object? x) => (x as num?)?.toDouble();
    final script = m['script'];
    return CircuitController(
      enabled: m['enabled'] as bool? ?? true,
      tSample: number(m['t_sample']),
      tOffset: number(m['t_offset']) ?? 0,
      tDelay: number(m['t_delay']),
      inputs: [
        for (final i in m['inputs'] as List)
          (name: i['name'] as String, signal: i['signal'] as String),
      ],
      outputs: [
        for (final o in m['outputs'] as List)
          (
            name: o['name'] as String,
            gates: [for (final g in o['gates'] as List) g as String],
            initial: number(o['initial']),
          ),
      ],
      parameters: [
        for (final p in m['parameters'] as List? ?? const [])
          (name: p['name'] as String, value: number(p['value'])!),
      ],
      script: script is List ? script.join('\n') : script as String,
    );
  }

  /// `false`: the circuit runs open loop, the controller is kept.
  final bool enabled;

  /// Sampling period in s; `null`: the PWM period of the first gate.
  final double? tSample;

  /// Time of the first sample in s.
  final double tOffset;

  /// Computation delay in s; `null`: one sampling period.
  final double? tDelay;
  final List<ControllerInput> inputs;
  final List<ControllerOutput> outputs;
  final List<ControllerParameter> parameters;

  /// Rhai source.
  final String script;

  String toJson() => jsonEncode({
    'enabled': enabled,
    if (tSample != null) 't_sample': tSample,
    't_offset': tOffset,
    if (tDelay != null) 't_delay': tDelay,
    'inputs': [
      for (final i in inputs) {'name': i.name, 'signal': i.signal},
    ],
    'outputs': [
      for (final o in outputs)
        {
          'name': o.name,
          'gates': o.gates,
          if (o.initial != null) 'initial': o.initial,
        },
    ],
    'parameters': [
      for (final p in parameters) {'name': p.name, 'value': p.value},
    ],
    'script': script.split('\n'),
  });

  CircuitController copyWith({
    bool? enabled,
    double? Function()? tSample,
    double? tOffset,
    double? Function()? tDelay,
    List<ControllerInput>? inputs,
    List<ControllerOutput>? outputs,
    List<ControllerParameter>? parameters,
    String? script,
  }) => CircuitController(
    enabled: enabled ?? this.enabled,
    tSample: tSample != null ? tSample() : this.tSample,
    tOffset: tOffset ?? this.tOffset,
    tDelay: tDelay != null ? tDelay() : this.tDelay,
    inputs: inputs ?? this.inputs,
    outputs: outputs ?? this.outputs,
    parameters: parameters ?? this.parameters,
    script: script ?? this.script,
  );

  /// This controller with [value] for the parameter number [index].
  CircuitController withParameter(int index, double value) => copyWith(
    parameters: [
      for (final (k, p) in parameters.indexed)
        k == index ? (name: p.name, value: value) : p,
    ],
  );
}

/// [s] with the controller [json] (`null`: none).
SchematicSimDto withController(SchematicSimDto s, String? json) =>
    SchematicSimDto(
      analysis: s.analysis,
      tStop: s.tStop,
      hMax: s.hMax,
      period: s.period,
      dcStart: s.dcStart,
      controllerJson: json,
      emcJson: s.emcJson,
      passivesJson: s.passivesJson,
    );

/// [s] with the settings [json] of the EMC view (`null`: the defaults).
SchematicSimDto withEmc(SchematicSimDto s, String? json) => SchematicSimDto(
  analysis: s.analysis,
  tStop: s.tStop,
  hMax: s.hMax,
  period: s.period,
  dcStart: s.dcStart,
  controllerJson: s.controllerJson,
  emcJson: json,
  passivesJson: s.passivesJson,
);

/// [s] with the data [json] for the losses of passive parts (`null`: none).
SchematicSimDto withPassives(SchematicSimDto s, String? json) =>
    SchematicSimDto(
      analysis: s.analysis,
      tStop: s.tStop,
      hMax: s.hMax,
      period: s.period,
      dcStart: s.dcStart,
      controllerJson: s.controllerJson,
      emcJson: s.emcJson,
      passivesJson: json,
    );

/// The settings [json] of the EMC view without what belongs to one drawing: the filter, which names its nets, and
/// the cables and loops of the estimate of the radiated emission with their currents. The limits stay.
String? withoutDrawing(String? json) {
  if (json == null) return null;
  final m = jsonDecode(json) as Map<String, dynamic>;
  final filter = m.remove('filter');
  final radiated = m['radiated'];
  final sources = radiated is Map ? radiated.remove('sources') : null;
  return filter == null && sources == null ? json : jsonEncode(m);
}

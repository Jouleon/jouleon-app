// L/C calculator next to the inductance and capacitance fields of the project page
// (jouleon-core #4): computes L or C from component parameters (core with air gap, A_L value,
// wires, coaxial line, PCB trace, plate capacitor) or from the ripple targets of the converter,
// and hands the value to the field. No physics here: the numbers come from the tools
// `lc_from_parameters` and `converter_filter_design` of `jouleon_ai::tools` through
// `rust/passives.dart`, the same definitions the assistant calls.
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../encyclopedia/encyclopedia.dart';
import '../encyclopedia/book_button.dart';
import '../../../l10n/l10n.dart';
import '../../messages.dart';
import '../../rust/api.dart';
import '../../rust/passives.dart' as rust;
import '../../units.dart';
import '../studies/study_widgets.dart' as study;
import 'project_edit.dart';

/// Operating point of the converter for the ripple mode of the calculator.
class LcRippleContext {
  const LcRippleContext({required this.topology, required this.values});

  /// Topology key of the tool `converter_filter_design`: `buck`, `boost`, `flyback`,
  /// `push_pull` or `full_bridge`.
  final String topology;

  /// The project's values in SI units by tool argument (`v_in`, `v_out`, `i_out`, `f_sw`, `n`,
  /// `l_lk`, `v_clamp`, `i_ripple`, `l`).
  final Map<String, double> values;
}

/// The ripple context of [p], or `null` for a topology the tool does not size.
LcRippleContext? lcRippleContextOf(ProjectDto p) {
  final s = p.study;
  final b = s.buck;
  if (s.topology == Topology.buck && b != null) {
    return LcRippleContext(
      topology: 'buck',
      values: {
        'v_in': b.vIn,
        'v_out': b.vOut,
        'i_out': b.iOut,
        'f_sw': b.fSw,
        if (b.l case final l?) 'l': l else 'i_ripple': b.iRipple,
      },
    );
  }
  final t = s.template;
  final key = switch (s.topology) {
    Topology.boost => 'boost',
    Topology.flyback => 'flyback',
    Topology.pushPull => 'push_pull',
    Topology.fullBridge => 'full_bridge',
    _ => null,
  };
  if (t == null || key == null) return null;
  final values = <String, double>{
    for (final k in const [
      'v_in',
      'v_out',
      'i_out',
      'f_sw',
      'n',
      'l_lk',
      'v_clamp',
      'i_ripple',
    ])
      if (t.valueOf(k) case final v?) k: v,
    if (key == 'flyback')
      if (t.valueOf('l_m') case final l?) 'l': l,
  };
  return LcRippleContext(topology: key, values: values);
}

/// Icon button that opens the calculator for a field of [unit] `H` or `F` and passes the
/// accepted value to [onApply].
class LcCalculatorButton extends StatelessWidget {
  const LcCalculatorButton({
    required this.fieldKey,
    required this.unit,
    required this.label,
    required this.onApply,
    this.ripple,
    super.key,
  });

  /// Id of the field, for the widget keys (`lc.<fieldKey>`).
  final String fieldKey;

  /// `H` or `F`.
  final String unit;

  /// Label of the field the value goes to (dialog title).
  final String label;
  final ValueChanged<double> onApply;

  /// Operating point for the ripple mode; `null`: component parameters only.
  final LcRippleContext? ripple;

  @override
  Widget build(BuildContext context) => IconButton(
    key: Key('lc.$fieldKey'),
    tooltip: context.l10n.lcCalculatorTooltip,
    icon: const Icon(Icons.calculate_outlined),
    onPressed: () => showDialog<void>(
      context: context,
      builder: (_) => LcCalculatorDialog(
        unit: unit,
        label: label,
        ripple: ripple,
        onApply: onApply,
      ),
    ),
  );
}

/// [field] with an [LcCalculatorButton] after it.
Widget withLcCalculator(Widget field, LcCalculatorButton button) => Row(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    Expanded(child: field),
    Padding(padding: const EdgeInsets.only(top: 4), child: button),
  ],
);

/// One numeric input of the calculator: tool argument, label and SI unit.
class _Input {
  const _Input(this.key, this.label, this.unit, {this.integer = false});
  final String key;
  final String Function(AppLocalizations) label;
  final String unit;
  final bool integer;
}

/// A closed form of `lc_from_parameters` and its inputs.
class _Model {
  const _Model(this.key, this.label, this.inputs, {this.inductance = true});
  final String key;
  final String Function(AppLocalizations) label;
  final List<_Input> inputs;

  /// `true`: offered for an inductance, else for a capacitance; the two-valued models are
  /// listed twice.
  final bool inductance;
}

final _length = _Input('length', (l) => l.lcInputLength, 'm');
final _radius = _Input('radius', (l) => l.lcInputRadius, 'm');
final _rInner = _Input('r_inner', (l) => l.lcInputRInner, 'm');
final _rOuter = _Input('r_outer', (l) => l.lcInputROuter, 'm');
final _epsR = _Input('eps_r', (l) => l.lcInputEpsR, '');
final _width = _Input('width', (l) => l.lcInputWidth, 'm');
final _height = _Input('height', (l) => l.lcInputHeight, 'm');

final _models = <_Model>[
  _Model('core', (l) => l.lcModelCore, [
    _Input('a_e', (l) => l.lcInputAe, 'm²'),
    _Input('l_e', (l) => l.lcInputLe, 'm'),
    _Input('mu_r', (l) => l.lcInputMuR, ''),
    _Input('l_g', (l) => l.lcInputLg, 'm'),
    _Input('fringing_window', (l) => l.lcInputFringingWindow, 'm'),
    _Input('turns', (l) => l.lcInputTurns, '', integer: true),
  ]),
  _Model('inductance_factor', (l) => l.lcModelInductanceFactor, [
    _Input('a_l', (l) => l.lcInputAl, 'H'),
    _Input('turns', (l) => l.lcInputTurns, '', integer: true),
  ]),
  _Model('round_wire', (l) => l.lcModelRoundWire, [_length, _radius]),
  _Model('wire_pair', (l) => l.lcModelWirePair, [
    _length,
    _radius,
    _Input('spacing', (l) => l.lcInputSpacing, 'm'),
  ]),
  _Model('coax', (l) => l.lcModelCoax, [_length, _rInner, _rOuter]),
  _Model('microstrip', (l) => l.lcModelMicrostrip, [
    _width,
    _height,
    _epsR,
    _length,
  ]),
  _Model('plate', (l) => l.lcModelPlate, [
    _Input('area', (l) => l.lcInputArea, 'm²'),
    _Input('gap', (l) => l.lcInputGap, 'm'),
    _epsR,
    _Input('layers', (l) => l.lcInputLayers, '', integer: true),
  ], inductance: false),
  _Model('coax', (l) => l.lcModelCoax, [
    _length,
    _rInner,
    _rOuter,
    _epsR,
  ], inductance: false),
  _Model('microstrip', (l) => l.lcModelMicrostrip, [
    _width,
    _height,
    _epsR,
    _length,
  ], inductance: false),
];

/// Inputs of the ripple mode beyond the operating point, by topology.
List<_Input> _operatingInputs(String topology) => [
  _Input('v_in', (l) => 'V_in', 'V'),
  _Input('v_out', (l) => 'V_out', 'V'),
  _Input('i_out', (l) => 'I_out', 'A'),
  _Input('f_sw', (l) => 'f_sw', 'Hz'),
  if (topology != 'buck' && topology != 'boost')
    _Input('n', (l) => l.lcInputTurnsRatio, ''),
  if (topology == 'flyback' || topology == 'full_bridge')
    _Input('l_lk', (l) => 'L_lk', 'H'),
  if (topology == 'flyback') _Input('v_clamp', (l) => 'V_cl', 'V'),
];

/// The calculator dialog (see the file comment).
class LcCalculatorDialog extends StatefulWidget {
  const LcCalculatorDialog({
    required this.unit,
    required this.label,
    required this.onApply,
    this.ripple,
    super.key,
  });

  final String unit;
  final String label;
  final LcRippleContext? ripple;
  final ValueChanged<double> onApply;

  @override
  State<LcCalculatorDialog> createState() => _LcCalculatorDialogState();
}

class _LcCalculatorDialogState extends State<LcCalculatorDialog> {
  bool get _inductance => widget.unit == 'H';
  late final List<_Model> _choices = [
    for (final m in _models)
      if (m.inductance == _inductance) m,
  ];
  late _Model _model = _choices.first;

  /// Ripple mode (converter) instead of component parameters; offered with a ripple context.
  late bool _byRipple = widget.ripple != null;

  /// Typed values in SI units by tool argument; the ripple mode starts with the project's.
  final Map<String, double?> _params = {};
  late final Map<String, double?> _op = {...?widget.ripple?.values};

  double? _value;
  String? _detail;
  String? _error;

  /// Ripple-mode inputs: the operating point, then the target. An inductance takes the ripple
  /// ΔI; a capacitance takes ΔV and the inductor ripple (or the given L of the project).
  List<_Input> get _rippleInputs {
    final topology = widget.ripple!.topology;
    final byL = !_inductance && _op['l'] != null && _op['i_ripple'] == null;
    return [
      ..._operatingInputs(topology),
      if (byL)
        _Input('l', (l) => topology == 'flyback' ? 'L_m' : 'L', 'H')
      else
        _Input('i_ripple', (l) => l.lcInputRipple, 'A'),
      if (!_inductance) _Input('delta_v', (l) => l.lcInputDeltaV, 'V'),
    ];
  }

  void _calculate() {
    final l10n = context.l10n;
    final inputs = _byRipple ? _rippleInputs : _model.inputs;
    final values = _byRipple ? _op : _params;
    final args = <String, Object>{
      if (_byRipple)
        'topology': widget.ripple!.topology
      else
        'model': _model.key,
    };
    for (final i in inputs) {
      final v = values[i.key];
      if (v == null) continue;
      args[i.key] = i.integer ? v.round() : v;
    }
    try {
      final out = jsonDecode(
        _byRipple
            ? rust.converterFilterDesign(argsJson: jsonEncode(args))
            : rust.lcFromParameters(argsJson: jsonEncode(args)),
      ) as Map<String, dynamic>;
      final key = _inductance
          ? (out['l_h'] ?? out['l_m_h'])
          : (out['c_f'] ?? out['c_out_f']);
      final crit = out['l_crit_h'];
      final fringing = out['fringing_factor'];
      final exact = (key as num?)?.toDouble();
      setState(() {
        // The field gets the value as shown, not 14 digits of it. From a ripple target it is
        // rounded up: a larger L or C keeps the ripple within the target.
        _value = exact == null ? null : roundSignificant(exact, up: _byRipple);
        _error = _value == null ? l10n.lcNoResult : null;
        _detail = _inductance && crit is num
            ? l10n.lcCriticalInductance(formatSi(crit.toDouble(), 'H'))
            : args['fringing_window'] != null && fringing is num
            ? l10n.lcFringingFactor(formatSiAny(fringing.toDouble(), ''))
            : !_byRipple && ((args['l_g'] as num?) ?? 0) > 0
            ? l10n.lcNoFringing
            : null;
      });
    } catch (e) {
      setState(() {
        _value = null;
        _detail = null;
        _error = localizedError(e);
      });
    }
  }

  Widget _field(_Input i, Map<String, double?> values) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: study.SiField(
      key: Key('lc.input.${i.key}'),
      label: i.label(context.l10n),
      value: values[i.key],
      unit: i.unit,
      prefix: !i.integer && unitTakesPrefix(i.unit),
      width: 260,
      optional: i.key == 'fringing_window',
      onChanged: (v) => setState(() {
        values[i.key] = v;
        _value = null;
        _detail = null;
      }),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final ripple = widget.ripple;
    return AlertDialog(
      key: const Key('lc.dialog'),
      title: WithBook(
        Article.passiveValues,
        child: Text(l10n.lcCalculatorTitle(widget.label)),
      ),
      content: SizedBox(
        width: 340,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (ripple != null)
                SegmentedButton<bool>(
                  key: const Key('lc.mode'),
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(
                      value: false,
                      label: Text(l10n.lcModeComponent),
                    ),
                    ButtonSegment(
                      value: true,
                      label: Text(
                        _inductance
                            ? l10n.lcModeCurrentRipple
                            : l10n.lcModeVoltageRipple,
                      ),
                    ),
                  ],
                  selected: {_byRipple},
                  onSelectionChanged: (s) => setState(() {
                    _byRipple = s.single;
                    _value = null;
                    _detail = null;
                    _error = null;
                  }),
                ),
              if (_byRipple) ...[
                const SizedBox(height: 8),
                Text(l10n.lcRippleHint, style: theme.textTheme.bodySmall),
                for (final i in _rippleInputs) _field(i, _op),
              ] else ...[
                const SizedBox(height: 8),
                DropdownButtonFormField<_Model>(
                  key: const Key('lc.model'),
                  initialValue: _model,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: l10n.lcModelLabel),
                  items: [
                    for (final m in _choices)
                      DropdownMenuItem(value: m, child: Text(m.label(l10n))),
                  ],
                  onChanged: (m) => setState(() {
                    if (m != null) _model = m;
                    _value = null;
                    _detail = null;
                    _error = null;
                  }),
                ),
                // Keyed by model: a model change re-creates its fields.
                Column(
                  key: ValueKey(_model),
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [for (final i in _model.inputs) _field(i, _params)],
                ),
              ],
              const SizedBox(height: 12),
              if (_value != null)
                Text(
                  l10n.lcResult(
                    _inductance ? 'L' : 'C',
                    formatSi(_value!, widget.unit),
                  ),
                  key: const Key('lc.result'),
                  style: theme.textTheme.titleMedium,
                ),
              if (_detail != null)
                Text(
                  _detail!,
                  key: const Key('lc.detail'),
                  style: theme.textTheme.bodySmall,
                ),
              if (_error != null)
                Text(
                  _error!,
                  key: const Key('lc.error'),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
        ),
        TextButton(
          key: const Key('lc.calculate'),
          onPressed: _calculate,
          child: Text(l10n.lcCalculateButton),
        ),
        FilledButton(
          key: const Key('lc.apply'),
          onPressed: _value == null
              ? null
              : () {
                  widget.onApply(_value!);
                  Navigator.of(context).pop();
                },
          child: Text(l10n.lcApplyButton),
        ),
      ],
    );
  }
}

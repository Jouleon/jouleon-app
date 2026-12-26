// Shared pieces of the study pages (Magnetics, Load profile, Optimizer, V20-APP-02): localised
// labels of the project parameters, a number field with SI prefixes, the confirmation
// dialog for proposals and the progress/cancel bar of a heavy run.
//
// No physics here: proposals are diffs computed in Rust (`project_file_diff`); this file only
// shows them and returns the user's answer.
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../rust/api.dart';
import '../../rust/params.dart';
import '../../units.dart';
import '../../widgets/field_width.dart';
import '../field2d/field_page.dart' show FieldProgressBar;
import '../../../l10n/l10n.dart';

/// Label of a project parameter.
String parameterLabel(ProjectParameterDto p) => switch (p) {
  ProjectParameterDto.loadCurrent => currentL10n.studiesParamLoadCurrent,
  ProjectParameterDto.switchingFrequency =>
    currentL10n.studiesParamSwitchingFrequency,
  ProjectParameterDto.inputVoltage => currentL10n.studiesParamInputVoltage,
  ProjectParameterDto.outputVoltage => currentL10n.studiesParamOutputVoltage,
  ProjectParameterDto.rippleCurrent => currentL10n.studiesParamRippleCurrent,
  ProjectParameterDto.modulationIndex =>
    currentL10n.studiesParamModulationIndex,
  ProjectParameterDto.powerFactor => currentL10n.studiesParamPowerFactor,
  ProjectParameterDto.ambientTemperature =>
    currentL10n.studiesParamAmbientTemperature,
  ProjectParameterDto.inductance => currentL10n.studiesParamInductance,
  ProjectParameterDto.sinkResistance => currentL10n.studiesParamSinkResistance,
  ProjectParameterDto.turns => currentL10n.studiesParamTurns,
  ProjectParameterDto.airGap => currentL10n.studiesParamAirGap,
  ProjectParameterDto.phaseShift => currentL10n.studiesParamPhaseShift,
  ProjectParameterDto.turnsRatio => currentL10n.studiesParamTurnsRatio,
  ProjectParameterDto.seriesInductance =>
    currentL10n.studiesParamSeriesInductance,
  ProjectParameterDto.magnetizingInductance =>
    currentL10n.studiesParamMagnetizingInductance,
  ProjectParameterDto.resonantCapacitance =>
    currentL10n.studiesParamResonantCapacitance,
};

/// Display unit of a parameter info (`1` is shown as no unit).
String parameterUnit(ParameterInfo p) => p.unit == '1' ? '' : p.unit;

/// Formats [v] in the unit of [p] for tables and read-outs.
String formatParameter(ParameterInfo p, double v) {
  final u = parameterUnit(p);
  if (p.isInteger) return v.round().toString();
  if (u == '°C') return formatCelsius(v);
  return formatSiAny(v, u);
}

/// Editable text of [v] in the unit of [p] ([parseSi] reads it back).
String parameterInput(ParameterInfo p, double v) =>
    formatSiInput(v, prefix: unitTakesPrefix(parameterUnit(p)) && !p.isInteger);

/// Number field with SI-prefix input (`200k`, `4.7µ`) and the unit as suffix. Calls
/// [onChanged] with the parsed SI value, or `null` while the text is not a number (the field
/// then shows an error).
class SiField extends StatefulWidget {
  const SiField({
    super.key,
    required this.label,
    required this.value,
    required this.unit,
    required this.onChanged,
    this.width = 150,
    this.prefix = true,
    this.optional = false,
  });

  final String label;
  final double? value;
  final String unit;
  final ValueChanged<double?> onChanged;

  /// Width in logical px; widened when the label needs more ([fieldWidthForLabel]).
  final double width;
  final bool prefix;

  /// `true`: an empty field is valid and reported as `null`.
  final bool optional;

  @override
  State<SiField> createState() => _SiFieldState();
}

class _SiFieldState extends State<SiField> {
  late final TextEditingController _c;
  bool _error = false;

  String _text(double? v) =>
      v == null ? '' : formatInput(v, widget.unit, prefix: widget.prefix);

  @override
  void initState() {
    super.initState();
    _c = TextEditingController(text: _text(widget.value));
  }

  @override
  void didUpdateWidget(SiField old) {
    super.didUpdateWidget(old);
    // Follow outside changes (load, apply) unless the text already means this value.
    if (widget.value != parseInput(_c.text, widget.unit) &&
        !(widget.value == null && _c.text.trim().isEmpty)) {
      _c.text = _text(widget.value);
      _error = false;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: fieldWidthForLabel(context, widget.label, min: widget.width),
    child: TextField(
      controller: _c,
      decoration: InputDecoration(
        labelText: widget.label,
        // Lengths are typed in mm ([inputUnit]); the value stays in m.
        suffixText: widget.unit.isEmpty ? null : inputUnit(widget.unit),
        isDense: true,
        errorText: _error ? context.l10n.studiesFieldNumberError : null,
      ),
      onChanged: (t) {
        final v = parseInput(t, widget.unit);
        final empty = t.trim().isEmpty;
        setState(() => _error = v == null && !(empty && widget.optional));
        widget.onChanged(v);
      },
    ),
  );
}

/// Shows the changes of a proposal and asks the user to confirm them; `true` only after
/// "Apply". Nothing is applied here: the caller applies the proposal on `true`.
Future<bool> confirmProjectChanges(
  BuildContext context, {
  required String title,
  required List<ProjectChangeDto> changes,
}) async {
  if (changes.isEmpty) {
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Text(c.l10n.studiesProposalNoChange),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(c).pop(),
            child: Text(c.l10n.studiesProposalCloseButton),
          ),
        ],
      ),
    );
    return false;
  }
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      key: const Key('proposal.dialog'),
      title: Text(title),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(c.l10n.studiesProposalIntro),
              const SizedBox(height: 8),
              Table(
                columnWidths: const {
                  0: FlexColumnWidth(3),
                  1: FlexColumnWidth(2),
                  2: FlexColumnWidth(2),
                },
                children: [
                  TableRow(
                    children: [
                      Text(
                        c.l10n.studiesProposalColumnField,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: Text(
                          c.l10n.studiesProposalColumnOld,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: Text(
                          c.l10n.studiesProposalColumnNew,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                  for (final ch in changes)
                    TableRow(
                      children: [
                        SelectableText(
                          ch.path,
                          key: Key('proposal.change.${ch.path}'),
                        ),
                        for (final v in changeTexts(ch))
                          Padding(
                            padding: const EdgeInsets.only(left: 8),
                            child: Text(v),
                          ),
                      ],
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('proposal.cancel'),
          onPressed: () => Navigator.of(c).pop(false),
          child: Text(c.l10n.studiesProposalCancelButton),
        ),
        FilledButton(
          key: const Key('proposal.apply'),
          onPressed: () => Navigator.of(c).pop(true),
          child: Text(c.l10n.studiesProposalApplyButton),
        ),
      ],
    ),
  );
  return ok ?? false;
}

/// Old and new value of [ch] for the dialog: numbers with 7 significant digits, or with all of
/// them when both would look the same.
@visibleForTesting
List<String> changeTexts(ProjectChangeDto ch) {
  List<String> texts(double Function(double) round) => [
    for (final (n, text) in [
      (ch.oldNumber, ch.oldValue),
      (ch.newNumber, ch.newValue),
    ])
      n != null ? formatSiInput(round(n), prefix: false) : text ?? '—',
  ];
  final short = texts((n) => double.parse(n.toStringAsPrecision(7)));
  return short.first == short.last ? texts((n) => n) : short;
}

/// Progress bar of a heavy run with "Cancel" (polls the Rust `FieldControl`).
class RunStatusBar extends StatelessWidget {
  const RunStatusBar({
    super.key,
    required this.progress,
    required this.onCancel,
  });

  final FieldProgress? Function() progress;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: FieldProgressBar(progress: progress)),
      const SizedBox(width: 12),
      OutlinedButton.icon(
        key: const Key('run.cancel'),
        onPressed: onCancel,
        icon: const Icon(Icons.stop),
        label: Text(context.l10n.studiesRunCancelButton),
      ),
    ],
  );
}

/// Red error text.
class ErrorText extends StatelessWidget {
  const ErrorText(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) =>
      Text(text, style: TextStyle(color: Theme.of(context).colorScheme.error));
}

/// The project proposed by an assistant tool result: the `.jouleon` JSON of its top-level
/// `project` object when that object carries a `format_version` (a whole project file, e.g.
/// the result of `optimize_design`), otherwise `null`. Only extracts the text; Rust reads it.
String? proposedProjectJson(String toolResultJson) {
  try {
    final v = jsonDecode(toolResultJson);
    if (v is Map<String, dynamic>) {
      final p = v['project'];
      if (p is Map<String, dynamic> && p.containsKey('format_version')) {
        return jsonEncode(p);
      }
    }
  } catch (_) {}
  return null;
}

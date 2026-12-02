// Shared pieces of the study pages (Magnetik, Lastprofil, Optimierer, V20-APP-02): German
// labels of the project parameters, a number field with SI prefixes, the "Änderungen
// bestätigen" dialog for proposals and the progress/cancel bar of a heavy run.
//
// No physics here: proposals are diffs computed in Rust (`project_file_diff`); this file only
// shows them and returns the user's answer.
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../rust/api.dart';
import '../../rust/params.dart';
import '../../units.dart';
import '../field2d/field_page.dart' show FieldProgressBar;

/// German label of a project parameter.
String parameterLabel(ProjectParameterDto p) => switch (p) {
  ProjectParameterDto.loadCurrent => 'Laststrom',
  ProjectParameterDto.switchingFrequency => 'Schaltfrequenz',
  ProjectParameterDto.inputVoltage => 'Eingangsspannung',
  ProjectParameterDto.outputVoltage => 'Ausgangsspannung',
  ProjectParameterDto.rippleCurrent => 'Stromwelligkeit',
  ProjectParameterDto.modulationIndex => 'Modulationsgrad',
  ProjectParameterDto.powerFactor => 'Leistungsfaktor',
  ProjectParameterDto.ambientTemperature => 'Umgebungstemperatur',
  ProjectParameterDto.inductance => 'Induktivität',
  ProjectParameterDto.sinkResistance => 'R_th Kühlkörper–Umgebung',
  ProjectParameterDto.turns => 'Windungszahl',
  ProjectParameterDto.airGap => 'Luftspalt',
  ProjectParameterDto.phaseShift => 'Phasenverschiebung',
  ProjectParameterDto.turnsRatio => 'Übersetzungsverhältnis',
  ProjectParameterDto.seriesInductance => 'Serieninduktivität',
  ProjectParameterDto.magnetizingInductance => 'Magnetisierungsinduktivität',
  ProjectParameterDto.resonantCapacitance => 'Resonanzkapazität',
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
      v == null ? '' : formatSiInput(v, prefix: widget.prefix);

  @override
  void initState() {
    super.initState();
    _c = TextEditingController(text: _text(widget.value));
  }

  @override
  void didUpdateWidget(SiField old) {
    super.didUpdateWidget(old);
    // Follow outside changes (load, apply) unless the text already means this value.
    if (widget.value != parseSi(_c.text) &&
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
    width: widget.width,
    child: TextField(
      controller: _c,
      decoration: InputDecoration(
        labelText: widget.label,
        suffixText: widget.unit.isEmpty ? null : widget.unit,
        isDense: true,
        border: const OutlineInputBorder(),
        errorText: _error ? 'Zahl' : null,
      ),
      onChanged: (t) {
        final v = parseSi(t);
        final empty = t.trim().isEmpty;
        setState(() => _error = v == null && !(empty && widget.optional));
        widget.onChanged(v);
      },
    ),
  );
}

/// Shows the changes of a proposal and asks the user to confirm them; `true` only after
/// "Übernehmen". Nothing is applied here: the caller applies the proposal on `true`.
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
        content: const Text('Der Vorschlag ändert nichts am Projekt.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(c).pop(),
            child: const Text('Schließen'),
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
              const Text('Folgende Werte im Projekt ändern sich:'),
              const SizedBox(height: 8),
              Table(
                columnWidths: const {
                  0: FlexColumnWidth(3),
                  1: FlexColumnWidth(2),
                  2: FlexColumnWidth(2),
                },
                children: [
                  const TableRow(
                    children: [
                      Text(
                        'Feld',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      Text(
                        'Bisher',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      Text(
                        'Neu',
                        style: TextStyle(fontWeight: FontWeight.bold),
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
                        Text(_changeValue(ch.oldNumber, ch.oldValue)),
                        Text(_changeValue(ch.newNumber, ch.newValue)),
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
          child: const Text('Abbrechen'),
        ),
        FilledButton(
          key: const Key('proposal.apply'),
          onPressed: () => Navigator.of(c).pop(true),
          child: const Text('Übernehmen'),
        ),
      ],
    ),
  );
  return ok ?? false;
}

String _changeValue(double? n, String? text) {
  if (n != null) return formatSiInput(n, prefix: false);
  return text ?? '—';
}

/// Progress bar of a heavy run with "Abbrechen" (polls the Rust `FieldControl`).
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
        label: const Text('Abbrechen'),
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

// Shared by the views of the plot screen: values with the units of Rust, an optional number input and
// tables.
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../units.dart';

/// Unit shown on an axis or next to a value: the unknown unit `?` is shown without unit.
String plotAxisUnit(String unit) => unit == '?' ? '' : unit;

/// [v] in [unit] of Rust; `–` for no value.
String plotValue(double? v, String unit) =>
    v == null ? '–' : formatSiAny(v, plotAxisUnit(unit));

/// A ratio as percentage; `–` for no value.
String plotPercent(double? v) =>
    v == null ? '–' : '${formatFixedDecimals(100 * v, 2)} %';

/// Input of a number > 0 that may stay empty (`null`). An invalid text shows an error and leaves the
/// value as it was.
class PlotNumberField extends StatefulWidget {
  const PlotNumberField({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.unit = '',
    this.helper,
    this.max,
    this.mandatory = false,
  });

  final String label;
  final double? value;
  final ValueChanged<double?> onChanged;
  final String unit;
  final String? helper;

  /// Only whole numbers up to this; `null`: any number > 0.
  final int? max;

  /// The input must not stay empty.
  final bool mandatory;

  @override
  State<PlotNumberField> createState() => _PlotNumberFieldState();
}

class _PlotNumberFieldState extends State<PlotNumberField> {
  late final _ctl = TextEditingController(text: _text(widget.value));
  late double? _value = widget.value;
  String? _error;

  static String _text(double? v) => v == null ? '' : formatSiInput(v);

  @override
  void didUpdateWidget(PlotNumberField old) {
    super.didUpdateWidget(old);
    // Changed from outside, e.g. the frequency of another drawing.
    if (widget.value != _value) {
      _value = widget.value;
      _error = null;
      _ctl.text = _text(widget.value);
    }
  }

  void _changed(String text) {
    final l = context.l10n;
    final max = widget.max;
    final empty = text.trim().isEmpty;
    final v = empty ? null : parseSi(text);
    final whole = v != null && v == v.roundToDouble();
    setState(
      () => _error = empty && !widget.mandatory
          ? null
          : v == null || !v.isFinite
          ? l.field2dInputNotANumber
          : v <= 0
          ? l.field2dInputMustBePositive
          : max != null && !whole
          ? l.field2dInputIntegerMin1
          : max != null && v > max
          ? l.field2dInputMustBeAtMost(max)
          : null,
    );
    if (_error != null) return;
    _value = v;
    widget.onChanged(v);
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _ctl,
    onChanged: _changed,
    decoration: InputDecoration(
      labelText: widget.label,
      suffixText: widget.unit.isEmpty ? null : widget.unit,
      helperText: widget.helper,
      errorText: _error,
      isDense: true,
    ),
  );
}

/// A small table of texts with a heading row; every column but the first is right-aligned.
Widget plotTable(
  BuildContext context, {
  Key? key,
  required List<String> heads,
  required List<List<Widget>> rows,
}) {
  final theme = Theme.of(context).textTheme;
  final head = theme.labelSmall?.copyWith(fontWeight: FontWeight.bold);
  Widget cell(int column, Widget child) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    child: Align(
      alignment: column == 0 ? Alignment.centerLeft : Alignment.centerRight,
      widthFactor: 1,
      child: child,
    ),
  );
  return SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: DefaultTextStyle.merge(
      style: theme.bodySmall,
      child: Table(
        key: key,
        defaultColumnWidth: const IntrinsicColumnWidth(),
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        children: [
          TableRow(
            children: [
              for (final (k, h) in heads.indexed) cell(k, Text(h, style: head)),
            ],
          ),
          for (final r in rows)
            TableRow(children: [for (final (k, c) in r.indexed) cell(k, c)]),
        ],
      ),
    ),
  );
}

// Number input with SI prefixes for the schematic editor: shows the value with its unit,
// accepts `200k`, `4.7µ`, `10m` (parsing in `units.dart`; lengths, areas and volumes in mm,
// mm², mm³ without a prefix, see `inputUnit`) and commits on Enter or when the field loses
// focus.
import 'package:material_ui/material_ui.dart';

import '../../units.dart';
import '../../../l10n/l10n.dart';

class SiField extends StatefulWidget {
  const SiField({
    super.key,
    required this.label,
    required this.unit,
    required this.value,
    required this.onCommit,
    this.hint,
    this.optional = false,
    this.onInvalid,
  });

  final String label;

  /// SI unit of [value]; the field shows its [inputUnit] (`m²` as mm²); empty for
  /// dimensionless values.
  final String unit;

  /// Value in the SI unit; `null` shows an empty field.
  final double? value;

  /// Called with the parsed value (SI) when the input is committed; `null` for an empty
  /// optional field.
  final void Function(double? value) onCommit;
  final String? hint;

  /// An empty field is allowed (commits `null`).
  final bool optional;

  /// Called when the input turns out to be no number (`true`) and when that is over (`false`).
  final void Function(bool invalid)? onInvalid;

  @override
  State<SiField> createState() => _SiFieldState();
}

class _SiFieldState extends State<SiField> {
  late final _text = TextEditingController(text: _format(widget.value));
  final _focus = FocusNode();
  String? _error;

  String _format(double? v) => v == null
      ? ''
      : formatInput(v, widget.unit, prefix: unitTakesPrefix(widget.unit));

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _commit();
    });
  }

  @override
  void didUpdateWidget(SiField old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value && !_focus.hasFocus) {
      _text.text = _format(widget.value);
      if (_error != null) widget.onInvalid?.call(false);
      _error = null;
    }
  }

  void _setError(String? error) {
    if ((error == null) != (_error == null)) {
      widget.onInvalid?.call(error != null);
    }
    setState(() => _error = error);
  }

  @override
  void dispose() {
    if (_error != null) widget.onInvalid?.call(false);
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _commit() {
    final t = _text.text.trim();
    if (t.isEmpty && widget.optional) {
      _setError(null);
      if (widget.value != null) widget.onCommit(null);
      return;
    }
    final v = parseInput(t, widget.unit);
    if (v == null || !v.isFinite) {
      _setError(context.l10n.schematicFieldNotANumberError);
      return;
    }
    _setError(null);
    if (v != widget.value) widget.onCommit(v);
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _text,
    focusNode: _focus,
    decoration: InputDecoration(
      isDense: true,
      labelText: widget.label,
      hintText: widget.hint,
      suffixText: widget.unit.isEmpty ? null : inputUnit(widget.unit),
      errorText: _error,
    ),
    onSubmitted: (_) => _commit(),
  );
}

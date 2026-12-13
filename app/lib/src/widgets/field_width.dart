// Width of a text field that shows its label in full.
import 'package:material_ui/material_ui.dart';

/// Width in logical px of a dense outlined text field whose label [label] is to be shown in
/// full (the label at the size of an empty field, plus the content padding), but at least
/// [min]. A field narrower than its label cuts the label with an ellipsis ("Außendurchm…").
double fieldWidthForLabel(
  BuildContext context,
  String label, {
  double min = 0,
}) {
  final style = Theme.of(context).textTheme.bodyLarge;
  final painter = TextPainter(
    text: TextSpan(text: label, style: style),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  // 12 px content padding on each side (dense outlined field) plus room for the cursor.
  final needed = painter.width + 2 * 12 + 8;
  painter.dispose();
  return needed > min ? needed.ceilToDouble() : min;
}

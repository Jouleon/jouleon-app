// Labels of SegmentedButtons in narrow form columns: one line, never broken inside a word.
import 'package:material_ui/material_ui.dart';

/// Style of a SegmentedButton in a narrow column: less side padding, so that the labels
/// ("Schaltzyklus", "Gemeinsamer Kühlkörper") fit on one line. Use with
/// `showSelectedIcon: false`.
final ButtonStyle compactSegmentStyle = ButtonStyle(
  padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 8)),
  visualDensity: VisualDensity.compact,
);

/// One-line segment label: shrinks a little instead of wrapping when the segment is too
/// narrow, so no word is broken in the middle.
class SegmentLabel extends StatelessWidget {
  const SegmentLabel(this.text, {super.key, this.textKey});

  final String text;

  /// Key of the [Text] (for tests).
  final Key? textKey;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Text(text, key: textKey, maxLines: 1, softWrap: false),
  );
}

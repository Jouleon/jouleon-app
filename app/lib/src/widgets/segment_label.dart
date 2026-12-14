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

/// Multi-line label that wraps only between words: when the longest word does not fit the
/// available width, the font shrinks until it does, so no word is broken in the middle
/// ("Umgebungstemperatur [°C]" in a narrow table header).
class WordSafeLabel extends StatelessWidget {
  const WordSafeLabel(this.text, {super.key, this.style, this.minScale = 0.7});

  final String text;

  /// Base style; defaults to the ambient [DefaultTextStyle].
  final TextStyle? style;

  /// Smallest font scale; below it the word may still be broken.
  final double minScale;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final base = DefaultTextStyle.of(context).style.merge(style);
      final scaler = MediaQuery.textScalerOf(context);
      var longest = 0.0;
      for (final word in text.split(RegExp(r'\s+'))) {
        if (word.isEmpty) continue;
        final painter = TextPainter(
          text: TextSpan(text: word, style: base),
          textDirection: Directionality.of(context),
          textScaler: scaler,
          maxLines: 1,
        )..layout();
        if (painter.width > longest) longest = painter.width;
        painter.dispose();
      }
      if (!constraints.hasBoundedWidth || longest <= constraints.maxWidth) {
        return Text(text, style: base);
      }
      // 2 % margin: glyph advances do not scale exactly linearly.
      final scale = (constraints.maxWidth / longest * 0.98).clamp(
        minScale,
        1.0,
      );
      final size = base.fontSize ?? 14;
      return Text(text, style: base.copyWith(fontSize: size * scale));
    },
  );
}

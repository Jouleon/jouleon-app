// Horizontal stacked bar chart (one bar per row, one coloured segment per component).
//
// Draws values it is given; it does not add them up. Each row carries its total (from Rust),
// which is printed at the end of the bar and sets the scale. No physics here.
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// One bar: a label, the segment values (same order as [StackedBarChart.segmentLabels]) and
/// the bar's total as computed elsewhere, all in the chart's unit.
typedef StackedBar = ({String label, List<double> segments, double total});

/// Stacked horizontal bars with a legend of the segments.
class StackedBarChart extends StatelessWidget {
  const StackedBarChart({
    super.key,
    required this.bars,
    required this.segmentLabels,
    required this.colors,
    required this.format,
  });

  final List<StackedBar> bars;

  /// Names of the segments, for the legend.
  final List<String> segmentLabels;

  /// One colour per segment.
  final List<Color> colors;

  /// Formats a total for the label at the bar end.
  final String Function(double) format;

  /// Height of one bar row in logical px.
  static const double rowHeight = 26;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: rowHeight * bars.length,
          width: double.infinity,
          child: CustomPaint(
            key: const Key('stackedBar.paint'),
            painter: StackedBarPainter(
              bars: bars,
              colors: colors,
              format: format,
              labelStyle: theme.textTheme.labelMedium!.copyWith(
                color: theme.colorScheme.onSurface,
              ),
              trackColor: theme.colorScheme.surfaceContainerHighest,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 16,
          children: [
            for (var i = 0; i < segmentLabels.length; i++)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(width: 12, height: 12, color: colors[i]),
                  const SizedBox(width: 6),
                  Text(segmentLabels[i], style: theme.textTheme.labelMedium),
                ],
              ),
          ],
        ),
      ],
    );
  }
}

/// Paints [bars]; the longest total spans the bar area. Exposed for golden tests.
class StackedBarPainter extends CustomPainter {
  StackedBarPainter({
    required this.bars,
    required this.colors,
    required this.format,
    required this.labelStyle,
    required this.trackColor,
  });

  final List<StackedBar> bars;
  final List<Color> colors;
  final String Function(double) format;
  final TextStyle labelStyle;
  final Color trackColor;

  static const double labelWidth = 120; // logical px for the row labels
  static const double valueWidth = 72; // logical px for the totals

  @override
  void paint(Canvas canvas, Size size) {
    if (bars.isEmpty) return;
    final area = size.width - labelWidth - valueWidth;
    if (area <= 0) return;
    final maxTotal = bars.map((b) => b.total).fold<double>(0, math.max);
    final scale = maxTotal > 0 ? area / maxTotal : 0.0;
    final rowH = size.height / bars.length;
    final barH = math.min(16.0, rowH * 0.7);
    for (var r = 0; r < bars.length; r++) {
      final b = bars[r];
      final cy = rowH * (r + 0.5);
      _text(canvas, b.label, Offset(labelWidth - 8, cy), 1);
      canvas.drawRect(
        Rect.fromLTWH(labelWidth, cy - barH / 2, area, barH),
        Paint()..color = trackColor,
      );
      var x = labelWidth;
      for (var s = 0; s < b.segments.length; s++) {
        final w = math.max(0.0, b.segments[s]) * scale;
        if (w <= 0) continue;
        canvas.drawRect(
          Rect.fromLTWH(x, cy - barH / 2, w, barH),
          Paint()..color = colors[s % colors.length],
        );
        x += w;
      }
      _text(canvas, format(b.total), Offset(labelWidth + area + 6, cy), 0);
    }
  }

  void _text(Canvas canvas, String text, Offset at, double ax) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: labelStyle),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: ax == 1 ? labelWidth - 8 : valueWidth - 6);
    tp.paint(canvas, at - Offset(tp.width * ax, tp.height / 2));
    tp.dispose();
  }

  @override
  bool shouldRepaint(StackedBarPainter old) =>
      !listEquals(old.bars, bars) ||
      !listEquals(old.colors, colors) ||
      old.labelStyle != labelStyle ||
      old.trackColor != trackColor;
}

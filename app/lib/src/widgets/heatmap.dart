// Heatmap of a grid sweep (moved from the optimizer page for the unified sweep, #286): one
// value per cell over two axes, viridis colours, hover read-out. Presentation only.
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../platform.dart';
import 'colormap.dart';
import '../../l10n/l10n.dart';

/// Heatmap of `values[i·ny + j]` over the grid `xValues[i]` × `yValues[j]` (viridis; NaN =
/// not computed, grey; infeasible cells hatched). Hover shows the cell's value.
class Heatmap extends StatefulWidget {
  const Heatmap({
    super.key,
    required this.xValues,
    required this.yValues,
    required this.values,
    required this.feasible,
    required this.xLabel,
    required this.yLabel,
    required this.xFormat,
    required this.yFormat,
    required this.valueFormat,
  });

  final Float64List xValues, yValues, values;
  final List<bool> feasible;
  final String xLabel, yLabel;
  final String Function(double) xFormat, yFormat, valueFormat;

  @override
  State<Heatmap> createState() => _HeatmapState();
}

class _HeatmapState extends State<Heatmap> {
  (int, int)? _hover;

  static const _pad = EdgeInsets.fromLTRB(80, 8, 90, 40);

  @override
  Widget build(BuildContext context) {
    final w = widget;
    var lo = double.infinity, hi = double.negativeInfinity;
    for (final v in w.values) {
      if (v.isFinite) {
        if (v < lo) lo = v;
        if (v > hi) hi = v;
      }
    }
    final norm = lo.isFinite ? ColorNormalizer(lo, hi) : null;
    final theme = Theme.of(context);
    final h = _hover;
    String? tip;
    if (h != null) {
      final v = w.values[h.$1 * w.yValues.length + h.$2];
      final x = w.xFormat(w.xValues[h.$1]);
      final y = w.yFormat(w.yValues[h.$2]);
      final value = v.isFinite
          ? w.valueFormat(v)
          : context.l10n.optimizerNotComputable;
      tip = w.feasible[h.$1 * w.yValues.length + h.$2]
          ? context.l10n.optimizerCellTip(x, y, value)
          : context.l10n.optimizerCellTipInfeasible(x, y, value);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, c) {
              // Cell under [p] (local position), or `null` outside the plot area.
              (int, int)? cellAt(Offset p) {
                final inner = _pad.deflateRect(Offset.zero & c.biggest);
                if (!inner.contains(p)) return null;
                final i = ((p.dx - inner.left) / inner.width * w.xValues.length)
                    .floor()
                    .clamp(0, w.xValues.length - 1);
                final j =
                    ((inner.bottom - p.dy) / inner.height * w.yValues.length)
                        .floor()
                        .clamp(0, w.yValues.length - 1);
                return (i, j);
              }

              final map = MouseRegion(
                onHover: (e) {
                  final cell = cellAt(e.localPosition);
                  if (_hover != cell) setState(() => _hover = cell);
                },
                onExit: (_) => setState(() => _hover = null),
                // Touch: a tap shows the cell's value (there is no hover).
                child: GestureDetector(
                  key: const Key('optimizer.heatmap.touch'),
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (e) =>
                      setState(() => _hover = cellAt(e.localPosition)),
                  child: CustomPaint(
                    size: c.biggest,
                    painter: _HeatmapPainter(
                      widget: w,
                      norm: norm,
                      padding: _pad,
                      labelStyle:
                          theme.textTheme.labelSmall ?? const TextStyle(),
                      lineColor: theme.colorScheme.onSurface,
                      lo: lo,
                      hi: hi,
                    ),
                  ),
                ),
              );
              // Phones and tablets: pinch to zoom, drag to pan, like the plot.
              if (isDesktopPlatform) return map;
              return InteractiveViewer(
                key: const Key('optimizer.heatmap.zoom'),
                maxScale: 8,
                child: map,
              );
            },
          ),
        ),
        Text(
          tip ?? context.l10n.optimizerHeatmapHint,
          key: const Key('optimizer.heatmapTip'),
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }
}

class _HeatmapPainter extends CustomPainter {
  _HeatmapPainter({
    required this.widget,
    required this.norm,
    required this.padding,
    required this.labelStyle,
    required this.lineColor,
    required this.lo,
    required this.hi,
  });

  final Heatmap widget;
  final ColorNormalizer? norm;
  final EdgeInsets padding;
  final TextStyle labelStyle;
  final Color lineColor;
  final double lo, hi;

  void _text(
    Canvas c,
    String s,
    Offset at, {
    bool right = false,
    bool center = false,
  }) {
    final tp = TextPainter(
      text: TextSpan(text: s, style: labelStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    var o = at;
    if (right) o = o.translate(-tp.width, -tp.height / 2);
    if (center) o = o.translate(-tp.width / 2, 0);
    tp.paint(c, o);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = widget;
    final inner = padding.deflateRect(Offset.zero & size);
    if (inner.width <= 0 || inner.height <= 0) return;
    final nx = w.xValues.length, ny = w.yValues.length;
    final cw = inner.width / nx, ch = inner.height / ny;
    final paint = Paint();
    final hatch = Paint()
      ..color = lineColor.withValues(alpha: 0.6)
      ..strokeWidth = 1;
    for (var i = 0; i < nx; i++) {
      for (var j = 0; j < ny; j++) {
        final v = w.values[i * ny + j];
        final r = Rect.fromLTWH(
          inner.left + i * cw,
          inner.bottom - (j + 1) * ch,
          cw + 0.5,
          ch + 0.5,
        );
        paint.color = v.isFinite && norm != null
            ? Color(colormapArgb(norm![v]))
            : const Color(0xFF9E9E9E);
        canvas.drawRect(r, paint);
        if (!w.feasible[i * ny + j] && v.isFinite) {
          canvas.drawLine(r.bottomLeft, r.topRight, hatch);
        }
      }
    }
    // Axis ticks: first, middle, last value.
    for (final i in {0, nx ~/ 2, nx - 1}) {
      _text(
        canvas,
        w.xFormat(w.xValues[i]),
        Offset(inner.left + (i + 0.5) * cw, inner.bottom + 4),
        center: true,
      );
    }
    for (final j in {0, ny ~/ 2, ny - 1}) {
      _text(
        canvas,
        w.yFormat(w.yValues[j]),
        Offset(inner.left - 4, inner.bottom - (j + 0.5) * ch),
        right: true,
      );
    }
    _text(
      canvas,
      w.xLabel,
      Offset(inner.center.dx, inner.bottom + 20),
      center: true,
    );
    _text(canvas, w.yLabel, Offset(4, inner.top));
    // Colour bar.
    final bar = Rect.fromLTWH(inner.right + 12, inner.top, 14, inner.height);
    for (var k = 0; k < 64; k++) {
      paint.color = Color(colormapArgb(k / 63));
      canvas.drawRect(
        Rect.fromLTWH(
          bar.left,
          bar.bottom - (k + 1) * bar.height / 64,
          bar.width,
          bar.height / 64 + 0.5,
        ),
        paint,
      );
    }
    if (lo.isFinite) {
      _text(canvas, w.valueFormat(hi), Offset(bar.right + 4, bar.top));
      _text(canvas, w.valueFormat(lo), Offset(bar.right + 4, bar.bottom - 12));
    }
  }

  @override
  bool shouldRepaint(_HeatmapPainter old) =>
      old.widget != widget || old.lineColor != lineColor;
}

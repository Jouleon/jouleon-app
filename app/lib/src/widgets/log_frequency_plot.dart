// Small x-log plot for frequency sweeps (R_ac(f), F_R(f)): points with markers and lines,
// decade grid on the frequency axis, linear y axis from 0 (or the data minimum) to the
// maximum. The values come from Rust unchanged; Dart only maps them to pixels.
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../units.dart';
import '../../l10n/l10n.dart';

/// One plotted point: frequency in Hz (> 0) and the value (unit of the plot).
typedef FrequencyPoint = ({double f, double y});

/// x-log plot of [points] (ascending in f).
class LogFrequencyPlot extends StatelessWidget {
  const LogFrequencyPlot({
    super.key,
    required this.points,
    required this.yLabel,
    required this.yUnit,
    this.yFromZero = false,
    this.height = 220,
  });

  final List<FrequencyPoint> points;

  /// Name of the y quantity, e.g. `F_R`.
  final String yLabel;

  /// SI unit of y (empty for dimensionless).
  final String yUnit;

  /// Start the y axis at 0 instead of the smallest value.
  final bool yFromZero;
  final double height;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          yUnit.isEmpty
              ? currentL10n.widgetsLogFrequencyPlotTitle(yLabel)
              : currentL10n.widgetsLogFrequencyPlotTitleUnit(yLabel, yUnit),
          style: theme.textTheme.labelLarge,
        ),
        SizedBox(
          height: height,
          child: CustomPaint(
            size: Size.infinite,
            painter: LogFrequencyPainter(
              points: points,
              yUnit: yUnit,
              yFromZero: yFromZero,
              line: theme.colorScheme.primary,
              grid: theme.colorScheme.outlineVariant,
              text: theme.textTheme.labelSmall!.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Painter of [LogFrequencyPlot]; public for tests of the axis mapping.
class LogFrequencyPainter extends CustomPainter {
  LogFrequencyPainter({
    required this.points,
    required this.yUnit,
    required this.yFromZero,
    required this.line,
    required this.grid,
    required this.text,
  });

  final List<FrequencyPoint> points;
  final String yUnit;
  final bool yFromZero;
  final Color line, grid;
  final TextStyle text;

  static const double left = 64, bottom = 22, top = 6, right = 8;

  /// Decade range [10^a, 10^b] covering the frequencies.
  (int, int) decades() {
    final fs = points.map((p) => p.f).where((f) => f > 0);
    if (fs.isEmpty) return (0, 1);
    final a = (math.log(fs.reduce(math.min)) / math.ln10 + 1e-9).floor();
    final b = (math.log(fs.reduce(math.max)) / math.ln10 - 1e-9).ceil();
    return (a, b > a ? b : a + 1);
  }

  /// x pixel of frequency [f] (Hz) in a plot of [width] px.
  double xOf(double f, double width) {
    final (a, b) = decades();
    final t = (math.log(f) / math.ln10 - a) / (b - a);
    return left + t * (width - left - right);
  }

  (double, double) _yRange() {
    if (points.isEmpty) return (0, 1);
    var lo = points.map((p) => p.y).reduce(math.min);
    var hi = points.map((p) => p.y).reduce(math.max);
    if (yFromZero) lo = math.min(0, lo);
    if (!(hi > lo)) {
      final d = lo == 0 ? 1.0 : lo.abs() * 0.1;
      lo -= d;
      hi += d;
    }
    final pad = 0.05 * (hi - lo);
    return (yFromZero && lo == 0 ? 0 : lo - pad, hi + pad);
  }

  void _label(Canvas c, String s, Offset at, {bool right = false}) {
    final tp = TextPainter(
      text: TextSpan(text: s, style: text),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(c, right ? at - Offset(tp.width, tp.height / 2) : at);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final plotH = h - top - bottom;
    final (lo, hi) = _yRange();
    double yOf(double v) => top + (1 - (v - lo) / (hi - lo)) * plotH;
    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    final (a, b) = decades();
    for (var k = a; k <= b; k++) {
      final f = math.pow(10.0, k).toDouble();
      final x = xOf(f, w);
      canvas.drawLine(Offset(x, top), Offset(x, top + plotH), gridPaint);
      _label(
        canvas,
        formatSi(f, 'Hz', digits: 2),
        Offset(x - 14, h - bottom + 4),
      );
      if (k < b) {
        for (var m = 2; m < 10; m++) {
          final xm = xOf(m * f, w);
          canvas.drawLine(
            Offset(xm, top + plotH - 4),
            Offset(xm, top + plotH),
            gridPaint,
          );
        }
      }
    }
    for (var i = 0; i <= 4; i++) {
      final v = lo + (hi - lo) * i / 4;
      final y = yOf(v);
      canvas.drawLine(Offset(left, y), Offset(w - right, y), gridPaint);
      _label(
        canvas,
        formatSi(v, yUnit, digits: 3),
        Offset(left - 4, y),
        right: true,
      );
    }
    if (points.isEmpty) return;
    final linePaint = Paint()
      ..color = line
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    final path = Path();
    for (final (i, p) in points.indexed) {
      final o = Offset(xOf(p.f, w), yOf(p.y));
      i == 0 ? path.moveTo(o.dx, o.dy) : path.lineTo(o.dx, o.dy);
    }
    canvas.drawPath(path, linePaint);
    final dot = Paint()..color = line;
    for (final p in points) {
      canvas.drawCircle(Offset(xOf(p.f, w), yOf(p.y)), 3, dot);
    }
  }

  @override
  bool shouldRepaint(LogFrequencyPainter old) =>
      old.points != points || old.line != line || old.yUnit != yUnit;
}

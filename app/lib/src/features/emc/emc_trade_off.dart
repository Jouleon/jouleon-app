// Comparison of the EMC view: smallest margin to the limits against the losses of the devices over
// gate resistance and switching frequency. Every point is a calculation of Rust
// (`emission_trade_off`), which also marks the front; no physics here.
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../messages.dart';
import '../../rust/emc.dart';
import '../../units.dart';
import '../../widgets/horizontal_scroll.dart';
import '../../widgets/line_plot.dart' show niceTicks;
import '../encyclopedia/book_button.dart';
import '../encyclopedia/encyclopedia.dart';
import '../schematic/schematic_page.dart' show CommitTextField;
import 'emc_controller.dart';
import 'emc_filter.dart' show formatDb;
import 'emission_chart.dart' show limitName;

/// The numbers of `5; 10; 20` (in German a comma is a decimal point), an empty list for an empty
/// text, `null` if one is no positive number.
List<double>? parseList(String text, String unit) {
  final out = <double>[];
  for (final part in text.trim().split(RegExp(r'[;\s]+|,\s+'))) {
    if (part.isEmpty) continue;
    final v = parseInput(part, unit);
    if (v == null || !v.isFinite || v <= 0) return null;
    out.add(v);
  }
  return out;
}

class EmcTradeOff extends ConsumerStatefulWidget {
  const EmcTradeOff({super.key, required this.inputs});

  /// What a calculation now would use ([emcInputs]).
  final Object inputs;

  @override
  ConsumerState<EmcTradeOff> createState() => _EmcTradeOffState();
}

class _EmcTradeOffState extends ConsumerState<EmcTradeOff> {
  List<double>? _rGOn;
  List<double> _fSw = const [];

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context).textTheme;
    final s = ref.watch(emcProvider);
    final ctl = ref.read(emcProvider.notifier);
    final edges = ref.watch(emcSettingsProvider).edges;
    final limits = ref.watch(emcLimitsProvider);
    if (edges == null || limits.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          WithBook(
            Article.emcFilter,
            child: Text(l.emcTradeOffTitle, style: theme.titleSmall),
          ),
          Text(
            l.emcTradeOffNeeds,
            key: const Key('emc.tradeOff.needs'),
            style: theme.bodySmall,
          ),
        ],
      );
    }
    final present = edges.drive.rGOn;
    final rGOn =
        _rGOn ??
        (present > 0
            ? [
                for (final k in const [0.5, 1.0, 2.0, 4.0]) k * present,
              ]
            : const [2.0, 5.0, 10.0, 20.0]);
    Widget list(
      String key,
      String label,
      String unit,
      List<double> value,
      void Function(List<double>) set,
    ) => SizedBox(
      width: 300,
      child: CommitTextField(
        key: Key('emc.tradeOff.$key'),
        label: label,
        value: [for (final v in value) formatInput(v, unit)].join('; '),
        validator: (t) =>
            parseList(t, unit) == null ? l.emcTradeOffListError : null,
        onCommit: (t) {
          final v = parseList(t, unit);
          if (v != null) setState(() => set(v));
        },
      ),
    );
    final r = s.tradeOff;
    return Column(
      key: const Key('emc.tradeOff'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        WithBook(
          Article.emcFilter,
          child: Text(l.emcTradeOffTitle, style: theme.titleSmall),
        ),
        const SizedBox(height: 4),
        Text(l.emcTradeOffHint, style: theme.bodySmall),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            list('rGOn', l.emcTradeOffRG, 'Ω', rGOn, (v) => _rGOn = v),
            list('fSw', l.emcTradeOffFSw, 'Hz', _fSw, (v) => _fSw = v),
          ],
        ),
        const SizedBox(height: 8),
        FilledButton.tonalIcon(
          key: const Key('emc.tradeOff.start'),
          onPressed: s.running
              ? null
              : () {
                  FocusManager.instance.primaryFocus?.unfocus();
                  Future.microtask(
                    () => ctl.compareLosses(_rGOn ?? rGOn, _fSw),
                  );
                },
          icon: const Icon(Icons.scatter_plot_outlined),
          label: Text(l.emcTradeOffStart),
        ),
        if (r != null) ...[
          const SizedBox(height: 8),
          if (r.inputs != widget.inputs)
            Text(
              l.switchingOutdated,
              key: const Key('emc.tradeOff.outdated'),
              style: TextStyle(color: Theme.of(context).colorScheme.tertiary),
            ),
          _Points(
            points: r.value,
            onAdopt: ref.watch(emcReadOnlyProvider) ? null : ctl.adoptPoint,
          ),
        ],
      ],
    );
  }
}

class _Points extends StatelessWidget {
  const _Points({required this.points, required this.onAdopt});

  final List<TradeOffPointDto> points;

  /// `null`: the project takes no changes.
  final ValueChanged<TradeOffPointDto>? onAdopt;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final above = TextStyle(color: theme.colorScheme.error);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 300,
          width: double.infinity,
          child: CustomPaint(
            key: const Key('emc.tradeOff.chart'),
            painter: TradeOffPainter(
              points: points,
              xLabel: l.emcTradeOffAxisLoss,
              yLabel: l.emcTradeOffAxisMargin,
              front: theme.colorScheme.primary,
              other: theme.colorScheme.outline,
              limit: theme.colorScheme.error,
              grid: theme.colorScheme.outlineVariant,
              text: theme.textTheme.labelSmall!.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
        Text(l.emcTradeOffChartHint, style: theme.textTheme.bodySmall),
        const SizedBox(height: 8),
        HorizontalScroll(
          child: DataTable(
            key: const Key('emc.tradeOff.table'),
            headingRowHeight: 36,
            dataRowMinHeight: 32,
            dataRowMaxHeight: 40,
            columnSpacing: 24,
            horizontalMargin: 0,
            columns: [
              const DataColumn(label: Text('R_G,on'), numeric: true),
              const DataColumn(label: Text('R_G,off'), numeric: true),
              const DataColumn(label: Text('f_sw'), numeric: true),
              DataColumn(label: Text(l.emcColMargin), numeric: true),
              DataColumn(label: Text(l.emcTradeOffColWorst)),
              DataColumn(label: Text(l.emcTradeOffColLoss), numeric: true),
              const DataColumn(label: Text('T_j'), numeric: true),
              DataColumn(label: Text(l.emcTradeOffColFront)),
              const DataColumn(label: SizedBox.shrink()),
            ],
            rows: [
              for (final (k, p) in points.indexed)
                DataRow(
                  cells: [
                    DataCell(Text(formatSi(p.rGOn, 'Ω', digits: 3))),
                    DataCell(Text(formatSi(p.rGOff, 'Ω', digits: 3))),
                    DataCell(Text(formatSi(p.fSw, 'Hz', digits: 3))),
                    if (p.worst case final w?) ...[
                      DataCell(
                        Text(
                          formatDb(w.margin),
                          key: Key('emc.tradeOff.$k.margin'),
                          style: w.margin < 0 ? above : null,
                        ),
                      ),
                      DataCell(
                        Text(
                          '${formatSi(w.f, 'Hz', digits: 3)}, '
                          '${p.average ? l.emcLimitAverage(limitName('', p.limit)) : l.emcLimitQuasiPeak(limitName('', p.limit))}',
                        ),
                      ),
                      DataCell(Text(formatSi(p.pDevices, 'W', digits: 3))),
                      DataCell(Text(formatCelsius(p.tJMax))),
                    ] else ...[
                      const DataCell(Text('–')),
                      DataCell(
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 260),
                          child: Tooltip(
                            message: localizedError(p.error ?? ''),
                            child: Text(
                              localizedError(p.error ?? ''),
                              overflow: TextOverflow.ellipsis,
                              style: above,
                            ),
                          ),
                        ),
                      ),
                      const DataCell(Text('–')),
                      const DataCell(Text('–')),
                    ],
                    DataCell(
                      p.pareto
                          ? Icon(
                              Icons.check,
                              size: 18,
                              semanticLabel: l.emcTradeOffColFront,
                            )
                          : const SizedBox.shrink(),
                    ),
                    DataCell(
                      TextButton(
                        key: Key('emc.tradeOff.$k.adopt'),
                        onPressed: p.worst == null || onAdopt == null
                            ? null
                            : () => onAdopt!(p),
                        child: Text(l.emcTradeOffAdopt),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Margin (y, dB) over the losses (x, W): the points of the front are filled and joined.
class TradeOffPainter extends CustomPainter {
  TradeOffPainter({
    required this.points,
    required this.xLabel,
    required this.yLabel,
    required this.front,
    required this.other,
    required this.limit,
    required this.grid,
    required this.text,
  });

  final List<TradeOffPointDto> points;
  final String xLabel, yLabel;
  final Color front, other, limit, grid;
  final TextStyle text;

  static const double _left = 64, _bottom = 36, _top = 20, _right = 16;

  static (double, double) _range(Iterable<double> v) {
    final lo = v.reduce(math.min), hi = v.reduce(math.max);
    final pad = hi > lo ? 0.08 * (hi - lo) : math.max(1.0, 0.05 * lo.abs());
    return (lo - pad, hi + pad);
  }

  void _label(Canvas c, String s, Offset at, Alignment align) {
    final tp = TextPainter(
      text: TextSpan(text: s, style: text),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(c, at - align.alongSize(tp.size));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final shown = [
      for (final p in points)
        if (p.worst case final w?) (x: p.pDevices, y: w.margin, on: p.pareto),
    ];
    if (shown.isEmpty) return;
    final (x0, x1) = _range(shown.map((p) => p.x));
    // The limit (0 dB) is always in view.
    final (y0, y1) = _range([...shown.map((p) => p.y), 0]);
    final area = Rect.fromLTRB(
      _left,
      _top,
      size.width - _right,
      size.height - _bottom,
    );
    Offset at(double x, double y) => Offset(
      area.left + (x - x0) / (x1 - x0) * area.width,
      area.bottom - (y - y0) / (y1 - y0) * area.height,
    );
    final line = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (final x in niceTicks(x0, x1, 6)) {
      canvas.drawLine(at(x, y0), at(x, y1), line);
      _label(
        canvas,
        formatSi(x, 'W', digits: 3),
        at(x, y0) + const Offset(0, 4),
        Alignment.topCenter,
      );
    }
    for (final y in niceTicks(y0, y1, 6)) {
      canvas.drawLine(at(x0, y), at(x1, y), line);
      _label(
        canvas,
        formatDb(y),
        at(x0, y) - const Offset(6, 0),
        Alignment.centerRight,
      );
    }
    canvas.drawLine(
      at(x0, 0),
      at(x1, 0),
      Paint()
        ..color = limit
        ..strokeWidth = 1.5,
    );
    _label(canvas, yLabel, Offset.zero, Alignment.topLeft);
    _label(
      canvas,
      xLabel,
      Offset(size.width - _right, size.height),
      Alignment.bottomRight,
    );
    final best = [
      for (final p in shown)
        if (p.on) p,
    ]..sort((a, b) => a.x.compareTo(b.x));
    for (var i = 1; i < best.length; i++) {
      canvas.drawLine(
        at(best[i - 1].x, best[i - 1].y),
        at(best[i].x, best[i].y),
        Paint()
          ..color = front
          ..strokeWidth = 1.5,
      );
    }
    for (final p in shown) {
      canvas.drawCircle(
        at(p.x, p.y),
        5,
        Paint()
          ..color = p.on ? front : other
          ..strokeWidth = 2
          ..style = p.on ? PaintingStyle.fill : PaintingStyle.stroke,
      );
    }
  }

  @override
  bool shouldRepaint(TradeOffPainter old) =>
      old.points != points || old.front != front || old.xLabel != xLabel;
}

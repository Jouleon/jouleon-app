// Results of two versions of a project side by side (Git support G5, "compare versions"):
// both files are calculated by the Rust core in their own simulation mode, exactly as
// "Calculate" does; this file only puts the values of the two loss balances next to each
// other. Nothing is calculated or converted here.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../messages.dart' show localizedError;
import '../../platform_android.dart' show BackgroundRuns;
import '../../rust/api.dart';
import '../../units.dart';
import '../results/results_format.dart';
import '../results/results_providers.dart';

/// One compared result: [label], and the display text of the value in the older version
/// ([before]) and the newer one ([after]); `null` where that version has no such result
/// (a device that only one of them has, no inductor, no heat sink).
class ResultRow {
  const ResultRow(this.label, this.before, this.after);

  final String label;
  final String? before;
  final String? after;

  /// Whether the two versions show a different text for this result.
  bool get changed => before != after;
}

/// The results of two loss balances as rows: total loss, efficiency, heat-sink temperature,
/// inductor, capacitor and clamp, then per device its loss and junction temperature. Devices are matched
/// by id; [a] belongs to project [pa], [b] to [pb]. Only display text, no arithmetic.
List<ResultRow> compareBalances(
  ProjectDto pa,
  LossBalance a,
  ProjectDto pb,
  LossBalance b,
) {
  final l = currentL10n;
  String w(double v) => formatSi(v, 'W');
  String? pct(double? v) => v == null ? null : formatPercent(v);
  String? c(double? v) => v == null ? null : formatCelsius(v);
  String? esr(CapacitorLoss? c) => c == null || c.esrW == 0 ? null : w(c.esrW);
  final rows = <ResultRow>[
    ResultRow(l.compareResultsTotal, w(a.totalW), w(b.totalW)),
    ResultRow(l.compareResultsEfficiency, pct(a.efficiency), pct(b.efficiency)),
    ResultRow(l.compareResultsTSink, c(a.tSink), c(b.tSink)),
    ResultRow(
      l.compareResultsInductor,
      a.inductor == null ? null : w(a.inductor!.totalW),
      b.inductor == null ? null : w(b.inductor!.totalW),
    ),
    ResultRow(
      l.compareResultsInductorT,
      c(a.inductor?.tWinding),
      c(b.inductor?.tWinding),
    ),
    ResultRow(
      '${l.reportCapacitorTitle}: ${l.resultsCapacitorEsrLoss}',
      esr(a.capacitor),
      esr(b.capacitor),
    ),
    ResultRow(
      l.compareResultsClamp,
      a.clampW == null ? null : w(a.clampW!),
      b.clampW == null ? null : w(b.clampW!),
    ),
  ].where((r) => r.before != null || r.after != null).toList();
  final ids = <String>[
    for (final d in a.devices) d.id,
    for (final d in b.devices)
      if (!a.devices.any((x) => x.id == d.id)) d.id,
  ];
  for (final id in ids) {
    final da = a.devices.where((d) => d.id == id).firstOrNull;
    final db = b.devices.where((d) => d.id == id).firstOrNull;
    final name = resultDeviceLabel(da != null ? pa : pb, id);
    rows
      ..add(
        ResultRow(
          l.compareResultsDeviceLoss(name),
          da == null ? null : w(da.totalW),
          db == null ? null : w(db.totalW),
        ),
      )
      ..add(ResultRow(l.compareResultsDeviceTj(name), c(da?.tJ), c(db?.tJ)));
  }
  return rows;
}

/// Calculates both project files ([before], [after]: `.jouleon` text) and shows their
/// results side by side. Own-circuit projects are not compared here (their results come from
/// the schematic run): the view says so.
class ResultsComparison extends ConsumerStatefulWidget {
  const ResultsComparison({
    required this.before,
    required this.after,
    super.key,
  });

  final String before;
  final String after;

  @override
  ConsumerState<ResultsComparison> createState() => _ResultsComparisonState();
}

typedef _Compared = ({List<ResultRow>? rows, bool circuit});

class _ResultsComparisonState extends ConsumerState<ResultsComparison> {
  Future<_Compared>? _future;
  RunHandle? _running;
  bool _closed = false;

  @override
  void dispose() {
    _closed = true;
    _running?.cancel();
    super.dispose();
  }

  /// Calculates [file]; only the loss balance is kept, the waveforms are freed.
  Future<LossBalance> _balance(ResultsApi api, ProjectFileDto file) async {
    if (_closed) throw StateError('closed');
    final run = _running = api.start(file);
    try {
      final out = await BackgroundRuns.guard(run.result);
      out.waveforms?.dispose();
      return out.run.balance;
    } finally {
      _running = null;
    }
  }

  Future<_Compared> _run() async {
    final fa = projectFileFromJson(json: widget.before);
    final fb = projectFileFromJson(json: widget.after);
    if (fa.project.study.topology == Topology.circuit ||
        fb.project.study.topology == Topology.circuit) {
      return (rows: null, circuit: true);
    }
    final api = ref.read(resultsApiProvider);
    // One after the other: a switching-mode run already uses the whole core.
    final ba = await _balance(api, fa);
    final bb = await _balance(api, fb);
    return (
      rows: compareBalances(fa.project, ba, fb.project, bb),
      circuit: false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final future = _future;
    if (future == null) {
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: OutlinedButton.icon(
          key: const Key('compare.results.run'),
          onPressed: () => setState(() {
            _future = _run();
          }),
          icon: const Icon(Icons.play_arrow),
          label: Text(l.compareResultsButton),
        ),
      );
    }
    return FutureBuilder<_Compared>(
      future: future,
      builder: (context, snap) {
        if (snap.hasError) {
          return Text(
            l.compareResultsFailed(localizedError(snap.error!)),
            key: const Key('compare.results.error'),
            style: TextStyle(color: theme.colorScheme.error),
          );
        }
        final r = snap.data;
        if (r == null) {
          return const Center(child: CircularProgressIndicator());
        }
        if (r.circuit) {
          return Text(
            l.compareResultsCircuit,
            key: const Key('compare.results.circuit'),
          );
        }
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            key: const Key('compare.results.table'),
            columns: [
              DataColumn(label: Text(l.compareResultsColumn)),
              DataColumn(label: Text(l.workspaceCompareBefore)),
              DataColumn(label: Text(l.workspaceCompareAfter)),
            ],
            rows: [
              for (final row in r.rows!)
                DataRow(
                  color: row.changed
                      ? WidgetStatePropertyAll(
                          theme.colorScheme.tertiaryContainer,
                        )
                      : null,
                  cells: [
                    DataCell(Text(row.label)),
                    DataCell(Text(row.before ?? '–')),
                    DataCell(Text(row.after ?? '–')),
                  ],
                ),
            ],
          ),
        );
      },
    );
  }
}

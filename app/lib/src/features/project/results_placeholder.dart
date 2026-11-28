// Stand-in for the results view until P2-APP-04 (#91) provides `ResultsView`.
import 'package:material_ui/material_ui.dart';

import '../../rust/api.dart';
import '../../units.dart';

/// Evaluates [project] in Rust and lists total loss and junction temperatures.
///
/// TODO(#91): replaced by `ResultsView(project: ...)` from
/// `lib/src/features/results/results_view.dart` (see the hook in `app.dart`).
class ResultsPlaceholder extends StatefulWidget {
  const ResultsPlaceholder({required this.project, super.key});

  final ProjectDto project;

  @override
  State<ResultsPlaceholder> createState() => _ResultsPlaceholderState();
}

class _ResultsPlaceholderState extends State<ResultsPlaceholder> {
  late final Future<LossBalance> _result = projectEvaluate(
    project: widget.project,
  );

  @override
  Widget build(BuildContext context) => FutureBuilder<LossBalance>(
    future: _result,
    builder: (context, snap) {
      if (snap.hasError) {
        return Text(
          'Fehler: ${snap.error}',
          key: const Key('results.error'),
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        );
      }
      final r = snap.data;
      if (r == null) return const Center(child: CircularProgressIndicator());
      return ListView(
        children: [
          Text(
            'Gesamtverlust ${formatSi(r.totalW, 'W')}',
            key: const Key('results.total'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          if (r.tSink != null) Text('T_sink ${formatCelsius(r.tSink!)}'),
          for (final d in r.devices)
            Text(
              '${d.role}: ${formatSi(d.totalW, 'W')}, T_j ${formatCelsius(d.tJ)}',
            ),
        ],
      );
    },
  );
}

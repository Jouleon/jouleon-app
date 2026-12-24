// Picking a switching edge in a plot: the button for it, and what a tap does then.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../shell/app_view.dart';
import '../plot/plot_controller.dart';
import 'switching_controller.dart';
import 'switching_edge_source.dart';

/// [data] if it has switching edges to look at.
SwitchingEdgeSource? edgesOf(Object? data) =>
    data is SwitchingEdgeSource && data.edgeAt(0) != null ? data : null;

/// Calculates the edge of [source] closest to [t] (s) with real devices and shows it.
void lookAtEdge(
  BuildContext context,
  WidgetRef ref,
  SwitchingEdgeSource source,
  double t,
) {
  final edge = source.edgeNear(t);
  final kind = [PlotSourceKind.schematic, PlotSourceKind.project]
      .where(
        (k) => identical(ref.read(plotSourceStatusProvider(k)).data, source),
      )
      .firstOrNull;
  if (edge == null || kind == null) return;
  ViewHost.maybeOf(context)?.open(AppView.switching);
  ref.read(switchingProvider.notifier).look((
    kind: kind,
    source: source,
    edge: edge,
  ));
}

/// Turns picking an edge on and off.
class PickEdgeChip extends StatelessWidget {
  const PickEdgeChip({
    super.key,
    required this.selected,
    required this.onSelected,
  });

  final bool selected;
  final ValueChanged<bool> onSelected;

  @override
  Widget build(BuildContext context) => FilterChip(
    key: const Key('plot.pickEdge'),
    avatar: selected ? null : const Icon(Icons.ssid_chart, size: 18),
    label: Text(context.l10n.navSwitching),
    tooltip: context.l10n.plotHintEdge,
    selected: selected,
    onSelected: onSelected,
  );
}

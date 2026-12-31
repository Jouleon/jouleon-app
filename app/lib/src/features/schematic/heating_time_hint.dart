// Hint below the simulation settings of a drawn thermal network without semiconductor: heating takes
// seconds to hours, far longer than the default end time of a circuit. The proposal comes from Rust
// (`schematic_heating_end_time`).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../rust/schematic.dart';
import '../../units.dart';
import 'schematic_api.dart';

/// Says how long the thermal network of [schematic] takes to heat up, with a button that takes over the end
/// time; empty if the transient of [settings] shows at least a fifth of it, and for other schematics.
class HeatingTimeHint extends ConsumerWidget {
  const HeatingTimeHint({
    super.key,
    required this.schematic,
    required this.settings,
    required this.onEndTime,
  });

  final SchematicDto schematic;
  final SchematicSimDto settings;

  /// Called with the proposed end time in s.
  final ValueChanged<double> onEndTime;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (settings.analysis != SchematicAnalysis.transient) {
      return const SizedBox.shrink();
    }
    final t = ref.watch(schematicApiProvider).heatingEndTime(schematic);
    if (t == null || settings.tStop >= t / 5) return const SizedBox.shrink();
    final time = formatSi(t, 's');
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            context.l10n.schematicHeatingTime(time),
            key: const Key('schematic.heatingTime'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          TextButton(
            key: const Key('schematic.heatingTime.use'),
            onPressed: () => onEndTime(t),
            child: Text(context.l10n.schematicHeatingTimeUse(time)),
          ),
        ],
      ),
    );
  }
}

// Junction temperature cell of the device tables: the value from Rust, marked when it lies
// above the part's maximum junction temperature T_j,max (library rating). The comparison
// only decides the display; the warning text itself comes from Rust (`warnings`).

import 'package:material_ui/material_ui.dart';

import '../../units.dart';

/// `T_j` in °C, red with a warning icon when above [tJMax] (°C); the tooltip names T_j,max.
class JunctionTemperatureText extends StatelessWidget {
  const JunctionTemperatureText({
    super.key,
    required this.tJ,
    required this.tJMax,
    this.textKey,
  });

  /// Junction temperature in °C.
  final double tJ;

  /// Maximum junction temperature of the part in °C; `null` when the part does not state it.
  final double? tJMax;

  /// Key of the value text (tests).
  final Key? textKey;

  /// Whether [tJ] lies above [tJMax] (strict, like the Rust warning).
  bool get aboveMax => tJMax != null && tJ > tJMax!;

  @override
  Widget build(BuildContext context) {
    final text = Text(formatCelsius(tJ), key: textKey);
    final max = tJMax;
    if (max == null) return text;
    final error = Theme.of(context).colorScheme.error;
    return Tooltip(
      message: 'T_j,max = ${formatCelsius(max)}',
      child: aboveMax
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.warning_amber, size: 16, color: error),
                const SizedBox(width: 4),
                Text(
                  formatCelsius(tJ),
                  key: textKey,
                  style: TextStyle(color: error, fontWeight: FontWeight.bold),
                ),
              ],
            )
          : text,
    );
  }
}

// Small read-only picture of a schematic (e.g. of a converter template in the "new project"
// dialog): the drawing of the schematic editor, scaled to fit, without names, no interaction.
// The geometry (pins, symbol shapes) is the editor's; Rust laid the schematic out.
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../rust/schematic.dart';
import 'schematic_api.dart';
import 'schematic_controller.dart';
import 'schematic_painter.dart';

final SchematicApi _previewApi = SchematicApi();

/// [schematic] drawn to fill the available space (keeps the aspect ratio).
class SchematicPreview extends StatelessWidget {
  const SchematicPreview({
    required this.schematic,
    this.labels = false,
    super.key,
  });

  final SchematicDto schematic;

  /// Draw the symbol names too (for a large preview).
  final bool labels;

  @override
  Widget build(BuildContext context) {
    final colors = SchematicColors.of(Theme.of(context).colorScheme);
    final state = SchematicState(doc: schematic);
    return LayoutBuilder(
      builder: (context, box) {
        final size = Size(
          box.hasBoundedWidth ? box.maxWidth : 160,
          box.hasBoundedHeight ? box.maxHeight : 96,
        );
        return CustomPaint(
          size: size,
          painter: SchematicPainter(
            state: state,
            api: _previewApi,
            view: _fit(schematic, size),
            colors: colors,
            readOnly: true,
            labels: labels,
          ),
        );
      },
    );
  }

  /// The view that fits the whole drawing into [size] with a margin of two grid units.
  static SchematicView _fit(SchematicDto doc, Size size) {
    final pts = <GridPointDto>[
      for (final s in doc.symbols) ...[
        GridPointDto(x: s.x, y: s.y),
        ..._previewApi.pins(s),
      ],
      for (final w in doc.wires) ...w.points,
      ...doc.junctions,
    ];
    if (pts.isEmpty) return const SchematicView();
    var l = pts.first.x, r = l, t = pts.first.y, b = t;
    for (final p in pts) {
      l = math.min(l, p.x);
      r = math.max(r, p.x);
      t = math.min(t, p.y);
      b = math.max(b, p.y);
    }
    final w = (r - l + 4).toDouble(), h = (b - t + 4).toDouble();
    final scale = math.min(size.width / w, size.height / h).clamp(1.0, 60.0);
    return SchematicView(
      origin: Offset(
        size.width / 2 - (l + r) / 2 * scale,
        size.height / 2 - (t + b) / 2 * scale,
      ),
      scale: scale,
    );
  }
}

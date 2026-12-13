// A wide child (a DataTable) that scrolls sideways with a visible scrollbar when it does not
// fit, so that a cut-off column is noticed (a bare horizontal SingleChildScrollView shows no
// sign of more content on desktop).
import 'package:material_ui/material_ui.dart';

/// [child] in a horizontal scroll view with a scrollbar that is shown while the child is
/// wider than the available space.
class HorizontalScroll extends StatefulWidget {
  const HorizontalScroll({super.key, required this.child});

  final Widget child;

  @override
  State<HorizontalScroll> createState() => _HorizontalScrollState();
}

class _HorizontalScrollState extends State<HorizontalScroll> {
  final _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scrollbar(
    controller: _controller,
    thumbVisibility: true,
    child: SingleChildScrollView(
      controller: _controller,
      scrollDirection: Axis.horizontal,
      // Room for the scrollbar below the last row.
      padding: const EdgeInsets.only(bottom: 12),
      child: widget.child,
    ),
  );
}

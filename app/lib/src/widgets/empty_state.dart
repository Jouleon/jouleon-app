// Empty state of a page: what the page is for (a short text) and the buttons for the next
// step, e.g. "Create optimization" and "Open example".
import 'package:material_ui/material_ui.dart';

/// [text] above a row of [actions]; the row wraps on narrow screens.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.text, this.actions = const []});

  /// What the page is for and what to do first (about two sentences).
  final String text;

  /// Buttons for the next step; the first one is the main action.
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Text(text),
      ),
      if (actions.isNotEmpty) ...[
        const SizedBox(height: 12),
        Wrap(spacing: 12, runSpacing: 8, children: actions),
      ],
    ],
  );
}

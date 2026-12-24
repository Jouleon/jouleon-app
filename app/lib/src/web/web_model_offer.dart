// The language model of the web demo towards the visitor: the offer to load it (or why it cannot
// run here) and the button that deletes it.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../features/assistant/assistant_panel.dart' show browserModelSize;
import '../features/assistant/browser_model.dart';

/// Under the input line while the model is not loaded: what it does, the size of the download and
/// the button that starts it; or why free questions do not work in this browser.
class WebDemoModelOffer extends ConsumerWidget {
  const WebDemoModelOffer({
    super.key,
    this.question = false,
    required this.onStart,
  });

  /// The visitor has just sent a sentence: say so, and load the model for it.
  final bool question;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final s = ref.watch(browserModelStateProvider);
    // No model in this build is like a browser without WebGPU.
    final missing = ref.watch(browserModelProvider) == null;
    if (!s.checked && !missing) return const SizedBox.shrink();
    final size = browserModelSize(ref);
    final text = switch (missing ? BrowserModelProblem.webgpu : s.problem) {
      null when question => l.webDemoModelQuestion(size),
      null => l.webDemoModelOffer(size),
      BrowserModelProblem.webgpu => l.webDemoModelNoWebGpu,
      BrowserModelProblem.device => l.webDemoModelNoDevice,
      BrowserModelProblem.storage => l.webDemoModelNoStorage(size),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          const Icon(Icons.chat_bubble_outline, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              key: Key(question ? 'input.notACommand' : 'conversation.off'),
              style: question
                  ? theme.textTheme.bodyMedium
                  : theme.textTheme.bodySmall,
            ),
          ),
          if (s.offered) ...[
            const SizedBox(width: 12),
            if (question)
              FilledButton(
                key: const Key('assistant.model.ask'),
                onPressed: onStart,
                child: Text(l.webDemoModelLoadAndAsk),
              )
            else
              TextButton(
                key: const Key('assistant.model.load'),
                onPressed: onStart,
                child: Text(l.webDemoModelLoad),
              ),
          ],
        ],
      ),
    );
  }
}

/// Deletes the model from the browser, after a question; only there while the browser
/// has it or a part of it.
class WebDemoModelRemove extends ConsumerWidget {
  const WebDemoModelRemove({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(browserModelStateProvider.select((s) => s.files))) {
      return const SizedBox.shrink();
    }
    final l = context.l10n;
    return IconButton(
      key: const Key('assistant.model.remove'),
      tooltip: l.webDemoModelRemove,
      icon: const Icon(Icons.delete_outline),
      onPressed: () async {
        final size = browserModelSize(ref);
        final controller = ref.read(browserModelStateProvider.notifier);
        final yes = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(l.webDemoModelRemove),
            content: Text(l.webDemoModelRemoveText(size)),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(l.webDemoModelCancel),
              ),
              FilledButton(
                key: const Key('assistant.model.remove.confirm'),
                onPressed: () => Navigator.pop(context, true),
                child: Text(l.webDemoModelRemove),
              ),
            ],
          ),
        );
        if (yes == true) await controller.remove();
      },
    );
  }
}

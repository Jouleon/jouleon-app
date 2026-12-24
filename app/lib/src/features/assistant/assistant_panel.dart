// Parts of the conversation that belong to the assistant: a question and its streamed answer
// with a collapsible tool-call trace and numbers the guard could not trace to a tool result
// highlighted, a proposed project, the state of the connection and example prompts.
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../messages.dart';
import '../../rust/api.dart';
import '../../rust/params.dart';
import '../../units.dart';
import '../project/project_controller.dart';
import '../studies/study_widgets.dart';
import 'assistant_controller.dart';
import 'assistant_service.dart';
import 'browser_model.dart';

/// Shortcut that puts the cursor into the input line.
const assistantPanelKey = SingleActivator(
  LogicalKeyboardKey.keyA,
  control: true,
  shift: true,
);

/// Whether the backend is being loaded or could not be reached (with "Try again"); empty
/// otherwise.
class AssistantConnectionNote extends ConsumerWidget {
  const AssistantConnectionNote({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(assistantProvider);
    final ctl = ref.read(assistantProvider.notifier);
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return Column(
      children: [
        if (ref.watch(browserModelStateProvider).progress case final p?)
          _BrowserModelLoading(progress: p)
        else if (s.connection == ConnectionStatus.connecting)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 12),
                Text(
                  l10n.assistantPanelConnecting,
                  key: const Key('assistant.connecting'),
                ),
              ],
            ),
          ),
        if (s.connection == ConnectionStatus.failed)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${l10n.assistantPanelConnectFailed}: ${s.connectError ?? ''}',
                  key: const Key('assistant.connectError'),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
                TextButton(
                  key: const Key('assistant.retry'),
                  onPressed: ctl.reconnect,
                  child: Text(l10n.assistantPanelRetry),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Progress of loading the web demo's model, with a way out.
class _BrowserModelLoading extends ConsumerWidget {
  const _BrowserModelLoading({required this.progress});

  final BrowserModelProgress progress;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final p = progress;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  p.download
                      ? l10n.webDemoModelDownloading(
                          '${(p.fraction * 100).floor()}',
                          browserModelSize(ref),
                        )
                      : l10n.webDemoModelPreparing,
                  key: const Key('assistant.model.progress'),
                ),
                const SizedBox(height: 6),
                LinearProgressIndicator(value: p.fraction),
              ],
            ),
          ),
          const SizedBox(width: 12),
          TextButton(
            key: const Key('assistant.model.cancel'),
            onPressed: ref.read(browserModelStateProvider.notifier).cancel,
            child: Text(l10n.webDemoModelCancel),
          ),
        ],
      ),
    );
  }
}

/// Download size of the web demo's model, e.g. "1.4 GB".
String browserModelSize(WidgetRef ref) => formatSi(
  (ref.watch(browserModelProvider)?.downloadBytes ?? 0).toDouble(),
  'B',
  digits: 2,
);

/// Where the answers are computed: on this device or in the cloud.
class AssistantBadge extends StatelessWidget {
  const AssistantBadge({super.key, required this.local, required this.name});

  final bool local;
  final String name;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message:
          '${local ? context.l10n.assistantPanelBadgeLocalTooltip : context.l10n.assistantPanelBadgeCloudTooltip}\n$name',
      child: Container(
        key: Key(local ? 'assistant.badge.local' : 'assistant.badge.cloud'),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: local ? scheme.secondaryContainer : scheme.tertiaryContainer,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(local ? Icons.computer : Icons.cloud_outlined, size: 14),
            const SizedBox(width: 4),
            Text(
              local
                  ? context.l10n.assistantPanelBadgeLocal
                  : context.l10n.assistantPanelBadgeCloud,
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ],
        ),
      ),
    );
  }
}

/// Example prompt chips of the assistant's language.
class AssistantExamples extends ConsumerWidget {
  const AssistantExamples({super.key, required this.onPick});

  final void Function(String) onPick;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ref.watch(_examplesProvider);
    final lang = Localizations.localeOf(context).languageCode;
    final mine = all.where((p) => p.language == lang).toList();
    final shown = mine.isEmpty ? all : mine;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.l10n.assistantPanelExamples,
          style: Theme.of(context).textTheme.labelLarge,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final p in shown)
              Tooltip(
                message: p.prompt,
                child: ActionChip(
                  key: Key('assistant.example.${p.id}'),
                  label: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 360),
                    child: Text(
                      p.prompt,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  onPressed: () => onPick(p.prompt),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

final _examplesProvider = Provider<List<ExamplePromptDto>>(
  (ref) => ref.watch(assistantServiceProvider).examplePrompts(),
);

/// One question with the tool calls and the answer.
class AssistantTurnView extends StatelessWidget {
  const AssistantTurnView({
    super.key,
    required this.turn,
    required this.index,
    this.question = true,
    this.answer = true,
  });

  final ChatTurn turn;
  final int index;

  /// Whether to show the question with its tool calls, and the answer: the conversation shows
  /// the cards of the assistant's actions between them.
  final bool question;
  final bool answer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (question) ...[
            Align(
              alignment: Alignment.centerRight,
              child: UserBubble(
                text: turn.user,
                textKey: Key('assistant.user.$index'),
              ),
            ),
            const SizedBox(height: 8),
            if (turn.tools.isNotEmpty)
              _ToolTraceView(tools: turn.tools, index: index),
            for (final (j, t) in turn.tools.indexed)
              if (proposalOf(t) case final json?)
                _ProposalCard(
                  key: Key('assistant.proposal.$index.$j'),
                  projectJson: json,
                ),
          ],
          if (answer) ...[
            // Selectable (mouse drag, long press on Android) and copyable as a whole.
            if (turn.answer.isNotEmpty)
              SelectionArea(
                child: _AnswerText(turn: turn, index: index),
              ),
            if (turn.answer.isNotEmpty && turn.status != TurnStatus.running)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: Key('assistant.copy.$index'),
                  icon: const Icon(Icons.copy, size: 16),
                  label: Text(context.l10n.assistantPanelCopyAnswer),
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: turn.answer));
                    if (context.mounted) {
                      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                        SnackBar(
                          content: Text(
                            context.l10n.assistantPanelAnswerCopied,
                          ),
                        ),
                      );
                    }
                  },
                ),
              ),
            if (turn.status == TurnStatus.running && turn.answer.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: LinearProgressIndicator(),
              ),
            if (turn.unverified.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(
                  children: [
                    Icon(Icons.warning_amber, size: 16, color: scheme.error),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        context.l10n.assistantPanelUnverifiedSummary(
                          turn.unverified.length,
                        ),
                        key: Key('assistant.unverifiedSummary.$index'),
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
            if (turn.status == TurnStatus.cancelled)
              Text(
                context.l10n.assistantPanelCancelled,
                key: Key('assistant.cancelled.$index'),
                style: theme.textTheme.bodySmall,
              ),
            if (turn.status == TurnStatus.error)
              Text(
                '${context.l10n.assistantPanelErrorPrefix}: ${turn.error ?? ''}',
                key: Key('assistant.error.$index'),
                style: TextStyle(color: scheme.error),
              ),
          ],
        ],
      ),
    );
  }
}

/// What the user wrote.
class UserBubble extends StatelessWidget {
  const UserBubble({super.key, required this.text, this.textKey});

  final String text;
  final Key? textKey;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(maxWidth: 340),
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.primaryContainer,
      borderRadius: BorderRadius.circular(10),
    ),
    child: SelectableText(text, key: textKey),
  );
}

/// The answer with every unverified number highlighted and explained in a tooltip.
class _AnswerText extends StatelessWidget {
  const _AnswerText({required this.turn, required this.index});

  final ChatTurn turn;
  final int index;

  @override
  Widget build(BuildContext context) {
    final text = turn.answer;
    final scheme = Theme.of(context).colorScheme;
    final base = DefaultTextStyle.of(context).style;
    final spans = <InlineSpan>[];
    var pos = 0;
    // Ranges are UTF-16 indices (Dart string indices) from Rust, in order of appearance.
    final ranges = [...turn.unverified]
      ..sort((a, b) => a.start.compareTo(b.start));
    for (var i = 0; i < ranges.length; i++) {
      final n = ranges[i];
      final start = n.start.clamp(pos, text.length);
      final end = n.end.clamp(start, text.length);
      if (start >= end) continue;
      if (start > pos) spans.add(TextSpan(text: text.substring(pos, start)));
      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: Tooltip(
            message: context.l10n.assistantPanelUnverifiedTooltip,
            child: Container(
              key: Key('assistant.unverified.$index.$i'),
              decoration: BoxDecoration(
                color: scheme.errorContainer,
                borderRadius: BorderRadius.circular(3),
                border: Border(
                  bottom: BorderSide(color: scheme.error, width: 2),
                ),
              ),
              child: Text(
                text.substring(start, end),
                style: base.copyWith(color: scheme.onErrorContainer),
              ),
            ),
          ),
        ),
      );
      pos = end;
    }
    if (pos < text.length) spans.add(TextSpan(text: text.substring(pos)));
    return Text.rich(
      TextSpan(children: spans),
      key: Key('assistant.answer.$index'),
    );
  }
}

/// The project that the finished tool call [t] proposes, as `.jouleon` JSON; `null` if none.
String? proposalOf(ToolTrace t) =>
    t.running || t.isError ? null : proposedProjectJson(t.resultJson!);

/// "The assistant proposes a changed project" with the button that shows the changes.
class _ProposalCard extends StatelessWidget {
  const _ProposalCard({super.key, required this.projectJson});

  final String projectJson;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(bottom: 8),
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(context.l10n.shellProposalText),
          const SizedBox(height: 8),
          ProposalButton(projectJson: projectJson),
        ],
      ),
    ),
  );
}

class _ToolTraceView extends StatelessWidget {
  const _ToolTraceView({required this.tools, required this.index});

  final List<ToolTrace> tools;
  final int index;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ExpansionTile(
        key: Key('assistant.trace.$index'),
        dense: true,
        leading: const Icon(Icons.build_outlined, size: 18),
        title: Text(
          '${context.l10n.assistantPanelToolTrace} (${tools.length}): '
          '${tools.map((t) => t.name).join(', ')}',
          style: theme.textTheme.bodySmall,
        ),
        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (j, t) in tools.indexed) ...[
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                t.name,
                key: Key('assistant.trace.$index.$j.name'),
                style: theme.textTheme.labelLarge,
              ),
            ),
            Text(
              context.l10n.assistantPanelArguments,
              style: theme.textTheme.labelSmall,
            ),
            _JsonBox(
              text: t.argumentsJson,
              key: Key('assistant.trace.$index.$j.args'),
            ),
            Text(
              t.running
                  ? context.l10n.assistantPanelRunning
                  : (t.isError
                        ? context.l10n.assistantPanelToolError
                        : context.l10n.assistantPanelResult),
              style: theme.textTheme.labelSmall?.copyWith(
                color: t.isError ? theme.colorScheme.error : null,
              ),
            ),
            if (!t.running)
              _JsonBox(
                text: t.resultJson!,
                key: Key('assistant.trace.$index.$j.result'),
              ),
          ],
        ],
      ),
    );
  }
}

class _JsonBox extends StatelessWidget {
  const _JsonBox({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(maxHeight: 240),
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(6),
      ),
      child: SingleChildScrollView(
        child: SelectableText(
          text,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
        ),
      ),
    );
  }
}

/// "Review proposal …" of an assistant tool result that proposes a whole project: shows the
/// changes against the open project (`project_file_diff_json`) and applies them only after
/// the user confirms.
class ProposalButton extends ConsumerWidget {
  const ProposalButton({super.key, required this.projectJson});

  /// `.jouleon` JSON of the proposed project.
  final String projectJson;

  @override
  Widget build(BuildContext context, WidgetRef ref) => OutlinedButton.icon(
    onPressed: () async {
      final messenger = ScaffoldMessenger.of(context);
      final l10n = context.l10n;
      try {
        final cur = ref.read(projectProvider).file;
        final next = projectFileFromJson(json: projectJson);
        final changes = projectFileDiff(old: cur, new_: next);
        final ok = await confirmProjectChanges(
          context,
          title: l10n.assistantPanelProposalDialogTitle,
          changes: changes,
        );
        if (ok) ref.read(projectProvider.notifier).applyFile(next);
      } catch (e) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              l10n.assistantPanelProposalUnreadable(localizedError(e)),
            ),
          ),
        );
      }
    },
    icon: const Icon(Icons.difference_outlined, size: 18),
    label: Text(context.l10n.assistantPanelProposalButton),
  );
}

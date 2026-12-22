// Assistant side panel: chat with streamed answers, a collapsible tool-call trace per answer,
// numbers the guard could not trace to a tool result highlighted, cancel, clear and example
// prompts. Hidden behind a hint while the assistant is off.
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../messages.dart';
import '../../rust/api.dart';
import '../../rust/params.dart';
import '../project/project_controller.dart';
import '../studies/study_widgets.dart';
import 'assistant_controller.dart';
import 'assistant_service.dart';
import 'assistant_settings.dart';

/// Shortcut that shows or hides the panel.
const assistantPanelKey = SingleActivator(
  LogicalKeyboardKey.keyA,
  control: true,
  shift: true,
);

/// Width of the side panel in logical pixels.
const assistantPanelWidth = 420.0;

class AssistantPanel extends ConsumerStatefulWidget {
  const AssistantPanel({
    super.key,
    this.onOpenSettings,
    this.fullScreen = false,
  });

  /// Opens Settings → Assistant (shown in the "off" hint).
  final VoidCallback? onOpenSettings;

  /// `true`: fills the screen (phones, see `layout.dart`) instead of a side panel of
  /// [assistantPanelWidth].
  final bool fullScreen;

  @override
  ConsumerState<AssistantPanel> createState() => _AssistantPanelState();
}

class _AssistantPanelState extends ConsumerState<AssistantPanel> {
  final _scroll = ScrollController();
  final _inputFocus = FocusNode(debugLabel: 'assistant.input');

  @override
  void dispose() {
    _scroll.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  void _sendExample(String text) {
    if (ref.read(assistantProvider).busy) return;
    ref.read(assistantProvider.notifier).send(text);
    _inputFocus.requestFocus();
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(assistantProvider);
    final ctl = ref.read(assistantProvider.notifier);
    final l10n = context.l10n;
    final theme = Theme.of(context);
    ref.listen(
      assistantProvider.select((s) => s.turns),
      (_, _) => _scrollToEnd(),
    );

    final header = Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
      child: Row(
        children: [
          Flexible(
            child: Text(
              l10n.assistantPanelTitle,
              style: theme.textTheme.titleMedium,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 8),
          if (s.enabled && s.connection == ConnectionStatus.ready)
            AssistantBadge(local: s.isLocal, name: s.backendName),
          const Spacer(),
          IconButton(
            key: const Key('assistant.clear'),
            tooltip: l10n.assistantPanelClearTooltip,
            icon: const Icon(Icons.delete_sweep_outlined),
            onPressed: s.turns.isEmpty ? null : ctl.clear,
          ),
          IconButton(
            key: const Key('assistant.close'),
            tooltip: l10n.assistantPanelToggleTooltip,
            icon: const Icon(Icons.close),
            onPressed: () => ctl.setPanelOpen(false),
          ),
        ],
      ),
    );

    // Which project the answers refer to (V1-APP-01).
    final projectLine = s.enabled && s.connection == ConnectionStatus.ready
        ? Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Row(
              children: [
                Icon(
                  s.projectName == null
                      ? Icons.link_off
                      : Icons.folder_open_outlined,
                  size: 16,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    s.projectName == null
                        ? l10n.assistantPanelNoProject
                        : l10n.assistantPanelSeesProject(s.projectName!),
                    key: const Key('assistant.project'),
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          )
        : null;

    Widget body;
    if (!s.enabled) {
      body = Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.assistantPanelOffHint,
              key: const Key('assistant.offHint'),
            ),
            const SizedBox(height: 12),
            if (widget.onOpenSettings != null)
              OutlinedButton.icon(
                key: const Key('assistant.openSettings'),
                icon: const Icon(Icons.settings_outlined),
                label: Text(l10n.assistantPanelOpenSettings),
                onPressed: widget.onOpenSettings,
              ),
          ],
        ),
      );
    } else {
      body = Column(
        children: [
          const AssistantConnectionNote(),
          Expanded(
            child: s.turns.isEmpty
                ? ListView(
                    padding: const EdgeInsets.all(12),
                    children: [AssistantExamples(onPick: _sendExample)],
                  )
                : ListView.builder(
                    key: const Key('assistant.chat'),
                    controller: _scroll,
                    padding: const EdgeInsets.all(12),
                    itemCount: s.turns.length,
                    itemBuilder: (context, i) =>
                        AssistantTurnView(turn: s.turns[i], index: i),
                  ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(8),
            child: AssistantInput(focusNode: _inputFocus),
          ),
        ],
      );
    }

    return Material(
      key: const Key('assistant.panel'),
      color: theme.colorScheme.surfaceContainerLow,
      child: SizedBox(
        width: widget.fullScreen ? null : assistantPanelWidth,
        child: SafeArea(
          // Full screen there is no app bar above it; the navigation bar handles the bottom.
          top: widget.fullScreen,
          bottom: false,
          left: widget.fullScreen,
          right: true,
          child: Column(
            children: [
              header,
              ?projectLine,
              const Divider(height: 1),
              Expanded(child: body),
            ],
          ),
        ),
      ),
    );
  }
}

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
        if (s.connection == ConnectionStatus.connecting)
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

/// The input line with "Send", or "Cancel" while an answer is running.
class AssistantInput extends ConsumerStatefulWidget {
  const AssistantInput({super.key, required this.focusNode});

  final FocusNode focusNode;

  @override
  ConsumerState<AssistantInput> createState() => _AssistantInputState();
}

class _AssistantInputState extends ConsumerState<AssistantInput> {
  final _input = TextEditingController();

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _send(String text) {
    if (text.trim().isEmpty || ref.read(assistantProvider).busy) return;
    _input.clear();
    ref.read(assistantProvider.notifier).send(text);
    widget.focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final busy = ref.watch(assistantProvider.select((s) => s.busy));
    final ctl = ref.read(assistantProvider.notifier);
    final l10n = context.l10n;
    return Row(
      children: [
        Expanded(
          child: TextField(
            key: const Key('assistant.input'),
            controller: _input,
            focusNode: widget.focusNode,
            minLines: 1,
            maxLines: 5,
            textInputAction: TextInputAction.send,
            decoration: InputDecoration(
              hintText: l10n.assistantPanelInputHint,
              border: const OutlineInputBorder(),
              isDense: true,
            ),
            onSubmitted: _send,
          ),
        ),
        const SizedBox(width: 8),
        if (busy)
          IconButton.filledTonal(
            key: const Key('assistant.cancel'),
            tooltip: l10n.assistantPanelCancelTooltip,
            icon: const Icon(Icons.stop),
            onPressed: ctl.cancel,
          )
        else
          IconButton.filled(
            key: const Key('assistant.send'),
            tooltip: l10n.assistantPanelSendTooltip,
            icon: const Icon(Icons.send),
            onPressed: () => _send(_input.text),
          ),
      ],
    );
  }
}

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
    this.proposalCards = false,
    this.question = true,
    this.answer = true,
  });

  final ChatTurn turn;
  final int index;

  /// Whether to show the question with its tool calls, and the answer: the conversation shows
  /// the cards of the assistant's actions between them.
  final bool question;
  final bool answer;

  /// Shows a project proposed by a tool as a card under the tool calls instead of inside the
  /// collapsed list.
  final bool proposalCards;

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
              _ToolTraceView(
                tools: turn.tools,
                index: index,
                proposals: !proposalCards,
              ),
            if (proposalCards)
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
  const _ToolTraceView({
    required this.tools,
    required this.index,
    required this.proposals,
  });

  final List<ToolTrace> tools;
  final int index;

  /// Whether the list offers the projects that tools propose.
  final bool proposals;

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
            if (proposals)
              if (proposalOf(t) case final json?)
                Align(
                  alignment: Alignment.centerLeft,
                  child: ProposalButton(
                    key: Key('assistant.trace.$index.$j.proposal'),
                    projectJson: json,
                  ),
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

/// Toggle for the navigation rail; shows whether the assistant is on.
class AssistantToggleButton extends ConsumerWidget {
  const AssistantToggleButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(assistantProvider);
    return IconButton(
      key: const Key('assistant.toggle'),
      tooltip: context.l10n.assistantPanelToggleTooltip,
      isSelected: s.panelOpen,
      icon: Icon(
        s.settings.mode == AssistantMode.off
            ? Icons.chat_bubble_outline
            : Icons.chat_bubble,
      ),
      onPressed: ref.read(assistantProvider.notifier).togglePanel,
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

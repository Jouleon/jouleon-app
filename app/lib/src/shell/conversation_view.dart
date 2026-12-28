// The conversation column of the app shell: header with the project, the entries of
// `conversation.dart` (or the start page), and the input line.
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../features/assistant/assistant_controller.dart';
import '../features/assistant/assistant_panel.dart';
import '../features/project/project_controller.dart';
import '../features/project/project_io.dart';
import '../features/project/project_page.dart';
import '../features/results/junction_temperature.dart';
import '../features/results/results_format.dart' show formatPercent, roleLabel;
import '../features/start/start_panel.dart';
import '../rust/app_actions.dart';
import '../units.dart';
import '../web/web_services.dart' show webDemoProvider;
import 'app_actions.dart';
import 'app_view.dart';
import 'conversation.dart';
import 'conversation_input.dart';
import 'side_panel.dart';
import 'side_tabs.dart';

/// Widest text column of the conversation in logical pixels.
const conversationWidth = 760.0;

/// Below this height in logical pixels the conversation leaves out what is not needed to type.
const _lowHeight = 400.0;

class ConversationView extends ConsumerStatefulWidget {
  const ConversationView({
    super.key,
    required this.inputFocus,
    required this.menu,
    required this.panelVisible,
    this.onMenu,
  });

  /// Focus of the input line (Ctrl+Shift+A).
  final FocusNode inputFocus;

  /// Controller of the "open view" menu, shown while the side panel is not.
  final MenuController menu;
  final bool panelVisible;

  /// Opens the sidebar on a phone, where it is a drawer.
  final VoidCallback? onMenu;

  @override
  ConsumerState<ConversationView> createState() => _ConversationViewState();
}

class _ConversationViewState extends ConsumerState<ConversationView> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _toEnd() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
  });

  void _ask(String prompt) {
    if (ref.read(assistantProvider).busy) return;
    ref.read(assistantProvider.notifier).send(prompt);
    widget.inputFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final entries = ref.watch(conversationProvider);
    final enabled = ref.watch(assistantProvider.select((s) => s.enabled));
    final start = ref.watch(startVisibleProvider);
    ref.listen(conversationProvider, (_, _) => _toEnd());
    ref.listen(assistantProvider.select((s) => s.turns), (a, b) {
      _toEnd();
      // A question replaces the start page.
      if (b.length > (a?.length ?? 0)) {
        ref.read(startVisibleProvider.notifier).hide();
      }
    });

    Widget turnView(int index, {required bool question}) => Consumer(
      builder: (context, ref, _) {
        final turn = ref.watch(
          assistantProvider.select((s) => s.turns.elementAtOrNull(index)),
        );
        return turn == null
            ? const SizedBox.shrink()
            : AssistantTurnView(
                turn: turn,
                index: index,
                question: question,
                answer: !question,
              );
      },
    );

    final Widget body;
    if (start) {
      final ws = ProjectWorkspace.of(context);
      body = Padding(
        padding: const EdgeInsets.all(16),
        child: StartPanel(
          onOpenExample: ws.openExample,
          onNew: ws.newProject,
          prompts: enabled ? AssistantExamples(onPick: _ask) : null,
        ),
      );
    } else if (entries.isEmpty) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(l.shellConversationEmpty, textAlign: TextAlign.center),
        ),
      );
    } else {
      final latest = entries.whereType<ResultEntry>().lastOrNull;
      body = ListView.builder(
        key: const Key('conversation'),
        controller: _scroll,
        padding: const EdgeInsets.all(16),
        itemCount: entries.length,
        itemBuilder: (context, i) => switch (entries[i]) {
          final ProjectEntry e => _Receipt(
            icon: Icons.folder_open_outlined,
            text: e.isNew
                ? l.shellReceiptNewProject(e.name)
                : l.shellReceiptOpened(e.name),
            view: AppView.project,
          ),
          final ResultEntry e => ResultCard(entry: e, latest: e == latest),
          final QuestionEntry e => turnView(e.index, question: true),
          final AnswerEntry e => turnView(e.index, question: false),
          final CommandEntry e => _CommandView(entry: e),
          final ChangeEntry e => ChangeCard(entry: e),
        },
      );
    }

    return LayoutBuilder(
      builder: (context, c) {
        // A phone in landscape, or one with its keyboard open.
        final low = c.maxHeight < _lowHeight;
        return Column(
          children: [
            _Header(
              menu: widget.menu,
              panelVisible: widget.panelVisible,
              onMenu: widget.onMenu,
            ),
            const Divider(height: 1),
            Expanded(child: _column(body)),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: math.max(0, c.maxHeight - shellBarHeight - 1),
              ),
              child: SingleChildScrollView(
                // With hardly any room the line to type in stays visible.
                reverse: true,
                child: _column(
                  Padding(
                    padding: EdgeInsets.fromLTRB(16, 4, 16, low ? 4 : 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ConversationInput(
                          focusNode: widget.inputFocus,
                          height: c.maxHeight - shellBarHeight,
                          low: low,
                        ),
                        // The web demo has its own (ConversationInput).
                        if (!enabled && !low && !ref.watch(webDemoProvider))
                          const _OffHint(),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  static Widget _column(Widget child) => Center(
    heightFactor: 1,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: conversationWidth),
      child: child,
    ),
  );
}

/// Project name, file menu, backend and "new conversation"; without the side panel also the menu of the
/// views.
class _Header extends ConsumerWidget {
  const _Header({
    required this.menu,
    required this.panelVisible,
    required this.onMenu,
  });

  final MenuController menu;
  final bool panelVisible;
  final VoidCallback? onMenu;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final s = ref.watch(projectProvider);
    // The file menu lists them.
    ref.watch(recentFilesProvider);
    final a = ref.watch(assistantProvider);
    final open = ref.watch(sideTabsProvider.select((s) => s.open.length));
    final empty = ref.watch(conversationProvider.select((e) => e.isEmpty));
    return SizedBox(
      height: shellBarHeight,
      child: Row(
        children: [
          if (onMenu == null)
            const SizedBox(width: 16)
          else
            IconButton(
              key: const Key('shell.menu'),
              tooltip: l.shellSidebarShow,
              icon: const Icon(Icons.menu),
              onPressed: onMenu,
            ),
          Expanded(
            child: Text(
              l.projectTitleLine(
                s.dirty ? '• ' : '',
                s.project.name,
                s.readOnlyVersion == null
                    ? s.fileName ?? l.projectTitleUnsaved
                    : l.workspaceVersionReadOnly(s.readOnlyVersion!),
              ),
              key: const Key('project.title'),
              style: theme.textTheme.titleSmall,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (a.enabled && a.connection == ConnectionStatus.ready)
            AssistantBadge(local: a.isLocal, name: a.backendName),
          ProjectWorkspace.of(context).fileMenuButton(),
          // On a phone it is in the drawer.
          if (onMenu == null)
            IconButton(
              key: const Key('conversation.new'),
              tooltip: l.shellChatNew,
              icon: const Icon(Icons.add_comment_outlined),
              onPressed: empty
                  ? null
                  : ref.read(conversationProvider.notifier).startNew,
            ),
          if (!panelVisible) ...[
            if (open > 0)
              IconButton(
                key: const Key('conversation.showTabs'),
                tooltip: l.shellShowTabs,
                icon: Badge.count(
                  count: open,
                  child: const Icon(Icons.tab_outlined),
                ),
                onPressed: () =>
                    ref.read(sideTabsProvider.notifier).showChat(false),
              ),
            ViewMenuButton(controller: menu),
          ],
          const SizedBox(width: 4),
        ],
      ),
    );
  }
}

/// Under the input line while the assistant is off: what works without it and how to set it up.
class _OffHint extends ConsumerWidget {
  const _OffHint();

  @override
  Widget build(BuildContext context, WidgetRef ref) => Row(
    key: const Key('conversation.off'),
    children: [
      const Icon(Icons.chat_bubble_outline, size: 20),
      const SizedBox(width: 12),
      Expanded(
        child: Text(
          context.l10n.shellAssistantOff,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
      if (ref.watch(availableViewsProvider).contains(AppView.settings)) ...[
        const SizedBox(width: 8),
        TextButton(
          key: const Key('conversation.setup'),
          onPressed: () => ViewHost.maybeOf(context)?.open(AppView.settings),
          child: Text(context.l10n.shellAssistantSetUp),
        ),
      ],
    ],
  );
}

/// One line saying what the app did, with a way to the view it is about.
class _Receipt extends StatelessWidget {
  const _Receipt({required this.icon, required this.text, required this.view});

  final IconData icon;
  final String text;
  final AppView view;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Align(
      alignment: Alignment.centerLeft,
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: () => ViewHost.maybeOf(context)?.open(view),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18),
              const SizedBox(width: 8),
              Flexible(child: Text(text)),
            ],
          ),
        ),
      ),
    ),
  );
}

/// A typed command and, if it did not work, why.
class _CommandView extends StatelessWidget {
  const _CommandView({required this.entry});

  final CommandEntry entry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: UserBubble(text: entry.text),
        ),
        if (entry.note case final note?)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: SelectableText(note, key: Key('command.${entry.id}.note')),
          ),
      ],
    ),
  );
}

/// A change of the project: before it is applied the question whether to do that, after it the
/// receipt.
class ChangeCard extends ConsumerWidget {
  const ChangeCard({super.key, required this.entry});

  final ChangeEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final e = entry;
    final actions = ref.read(appActionsProvider.notifier);
    final names = ref.watch(commandNamesProvider);
    // Whether it can be taken back changes with every edit of the project.
    ref.watch(projectProvider);
    String value(double? number, String? text, String unit) => number != null
        ? formatSiAny(number, unit)
        : text ?? l.shellChangeNotSet;
    String label(AppChangeDto c) {
      final name = names
          .where((n) => n.key == c.parameter)
          .map((n) => n.name)
          .firstOrNull;
      return name == null
          ? c.symbol
          : name.contains(c.symbol)
          ? name
          : '$name (${c.symbol})';
    }

    final (icon, title) = switch (e.phase) {
      ChangePhase.pending => (Icons.help_outline, l.shellChangeQuestion),
      ChangePhase.applied => (Icons.check, l.shellChangeApplied),
      ChangePhase.discarded => (Icons.block, l.shellChangeDiscarded),
      ChangePhase.undone => (Icons.undo, l.shellChangeUndone),
    };
    final pending = e.phase == ChangePhase.pending;
    final undone = e.phase == ChangePhase.undone;
    return Card(
      key: Key('change.${e.id}'),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 18),
                const SizedBox(width: 8),
                Expanded(child: Text(title, style: theme.textTheme.titleSmall)),
              ],
            ),
            for (final c in e.changes)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('${label(c)}:'),
                    // Taken back: from the changed value to the old one.
                    Text(
                      undone
                          ? value(c.newNumber, c.newText, c.unit)
                          : value(c.oldNumber, c.oldText, c.unit),
                    ),
                    const Icon(Icons.arrow_forward, size: 14),
                    Text(
                      undone
                          ? value(c.oldNumber, c.oldText, c.unit)
                          : value(c.newNumber, c.newText, c.unit),
                      key: Key('change.${e.id}.${c.parameter}'),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
            if (pending)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton(
                      key: const Key('change.apply'),
                      onPressed: () => actions.decide(e.id, apply: true),
                      child: Text(l.shellChangeApply),
                    ),
                    OutlinedButton(
                      key: const Key('change.discard'),
                      onPressed: () => actions.decide(e.id, apply: false),
                      child: Text(l.shellChangeDiscard),
                    ),
                  ],
                ),
              )
            else if (e.phase == ChangePhase.applied && actions.canUndo(e.id))
              TextButton.icon(
                key: const Key('change.undo'),
                onPressed: () => actions.undoChange(e.id),
                icon: const Icon(Icons.undo),
                label: Text(l.shellChangeUndo),
              ),
          ],
        ),
      ),
    );
  }
}

/// The main numbers of a calculation; only the [latest] one leads to the results tab, which
/// always shows the last calculation.
class ResultCard extends StatelessWidget {
  const ResultCard({super.key, required this.entry, required this.latest});

  final ResultEntry entry;
  final bool latest;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final e = entry;
    Widget figure(String key, String label, Widget value) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: theme.textTheme.labelSmall),
        DefaultTextStyle.merge(
          key: Key('result.${e.id}.$key'),
          style: theme.textTheme.titleMedium,
          child: value,
        ),
      ],
    );
    final hot = e.hottest;
    return Card(
      key: Key('result.${e.id}'),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l.shellResultTitle(e.name), style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            switch (e.phase) {
              ResultPhase.running => Row(
                children: [
                  const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 12),
                  Flexible(child: Text(l.shellResultRunning)),
                ],
              ),
              ResultPhase.failed => Text(
                e.error ?? '',
                key: Key('result.${e.id}.error'),
                style: TextStyle(color: theme.colorScheme.error),
              ),
              ResultPhase.cancelled => Text(l.shellResultCancelled),
              ResultPhase.replaced => Text(l.shellResultReplaced),
              ResultPhase.done => Wrap(
                spacing: 24,
                runSpacing: 8,
                children: [
                  if (e.totalW case final w?)
                    figure('total', l.resultsTotalLoss, Text(formatSi(w, 'W'))),
                  if (hot != null)
                    figure(
                      'hottest',
                      l.shellResultHottest(roleLabel(hot.name)),
                      JunctionTemperatureText(tJ: hot.tJ, tJMax: hot.tJMax),
                    ),
                  if (e.efficiency case final eta?)
                    figure(
                      'efficiency',
                      l.resultsEfficiency,
                      Text(formatPercent(eta)),
                    ),
                  if (e.totalW == null && hot == null)
                    Text(l.shellResultFinished),
                ],
              ),
            },
            if (e.warnings > 0)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  children: [
                    Icon(
                      Icons.warning_amber,
                      size: 16,
                      color: theme.colorScheme.error,
                    ),
                    const SizedBox(width: 6),
                    Flexible(child: Text(l.shellResultWarnings(e.warnings))),
                  ],
                ),
              ),
            if (latest && !e.stored)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const Key('result.show'),
                  onPressed: () =>
                      ViewHost.maybeOf(context)?.open(AppView.results),
                  icon: const Icon(Icons.bar_chart),
                  label: Text(l.shellResultShow),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

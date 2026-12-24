// The input line of the conversation: a message to the assistant or a command. Commands work
// without an assistant; Rust reads them (`jouleon_ai::commands`) and offers how a line can go
// on.
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../features/assistant/assistant_controller.dart';
import '../features/assistant/assistant_panel.dart'
    show AssistantConnectionNote;
import '../features/assistant/browser_model.dart';
import '../features/project/project_controller.dart';
import '../features/start/start_panel.dart' show exampleProjects;
import '../rust/app_actions.dart';
import '../web/web_model_offer.dart';
import '../web/web_services.dart' show webDemoProvider;
import 'app_actions.dart';

const _lineShortcuts = <ShortcutActivator, Intent>{
  SingleActivator(LogicalKeyboardKey.keyZ, control: true): UndoTextIntent(
    SelectionChangedCause.keyboard,
  ),
  SingleActivator(LogicalKeyboardKey.keyZ, control: true, shift: true):
      RedoTextIntent(SelectionChangedCause.keyboard),
  SingleActivator(LogicalKeyboardKey.keyY, control: true): RedoTextIntent(
    SelectionChangedCause.keyboard,
  ),
};

class ConversationInput extends ConsumerStatefulWidget {
  const ConversationInput({
    super.key,
    required this.focusNode,
    required this.height,
    this.low = false,
  });

  final FocusNode focusNode;

  /// Room for the conversation and this line together in logical pixels.
  final double height;

  /// Little height: one line of input, no switch for changes.
  final bool low;

  @override
  ConsumerState<ConversationInput> createState() => _ConversationInputState();
}

class _ConversationInputState extends ConsumerState<ConversationInput> {
  final _input = TextEditingController();
  List<AppCompletionDto> _completions = const [];

  /// Highlighted completion; `null`: none, Enter sends the line.
  int? _picked;

  /// The line was not a command and there is no assistant to ask.
  bool _notACommand = false;

  /// The text the completions belong to: moving the cursor does not bring them back.
  String _text = '';

  @override
  void initState() {
    super.initState();
    _input.addListener(_changed);
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _changed() {
    final text = _input.text;
    if (text == _text) return;
    _text = text;
    final missing = ref.read(appActionsProvider.notifier).opensMissingView;
    setState(() {
      _notACommand = false;
      _picked = null;
      _completions = text.trim().isEmpty
          ? const []
          : appCompleteCommand(
                  text: text,
                  file: ref.read(projectProvider).file,
                  names: ref.read(commandNamesProvider),
                  examples: [for (final e in exampleProjects) e.id],
                  language: activeLanguageCode,
                )
                .where((c) => c.text.trim() != text.trim() && !missing(c.text))
                .toList();
    });
  }

  void _take(AppCompletionDto c) {
    _input.value = TextEditingValue(
      text: c.text,
      selection: TextSelection.collapsed(offset: c.text.length),
    );
    widget.focusNode.requestFocus();
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    final assistant = ref.read(assistantProvider);
    if (text.isEmpty) return;
    final actions = ref.read(appActionsProvider.notifier);
    if (actions.isCommand(text)) {
      _input.clear();
      widget.focusNode.requestFocus();
      await actions.command(text);
    } else if (assistant.busy) {
      return; // The text stays for the next turn; only commands run meanwhile.
    } else if (assistant.enabled) {
      _input.clear();
      widget.focusNode.requestFocus();
      await ref.read(assistantProvider.notifier).send(text);
    } else {
      setState(() => _notACommand = true);
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is KeyUpEvent || _completions.isEmpty) return KeyEventResult.ignored;
    final n = _completions.length;
    switch (e.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        setState(() => _picked = ((_picked ?? -1) + 1) % n);
      case LogicalKeyboardKey.arrowUp:
        setState(() => _picked = ((_picked ?? 0) - 1 + n) % n);
      case LogicalKeyboardKey.tab
          when !HardwareKeyboard.instance.isControlPressed &&
              !HardwareKeyboard.instance.isShiftPressed:
        _take(_completions[_picked ?? 0]);
      case LogicalKeyboardKey.enter when _picked != null:
        _take(_completions[_picked!]);
      case LogicalKeyboardKey.escape:
        setState(() => _completions = const []);
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final (enabled, busy) = ref.watch(
      assistantProvider.select((s) => (s.enabled, s.busy)),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const AssistantConnectionNote(),
        if (_completions.isNotEmpty)
          ConstrainedBox(
            // Never more than the conversation can give up.
            constraints: BoxConstraints(
              maxHeight: math.max(32, widget.height * 0.45),
            ),
            child: Material(
              key: const Key('input.completions'),
              color: theme.colorScheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(8),
              clipBehavior: Clip.antiAlias,
              child: ListView(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                children: [
                  for (final (i, c) in _completions.indexed)
                    InkWell(
                      key: Key('input.completion.${c.label}'),
                      canRequestFocus: false,
                      onTap: () => _take(c),
                      child: Container(
                        color: i == _picked
                            ? theme.colorScheme.secondaryContainer
                            : null,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        child: Row(
                          children: [
                            Text(c.label),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                c.detail,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        if (_notACommand)
          if (ref.watch(webDemoProvider))
            WebDemoModelOffer(
              question: true,
              onStart: () {
                final text = _input.text.trim();
                _input.clear();
                widget.focusNode.requestFocus();
                ref.read(browserModelStateProvider.notifier).start(text);
              },
            )
          else
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(
                l.shellNotACommand,
                key: const Key('input.notACommand'),
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
        const SizedBox(height: 4),
        Row(
          children: [
            Expanded(
              child: Focus(
                onKeyEvent: _onKey,
                canRequestFocus: false,
                skipTraversal: true,
                // Undo and redo are for the line here, not for the project around it.
                child: Shortcuts(
                  shortcuts: _lineShortcuts,
                  child: TextField(
                    key: const Key('assistant.input'),
                    controller: _input,
                    focusNode: widget.focusNode,
                    minLines: 1,
                    maxLines: widget.low ? 1 : 5,
                    textInputAction: TextInputAction.send,
                    decoration: InputDecoration(
                      hintText: enabled
                          ? l.shellInputHint
                          : l.shellInputHintOff,
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                    // Not "onSubmitted" of the default action, which would take the focus away.
                    onEditingComplete: _send,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            if (busy)
              IconButton.filledTonal(
                key: const Key('assistant.cancel'),
                tooltip: l.assistantPanelCancelTooltip,
                icon: const Icon(Icons.stop),
                // While the web demo's model is loading there is no session to cancel yet.
                onPressed:
                    ref.watch(
                      browserModelStateProvider.select(
                        (s) => s.progress != null,
                      ),
                    )
                    ? ref.read(browserModelStateProvider.notifier).cancel
                    : ref.read(assistantProvider.notifier).cancel,
              )
            else
              IconButton.filled(
                key: const Key('assistant.send'),
                tooltip: l.assistantPanelSendTooltip,
                icon: const Icon(Icons.send),
                onPressed: _send,
              ),
          ],
        ),
        if (enabled && !widget.low) const _ApprovalSwitch(),
        if (!enabled &&
            !widget.low &&
            !_notACommand &&
            ref.watch(webDemoProvider))
          WebDemoModelOffer(
            onStart: ref.read(browserModelStateProvider.notifier).start,
          ),
      ],
    );
  }
}

/// "Changes: ask first" or "apply directly" for what the assistant changes in the project.
class _ApprovalSwitch extends ConsumerWidget {
  const _ApprovalSwitch();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final settings = ref.watch(assistantProvider.select((s) => s.settings));
    final direct = settings.applyDirectly;
    return Align(
      alignment: Alignment.centerLeft,
      child: MenuAnchor(
        builder: (context, menu, _) => TextButton.icon(
          key: const Key('input.approval'),
          onPressed: () => menu.isOpen ? menu.close() : menu.open(),
          icon: Icon(
            direct ? Icons.flash_on_outlined : Icons.fact_check_outlined,
            size: 18,
          ),
          label: Text(direct ? l.shellApproveDirect : l.shellApproveAsk),
        ),
        menuChildren: [
          for (final (value, text) in [
            (false, l.shellApproveAsk),
            (true, l.shellApproveDirect),
          ])
            MenuItemButton(
              key: Key('input.approval.${value ? 'direct' : 'ask'}'),
              leadingIcon: Icon(value == direct ? Icons.check : null),
              onPressed: () => ref
                  .read(assistantProvider.notifier)
                  .updateSettings(settings.copyWith(applyDirectly: value)),
              child: Text(text),
            ),
        ],
      ),
    );
  }
}

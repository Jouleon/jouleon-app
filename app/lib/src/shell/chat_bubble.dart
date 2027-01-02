// The conversation on Android: a round button that floats above the tabs and can be dragged, and
// the card it opens with the conversation, the help and the encyclopedia. The tabs stay open and
// visible behind it. Everywhere else the conversation has its own column (`assistant_shell.dart`).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../features/encyclopedia/encyclopedia_dialog.dart';
import '../features/help/help_page.dart';
import '../layout.dart';
import '../widgets/segment_label.dart';
import 'conversation.dart';
import 'side_panel.dart' show shellBarHeight;
import 'side_tabs.dart';

/// Below this height in logical pixels (a phone in landscape, or one with its keyboard open) the
/// card covers the tab bar as well.
const _lowHeight = 400.0;

/// Below this height even the line to choose the page makes way for the conversation.
const _leastHeight = 240.0;

/// From this height on a strip of the tab stays visible above the card.
const _tallHeight = 600.0;

/// Whether the card leaves the tab bar free in a window of [height] logical pixels.
bool bubbleCardShowsTabBar(double height) => height >= _lowHeight;

/// The button. Fills the area it can be dragged in, but takes only the touches on itself.
/// Released, it moves to the nearer side and stays there, also after a restart.
class ChatBubble extends ConsumerStatefulWidget {
  const ChatBubble({super.key, required this.onPressed});

  final VoidCallback onPressed;

  /// Diameter and distance from the edges in logical pixels. Nearer to the left edge a drag would
  /// open the sidebar of the phone.
  static const size = 56.0;
  static const margin = 20.0;

  @override
  ConsumerState<ChatBubble> createState() => _ChatBubbleState();
}

class _ChatBubbleState extends ConsumerState<ChatBubble> {
  /// Top left corner while it is dragged.
  Offset? _drag;

  @override
  Widget build(BuildContext context) {
    final place = ref.watch(sideTabsProvider.select((s) => s.bubble));
    final l = context.l10n;
    // The assistant waits for an answer: a change it may not apply by itself.
    final waiting = ref.watch(
      conversationProvider.select(
        (entries) => entries.any(
          (e) => e is ChangeEntry && e.phase == ChangePhase.pending,
        ),
      ),
    );
    final scheme = Theme.of(context).colorScheme;
    const margin = ChatBubble.margin;
    return LayoutBuilder(
      builder: (context, c) {
        final right = (c.maxWidth - ChatBubble.size - margin).clamp(
          margin,
          double.infinity,
        );
        final bottom = (c.maxHeight - ChatBubble.size - margin).clamp(
          margin,
          double.infinity,
        );
        final at =
            _drag ??
            Offset(
              place.left ? margin : right,
              margin + place.y * (bottom - margin),
            );
        return Stack(
          children: [
            AnimatedPositioned(
              duration: _drag == null
                  ? const Duration(milliseconds: 200)
                  : Duration.zero,
              curve: Curves.easeOut,
              left: at.dx,
              top: at.dy,
              child: GestureDetector(
                onPanStart: (_) => setState(() => _drag = at),
                onPanUpdate: (d) => setState(() {
                  final p = (_drag ?? at) + d.delta;
                  _drag = Offset(
                    p.dx.clamp(margin, right),
                    p.dy.clamp(margin, bottom),
                  );
                }),
                onPanEnd: (_) {
                  final p = _drag ?? at;
                  setState(() => _drag = null);
                  ref.read(sideTabsProvider.notifier).setBubble((
                    left: p.dx < (margin + right) / 2,
                    y: bottom > margin
                        ? (p.dy - margin) / (bottom - margin)
                        : place.y,
                  ));
                },
                onPanCancel: () => setState(() => _drag = null),
                child: Semantics(
                  label: waiting ? l.shellBubbleWaiting : l.shellBubbleOpen,
                  button: true,
                  child: Material(
                    key: const Key('chat.bubble'),
                    color: scheme.primaryContainer,
                    shape: const CircleBorder(),
                    clipBehavior: Clip.antiAlias,
                    elevation: 6,
                    child: InkWell(
                      onTap: widget.onPressed,
                      child: SizedBox.square(
                        dimension: ChatBubble.size,
                        child: Center(
                          child: Badge(
                            key: const Key('chat.bubble.waiting'),
                            isLabelVisible: waiting,
                            child: Icon(
                              Icons.chat_bubble_outline,
                              color: scheme.onPrimaryContainer,
                            ),
                          ),
                        ),
                      ),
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
}

/// What the bubble opens: one of the [BubblePage]s over the tabs, with a line to choose it.
class BubbleCard extends ConsumerStatefulWidget {
  const BubbleCard({super.key, required this.height, required this.chat});

  /// Height of the window area in logical pixels.
  final double height;

  /// The conversation; it keeps its state while another page is shown.
  final Widget chat;

  @override
  ConsumerState<BubbleCard> createState() => _BubbleCardState();
}

class _BubbleCardState extends ConsumerState<BubbleCard> {
  /// Help page chosen here; `null`: the one of the shown tab.
  HelpTopic? _topic;

  /// The pages opened so far; the encyclopedia keeps its article. The conversation is always
  /// there: without a place it would lose what was typed.
  final _built = {BubblePage.chat};

  void _close() => ref.read(sideTabsProvider.notifier).showChat(false);

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final page = ref.watch(sideTabsProvider.select((s) => s.bubblePage));
    final view = ref.watch(sideTabsProvider.select((s) => s.active));
    // Another tab has another help page.
    ref.listen(sideTabsProvider.select((s) => s.active), (_, _) {
      _topic = null;
    });
    ref.listen(sideTabsProvider.select((s) => s.bubblePage), (_, _) {
      // The keyboard belongs to the page that is left.
      FocusManager.instance.primaryFocus?.unfocus();
    });
    _built.add(page);
    final h = widget.height;
    return Padding(
      padding: EdgeInsets.only(
        top: bubbleCardShowsTabBar(h) ? shellBarHeight + 1 : 0,
      ),
      child: Stack(
        alignment: Alignment.bottomCenter,
        children: [
          // Not a ModalBarrier, which would hide the tab bar from a screen reader.
          GestureDetector(
            key: const Key('bubble.scrim'),
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTap: _close,
            child: ColoredBox(
              color: scheme.scrim.withValues(alpha: 0.32),
              child: const SizedBox.expand(),
            ),
          ),
          Padding(
            padding: EdgeInsets.only(top: h >= _tallHeight ? h * 0.1 : 0),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: Material(
                key: const Key('bubble.card'),
                color: scheme.surface,
                elevation: 6,
                clipBehavior: Clip.antiAlias,
                borderRadius: h >= _tallHeight
                    ? const BorderRadius.vertical(top: Radius.circular(16))
                    : null,
                child: Column(
                  children: [
                    if (h >= _leastHeight) _chooser(l, page),
                    Expanded(
                      child: IndexedStack(
                        sizing: StackFit.expand,
                        index: page.index,
                        children: [
                          for (final p in BubblePage.values)
                            !_built.contains(p)
                                ? const SizedBox.shrink()
                                : switch (p) {
                                    BubblePage.chat => widget.chat,
                                    BubblePage.help => Pane(
                                      child: HelpPage(
                                        topic:
                                            _topic ??
                                            view?.helpTopic ??
                                            HelpTopic.project,
                                        onTopic: (t) =>
                                            setState(() => _topic = t),
                                      ),
                                    ),
                                    BubblePage.encyclopedia =>
                                      const EncyclopediaReader(),
                                  },
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _chooser(AppLocalizations l, BubblePage page) => Padding(
    padding: const EdgeInsets.only(left: 12),
    child: Row(
      children: [
        Expanded(
          child: SegmentedButton<BubblePage>(
            key: const Key('bubble.pages'),
            showSelectedIcon: false,
            style: const ButtonStyle(
              padding: WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: 8),
              ),
            ),
            segments: [
              for (final p in BubblePage.values)
                ButtonSegment(
                  value: p,
                  label: SegmentLabel(switch (p) {
                    BubblePage.chat => l.shellTabChat,
                    BubblePage.help => l.shellViewHelp,
                    BubblePage.encyclopedia => l.shellBubbleEncyclopedia,
                  }, textKey: Key('bubble.page.${p.name}')),
                ),
            ],
            selected: {page},
            onSelectionChanged: (s) =>
                ref.read(sideTabsProvider.notifier).showBubblePage(s.single),
          ),
        ),
        IconButton(
          key: const Key('bubble.close'),
          tooltip: l.shellBubbleClose,
          icon: const Icon(Icons.close),
          onPressed: _close,
        ),
      ],
    ),
  );
}

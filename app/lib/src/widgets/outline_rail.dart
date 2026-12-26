// Outline of a long page at its right edge, as in the notes of the CERETAU app (taken over from
// its `editor_outline.dart`, MIT, Copyright (c) 2026 Lukas Riegler): a short rounded mark for each
// heading, the one being read in the accent colour. Under the mouse, or at a tap, the marks open
// into a card with the titles; a click on one jumps there. On a phone the marks show while the
// page scrolls and fade again. The outline takes nothing from the page under it: a drag that
// starts on a phone's marks scrolls the page, and so does the wheel over marks or card.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../platform.dart';

/// A heading of the outline: its title and its level (1 = a main section).
typedef OutlineEntry = ({String title, int level});

/// The marks of [entries] and the card they open into. Fills the page as an overlay.
class OutlineRail extends StatefulWidget {
  const OutlineRail({
    super.key,
    required this.entries,
    required this.current,
    required this.scroll,
    required this.onJump,
  });

  /// The headings from top to bottom; not empty.
  final List<OutlineEntry> entries;

  /// Index of the heading being read.
  final ValueListenable<int> current;

  /// The page's scrolling, which brings the marks up on a phone.
  final ScrollController scroll;

  /// Called with the index of the chosen heading.
  final ValueChanged<int> onJump;

  @override
  State<OutlineRail> createState() => _OutlineRailState();
}

class _OutlineRailState extends State<OutlineRail> {
  static const _cardWidth = 264.0;

  /// How long the marks stay on a phone after the page came to rest.
  static const _linger = Duration(milliseconds: 1400);

  /// What the outline leaves of the right edge to a desktop's scrollbar.
  static const _scrollbar = 12.0;

  /// The least height of a mark with its gap; more headings than fit share the marks.
  static const _leastSlot = 4.0;

  /// Length of the mark of the heading being read.
  static const _longest = 12.0;

  bool _open = false;

  /// Opened from the keyboard, so it closes when the focus leaves.
  bool _byKeys = false;

  bool _scrolling = false;

  /// The touch on the marks only stops the moving page.
  bool _stopping = false;
  bool _focused = false;
  Timer? _fade;
  Timer? _close;
  final _list = ScrollController();
  final _focus = FocusNode(debugLabel: 'outline');

  /// The row the keyboard starts on: the heading read as the card opened.
  final _rowFocus = FocusNode(debugLabel: 'outline row');
  int _openedAt = 0;

  @override
  void initState() {
    super.initState();
    widget.scroll.addListener(_onScroll);
  }

  @override
  void didUpdateWidget(OutlineRail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scroll != widget.scroll) {
      oldWidget.scroll.removeListener(_onScroll);
      widget.scroll.addListener(_onScroll);
    }
  }

  @override
  void dispose() {
    widget.scroll.removeListener(_onScroll);
    _fade?.cancel();
    _close?.cancel();
    _list.dispose();
    _rowFocus.dispose();
    _focus.dispose();
    super.dispose();
  }

  bool get _touch => !isDesktopPlatform;

  /// Height of a row of the card: room for a finger on a phone.
  double get _rowHeight => _touch ? 44 : 32;

  int get _current =>
      widget.current.value.clamp(0, widget.entries.length - 1).toInt();

  /// Only a finger brings the marks up, not a page that moves to an input by itself.
  void _onScroll() {
    if (!mounted || !_touch) return;
    if (widget.scroll.position.userScrollDirection != ScrollDirection.idle) {
      _bringUp();
    }
  }

  void _bringUp() {
    _fade?.cancel();
    _fade = Timer(_linger, () {
      if (mounted) setState(() => _scrolling = false);
    });
    if (_scrolling) return;
    // The page may scroll itself while it is laid out.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && (_fade?.isActive ?? false)) {
        setState(() => _scrolling = true);
      }
    });
  }

  void _onMarksTap() {
    if (!_stopping) _show();
  }

  void _show({bool byKeys = false}) {
    _close?.cancel();
    if (_open) return;
    setState(() {
      _open = true;
      _byKeys = byKeys;
      _openedAt = _current;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_list.hasClients) return;
      final position = _list.position;
      _list.jumpTo(
        (_openedAt * _rowHeight -
                position.viewportDimension / 2 +
                _rowHeight / 2)
            .clamp(0.0, position.maxScrollExtent),
      );
      if (!byKeys) return;
      // The row may only be there once the list stands where it jumped to.
      WidgetsBinding.instance
        ..addPostFrameCallback((_) {
          if (mounted && _rowFocus.context != null) _rowFocus.requestFocus();
        })
        ..ensureVisualUpdate();
    });
  }

  void _hide() {
    _close?.cancel();
    if (!_open) return;
    if (_focus.hasFocus) _focus.requestFocus();
    setState(() => _open = false);
  }

  /// The mouse may cross the gap to the card, or slip off it for a moment.
  void _hideSoon() {
    _close?.cancel();
    _close = Timer(const Duration(milliseconds: 180), () {
      if (mounted) _hide();
    });
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (_open && key == LogicalKeyboardKey.escape) {
      _hide();
      return KeyEventResult.handled;
    }
    if (!_open &&
        (key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter ||
            key == LogicalKeyboardKey.space)) {
      _show(byKeys: true);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _onFocus(bool has) {
    if (!has && _open && _byKeys) _hide();
    if (_focused != _focus.hasPrimaryFocus) {
      setState(() => _focused = _focus.hasPrimaryFocus);
    }
  }

  /// The wheel over the outline scrolls the page, unless the card's own list has further to go:
  /// that one asked for the event first.
  void _onWheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !widget.scroll.hasClients) return;
    GestureBinding.instance.pointerSignalResolver.register(
      event,
      (_) => widget.scroll.position.pointerScroll(event.scrollDelta.dy),
    );
  }

  /// Two fingers on a trackpad, the same way.
  void _onTrackpad(PointerPanZoomUpdateEvent event) {
    if (!widget.scroll.hasClients ||
        event.localPanDelta.dy == 0 ||
        _list.hasClients && _list.position.maxScrollExtent > 0) {
      return;
    }
    widget.scroll.position.pointerScroll(-event.localPanDelta.dy);
  }

  @override
  Widget build(BuildContext context) {
    final touch = _touch;
    final visible = !touch || _scrolling || _open || _focused;
    return LayoutBuilder(
      builder: (context, box) {
        final height = box.maxHeight;
        if (height < 120) return const SizedBox.shrink();
        final still = MediaQuery.disableAnimationsOf(context);
        Duration time(int ms) =>
            still ? Duration.zero : Duration(milliseconds: ms);
        final outline = AnimatedSwitcher(
          duration: time(140),
          layoutBuilder: (current, previous) => Stack(
            alignment: Alignment.centerRight,
            children: [...previous, ?current],
          ),
          child: _open
              ? _card(
                  context,
                  math.min(_cardWidth, box.maxWidth - 32),
                  height - 32,
                )
              : ExcludeSemantics(
                  key: const Key('outline.marks'),
                  child: AnimatedOpacity(
                    opacity: visible ? 1 : 0,
                    duration: time(200),
                    child: _marks(context, height - 48),
                  ),
                ),
        );
        return Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: EdgeInsets.only(right: touch ? 0 : _scrollbar),
            // A screen reader finds the outline also while a phone's marks are faded out.
            child: Semantics(
              container: true,
              button: _open ? null : true,
              label: _open ? null : context.l10n.widgetsOutlineTitle,
              onTap: _open ? null : _show,
              child: Focus(
                focusNode: _focus,
                skipTraversal: _open,
                onKeyEvent: _onKey,
                onFocusChange: _onFocus,
                child: TapRegion(
                  onTapOutside: _open ? (_) => _hide() : null,
                  child: IgnorePointer(
                    ignoring: !visible,
                    child: Listener(
                      // A phone's marks let the page under them have the touch too: a drag
                      // there scrolls it.
                      behavior: touch && !_open
                          ? HitTestBehavior.translucent
                          : HitTestBehavior.deferToChild,
                      // This comes before the page under the marks stops.
                      onPointerDown: (_) => _stopping =
                          touch &&
                          widget.scroll.hasClients &&
                          widget.scroll.position.isScrollingNotifier.value,
                      onPointerSignal: _onWheel,
                      onPointerPanZoomUpdate: _onTrackpad,
                      child: touch
                          ? outline
                          : MouseRegion(
                              onEnter: (_) => _show(),
                              onExit: (_) => _hideSoon(),
                              child: outline,
                            ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _marks(BuildContext context, double height) {
    final colors = Theme.of(context).colorScheme;
    final entries = widget.entries;
    final top = entries.map((e) => e.level).reduce(math.min);
    final touch = _touch;
    final count = math.min(entries.length, height ~/ _leastSlot);
    final slot = (height / count).clamp(_leastSlot, 12.0);
    final thick = math.min(3.0, slot * 0.6);
    // The first heading of the mark at [i], and of the one after the last.
    int from(int i) => i * entries.length ~/ count;
    return GestureDetector(
      behavior: touch ? HitTestBehavior.translucent : HitTestBehavior.opaque,
      onTap: _onMarksTap,
      child: IgnorePointer(
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 6),
          // A little wider than the marks on a phone, so that a finger finds them, but no wider
          // than the space beside the page's buttons.
          padding: EdgeInsets.fromLTRB(touch ? 5 : 6, 10, touch ? 3 : 0, 10),
          decoration: _focused
              ? BoxDecoration(
                  border: Border.all(color: colors.primary, width: 2),
                  borderRadius: BorderRadius.circular(8),
                )
              : null,
          child: ValueListenableBuilder(
            valueListenable: widget.current,
            builder: (context, _, _) {
              final current = _current;
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (var i = 0; i < count; i++)
                    _mark(
                      colors,
                      here: current >= from(i) && current < from(i + 1),
                      depth:
                          entries
                              .getRange(from(i), from(i + 1))
                              .map((e) => e.level)
                              .reduce(math.min) -
                          top,
                      slot: slot,
                      thick: thick,
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _mark(
    ColorScheme colors, {
    required bool here,
    required int depth,
    required double slot,
    required double thick,
  }) => SizedBox(
    height: slot,
    width: _longest,
    child: Align(
      alignment: Alignment.centerRight,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        height: thick,
        width: here ? _longest : _longest * math.max(0.75 - 0.2 * depth, 0.2),
        decoration: BoxDecoration(
          color: here
              ? colors.primary
              : Color.lerp(colors.outlineVariant, colors.outline, 0.2),
          borderRadius: BorderRadius.circular(thick),
        ),
      ),
    ),
  );

  Widget _card(BuildContext context, double width, double maxHeight) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final entries = widget.entries;
    final top = entries.map((e) => e.level).reduce(math.min);
    return Padding(
      key: const Key('outline.card'),
      padding: EdgeInsets.only(left: 8, right: _touch ? 12 : 4),
      child: Semantics(
        container: true,
        label: context.l10n.widgetsOutlineTitle,
        child: Material(
          elevation: 6,
          color: colors.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(18),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: width,
              minWidth: width,
              maxHeight: maxHeight,
            ),
            child: ValueListenableBuilder(
              valueListenable: widget.current,
              builder: (context, _, _) {
                final current = _current;
                return ListView.builder(
                  controller: _list,
                  shrinkWrap: true,
                  padding: const EdgeInsets.all(8),
                  itemExtent: _rowHeight,
                  itemCount: entries.length,
                  itemBuilder: (context, i) {
                    final entry = entries[i];
                    final here = i == current;
                    return Semantics(
                      selected: here,
                      child: InkWell(
                        key: Key('outline.entry.$i'),
                        focusNode: i == _openedAt ? _rowFocus : null,
                        borderRadius: BorderRadius.circular(10),
                        onTap: () {
                          widget.onJump(i);
                          // A phone's card covers the text it leads to.
                          if (_touch) {
                            _hide();
                            _bringUp();
                          }
                        },
                        child: Ink(
                          decoration: BoxDecoration(
                            color: here ? colors.secondaryContainer : null,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: Padding(
                              padding: EdgeInsetsDirectional.only(
                                start: 10 + 14.0 * (entry.level - top),
                                end: 10,
                              ),
                              child: Text(
                                entry.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: here ? FontWeight.w600 : null,
                                  color: here
                                      ? colors.onSecondaryContainer
                                      : entry.level == top
                                      ? colors.onSurface
                                      : colors.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

// A long scrolling page with an outline of its headings at the right edge ([OutlineRail]). Every
// [OutlineHeading] below an [OutlinePage] is an entry of the outline; outside of one it is just
// the heading text.
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../platform.dart';
import 'outline_rail.dart';

/// A heading in the text style of its [level] (1: `titleLarge`, 2: `titleMedium`) that an
/// enclosing [OutlinePage] lists in its outline.
class OutlineHeading extends StatefulWidget {
  const OutlineHeading(this.title, {super.key, this.level = 1, this.style});

  final String title;

  /// 1 for a main section, 2 for a part of it.
  final int level;

  /// Text style, if not the one of [level].
  final TextStyle? style;

  @override
  State<OutlineHeading> createState() => _OutlineHeadingState();
}

class _OutlineHeadingState extends State<OutlineHeading> {
  _OutlinePageState? _page;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final page = context
        .dependOnInheritedWidgetOfExactType<_OutlineScope>()
        ?.page;
    if (page == _page) return;
    _page?._remove(this);
    _page = page?.._add(this);
  }

  @override
  void didUpdateWidget(OutlineHeading old) {
    super.didUpdateWidget(old);
    if (old.title != widget.title || old.level != widget.level) {
      _page?._collectSoon();
    }
  }

  @override
  void dispose() {
    _page?._remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Semantics(
      header: true,
      child: Text(
        widget.title,
        style:
            widget.style ?? (widget.level == 1 ? t.titleLarge : t.titleMedium),
      ),
    );
  }
}

class _OutlineScope extends InheritedWidget {
  const _OutlineScope({required this.page, required super.child});

  final _OutlinePageState page;

  @override
  bool updateShouldNotify(_OutlineScope old) => old.page != page;
}

/// Scrolls [children] in one column. With two or more [OutlineHeading]s among them the outline is
/// shown at the right edge.
///
/// Each child is painted once and only moved while scrolling. Unlike a lazy list the page keeps
/// all of them, so that the outline knows every heading and inputs keep their text; a child of
/// very many widgets still costs time when it is built.
class OutlinePage extends StatefulWidget {
  const OutlinePage({super.key, required this.padding, required this.children});

  /// Space around the column; the right side grows where the outline needs it.
  final EdgeInsets padding;
  final List<Widget> children;

  @override
  State<OutlinePage> createState() => _OutlinePageState();
}

class _OutlinePageState extends State<OutlinePage> {
  /// Room above a heading after a jump to it, in logical px.
  static const _above = 8.0;

  final _scroll = ScrollController();
  final _column = GlobalKey();
  final _headings = <_OutlineHeadingState>{};

  /// The headings from top to bottom and their outline entries.
  List<_OutlineHeadingState> _ordered = const [];
  List<OutlineEntry> _entries = const [];
  final _current = ValueNotifier(0);

  /// The heading jumped to and the scroll offset of it: it stays the current one there, also
  /// when the page ends before it reaches the top.
  (int, double)? _jumped;
  bool _collecting = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_follow);
  }

  @override
  void dispose() {
    _scroll.dispose();
    _current.dispose();
    super.dispose();
  }

  void _add(_OutlineHeadingState h) {
    _headings.add(h);
    _collectSoon();
  }

  void _remove(_OutlineHeadingState h) {
    _headings.remove(h);
    _collectSoon();
  }

  /// Reads the headings again after the frame, when their positions are known.
  void _collectSoon() {
    if (_collecting) return;
    _collecting = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _collecting = false;
      if (!mounted) return;
      final at = {for (final h in _headings) h: ?_offsetOf(h)};
      final ordered = at.keys.toList()
        ..sort((a, b) => at[a]!.compareTo(at[b]!));
      setState(() {
        _jumped = null;
        _ordered = ordered;
        _entries = [
          for (final h in ordered)
            (title: h.widget.title, level: h.widget.level),
        ];
      });
      _follow();
    });
  }

  /// Scroll offset at which heading [h] is at the top; `null` if it is not laid out.
  double? _offsetOf(_OutlineHeadingState h) {
    final column = _column.currentContext?.findRenderObject();
    final box = h.mounted ? h.context.findRenderObject() : null;
    if (column is! RenderBox || box is! RenderBox) return null;
    if (!column.hasSize || !box.attached || !box.hasSize) return null;
    return widget.padding.top +
        box.localToGlobal(Offset.zero, ancestor: column).dy;
  }

  /// Marks the heading being read: the last one in the upper fifth of the page or above, and at
  /// the end of the page the last one.
  void _follow() {
    if (!mounted || !_scroll.hasClients || _ordered.isEmpty) return;
    final p = _scroll.position;
    if (!p.hasContentDimensions) return;
    if (_jumped case (final i, final at) when (p.pixels - at).abs() < 1) {
      _current.value = i;
      return;
    }
    if (p.pixels > 0 && p.pixels >= p.maxScrollExtent - 1) {
      _current.value = _ordered.length - 1;
      return;
    }
    final line = p.pixels + 0.2 * p.viewportDimension;
    var current = 0;
    for (final (i, h) in _ordered.indexed) {
      final at = _offsetOf(h);
      if (at == null) continue;
      if (at > line) break;
      current = i;
    }
    _current.value = current;
  }

  /// The key of a child belongs to its place in the column.
  static Key? _boundaryKey(Widget child) => switch (child.key) {
    final LocalKey k => ValueKey(k),
    _ => null,
  };

  void _jump(int i) {
    final at = _offsetOf(_ordered[i]);
    if (at == null || !_scroll.hasClients) return;
    final to = (at - _above).clamp(0.0, _scroll.position.maxScrollExtent);
    _jumped = (i, to);
    if (MediaQuery.disableAnimationsOf(context) ||
        (to - _scroll.offset).abs() < 1) {
      _scroll.jumpTo(to);
      _follow();
    } else {
      _scroll.animateTo(
        to,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeInOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) => _OutlineScope(
    page: this,
    child: Stack(
      children: [
        Positioned.fill(
          // Tab walks through the page first and then to the outline beside it.
          child: FocusTraversalGroup(
            child: SingleChildScrollView(
              controller: _scroll,
              // On a desktop the marks are always there, next to the scrollbar.
              padding: widget.padding.copyWith(
                right: math.max(
                  widget.padding.right,
                  isDesktopPlatform ? 28 : 12,
                ),
              ),
              child: Column(
                key: _column,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final c in widget.children)
                    RepaintBoundary(key: _boundaryKey(c), child: c),
                ],
              ),
            ),
          ),
        ),
        if (_entries.length > 1)
          Positioned.fill(
            child: OutlineRail(
              entries: _entries,
              current: _current,
              scroll: _scroll,
              onJump: _jump,
            ),
          ),
      ],
    ),
  );
}

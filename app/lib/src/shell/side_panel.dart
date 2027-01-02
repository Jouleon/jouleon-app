// The side panel (v3.3.0, jouleon/jouleon#378): tab bar with close, reorder, context menu and
// "+", and the views. State and rules are in `side_tabs.dart`.
import 'package:flutter/gestures.dart' show kMiddleMouseButton;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../features/datasheet/datasheet_import.dart'
    show partImportRunningProvider;
import '../layout.dart';
import '../platform.dart';
import '../web/web_services.dart' show webDemoProvider;
import 'app_view.dart';
import 'app_view_builder.dart';
import 'side_tabs.dart';

/// Height of the tab bar and of the conversation's header in logical pixels.
const shellBarHeight = 48.0;

/// The open views as tabs. A view is built when it is shown for the first time and then stays
/// alive until its tab is closed.
class SidePanel extends ConsumerStatefulWidget {
  const SidePanel({
    super.key,
    required this.menu,
    required this.narrow,
    this.covered = false,
    this.buildView = buildAppView,
  });

  /// Controller of the "+" menu (Ctrl+T opens it).
  final MenuController menu;

  /// One column at a time: the bar leads back to the conversation instead of offering
  /// "Expand".
  final bool narrow;

  /// The card of the bubble lies over the view: no keyboard and no screen reader in there.
  final bool covered;

  /// Builds a view's content; tests of the tab rules use light stand-ins.
  final Widget Function(AppView view) buildView;

  @override
  ConsumerState<SidePanel> createState() => _SidePanelState();
}

class _SidePanelState extends ConsumerState<SidePanel> {
  /// Views built so far, see [SidePanel].
  final _built = <AppView>{};

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(sideTabsProvider);
    final active = s.active;
    // A datasheet or PLECS model being checked stays alive without its tab: its values are not
    // saved yet.
    final draft = ref.watch(partImportRunningProvider);
    if (active != null) _built.add(active);
    _built.removeWhere(
      (v) => !s.open.contains(v) && !(draft && v == AppView.datasheet),
    );
    final views = [
      for (final v in AppView.values)
        if (_built.contains(v)) v,
    ];
    return Material(
      key: const Key('side.panel'),
      color: Theme.of(context).colorScheme.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _TabBar(menu: widget.menu, narrow: widget.narrow),
          const Divider(height: 1),
          Expanded(
            child: ExcludeFocus(
              excluding: widget.covered,
              child: ExcludeSemantics(
                excluding: widget.covered,
                child: IndexedStack(
                  sizing: StackFit.expand,
                  index: active == null ? null : views.indexOf(active),
                  children: [
                    for (final v in views)
                      Pane(
                        key: ValueKey(v),
                        child: KeyedSubtree(
                          key: Key('view.${v.name}'),
                          child: widget.buildView(v),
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
}

class _TabBar extends ConsumerWidget {
  const _TabBar({required this.menu, required this.narrow});

  final MenuController menu;
  final bool narrow;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final s = ref.watch(sideTabsProvider);
    final ctl = ref.read(sideTabsProvider.notifier);
    return SizedBox(
      height: shellBarHeight,
      child: Row(
        children: [
          if (narrow && !ref.watch(chatBubbleProvider))
            // The first tab: the conversation.
            Tooltip(
              message: l.shellShowChat,
              child: TextButton.icon(
                key: const Key('side.chat'),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  minimumSize: const Size(48, shellBarHeight),
                  foregroundColor: Theme.of(context).colorScheme.onSurface,
                ),
                icon: const Icon(Icons.chat_bubble_outline, size: 18),
                label: Text(l.shellTabChat),
                onPressed: () => ctl.showChat(true),
              ),
            ),
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: ReorderableListView(
                    key: const Key('side.tabs'),
                    scrollDirection: Axis.horizontal,
                    shrinkWrap: true,
                    buildDefaultDragHandles: false,
                    // One column: tabs as high as the bar, to hit them with a finger.
                    padding: EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: narrow ? 0 : 6,
                    ),
                    onReorderItem: ctl.reorder,
                    children: [
                      for (final (i, v) in s.open.indexed)
                        ReorderableDragStartListener(
                          key: ValueKey(v),
                          index: i,
                          // A finger scrolls the bar.
                          enabled: isDesktopPlatform,
                          child: _Tab(
                            view: v,
                            active: v == s.active,
                            news: s.news.contains(v),
                            last: i == s.open.length - 1,
                            only: s.open.length == 1,
                            closable: !narrow || v == s.active,
                          ),
                        ),
                    ],
                  ),
                ),
                ViewMenuButton(controller: menu),
              ],
            ),
          ),
          if (!narrow)
            IconButton(
              key: const Key('side.expand'),
              tooltip: s.expanded ? l.shellCollapsePanel : l.shellExpandPanel,
              icon: Icon(
                s.expanded ? Icons.close_fullscreen : Icons.open_in_full,
              ),
              iconSize: 20,
              onPressed: ctl.toggleExpanded,
            ),
          const SizedBox(width: 4),
        ],
      ),
    );
  }
}

enum _TabAction { close, closeOthers, closeRight }

class _Tab extends ConsumerStatefulWidget {
  const _Tab({
    required this.view,
    required this.active,
    required this.news,
    required this.last,
    required this.only,
    required this.closable,
  });

  final AppView view;
  final bool active;

  /// Something new came in the background.
  final bool news;

  /// No tab to the right / no other tab.
  final bool last;
  final bool only;

  /// Shows the close button; without it the tab has a menu (long press).
  final bool closable;

  @override
  ConsumerState<_Tab> createState() => _TabState();
}

class _TabState extends ConsumerState<_Tab> {
  @override
  void initState() {
    super.initState();
    _reveal();
  }

  @override
  void didUpdateWidget(_Tab old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) _reveal();
  }

  /// Scrolls the tab bar so that the shown tab is visible.
  void _reveal() {
    if (!widget.active) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // In the middle, so that its neighbours can be seen as well.
      Scrollable.ensureVisible(context, alignment: 0.5);
    });
  }

  Future<void> _menu(Offset at) async {
    final l = context.l10n;
    final ctl = ref.read(sideTabsProvider.notifier);
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final view = widget.view;
    final action = await showMenu<_TabAction>(
      context: context,
      position: RelativeRect.fromRect(
        at & Size.zero,
        Offset.zero & overlay.size,
      ),
      items: [
        PopupMenuItem(
          key: const Key('tab.menu.close'),
          value: _TabAction.close,
          child: Text(l.shellTabClose),
        ),
        PopupMenuItem(
          key: const Key('tab.menu.closeOthers'),
          value: _TabAction.closeOthers,
          enabled: !widget.only,
          child: Text(l.shellTabCloseOthers),
        ),
        PopupMenuItem(
          key: const Key('tab.menu.closeRight'),
          value: _TabAction.closeRight,
          enabled: !widget.last,
          child: Text(l.shellTabCloseRight),
        ),
      ],
    );
    switch (action) {
      case _TabAction.close:
        ctl.close(view);
      case _TabAction.closeOthers:
        ctl.closeOthers(view);
      case _TabAction.closeRight:
        ctl.closeRight(view);
      case null:
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final view = widget.view;
    final ctl = ref.read(sideTabsProvider.notifier);
    final label = appViewLabel(l, view);
    final color = widget.active ? scheme.onSecondaryContainer : null;
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: Semantics(
        container: true,
        button: true,
        selected: widget.active,
        label: widget.news ? l.shellTabNews(label) : null,
        child: Material(
          color: widget.active ? scheme.secondaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          clipBehavior: Clip.antiAlias,
          child: Listener(
            onPointerDown: (e) {
              if (e.buttons == kMiddleMouseButton) ctl.close(view);
            },
            child: InkWell(
              key: Key('tab.${view.name}'),
              // The keyboard focus stays where it is.
              canRequestFocus: false,
              onTap: () => ctl.open(view),
              onSecondaryTapUp: (d) => _menu(d.globalPosition),
              onLongPress: () {
                final box = context.findRenderObject()! as RenderBox;
                _menu(box.localToGlobal(box.size.bottomLeft(Offset.zero)));
              },
              child: Padding(
                padding: EdgeInsets.only(
                  left: 10,
                  right: widget.closable ? 0 : 10,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(appViewIcon(view), size: 18, color: color),
                    const SizedBox(width: 6),
                    Text(
                      label,
                      style: theme.textTheme.labelLarge?.copyWith(color: color),
                    ),
                    if (widget.news)
                      Container(
                        key: Key('tab.${view.name}.news'),
                        width: 8,
                        height: 8,
                        margin: const EdgeInsets.only(left: 6),
                        decoration: BoxDecoration(
                          color: scheme.primary,
                          shape: BoxShape.circle,
                        ),
                      ),
                    if (widget.closable)
                      IconButton(
                        key: Key('tab.${view.name}.close'),
                        tooltip: l.shellTabClose,
                        icon: Icon(Icons.close, color: color),
                        iconSize: 16,
                        visualDensity: isDesktopPlatform
                            ? VisualDensity.compact
                            : null,
                        onPressed: () => ctl.close(view),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "+": the menu with every view of the app.
class ViewMenuButton extends ConsumerWidget {
  const ViewMenuButton({super.key, required this.controller, this.label});

  final MenuController controller;

  /// Text next to the "+"; only the icon if `null`.
  final String? label;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final open = ref.watch(sideTabsProvider.select((s) => s.open));
    void toggle() => controller.isOpen ? controller.close() : controller.open();
    return MenuAnchor(
      controller: controller,
      menuChildren: [
        for (final v in ref.watch(availableViewsProvider))
          MenuItemButton(
            key: Key('view.menu.${v.name}'),
            leadingIcon: Icon(appViewIcon(v)),
            trailingIcon: open.contains(v) ? const Icon(Icons.check) : null,
            onPressed: () => ref.read(sideTabsProvider.notifier).open(v),
            child: Text(appViewLabel(l, v)),
          ),
      ],
      builder: (context, _, _) => switch (label) {
        final text? => TextButton.icon(
          key: const Key('view.menu'),
          onPressed: toggle,
          icon: const Icon(Icons.add),
          label: Text(text),
        ),
        null => IconButton(
          key: const Key('view.menu'),
          tooltip: ref.watch(webDemoProvider)
              ? l.webDemoOpenView
              : l.shellOpenView,
          icon: const Icon(Icons.add),
          onPressed: toggle,
        ),
      },
    );
  }
}

// App shell (v3.3.0, jouleon/jouleon#379): sidebar, conversation and the
// side panel with the views as tabs. On a phone (#384) one of the two fills the screen and the
// sidebar is a drawer; on Android the conversation opens from a bubble over the tabs
// (`chat_bubble.dart`). Concept: docs/roadmap/assistant-first-ui.md in the umbrella repository.
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../features/assistant/assistant_panel.dart' show assistantPanelKey;
import '../features/help/help_page.dart';
import '../features/plot/plot_controller.dart' show plotSourceRecencyProvider;
import '../features/project/circuit_project.dart';
import '../features/project/project_controller.dart';
import '../features/project/project_io.dart';
import '../features/project/project_page.dart';
import '../features/results/results_view.dart';
import '../features/schematic/schematic_page.dart' show confirmDiscardDrawing;
import '../features/schematic/schematic_project.dart';
import '../features/settings/settings_page.dart' show McpStatusIndicator;
import '../features/start/start_panel.dart' show startVisibleProvider;
import '../features/workspace/sync_status_chip.dart';
import '../layout.dart';
import '../platform_android.dart' show displayPath;
import '../rust/api.dart';
import '../web/web_services.dart' show webDemoProvider;
import 'app_actions.dart';
import 'app_view.dart';
import 'app_view_builder.dart';
import 'chat_bubble.dart';
import 'conversation.dart';
import 'conversation_store.dart';
import 'conversation_view.dart';
import 'saved_conversations.dart';
import 'side_panel.dart';
import 'side_tabs.dart';

/// From this window width (logical pixels) on there is room for the open sidebar.
const sidebarWindowWidth = 1200.0;

const _sidebarWidth = 220.0;
const _sidebarCollapsedWidth = 56.0;

/// Smallest widths of the two columns next to each other, and the grip between them.
const _chatMinWidth = 320.0;
const _panelMinWidth = 360.0;
const _gripWidth = 9.0;

/// Results of the calculated [file]; the conversation has started its run ([Conversation]).
Widget buildProjectResults(ProjectFileDto file) =>
    file.project.study.topology == Topology.circuit
    ? CircuitProjectResults(file: file)
    : ResultsView(project: file.project, simulation: file.simulation);

class AssistantShell extends ConsumerStatefulWidget {
  const AssistantShell({super.key, this.sidebarActions = const []});

  /// Icon buttons at the bottom of the sidebar (web demo: language, about).
  final List<Widget> sidebarActions;

  @override
  ConsumerState<AssistantShell> createState() => _AssistantShellState();
}

class _AssistantShellState extends ConsumerState<AssistantShell> {
  /// The node under the shortcuts of the project and of the tabs. It takes the focus when a
  /// focused field disappears with its tab, so that the shortcuts keep working.
  final _focus = FocusNode(debugLabel: 'AssistantShell');
  final _input = FocusNode(debugLabel: 'assistant.input');
  final _panelMenu = MenuController();
  final _chatMenu = MenuController();
  final _scaffold = GlobalKey<ScaffoldState>();

  /// The conversation moves between its column and the card of the bubble.
  final _conversation = GlobalKey();

  /// Panel width at the start of a drag of the divider plus the way dragged.
  double _drag = 0;

  SideTabs get _tabs => ref.read(sideTabsProvider.notifier);

  late final AppActions _appActions;

  @override
  void initState() {
    super.initState();
    // The assistant and commands can operate the app while their cards have a place. Later,
    // because a provider must not change while the widgets are built.
    _appActions = ref.read(appActionsProvider.notifier);
    Future.microtask(() {
      if (mounted) _appActions.setAvailable(true);
    });
    // Created now, so it sees every run the plot page may show later.
    ref.read(plotSourceRecencyProvider);
  }

  @override
  void dispose() {
    final actions = _appActions;
    Future.microtask(() => actions.setAvailable(false));
    _focus.dispose();
    _input.dispose();
    super.dispose();
  }

  void _openHelp(HelpTopic topic) {
    ref.read(helpTopicProvider.notifier).show(topic);
    _tabs.open(AppView.help);
  }

  /// F1: the help of the shown view; in the help tab it stays as it is.
  void _help() {
    final s = ref.read(sideTabsProvider);
    if (s.active == AppView.help) return _tabs.open(AppView.help);
    _openHelp(s.active?.helpTopic ?? HelpTopic.project);
  }

  void _focusInput() {
    _tabs.showChat(true);
    // Later: a hidden input line cannot take the focus.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _input.context != null) _input.requestFocus();
    });
  }

  void _keepFocus() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
    final primary = FocusManager.instance.primaryFocus;
    if (primary == null || primary is FocusScopeNode) _focus.requestFocus();
  });

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(sideTabsProvider);
    // Followed here because the conversation itself may be hidden.
    ref.listen(conversationProvider, (_, _) {});
    ref.listen(navigationRequestProvider, (_, r) {
      if (r != null) _tabs.open(r.view);
    });
    ref.listen(sideTabsProvider.select((s) => s.active), (_, _) {
      _keepFocus();
    });

    final phone =
        isPhone(context) || MediaQuery.sizeOf(context).width < compactWidth;
    final body = LayoutBuilder(
      builder: (context, c) => _columns(context, s, c.biggest, phone: phone),
    );
    return ViewHost(
      open: _tabs.open,
      openHelp: _openHelp,
      child: CallbackShortcuts(
        bindings: {
          helpKey: _help,
          assistantPanelKey: _focusInput,
          // A browser keeps these for its own tabs.
          if (!ref.watch(webDemoProvider)) ...{
            const SingleActivator(LogicalKeyboardKey.keyW, control: true): () {
              if (ref.read(sideTabsProvider).active case final v?) {
                _tabs.close(v);
              }
            },
            const SingleActivator(LogicalKeyboardKey.keyT, control: true): () =>
                (_panelVisible ? _panelMenu : _chatMenu).open(),
            const SingleActivator(LogicalKeyboardKey.tab, control: true): () =>
                _tabs.cycle(1),
            const SingleActivator(
              LogicalKeyboardKey.tab,
              control: true,
              shift: true,
            ): () =>
                _tabs.cycle(-1),
          },
        },
        child: ProjectWorkspace(
          focusNode: _focus,
          resultsBuilder: buildProjectResults,
          editKeys:
              s.active == null ||
              s.active == AppView.project ||
              s.active == AppView.results,
          child: Scaffold(
            key: _scaffold,
            drawer: phone
                ? Drawer(
                    key: const Key('shell.drawer'),
                    child: SafeArea(
                      child: _Sidebar(
                        collapsed: false,
                        onToggle: _closeDrawer,
                        onDone: _closeDrawer,
                        actions: widget.sidebarActions,
                      ),
                    ),
                  )
                : null,
            body: SafeArea(child: body),
          ),
        ),
      ),
    );
  }

  bool _panelVisible = false;

  void _closeDrawer() => _scaffold.currentState?.closeDrawer();

  /// The system's "back" (Android) while the tabs cover the conversation: what lies on top
  /// closes first, then the conversation comes back. With [overTabs] (the bubble) the tabs are
  /// the ground instead: the card closes, and from the tabs "back" leaves the app.
  Future<void> _back({required bool overTabs}) async {
    if (_scaffold.currentState?.isDrawerOpen ?? false) return _closeDrawer();
    if (_panelMenu.isOpen) return _panelMenu.close();
    if (!overTabs) return _tabs.showChat(true);
    if (ref.read(sideTabsProvider).chatInFront) return _tabs.showChat(false);
    final confirm = ref.read(projectActionsProvider).confirmDiscard;
    if (!(await confirm?.call() ?? true) || !mounted) return;
    if (ref.read(unsavedDrawingProvider) &&
        !await confirmDiscardDrawing(context)) {
      return;
    }
    await SystemNavigator.pop();
  }

  Widget _columns(
    BuildContext context,
    SideTabsState s,
    Size size, {
    required bool phone,
  }) {
    final width = size.width;
    // A phone in landscape is wide enough for two columns, but too low for them.
    final narrow = phone || width < expandedWidth;
    final hasTabs = s.open.isNotEmpty;
    final expanded = s.expanded && hasTabs && !narrow;
    final collapsed = s.sidebarCollapsed || width < sidebarWindowWidth;
    final sidebar = expanded || phone
        ? 0.0
        : collapsed
        ? _sidebarCollapsedWidth
        : _sidebarWidth;
    final room = width - sidebar;
    final bubble = ref.watch(chatBubbleProvider);
    // The bubble opens a card over the tabs. Without a project the start page is the ground.
    final overTabs =
        bubble && narrow && hasTabs && !ref.watch(startVisibleProvider);
    final card = overTabs && s.chatInFront;
    final showPanel = hasTabs && (overTabs || !(narrow && s.chatInFront));
    final showChat = !expanded && !(narrow && showPanel);
    _panelVisible = showPanel && !(card && !bubbleCardShowsTabBar(size.height));

    final double panel;
    if (!showPanel) {
      panel = 0;
    } else if (!showChat) {
      panel = room;
    } else {
      final wanted = s.width ?? math.max(room * 0.55, s.active?.minWidth ?? 0);
      panel = wanted.clamp(_panelMinWidth, room - _chatMinWidth - _gripWidth);
    }
    final both = showPanel && showChat;
    final chat = !showChat ? 0.0 : room - panel - (both ? _gripWidth : 0);

    final conversation = ConversationView(
      key: _conversation,
      inputFocus: _input,
      menu: _chatMenu,
      panelVisible: _panelVisible,
      onMenu: phone ? () => _scaffold.currentState?.openDrawer() : null,
    );
    final columns = Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Visibility(
          key: const ValueKey('slot.sidebar'),
          visible: sidebar > 0,
          child: SizedBox(
            width: sidebar,
            child: _Sidebar(
              collapsed: collapsed,
              onToggle: width < sidebarWindowWidth ? null : _tabs.toggleSidebar,
              actions: widget.sidebarActions,
            ),
          ),
        ),
        // Both columns keep their state while they are hidden.
        Visibility(
          key: const ValueKey('slot.chat'),
          visible: showChat,
          maintainState: true,
          child: SizedBox(width: chat, child: overTabs ? null : conversation),
        ),
        Visibility(
          key: const ValueKey('slot.grip'),
          visible: both,
          child: _Grip(
            onStart: () => _drag = panel,
            onMove: (dx) {
              _drag -= dx;
              _tabs.setWidth(
                _drag.clamp(_panelMinWidth, room - _chatMinWidth - _gripWidth),
              );
            },
            onEnd: () =>
                _tabs.setWidth(ref.read(sideTabsProvider).width, store: true),
            onReset: () => _tabs.setWidth(null, store: true),
          ),
        ),
        Visibility(
          key: const ValueKey('slot.panel'),
          visible: showPanel,
          maintainState: true,
          child: SizedBox(
            width: panel,
            child: Stack(
              fit: StackFit.expand,
              children: [
                SidePanel(menu: _panelMenu, narrow: narrow, covered: card),
                if (bubble && !showChat && !card)
                  Positioned.fill(
                    // The tab bar stays free.
                    top: shellBarHeight + 1,
                    child: ChatBubble(onPressed: () => _tabs.showChat(true)),
                  ),
                if (overTabs)
                  Visibility(
                    key: const ValueKey('slot.card'),
                    visible: card,
                    maintainState: true,
                    child: BubbleCard(height: size.height, chat: conversation),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
    return PopScope(
      canPop: showChat,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _back(overTabs: overTabs);
      },
      child: columns,
    );
  }
}

/// The divider between conversation and side panel: drag to resize, double click for the
/// automatic width.
class _Grip extends StatelessWidget {
  const _Grip({
    required this.onStart,
    required this.onMove,
    required this.onEnd,
    required this.onReset,
  });

  final VoidCallback onStart;
  final void Function(double dx) onMove;
  final VoidCallback onEnd;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.resizeColumn,
    child: GestureDetector(
      key: const Key('side.grip'),
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: (_) => onStart(),
      onHorizontalDragUpdate: (d) => onMove(d.delta.dx),
      onHorizontalDragEnd: (_) => onEnd(),
      onDoubleTap: onReset,
      child: const SizedBox(
        width: _gripWidth,
        child: VerticalDivider(width: _gripWidth),
      ),
    ),
  );
}

/// New project, open, recent projects, saved conversations; at the bottom sync state, MCP state, help and settings.
class _Sidebar extends ConsumerWidget {
  const _Sidebar({
    required this.collapsed,
    required this.onToggle,
    required this.actions,
    this.onDone,
  });

  final bool collapsed;

  /// [AssistantShell.sidebarActions].
  final List<Widget> actions;

  /// Shows or hides the texts; `null` if the window has no room for them.
  final VoidCallback? onToggle;

  /// Called before an entry acts: the drawer of a phone closes.
  final VoidCallback? onDone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final ws = ProjectWorkspace.of(context);
    final host = ViewHost.maybeOf(context)!;
    final recent = ref.watch(recentFilesProvider).value ?? const [];
    final current = ref.watch(projectProvider.select((s) => s.path));
    final chats = ref.watch(savedConversationsProvider);
    // Which one is shown.
    ref.watch(conversationProvider);
    final shown = ref.read(conversationProvider.notifier).id;
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 4),
      child: Text(text, style: theme.textTheme.labelMedium),
    );

    VoidCallback done(VoidCallback action) => () {
      onDone?.call();
      action();
    };

    Widget item(
      String key,
      IconData icon,
      String text,
      VoidCallback onPressed,
    ) => collapsed
        ? IconButton(
            key: Key('sidebar.$key'),
            tooltip: text,
            icon: Icon(icon),
            onPressed: done(onPressed),
          )
        : TextButton.icon(
            key: Key('sidebar.$key'),
            style: TextButton.styleFrom(
              alignment: Alignment.centerLeft,
              foregroundColor: theme.colorScheme.onSurface,
            ),
            icon: Icon(icon, size: 20),
            label: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
            onPressed: done(onPressed),
          );

    final toggle = IconButton(
      key: const Key('sidebar.toggle'),
      tooltip: collapsed ? l.shellSidebarShow : l.shellSidebarHide,
      icon: const Icon(Icons.menu),
      onPressed: onToggle,
    );
    return Material(
      key: const Key('sidebar'),
      color: theme.colorScheme.surfaceContainerLow,
      child: Column(
        crossAxisAlignment: collapsed
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: shellBarHeight,
            child: collapsed
                ? (onToggle == null ? null : toggle)
                : Row(
                    children: [
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Jouleon',
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                      toggle,
                    ],
                  ),
          ),
          item('new', Icons.add, l.projectMenuNew, ws.newProject),
          item('open', Icons.folder_open_outlined, l.projectMenuOpen, ws.open),
          // The header of a phone has no room for it.
          if (onDone != null)
            item(
              'newChat',
              Icons.add_comment_outlined,
              l.shellChatNew,
              ref.read(conversationProvider.notifier).startNew,
            ),
          if (collapsed)
            const Spacer()
          else ...[
            Expanded(
              child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  if (recent.isNotEmpty) heading(l.projectMenuRecent),
                  for (final (i, path) in recent.indexed)
                    Tooltip(
                      message: displayPath(path),
                      child: ListTile(
                        key: Key('sidebar.recent.$i'),
                        dense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                        ),
                        selected: path == current,
                        title: Text(
                          _name(path),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: path == current
                            ? null
                            : done(() => ws.open(path)),
                      ),
                    ),
                  if (chats.isNotEmpty) heading(l.shellChats),
                  for (final (i, c) in chats.indexed)
                    SavedConversationTile(
                      key: Key('sidebar.chat.$i'),
                      conversation: c,
                      selected: c.id == shown,
                      onTap: done(() => openConversation(ref, c)),
                    ),
                ],
              ),
            ),
          ],
          // Sync state and MCP state take no room while they have nothing to say.
          Pane(
            child: Wrap(
              alignment: collapsed ? WrapAlignment.center : WrapAlignment.start,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: const [SyncStatusChip(), McpStatusIndicator()],
            ),
          ),
          item('help', Icons.help_outline, l.shellViewHelp, () {
            final active = ref.read(sideTabsProvider).active;
            if (active == AppView.help) return;
            host.openHelp(active?.helpTopic ?? HelpTopic.project);
          }),
          if (ref.watch(availableViewsProvider).contains(AppView.settings))
            item(
              'settings',
              Icons.settings_outlined,
              l.navSettings,
              () => host.open(AppView.settings),
            ),
          Wrap(
            alignment: collapsed ? WrapAlignment.center : WrapAlignment.start,
            children: actions,
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  /// File name of a project without its extension.
  static String _name(String path) {
    final file = displayPath(path).split(RegExp(r'[/\\]')).last;
    const ext = '.$projectExtension';
    return file.endsWith(ext)
        ? file.substring(0, file.length - ext.length)
        : file;
  }
}

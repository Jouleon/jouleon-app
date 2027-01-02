// State of the side panel (v3.3.0, jouleon/jouleon#378): which views are open as tabs, which one
// is shown, which ones have something new, and the panel's width. Remembered per project on
// this device in `side_tabs.json` in Jouleon's config folder.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/assistant/assistant_controller.dart';
import '../features/assistant/assistant_panel.dart' show proposalOf;
import '../features/project/project_controller.dart';
import '../features/project/project_io.dart' show jouleonConfigFile;
import '../features/schematic/schematic_project.dart'
    show schematicProjectLinkProvider;
import '../features/schematic/schematic_controller.dart' show schematicProvider;
import '../features/start/start_panel.dart' show startVisibleProvider;
import '../rust/schematic.dart' show SchematicSymbolKind;
import '../web/web_services.dart' show webDemoProvider;
import 'app_view.dart';
import 'side_panel.dart' show SidePanel;

/// Whether the conversation opens from a bubble over the tabs (`chat_bubble.dart`) where it has
/// no column of its own: in the Android app.
final chatBubbleProvider = Provider<bool>(
  (ref) =>
      defaultTargetPlatform == TargetPlatform.android &&
      !ref.watch(webDemoProvider),
);

/// What the bubble opens; it always starts with the conversation.
enum BubblePage { chat, help, encyclopedia }

/// Resting place of the bubble: at which side, and how far down (0 top, 1 bottom).
typedef BubblePlace = ({bool left, double y});

const _defaultBubble = (left: false, y: 0.75);

/// The tabs of the side panel.
@immutable
class SideTabsState {
  const SideTabsState({
    this.open = const [],
    this.active,
    this.news = const {},
    this.closed = const {},
    this.expanded = false,
    this.chatInFront = true,
    this.width,
    this.sidebarCollapsed = false,
    this.circuitTabs = true,
    this.bubble = _defaultBubble,
    this.bubblePage = BubblePage.chat,
  });

  /// Open views in tab order.
  final List<AppView> open;

  /// The shown view; `null` only while no tab is open.
  final AppView? active;

  /// Open views that got something new in the background (a dot on the tab).
  final Set<AppView> news;

  /// Views the user closed; they do not pop up by themselves any more.
  final Set<AppView> closed;

  /// Whether the panel takes the whole window.
  final bool expanded;

  /// Narrow window, one column at a time: the conversation is shown, not the panel.
  final bool chatInFront;

  /// Panel width in logical pixels chosen with the divider; `null`: automatic.
  final double? width;

  /// Whether the user reduced the sidebar to its icons.
  final bool sidebarCollapsed;

  /// Whether every opened project gets the tabs of its schematic and of the plot
  /// (setting "Open schematic and plot with every project").
  final bool circuitTabs;

  final BubblePlace bubble;

  /// Page of the bubble's card, which is open while [chatInFront].
  final BubblePage bubblePage;

  SideTabsState copyWith({
    List<AppView>? open,
    AppView? Function()? active,
    Set<AppView>? news,
    Set<AppView>? closed,
    bool? expanded,
    bool? chatInFront,
    double? Function()? width,
    bool? sidebarCollapsed,
    bool? circuitTabs,
    BubblePlace? bubble,
    BubblePage? bubblePage,
  }) => SideTabsState(
    open: open ?? this.open,
    active: active != null ? active() : this.active,
    news: news ?? this.news,
    closed: closed ?? this.closed,
    expanded: expanded ?? this.expanded,
    chatInFront: chatInFront ?? this.chatInFront,
    width: width != null ? width() : this.width,
    sidebarCollapsed: sidebarCollapsed ?? this.sidebarCollapsed,
    circuitTabs: circuitTabs ?? this.circuitTabs,
    bubble: bubble ?? this.bubble,
    bubblePage: bubblePage ?? this.bubblePage,
  );
}

/// Tabs of one project as they are stored.
typedef StoredTabs = ({
  List<AppView> open,
  AppView? active,
  Set<AppView> closed,
});

/// Content of `side_tabs.json`.
@immutable
class SideTabsMemory {
  const SideTabsMemory({
    this.projects = const {},
    this.width,
    this.sidebarCollapsed = false,
    this.circuitTabs = true,
    this.bubble = _defaultBubble,
  });

  /// Tabs by project file, the most recently used one last.
  final Map<String, StoredTabs> projects;
  final double? width;
  final bool sidebarCollapsed;
  final bool circuitTabs;
  final BubblePlace bubble;

  /// Projects kept in the file.
  static const maxProjects = 50;

  Map<String, Object?> toJson() => {
    'width': ?width,
    'sidebarCollapsed': sidebarCollapsed,
    'circuitTabs': circuitTabs,
    'bubble': {'left': bubble.left, 'y': bubble.y},
    'projects': {
      for (final MapEntry(key: path, value: t) in projects.entries)
        path: {
          'open': [for (final v in t.open) v.name],
          'active': ?t.active?.name,
          'closed': [for (final v in t.closed) v.name],
        },
    },
  };

  /// Reads the stored form; unknown views and broken parts are skipped.
  static SideTabsMemory fromJson(Object? json) {
    if (json is! Map) return const SideTabsMemory();
    List<AppView> views(Object? names) => names is! List
        ? const []
        : {for (final n in names) ?AppView.fromName(n)}.toList();
    final projects = json['projects'];
    final width = json['width'];
    final bubble = json['bubble'];
    final y = bubble is Map ? bubble['y'] : null;
    return SideTabsMemory(
      width: width is num && width.isFinite ? width.toDouble() : null,
      sidebarCollapsed: json['sidebarCollapsed'] == true,
      circuitTabs: json['circuitTabs'] != false,
      bubble: y is num && y.isFinite
          ? (left: bubble['left'] == true, y: y.toDouble().clamp(0, 1))
          : _defaultBubble,
      projects: {
        if (projects is Map)
          for (final MapEntry(key: path, value: t) in projects.entries)
            if (path is String && t is Map)
              path: (
                open: views(t['open']),
                active: AppView.fromName(t['active']),
                closed: views(t['closed']).toSet(),
              ),
      },
    );
  }
}

/// Persistent [SideTabsMemory]; replaced by a fake in widget tests.
abstract interface class SideTabsStore {
  Future<SideTabsMemory> load();

  Future<void> save(SideTabsMemory memory);
}

/// Stores the tabs as JSON in [jouleonConfigFile] `side_tabs.json`. Does nothing under
/// `flutter test`, so tests never read or change the developer's own settings.
class JsonSideTabsStore implements SideTabsStore {
  const JsonSideTabsStore();

  File? _file() => Platform.environment.containsKey('FLUTTER_TEST')
      ? null
      : jouleonConfigFile('side_tabs.json');

  @override
  Future<SideTabsMemory> load() async {
    try {
      final f = _file();
      if (f == null || !await f.exists()) return const SideTabsMemory();
      return SideTabsMemory.fromJson(jsonDecode(await f.readAsString()));
    } catch (_) {
      return const SideTabsMemory(); // A broken file only loses the convenience.
    }
  }

  /// The write in progress: a drag or several clicks in a row must not write at once.
  static Future<void> _last = Future.value();

  @override
  Future<void> save(SideTabsMemory memory) => _last = _last.then((_) async {
    try {
      final f = _file();
      if (f == null) return;
      await f.parent.create(recursive: true);
      await f.writeAsString(jsonEncode(memory.toJson()), flush: true);
    } catch (_) {
      // Never fail a click because the settings could not be written.
    }
  });
}

final sideTabsStoreProvider = Provider<SideTabsStore>(
  (ref) => const JsonSideTabsStore(),
);

/// The stored tabs read at app start (`main()` loads them before the first frame).
final initialSideTabsProvider = Provider<SideTabsMemory>(
  (ref) => const SideTabsMemory(),
);

/// Whether the user is typing in a tab right now, so that a view popping up must not take its
/// place; tests may override it.
final editingInPanelProvider = Provider<bool Function()>(
  (ref) => () {
    final c = FocusManager.instance.primaryFocus?.context;
    return c != null &&
        (c.widget is EditableText ||
            c.findAncestorWidgetOfExactType<EditableText>() != null) &&
        c.findAncestorWidgetOfExactType<SidePanel>() != null;
  },
);

final sideTabsProvider = NotifierProvider<SideTabs, SideTabsState>(
  SideTabs.new,
);

class SideTabs extends Notifier<SideTabsState> {
  late SideTabsMemory _memory;

  /// The project the app started with did not get the tabs of schematic and plot yet: they come
  /// with the first tab of its inputs or results, not with the start page.
  var _circuitTabsDue = true;

  /// File of the open project, `null` while it was never saved.
  String? get _path => ref.read(projectProvider).path;

  @override
  SideTabsState build() {
    _memory = ref.read(initialSideTabsProvider);
    // Another project brings its own tabs; "Save as" keeps the tabs under the new file.
    ref.listen(projectProvider.select((s) => (s.generation, s.path)), (a, b) {
      if (a == null || a.$1 == b.$1) {
        _store();
      } else if (a.$2 != b.$2 || b.$2 == null) {
        _projectOpened(b.$2);
      }
    });
    // A calculation: its results. While the user types, the result card in the conversation
    // and the dot on the tab say that they are there.
    ref.listen(projectProvider.select((s) => s.calculation), (_, n) {
      if (n > 0) {
        popUp(AppView.results, background: ref.read(editingInPanelProvider)());
      }
    });
    // The assistant proposes a changed project: the inputs it is about.
    ref.listen(
      assistantProvider.select(
        (s) => s.turns.isEmpty
            ? 0
            : s.turns.last.tools.where((t) => proposalOf(t) != null).length,
      ),
      (a, b) {
        if (b > (a ?? 0)) popUp(AppView.project, background: true);
      },
    );
    // An artificial network in the drawing: it is there for the EMC view.
    ref.listen(
      schematicProvider.select(
        (s) => s.doc.symbols.any((x) => x.kind == SchematicSymbolKind.lisn),
      ),
      (_, network) {
        if (network) popUp(AppView.emc, background: true);
      },
    );
    final s = ref.read(projectProvider);
    final stored = s.path == null ? null : _memory.projects[s.path];
    // A project at hand (not on the start page).
    final open = [
      if (stored != null)
        ...stored.open
      else if (!ref.read(startVisibleProvider)) ...[
        AppView.project,
        if (s.calculated != null) AppView.results,
      ],
    ];
    return SideTabsState(
      open: open,
      active: open.contains(stored?.active) ? stored!.active : open.lastOrNull,
      closed: stored?.closed ?? const {},
      width: _memory.width,
      sidebarCollapsed: _memory.sidebarCollapsed,
      circuitTabs: _memory.circuitTabs,
      bubble: _memory.bubble,
    );
  }

  /// Another project was opened or created: the tabs it had last time, or, the first time,
  /// its inputs and (own circuit) its schematic. Schematic and plot are there in any case
  /// ([SideTabsState.circuitTabs]), unless the user closed them, or every tab, of this project.
  void _projectOpened(String? path) {
    // Read before [_restore], which stores the tabs that stay from the last project.
    final stored = path == null ? null : _memory.projects[path];
    final known = stored != null;
    _circuitTabsDue = false;
    _restore(path);
    if (!known) popUp(AppView.project);
    if (!known || !_global.containsAll(stored.open)) _addCircuitTabs();
    // Later, because "new project from the editor's drawing" links the editor right after.
    Future.microtask(() {
      if (!ref.mounted) return;
      if (ref.read(schematicProjectLinkProvider).followProject() && !known) {
        popUp(AppView.schematic);
      }
    });
  }

  /// Adds the tabs of the schematic and the plot behind the shown one.
  void _addCircuitTabs() {
    if (!state.circuitTabs) return;
    final more = [
      for (final v in const [AppView.schematic, AppView.plot])
        if (_available(v) &&
            !state.open.contains(v) &&
            !state.closed.contains(v))
          v,
    ];
    if (more.isEmpty) return;
    _set(
      state.copyWith(
        open: [...state.open, ...more],
        active: () => state.active ?? more.first,
      ),
    );
  }

  /// See [_circuitTabsDue]; [view] was just opened.
  void _addDueCircuitTabs(AppView view) {
    if (!_circuitTabsDue ||
        (view != AppView.project && view != AppView.results)) {
      return;
    }
    _circuitTabsDue = false;
    _addCircuitTabs();
  }

  /// Setting "Open schematic and plot with every project": applies to the open project at once, but closes nothing.
  void setCircuitTabs(bool on) {
    _set(state.copyWith(circuitTabs: on));
    if (state.open.contains(AppView.project)) _addCircuitTabs();
  }

  /// Tabs that stay open when another project is opened: they are not about the project.
  static const _global = {AppView.help, AppView.settings, AppView.datasheet};

  void _restore(String? path) {
    final t = path == null ? null : _memory.projects[path];
    final kept = state.open.where(_global.contains);
    final open = {...?t?.open, ...kept}.toList();
    final active = t?.active;
    state = state.copyWith(
      open: open,
      active: () => open.contains(active) ? active : open.firstOrNull,
      news: const {},
      closed: t?.closed ?? const {},
      expanded: false,
    );
    // Also without a change: this project is the most recently used one now.
    _store();
  }

  void _set(SideTabsState s) {
    state = s;
    _store();
  }

  void _store() {
    final path = _path;
    final projects = {..._memory.projects};
    if (path != null) {
      projects.remove(path);
      projects[path] = (
        open: state.open,
        active: state.active,
        closed: state.closed,
      );
      while (projects.length > SideTabsMemory.maxProjects) {
        projects.remove(projects.keys.first);
      }
    }
    _memory = SideTabsMemory(
      projects: projects,
      width: state.width,
      sidebarCollapsed: state.sidebarCollapsed,
      circuitTabs: state.circuitTabs,
      bubble: state.bubble,
    );
    ref.read(sideTabsStoreProvider).save(_memory);
  }

  bool _available(AppView view) =>
      ref.read(availableViewsProvider).contains(view);

  /// The user asked for [view]: its tab comes to the front, and it may pop up by itself again.
  /// Nothing happens if this app does not have the view ([availableViewsProvider]).
  void open(AppView view) {
    if (!_available(view)) return;
    _set(
      state.copyWith(
        open: state.open.contains(view) ? null : [...state.open, view],
        active: () => view,
        news: {...state.news}..remove(view),
        closed: {...state.closed}..remove(view),
        chatInFront: false,
        bubblePage: BubblePage.chat,
      ),
    );
    _addDueCircuitTabs(view);
  }

  /// The app has something to show in [view]. Nothing happens if the user closed that tab.
  /// With [background] (the user is editing in another tab) the shown tab stays, and the view
  /// is marked with a dot.
  void popUp(AppView view, {bool background = false}) {
    if (state.closed.contains(view) || !_available(view)) return;
    final open = state.open.contains(view) ? null : [...state.open, view];
    if (view == state.active) return;
    final behind = background && state.active != null;
    _set(
      state.copyWith(
        open: open,
        active: behind ? null : () => view,
        news: behind ? {...state.news, view} : ({...state.news}..remove(view)),
      ),
    );
    _addDueCircuitTabs(view);
  }

  /// Closes the tab of [view] by hand; its right neighbour (or the last tab) is shown next.
  void close(AppView view) => _close({view});

  /// Closes every tab but [view].
  void closeOthers(AppView view) =>
      _close({...state.open}..remove(view), show: view);

  /// Closes the tabs to the right of [view].
  void closeRight(AppView view) {
    final i = state.open.indexOf(view);
    if (i < 0) return;
    _close(state.open.skip(i + 1).toSet(), show: view);
  }

  void _close(Set<AppView> views, {AppView? show}) {
    final gone = views.where(state.open.contains).toSet();
    if (gone.isEmpty) return;
    final open = [
      for (final v in state.open)
        if (!gone.contains(v)) v,
    ];
    var active = state.active;
    if (gone.contains(active)) {
      final i = state.open.indexOf(active!);
      final right = state.open.skip(i).where(open.contains).firstOrNull;
      active = show ?? right ?? open.lastOrNull;
    }
    _set(
      state.copyWith(
        open: open,
        active: () => active,
        news: ({...state.news}..removeAll(gone))..remove(active),
        closed: {...state.closed, ...gone},
        expanded: open.isEmpty ? false : null,
        bubblePage: open.isEmpty ? BubblePage.chat : null,
      ),
    );
  }

  /// Shows the next tab ([step] 1) or the previous one (-1), round the ends.
  void cycle(int step) {
    final open = state.open;
    if (open.isEmpty) return;
    final i = open.indexOf(state.active ?? open.first);
    this.open(open[(i + step) % open.length]);
  }

  /// Moves the tab at [from] to [to] (index after the tab was taken out).
  void reorder(int from, int to) {
    final open = [...state.open];
    final v = open.removeAt(from);
    open.insert(to.clamp(0, open.length), v);
    _set(state.copyWith(open: open));
  }

  /// Gives the panel the whole window, or takes it back.
  void toggleExpanded() => state = state.copyWith(
    expanded: !state.expanded && state.open.isNotEmpty,
  );

  /// Narrow window: shows the conversation or the panel.
  void showChat(bool chat) => state = state.copyWith(
    chatInFront: chat,
    expanded: false,
    // The bubble always starts with the conversation, and whoever asks for it must not get the
    // help.
    bubblePage: BubblePage.chat,
  );

  /// Chooses the page of the bubble's card.
  void showBubblePage(BubblePage page) =>
      state = state.copyWith(bubblePage: page);

  /// The bubble was dragged to [place].
  void setBubble(BubblePlace place) => _set(state.copyWith(bubble: place));

  /// Panel width while the divider is dragged; [store] at the end of the drag.
  void setWidth(double? width, {bool store = false}) {
    state = state.copyWith(width: () => width);
    if (store) _store();
  }

  void toggleSidebar() =>
      _set(state.copyWith(sidebarCollapsed: !state.sidebarCollapsed));
}

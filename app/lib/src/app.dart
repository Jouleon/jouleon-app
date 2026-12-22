import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import 'developer_pages.dart';
import 'error_log.dart';
import 'features/assistant/assistant_controller.dart';
import 'features/assistant/assistant_panel.dart';

import 'features/buck/buck_page.dart';
import 'features/field2d/field_page.dart';
import 'features/help/help_page.dart';
import 'features/magnetics/magnetics_page.dart';
import 'features/measurement/measurement_page.dart';
import 'features/mission/mission_page.dart';
import 'features/optimizer/optimizer_page.dart';
import 'features/plot/plot_controller.dart' show plotSourceRecencyProvider;
import 'features/plot/plot_page.dart';
import 'features/project/circuit_project.dart';
import 'features/project/project_page.dart';
import 'features/results/results_view.dart';
import 'features/schematic/schematic_page.dart';
import 'features/schematic/schematic_project.dart';
import 'features/settings/language_settings.dart';
import 'features/settings/layout_settings.dart';
import 'features/settings/settings_page.dart';
import 'features/settings/tab_settings.dart';
import 'features/workspace/sync_status_chip.dart';
import 'layout.dart';
import 'rust/api.dart';
import 'shell/app_view.dart';
import 'shell/assistant_shell.dart';
import 'shell/side_tabs.dart';

/// Root widget. Expects `RustLib.init()` to have run and a `ProviderScope` above it.
///
/// The interface language is [languageProvider]: a chosen language is forced, "System" follows
/// the operating system (German or English, English for anything else, see
/// [resolveAppLocale]). A change takes effect in the next frame, without a restart.
class JouleonApp extends ConsumerWidget {
  /// [home] replaces the app shell: the web demo's shell (`main_web.dart`) and tests of the app
  /// frame without the Rust library.
  const JouleonApp({super.key, this.home, this.fontFamilyFallback});

  final Widget? home;

  /// Font families tried for glyphs the default font lacks (e.g. arrows); the web demo passes
  /// its bundled Noto fonts so the browser never downloads a fallback font.
  final List<String>? fontFamilyFallback;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final errors = ErrorReporter.instance;
    final language = ref.watch(languageProvider);
    return MaterialApp(
      title: 'Jouleon',
      locale: language.locale,
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: appSupportedLocales,
      localeListResolutionCallback: (locales, _) => resolveAppLocale(locales),
      builder: (context, child) => ActiveLanguage(child: child!),
      scaffoldMessengerKey: errors.messengerKey,
      navigatorKey: errors.navigatorKey,
      theme: jouleonTheme(Brightness.light, fontFamilyFallback),
      darkTheme: jouleonTheme(Brightness.dark, fontFamilyFallback),
      home: home ?? const AppShell(),
    );
  }
}

/// Publishes the language of the surrounding [Localizations] as [activeLanguageCode] (read by
/// number formatting and error texts, which have no BuildContext) and, when it changes,
/// rebuilds the whole widget tree once: widgets that call `formatSi` or `localizedError` do not
/// depend on [Localizations] and would otherwise keep their old text until something else
/// rebuilds them. The state of the screens (selected tab, Riverpod, scroll) is kept.
class ActiveLanguage extends StatefulWidget {
  const ActiveLanguage({super.key, required this.child});

  final Widget child;

  @override
  State<ActiveLanguage> createState() => _ActiveLanguageState();
}

class _ActiveLanguageState extends State<ActiveLanguage> {
  String? _code;

  void _rebuildAll() {
    if (!mounted) return;
    void mark(Element e) {
      e.markNeedsBuild();
      e.visitChildren(mark);
    }

    (context as Element).visitChildren(mark);
  }

  @override
  Widget build(BuildContext context) {
    final code = Localizations.localeOf(context).languageCode;
    setActiveLanguageCode(code);
    if (_code != null && _code != code) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _rebuildAll());
    }
    _code = code;
    return widget.child;
  }
}

/// Results pane of the project screen: loss balance (in the file's simulation mode) and
/// sweep plots of the last calculated [file].
Widget buildProjectResults(ProjectFileDto file) =>
    file.project.study.topology == Topology.circuit
    ? CircuitProjectResults(file: file)
    : ResultsView(project: file.project, simulation: file.simulation);

/// The window in the chosen layout ([layoutProvider]): [AssistantShell] with side tabs, or the
/// classic [HomeShell]. Phones always get the classic one. Everything that is open or
/// calculated is in Riverpod and survives the switch, which leaves the user on the settings.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  /// The layout was switched in this session, so the settings are in front.
  bool _switched = false;

  @override
  Widget build(BuildContext context) {
    final layout = ref.watch(layoutProvider);
    ref.listen(layoutProvider, (_, next) {
      _switched = true;
      if (next == AppLayout.assistant) {
        ref.read(sideTabsProvider.notifier).open(AppView.settings);
      }
    });
    return layout == AppLayout.assistant && !isPhone(context)
        ? const AssistantShell()
        : HomeShell(startOnSettings: _switched);
  }
}

/// App shell of the classic layout. Desktop (window at least [expandedWidth] wide): navigation rail on the left, one
/// screen per destination, the assistant side panel on the right (Ctrl+Shift+A or the rail
/// button). Medium width ([compactWidth] to [expandedWidth], e.g. a phone in landscape): the
/// rail scrolls and the assistant replaces the screen; below [_HomeShellState._lowHeight] the destinations sit in a bar along the bottom edge. Phone (narrower than [compactWidth]):
/// bottom navigation bar with Project, Field 2D, Schematic, Plot, Assistant and More; the
/// assistant is a full-screen destination, and More opens a sheet with the magnetics designer,
/// the load profile (mode 4), the optimizer, the Buck calculator, the measurement chain and the
/// settings.
///
/// Only the pages switched on in the settings ([visibleTabsProvider]) are offered; the settings
/// page is always there. The assistant is offered only when an AI backend is configured
/// (assistant mode not "off"). A hidden page that another page opens (e.g. the editor's
/// "Go to project") is offered while it is shown.
class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key, this.startOnSettings = false});

  /// Shows the settings first instead of the first visible page.
  final bool startOnSettings;

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  /// The shown page (rail index); `null` until the user picks one: the first visible page.
  late int? _index = widget.startOnSettings ? settingsIndex : null;

  /// Index of the settings destination.
  static const settingsIndex = 9;

  /// Below this window height (logical pixels) the destinations sit in a bar along the bottom
  /// edge: a rail needs about 64 px per destination.
  static const _lowHeight = 480.0;

  /// Rail indices in the order they claim the (at most [_compactBarPages]) page slots of the
  /// bottom bar on phones; the other visible pages and the settings go into the "More" sheet.
  static const _compactPreferred = [0, 1, 2, 6, 3, 4, 5, 7, 8];

  /// Page slots of the bottom bar on phones, before the assistant and "More".
  static const _compactBarPages = 4;

  /// Phone bar slot of the assistant (not a rail index).
  static const _assistantSlot = -1;

  /// Phone bar slot of "More" (not a rail index).
  static const _moreSlot = -2;

  /// Focus of the shell, so F1 works on screens without a focused field.
  final _focus = FocusNode(debugLabel: 'HomeShell');

  /// Focus of the project workspace (under its shortcuts), requested when the project page
  /// is shown again: the workspace stays alive in the [IndexedStack], so its `autofocus`
  /// does not act a second time.
  final _projectFocus = FocusNode(debugLabel: 'ProjectWorkspace');

  @override
  void initState() {
    super.initState();
    // Created now, so it sees every run the plot page may show later.
    ref.read(plotSourceRecencyProvider);
  }

  @override
  void dispose() {
    _focus.dispose();
    _projectFocus.dispose();
    super.dispose();
  }

  void _select(int i) {
    final wasProject = _index == 0;
    setState(() => _index = i);
    if (i != 0) {
      _focus.requestFocus();
      return;
    }
    // Already shown: keep the focus where it is (e.g. in a text field).
    if (wasProject) return;
    // The project page: its workspace takes the focus once it is visible again (an
    // IndexedStack child that is not shown cannot be focused).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _index == 0) _projectFocus.requestFocus();
    });
  }

  void _openSettings() {
    setState(() => _index = settingsIndex);
    // Outside the desktop layout the assistant covers the screen: close it to show settings.
    if (!isExpanded(context)) {
      ref.read(assistantProvider.notifier).setPanelOpen(false);
    }
    _focus.requestFocus();
  }

  /// Phone layout: the sheet with the pages that do not fit into the bottom bar.
  Future<void> _openMore(
    List<({IconData icon, String key, String label})> destinations,
    List<int> pages,
  ) async {
    final target = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          key: const Key('nav.moreSheet'),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final i in pages)
                ListTile(
                  leading: Icon(
                    destinations[i].icon,
                    key: Key(destinations[i].key),
                  ),
                  title: Text(destinations[i].label),
                  selected: i == _index,
                  onTap: () => Navigator.of(context).pop(i),
                ),
            ],
          ),
        ),
      ),
    );
    if (target == null || !mounted) return;
    ref.read(assistantProvider.notifier).setPanelOpen(false);
    _select(target);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final size = windowSizeOf(context);
    final compact = size == WindowSize.compact;
    final expanded = size == WindowSize.expanded;
    // The visible pages in rail order; the shown page stays offered even when it is hidden
    // (opened from another page), and the settings are always last.
    final visibleTabs = ref.watch(visibleTabsProvider);
    // The "Buck (demo)" page is a developer page: a stored choice that still names it does
    // not show it in a release build.
    final devPages = ref.watch(developerPagesProvider);
    final shown = [
      for (final t in AppTab.values)
        if (visibleTabs.contains(t) && (devPages || t != AppTab.buck)) t.index,
    ];
    final index = _index ?? (shown.isEmpty ? settingsIndex : shown.first);
    final rail = [
      ...({...shown, if (index != settingsIndex) index}.toList()..sort()),
      settingsIndex,
    ];
    final topic = HelpTopic.values[index];
    // Other pages ask for a screen (e.g. the editor's "Go to project").
    ref.listen(navigationRequestProvider, (_, r) {
      if (r == null) return;
      // Outside the desktop layout the assistant covers the screen.
      if (!isExpanded(context)) {
        ref.read(assistantProvider.notifier).setPanelOpen(false);
      }
      _select(r.tab.index);
    });
    // The assistant (rail button, phone destination, side panel, Ctrl+Shift+A) is only offered
    // when an AI backend is configured in the settings.
    final assistantOn = ref.watch(assistantProvider.select((s) => s.enabled));
    final panelOpen =
        assistantOn && ref.watch(assistantProvider.select((s) => s.panelOpen));
    final assistantFullScreen = panelOpen && !expanded;

    // The project workspace stays alive (its state is in Riverpod anyway); the demos are
    // built on first visit only, so the 100 000-sample waveform is created lazily.
    final screens = IndexedStack(
      index: assistantFullScreen ? 2 : (index == 0 ? 0 : 1),
      children: [
        ProjectWorkspace(
          focusNode: _projectFocus,
          resultsBuilder: buildProjectResults,
          // On phones the shell has no rail: the workspace's app bar carries the help button.
          appBarActions: compact
              ? const [HelpButton(topic: HelpTopic.project)]
              : const [],
        ),
        switch (index) {
          // The field page's state is in Riverpod, so it survives switching away.
          1 => const FieldPage(),
          // The editor's document is in Riverpod, so it survives switching away.
          2 => const SchematicPage(),
          // Mode 4, optimizer and magnetics designer work on the open project (Riverpod).
          3 => MagneticsPage(onOpenField: () => _select(1)),
          4 => const MissionPage(),
          5 => const OptimizerPage(),
          6 => const PlotPage(),
          7 => const BuckPage(),
          8 => const MeasurementPage(),
          9 => const SettingsPage(),
          _ => const SizedBox.shrink(),
        },
        if (assistantFullScreen)
          AssistantPanel(fullScreen: true, onOpenSettings: _openSettings),
      ],
    );

    final allDestinations = [
      for (final t in AppTab.values)
        (
          icon: appTabIcon(t),
          key: 'nav.${t.name}',
          label: appTabLabel(l10n, t),
        ),
      (
        icon: Icons.settings_outlined,
        key: 'nav.settings',
        label: l10n.navSettings,
      ),
    ];
    final destinations = [for (final i in rail) allDestinations[i]];

    final Widget shell;
    if (compact) {
      // Every visible page is offered on phones: the ones that do not fit into the bottom bar
      // sit in the "More" sheet with the settings. Slots of the bar: page indices, then
      // [_assistantSlot] (only with a configured AI) and [_moreSlot] (only if the sheet has
      // pages). Fewer than two slots (no page, no AI): no bar, the settings page is shown.
      final bar = _compactPreferred
          .where(rail.contains)
          .take(_compactBarPages)
          .toList();
      final more = [
        for (final i in rail)
          if (!bar.contains(i)) i,
      ];
      final slots = [
        ...bar,
        if (assistantOn) _assistantSlot,
        if (more.isNotEmpty) _moreSlot,
      ];
      final selected = assistantFullScreen
          ? slots.indexOf(_assistantSlot)
          : more.contains(index)
          ? slots.indexOf(_moreSlot)
          : slots.indexOf(index);
      shell = Scaffold(
        // The project workspace and the assistant have their own header.
        appBar: assistantFullScreen || index == 0
            ? null
            : AppBar(
                title: Text(helpPages[topic]!.$1),
                actions: [
                  const SyncStatusChip(),
                  const McpStatusIndicator(),
                  HelpButton(topic: topic),
                ],
              ),
        body: SafeArea(top: false, bottom: false, child: screens),
        bottomNavigationBar: slots.length < 2
            ? null
            : NavigationBar(
                key: const Key('nav.bar'),
                selectedIndex: selected,
                onDestinationSelected: (i) {
                  final assistant = ref.read(assistantProvider.notifier);
                  final slot = slots[i];
                  if (slot == _moreSlot) {
                    _openMore(allDestinations, more);
                    return;
                  }
                  if (slot == _assistantSlot) {
                    assistant.setPanelOpen(true);
                    return;
                  }
                  assistant.setPanelOpen(false);
                  _select(slot);
                },
                destinations: [
                  for (final slot in slots)
                    if (slot == _assistantSlot)
                      NavigationDestination(
                        icon: const Icon(
                          Icons.chat_bubble_outline,
                          key: Key('nav.assistant'),
                        ),
                        label: l10n.navAssistant,
                      )
                    else if (slot == _moreSlot)
                      NavigationDestination(
                        icon: const Icon(
                          Icons.more_horiz,
                          key: Key('nav.more'),
                        ),
                        label: l10n.navMore,
                      )
                    else
                      NavigationDestination(
                        icon: Icon(
                          allDestinations[slot].icon,
                          key: Key(allDestinations[slot].key),
                        ),
                        label: allDestinations[slot].label,
                      ),
                ],
              ),
      );
    } else if (MediaQuery.sizeOf(context).height < _lowHeight) {
      // A low window (a phone in landscape) has no room for ten rail destinations one above
      // the other: the destinations sit in a bar along the bottom edge instead, icons with
      // tooltips, so every one of them stays on screen.
      shell = Scaffold(
        body: Row(
          children: [
            Expanded(child: screens),
            if (panelOpen && expanded) ...[
              const VerticalDivider(width: 1),
              AssistantPanel(onOpenSettings: _openSettings),
            ],
          ],
        ),
        bottomNavigationBar: Row(
          children: [
            HelpButton(topic: topic),
            Expanded(
              child: NavigationBar(
                key: const Key('nav.bar'),
                height: 56,
                labelBehavior: NavigationDestinationLabelBehavior.alwaysHide,
                selectedIndex: rail.indexOf(index),
                onDestinationSelected: (i) {
                  if (!expanded) {
                    ref.read(assistantProvider.notifier).setPanelOpen(false);
                  }
                  _select(rail[i]);
                },
                destinations: [
                  for (final d in destinations)
                    NavigationDestination(
                      icon: Icon(d.icon, key: Key(d.key)),
                      label: d.label,
                    ),
                ],
              ),
            ),
            if (assistantOn) const AssistantToggleButton(),
            const McpStatusIndicator(),
          ],
        ),
      );
    } else {
      shell = Scaffold(
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: rail.indexOf(index),
              onDestinationSelected: (i) {
                // Outside the desktop layout the assistant covers the screen.
                if (!expanded) {
                  ref.read(assistantProvider.notifier).setPanelOpen(false);
                }
                _select(rail[i]);
              },
              labelType: NavigationRailLabelType.all,
              // A low desktop window is too low for all ten destinations; below
              // [_lowHeight] the bar above is used.
              scrollable: true,
              leading: HelpButton(topic: topic),
              trailing: Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Column(
                  children: [
                    if (assistantOn) ...[
                      const AssistantToggleButton(),
                      const SizedBox(height: 8),
                    ],
                    const McpStatusIndicator(),
                  ],
                ),
              ),
              destinations: [
                for (final d in destinations)
                  NavigationRailDestination(
                    icon: Icon(d.icon, key: Key(d.key)),
                    label: Text(d.label),
                  ),
              ],
            ),
            const VerticalDivider(width: 1),
            Expanded(child: screens),
            if (panelOpen && expanded) ...[
              const VerticalDivider(width: 1),
              AssistantPanel(onOpenSettings: _openSettings),
            ],
          ],
        ),
      );
    }

    return CallbackShortcuts(
      bindings: {
        helpKey: () => HelpButton.open(context, topic),
        if (assistantOn)
          assistantPanelKey: ref.read(assistantProvider.notifier).togglePanel,
      },
      child: Focus(focusNode: _focus, child: shell),
    );
  }
}

/// The one input field style of the app: the underlined field of the project page, for text
/// fields and for the menus with a text field ([DropdownMenu], which is outlined by default).
/// Widgets do not set their own border.
const InputDecorationTheme jouleonInputDecoration = InputDecorationTheme(
  border: UnderlineInputBorder(),
);

/// Theme of the app in [brightness]; [fontFamilyFallback] as in [JouleonApp].
ThemeData jouleonTheme(
  Brightness brightness,
  List<String>? fontFamilyFallback,
) => ThemeData(
  colorSchemeSeed: Colors.deepOrange,
  brightness: brightness,
  useMaterial3: true,
  fontFamilyFallback: fontFamilyFallback,
  inputDecorationTheme: jouleonInputDecoration,
  dropdownMenuTheme: const DropdownMenuThemeData(
    inputDecorationTheme: jouleonInputDecoration,
  ),
);

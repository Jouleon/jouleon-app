import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'error_log.dart';
import 'features/assistant/assistant_controller.dart';
import 'features/assistant/assistant_panel.dart';

import 'features/buck/buck_page.dart';
import 'features/field2d/field_page.dart';
import 'features/help/help_page.dart';
import 'features/magnetics/magnetics_page.dart';
import 'features/mission/mission_page.dart';
import 'features/optimizer/optimizer_page.dart';
import 'features/plot/plot_page.dart';
import 'features/project/circuit_project.dart';
import 'features/project/project_page.dart';
import 'features/results/results_view.dart';
import 'features/schematic/schematic_page.dart';
import 'features/schematic/schematic_project.dart';
import 'features/settings/settings_page.dart';
import 'layout.dart';
import 'rust/api.dart';

/// Root widget. Expects `RustLib.init()` to have run and a `ProviderScope` above it.
class JouleonApp extends StatelessWidget {
  const JouleonApp({super.key});

  @override
  Widget build(BuildContext context) {
    final errors = ErrorReporter.instance;
    return MaterialApp(
      title: 'Jouleon',
      scaffoldMessengerKey: errors.messengerKey,
      navigatorKey: errors.navigatorKey,
      theme: ThemeData(colorSchemeSeed: Colors.deepOrange, useMaterial3: true),
      darkTheme: ThemeData(
        colorSchemeSeed: Colors.deepOrange,
        brightness: Brightness.dark,
        useMaterial3: true,
      ),
      home: const HomeShell(),
    );
  }
}

/// Results pane of the project screen: loss balance (in the file's simulation mode) and
/// sweep plots of the last calculated [file].
Widget buildProjectResults(ProjectFileDto file) =>
    file.project.study.topology == Topology.circuit
    ? CircuitProjectResults(file: file)
    : ResultsView(project: file.project, simulation: file.simulation);

/// App shell. Desktop (window at least [expandedWidth] wide): navigation rail on the left, one
/// screen per destination, the assistant side panel on the right (Ctrl+Shift+A or the rail
/// button). Medium width ([compactWidth] to [expandedWidth], e.g. a phone in landscape): the
/// rail scrolls and the assistant replaces the screen. Phone (narrower than [compactWidth]):
/// bottom navigation bar with Projekt, Feld 2D, Assistent and Einstellungen; the assistant is a
/// full-screen destination and the schematic editor, the magnetics designer, the load profile
/// (mode 4), the optimizer (heavy runs, desktop and tablet only) and the demos (Plot, Buck)
/// are not offered.
class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  int _index = 0;

  /// Index of the settings destination.
  static const settingsIndex = 8;

  /// Destinations of the bottom bar on phones: the rail index of each, `null` for the
  /// assistant.
  static const _compactDestinations = [0, 1, 2, null, settingsIndex];

  /// Focus of the shell, so F1 works on screens without a focused field.
  final _focus = FocusNode(debugLabel: 'HomeShell');

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _select(int i) {
    setState(() => _index = i);
    // The project workspace focuses itself; the other screens get the shell's.
    if (i != 0) _focus.requestFocus();
  }

  void _openSettings() {
    setState(() => _index = settingsIndex);
    // Outside the desktop layout the assistant covers the screen: close it to show settings.
    if (!isExpanded(context)) {
      ref.read(assistantProvider.notifier).setPanelOpen(false);
    }
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final size = windowSizeOf(context);
    final compact = size == WindowSize.compact;
    final expanded = size == WindowSize.expanded;
    // The study pages and the demos are not offered on phones; one of them selected in a
    // wider window shows the project there. The schematic editor has a touch layout.
    final index = compact && (_index >= 3 && _index <= 7) ? 0 : _index;
    final topic = HelpTopic.values[index];
    // Other pages ask for a screen (e.g. the editor's "Zum Projekt").
    ref.listen(navigationRequestProvider, (_, r) {
      if (r != null) _select(r.screen == AppScreen.project ? 0 : 2);
    });
    final panelOpen = ref.watch(assistantProvider.select((s) => s.panelOpen));
    final assistantFullScreen = panelOpen && !expanded;

    // The project workspace stays alive (its state is in Riverpod anyway); the demos are
    // built on first visit only, so the 100 000-sample waveform is created lazily.
    final screens = IndexedStack(
      index: assistantFullScreen ? 2 : (index == 0 ? 0 : 1),
      children: [
        ProjectWorkspace(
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
          8 => const SettingsPage(),
          _ => const SizedBox.shrink(),
        },
        if (assistantFullScreen)
          AssistantPanel(fullScreen: true, onOpenSettings: _openSettings),
      ],
    );

    final Widget shell;
    if (compact) {
      final selected = assistantFullScreen
          ? _compactDestinations.indexOf(null)
          : _compactDestinations.indexOf(index);
      shell = Scaffold(
        // The project workspace and the assistant have their own header.
        appBar: assistantFullScreen || index == 0
            ? null
            : AppBar(
                title: Text(helpPages[topic]!.$1),
                actions: [
                  const McpStatusIndicator(),
                  HelpButton(topic: topic),
                ],
              ),
        body: SafeArea(top: false, bottom: false, child: screens),
        bottomNavigationBar: NavigationBar(
          key: const Key('nav.bar'),
          selectedIndex: selected,
          onDestinationSelected: (i) {
            final target = _compactDestinations[i];
            final assistant = ref.read(assistantProvider.notifier);
            if (target == null) {
              assistant.setPanelOpen(true);
              return;
            }
            assistant.setPanelOpen(false);
            _select(target);
          },
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.folder_open_outlined, key: Key('nav.project')),
              label: 'Projekt',
            ),
            NavigationDestination(
              icon: Icon(Icons.grid_on, key: Key('nav.field')),
              label: 'Feld 2D',
            ),
            NavigationDestination(
              icon: Icon(Icons.schema_outlined, key: Key('nav.schematic')),
              label: 'Schaltplan',
            ),
            NavigationDestination(
              icon: Icon(Icons.chat_bubble_outline, key: Key('nav.assistant')),
              label: 'Assistent',
            ),
            NavigationDestination(
              icon: Icon(Icons.settings_outlined, key: Key('nav.settings')),
              label: 'Einstellungen',
            ),
          ],
        ),
      );
    } else {
      shell = Scaffold(
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: index,
              onDestinationSelected: (i) {
                // Outside the desktop layout the assistant covers the screen.
                if (!expanded) {
                  ref.read(assistantProvider.notifier).setPanelOpen(false);
                }
                _select(i);
              },
              labelType: NavigationRailLabelType.all,
              // A phone in landscape, and a low desktop window, is too low for all nine
              // destinations.
              scrollable: true,
              leading: HelpButton(topic: topic),
              trailing: const Padding(
                padding: EdgeInsets.only(top: 16),
                child: Column(
                  children: [
                    AssistantToggleButton(),
                    SizedBox(height: 8),
                    McpStatusIndicator(),
                  ],
                ),
              ),
              destinations: const [
                NavigationRailDestination(
                  icon: Icon(
                    Icons.folder_open_outlined,
                    key: Key('nav.project'),
                  ),
                  label: Text('Projekt'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.grid_on, key: Key('nav.field')),
                  label: Text('Feld 2D'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.schema_outlined, key: Key('nav.schematic')),
                  label: Text('Schaltplan'),
                ),
                NavigationRailDestination(
                  icon: Icon(
                    Icons.radio_button_checked,
                    key: Key('nav.magnetics'),
                  ),
                  label: Text('Magnetik'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.timeline, key: Key('nav.mission')),
                  label: Text('Lastprofil'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.tune, key: Key('nav.optimizer')),
                  label: Text('Optimierer'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.show_chart, key: Key('nav.plot')),
                  label: Text('Plot'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.calculate_outlined, key: Key('nav.buck')),
                  label: Text('Buck (Demo)'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.settings_outlined, key: Key('nav.settings')),
                  label: Text('Einstellungen'),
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
        assistantPanelKey: ref.read(assistantProvider.notifier).togglePanel,
      },
      child: Focus(focusNode: _focus, child: shell),
    );
  }
}

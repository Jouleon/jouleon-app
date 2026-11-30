import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'error_log.dart';
import 'features/assistant/assistant_controller.dart';
import 'features/assistant/assistant_panel.dart';

import 'features/buck/buck_page.dart';
import 'features/field2d/field_page.dart';
import 'features/help/help_page.dart';
import 'features/plot/plot_page.dart';
import 'features/project/project_page.dart';
import 'features/results/results_view.dart';
import 'features/settings/settings_page.dart';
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
    ResultsView(project: file.project, simulation: file.simulation);

/// Desktop shell: navigation rail on the left, one screen per destination.
/// The assistant side panel opens on the right (Ctrl+Shift+A or the rail button).
class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  int _index = 0;

  /// Index of the settings destination.
  static const settingsIndex = 4;

  /// Focus of the shell, so F1 works on screens without a focused field.
  final _focus = FocusNode(debugLabel: 'HomeShell');

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final topic = HelpTopic.values[_index];
    final panelOpen = ref.watch(assistantProvider.select((s) => s.panelOpen));
    return CallbackShortcuts(
      bindings: {
        helpKey: () => HelpButton.open(context, topic),
        assistantPanelKey: ref.read(assistantProvider.notifier).togglePanel,
      },
      child: Focus(
        focusNode: _focus,
        child: Scaffold(
          body: Row(
            children: [
              NavigationRail(
                selectedIndex: _index,
                onDestinationSelected: (i) {
                  setState(() => _index = i);
                  // The project workspace focuses itself; the other screens get the shell's.
                  if (i != 0) _focus.requestFocus();
                },
                labelType: NavigationRailLabelType.all,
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
                    icon: Icon(Icons.show_chart, key: Key('nav.plot')),
                    label: Text('Plot'),
                  ),
                  NavigationRailDestination(
                    icon: Icon(Icons.calculate_outlined, key: Key('nav.buck')),
                    label: Text('Buck (Demo)'),
                  ),
                  NavigationRailDestination(
                    icon: Icon(
                      Icons.settings_outlined,
                      key: Key('nav.settings'),
                    ),
                    label: Text('Einstellungen'),
                  ),
                ],
              ),
              const VerticalDivider(width: 1),
              // The project workspace stays alive (its state is in Riverpod anyway); the demos are
              // built on first visit only, so the 100 000-sample waveform is created lazily.
              Expanded(
                child: IndexedStack(
                  index: _index == 0 ? 0 : 1,
                  children: [
                    const ProjectWorkspace(resultsBuilder: buildProjectResults),
                    switch (_index) {
                      // The field page's state is in Riverpod, so it survives switching away.
                      1 => const FieldPage(),
                      2 => const PlotPage(),
                      3 => const BuckPage(),
                      4 => const SettingsPage(),
                      _ => const SizedBox.shrink(),
                    },
                  ],
                ),
              ),
              if (panelOpen) ...[
                const VerticalDivider(width: 1),
                AssistantPanel(
                  onOpenSettings: () {
                    setState(() => _index = settingsIndex);
                    _focus.requestFocus();
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

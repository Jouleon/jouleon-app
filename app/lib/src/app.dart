import 'package:material_ui/material_ui.dart';

import 'features/buck/buck_page.dart';
import 'features/plot/plot_page.dart';

/// Root widget. Expects `RustLib.init()` to have run and a `ProviderScope` above it.
class JouleonApp extends StatelessWidget {
  const JouleonApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Jouleon',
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

/// Desktop shell: navigation rail on the left, one screen per destination.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Row(
        children: [
          NavigationRail(
            selectedIndex: _index,
            onDestinationSelected: (i) => setState(() => _index = i),
            labelType: NavigationRailLabelType.all,
            destinations: const [
              NavigationRailDestination(
                icon: Icon(Icons.calculate_outlined, key: Key('nav.buck')),
                label: Text('Buck'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.show_chart, key: Key('nav.plot')),
                label: Text('Plot'),
              ),
            ],
          ),
          const VerticalDivider(width: 1),
          // Only the selected screen is built, so the 100 000-sample demo waveform is created
          // on first visit of the plot screen.
          Expanded(child: _index == 0 ? const BuckPage() : const PlotPage()),
        ],
      ),
    );
  }
}

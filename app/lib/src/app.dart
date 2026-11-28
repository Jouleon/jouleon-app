import 'package:material_ui/material_ui.dart';

import 'features/buck/buck_page.dart';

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
      home: const BuckPage(),
    );
  }
}

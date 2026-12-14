// Which pages (tabs) the navigation shows, kept in `tab_settings.json` in Jouleon's config
// folder like the language. Every page except the settings can be switched off; the settings
// stay so the choice can always be changed back. Default: Project, Schematic and Plot.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' show IconData, Icons;

import '../../../l10n/l10n.dart';

import '../project/project_io.dart' show jouleonConfigFile;

/// A page of the app that can be shown or hidden in the navigation. The order is the order of
/// the navigation rail; [index] is the page's index in the app shell (the settings page, which
/// is always shown, follows as 9).
enum AppTab {
  project,
  field,
  schematic,
  magnetics,
  mission,
  optimizer,
  plot,
  buck,
  measurement;

  /// Reads the stored names; unknown names are skipped.
  static Set<AppTab> fromNames(Iterable<Object?> names) => {
    for (final n in names) ...AppTab.values.where((t) => t.name == n),
  };
}

/// Name of page [tab] in the navigation, in the language of [l].
String appTabLabel(AppLocalizations l, AppTab tab) => switch (tab) {
  AppTab.project => l.navProject,
  AppTab.field => l.navField,
  AppTab.schematic => l.navSchematic,
  AppTab.magnetics => l.navMagnetics,
  AppTab.mission => l.navMission,
  AppTab.optimizer => l.navOptimizer,
  AppTab.plot => l.navPlot,
  AppTab.buck => l.navBuck,
  AppTab.measurement => l.navMeasurement,
};

/// Icon of page [tab] in the navigation.
IconData appTabIcon(AppTab tab) => switch (tab) {
  AppTab.project => Icons.folder_open_outlined,
  AppTab.field => Icons.grid_on,
  AppTab.schematic => Icons.schema_outlined,
  AppTab.magnetics => Icons.radio_button_checked,
  AppTab.mission => Icons.timeline,
  AppTab.optimizer => Icons.tune,
  AppTab.plot => Icons.show_chart,
  AppTab.buck => Icons.calculate_outlined,
  AppTab.measurement => Icons.sensors,
};

/// Pages shown on first start and after "Reset".
const defaultVisibleTabs = {AppTab.project, AppTab.schematic, AppTab.plot};

/// Persistent set of visible pages; replaced by a fake in widget tests.
abstract interface class TabStore {
  /// The stored choice, `null` if none (first start) or unreadable.
  Future<Set<AppTab>?> load();

  Future<void> save(Set<AppTab> visible);
}

/// Stores the choice as JSON in [jouleonConfigFile] `tab_settings.json`. Does nothing under
/// `flutter test`, so tests never read or change the developer's own settings.
class JsonTabStore implements TabStore {
  const JsonTabStore();

  File? _file() => Platform.environment.containsKey('FLUTTER_TEST')
      ? null
      : jouleonConfigFile('tab_settings.json');

  @override
  Future<Set<AppTab>?> load() async {
    try {
      final f = _file();
      if (f == null || !await f.exists()) return null;
      final data = jsonDecode(await f.readAsString());
      if (data is! Map || data['visible'] is! List) return null;
      return AppTab.fromNames(data['visible'] as List);
    } catch (_) {
      return null; // A broken file only loses the convenience.
    }
  }

  @override
  Future<void> save(Set<AppTab> visible) async {
    try {
      final f = _file();
      if (f == null) return;
      await f.parent.create(recursive: true);
      await f.writeAsString(
        jsonEncode({
          'visible': [
            for (final t in AppTab.values)
              if (visible.contains(t)) t.name,
          ],
        }),
        flush: true,
      );
    } catch (_) {
      // Never fail the switch because the settings could not be written.
    }
  }
}

final tabStoreProvider = Provider<TabStore>((ref) => const JsonTabStore());

/// The choice read at app start: `main()` loads it (or [defaultVisibleTabs] on first start)
/// before the first frame. Without that override, e.g. in widget tests, every page is shown.
final initialVisibleTabsProvider = Provider<Set<AppTab>>(
  (ref) => AppTab.values.toSet(),
);

final visibleTabsProvider = NotifierProvider<TabsController, Set<AppTab>>(
  TabsController.new,
);

/// Holds the set of visible pages and stores every change.
class TabsController extends Notifier<Set<AppTab>> {
  @override
  Set<AppTab> build() => ref.read(initialVisibleTabsProvider);

  /// Shows or hides [tab]; takes effect in the next frame.
  void setVisible(AppTab tab, bool visible) {
    if (state.contains(tab) == visible) return;
    _set(visible ? {...state, tab} : ({...state}..remove(tab)));
  }

  /// Back to [defaultVisibleTabs].
  void reset() => _set({...defaultVisibleTabs});

  void _set(Set<AppTab> tabs) {
    state = tabs;
    ref.read(tabStoreProvider).save(tabs);
  }
}

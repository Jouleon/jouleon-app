// The views of the assistant layout (v3.3.0, jouleon/jouleon#376): every page of the app as a
// tab of the side panel. This enum is the registry: name (stored and used by the app actions),
// title, icon, help page and the panel width a view asks for. `app_view_builder.dart` builds
// them.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../developer_pages.dart';
import '../features/help/help_page.dart' show HelpTopic;
import '../features/settings/tab_settings.dart';

/// One view of the side panel; there is at most one tab per view. The names are stored
/// (`side_tabs.json`) and are the ids of the app action `app_open_view`: do not rename them.
/// The order is the order of the "+" menu.
enum AppView {
  project(HelpTopic.project, minWidth: 420),
  results(HelpTopic.project, minWidth: 520),
  schematic(HelpTopic.schematic, minWidth: 720, page: AppTab.schematic),
  plot(HelpTopic.plot, minWidth: 640, page: AppTab.plot),
  field(HelpTopic.field, minWidth: 720, page: AppTab.field),
  magnetics(HelpTopic.magnetics, minWidth: 560, page: AppTab.magnetics),
  mission(HelpTopic.mission, minWidth: 560, page: AppTab.mission),
  optimizer(HelpTopic.optimizer, minWidth: 560, page: AppTab.optimizer),
  measurement(HelpTopic.measurement, minWidth: 560, page: AppTab.measurement),

  /// Developer page, offered in debug and profile builds only.
  buck(HelpTopic.buck, minWidth: 420, page: AppTab.buck),
  datasheet(HelpTopic.settings, minWidth: 640),
  versions(HelpTopic.settings, minWidth: 480),
  report(HelpTopic.project, minWidth: 560),
  help(HelpTopic.project, minWidth: 420),
  settings(HelpTopic.settings, minWidth: 480);

  const AppView(this.helpTopic, {required this.minWidth, this.page});

  /// Help page of the view (F1).
  final HelpTopic helpTopic;

  /// Panel width in logical pixels the view is comfortable with. The panel opens at least this
  /// wide where the window allows it; every view still works from 480 px on.
  final double minWidth;

  /// The page of the classic layout that this view shows, if it is one of its tabs.
  final AppTab? page;

  /// The view of the stored name [name], `null` if there is none (any more).
  static AppView? fromName(Object? name) =>
      AppView.values.where((v) => v.name == name).firstOrNull;

  /// The view that shows page [tab] of the classic layout.
  static AppView ofPage(AppTab tab) =>
      AppView.values.where((v) => v.page == tab).firstOrNull ?? project;
}

/// The views this app offers. The web demo has a few of them only.
final availableViewsProvider = Provider<Set<AppView>>(
  (ref) => {
    for (final v in AppView.values)
      if (v != AppView.buck || ref.watch(developerPagesProvider)) v,
  },
);

/// Title of [view] on its tab and in the "+" menu, in the language of [l].
String appViewLabel(AppLocalizations l, AppView view) => switch (view) {
  AppView.project => l.navProject,
  AppView.results => l.projectTabResults,
  AppView.datasheet => l.shellViewDatasheet,
  AppView.versions => l.shellViewVersions,
  AppView.report => l.shellViewReport,
  AppView.help => l.shellViewHelp,
  AppView.settings => l.navSettings,
  _ => appTabLabel(l, view.page!),
};

/// Icon of [view].
IconData appViewIcon(AppView view) => switch (view) {
  AppView.project => Icons.folder_open_outlined,
  AppView.results => Icons.bar_chart,
  AppView.datasheet => Icons.picture_as_pdf_outlined,
  AppView.versions => Icons.history,
  AppView.report => Icons.description_outlined,
  AppView.help => Icons.help_outline,
  AppView.settings => Icons.settings_outlined,
  _ => appTabIcon(view.page!),
};

/// Lets a page open other views without knowing the layout: inside the assistant layout there
/// is a host that opens tabs; in the classic layout and in dialogs there is none and the page
/// opens a window page or a dialog as before.
class ViewHost extends InheritedWidget {
  const ViewHost({
    super.key,
    required this.open,
    required this.openHelp,
    required super.child,
  });

  /// Brings the tab of a view to the front, opening it if needed.
  final void Function(AppView view) open;

  /// Shows a help page in the help tab.
  final void Function(HelpTopic topic) openHelp;

  static ViewHost? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ViewHost>();

  @override
  bool updateShouldNotify(ViewHost old) => false;
}

// Builds the views of the side panel (`app_view.dart`).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../features/buck/buck_page.dart';
import '../features/datasheet/datasheet_import.dart' show DatasheetView;
import '../features/emc/emc_page.dart';
import '../features/field2d/field_page.dart';
import '../features/frequency/frequency_page.dart';
import '../features/help/help_page.dart';
import '../features/magnetics/magnetics_page.dart';
import '../features/measurement/measurement_page.dart';
import '../features/mission/mission_page.dart';
import '../features/optimizer/optimizer_page.dart';
import '../features/plot/plot_page.dart';
import '../features/project/project_page.dart';
import '../features/report/report_view.dart';
import '../features/schematic/schematic_page.dart';
import '../features/settings/settings_page.dart';
import '../features/switching/switching_page.dart';
import '../features/workspace/workspace_screen.dart';
import 'app_view.dart';

/// Help page shown in the help tab.
final helpTopicProvider = NotifierProvider<HelpTopicController, HelpTopic>(
  HelpTopicController.new,
);

class HelpTopicController extends Notifier<HelpTopic> {
  @override
  HelpTopic build() => HelpTopic.project;

  void show(HelpTopic topic) => state = topic;
}

/// The content of the tab of [view]. It needs a [ProjectWorkspace] with a child above it (the
/// project views) and a [ViewHost].
Widget buildAppView(AppView view) => switch (view) {
  AppView.project => const ProjectInputView(),
  AppView.results => const ProjectResultsView(),
  AppView.schematic => const SchematicPage(),
  AppView.plot => const PlotPage(),
  AppView.switching => const SwitchingPage(),
  AppView.emc => const EmcPage(),
  AppView.frequency => const FrequencyPage(),
  AppView.field => const FieldPage(),
  AppView.magnetics => Builder(
    builder: (context) => MagneticsPage(
      onOpenField: () => ViewHost.maybeOf(context)?.open(AppView.field),
    ),
  ),
  AppView.mission => const MissionPage(),
  AppView.optimizer => const OptimizerPage(),
  AppView.measurement => const MeasurementPage(),
  AppView.buck => const BuckPage(),
  AppView.datasheet => const DatasheetView(),
  AppView.versions => const WorkspaceScreen(),
  AppView.report => const ReportView(),
  AppView.help => Consumer(
    builder: (context, ref, _) => HelpPage(
      topic: ref.watch(helpTopicProvider),
      onTopic: ref.read(helpTopicProvider.notifier).show,
    ),
  ),
  AppView.settings => const SettingsPage(),
};

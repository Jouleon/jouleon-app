// Start page of the project workspace: open a bundled example, start a new project, the
// guided steps topology → parts → cooling → calculate → report, and "More tools": the other
// pages with one sentence each and a button that switches the page on and opens it.
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../schematic/schematic_project.dart' show navigationRequestProvider;
import '../settings/tab_settings.dart';

/// One bundled example project (`assets/examples/`, a copy of `examples/projects/`).
class ExampleProject {
  const ExampleProject({required this.id, this.page = AppTab.project});

  /// File name without extension, e.g. `buck-inductor`.
  final String id;

  /// The page the example is about: opening it switches that page on (if it is off) and shows
  /// it, e.g. the load profile for the drive-cycle example. [AppTab.project]: the example is
  /// calculated right away (analytic mode) and its results are shown.
  final AppTab page;

  /// Asset path of the `.jouleon` file.
  String get asset => 'assets/examples/$id.jouleon';

  /// Title in the language of [l].
  String title(AppLocalizations l) => switch (id) {
    'buck-inductor' => l.startExampleBuckInductorTitle,
    'half-bridge' => l.startExampleHalfBridgeTitle,
    'b6-heatsink' => l.startExampleB6HeatsinkTitle,
    'user-component' => l.startExampleUserComponentTitle,
    'buck-drive-cycle' => l.startExampleBuckDriveCycleTitle,
    'buck-optimizer' => l.startExampleBuckOptimizerTitle,
    'buck-inductor-design' => l.startExampleBuckInductorDesignTitle,
    'boost-converter' => l.startExampleBoostTitle,
    'dab-800v-400v' => l.startExampleDabTitle,
    'full-bridge-dc-dc' => l.startExampleFullBridgeTitle,
    'flyback-converter' => l.startExampleFlybackTitle,
    'push-pull-converter' => l.startExamplePushPullTitle,
    'cllc-converter' => l.startExampleCllcTitle,
    'bidirectional-cll' => l.startExampleBidirectionalCllTitle,
    _ => id,
  };

  /// Short description in the language of [l].
  String description(AppLocalizations l) => switch (id) {
    'buck-inductor' => l.startExampleBuckInductorText,
    'half-bridge' => l.startExampleHalfBridgeText,
    'b6-heatsink' => l.startExampleB6HeatsinkText,
    'user-component' => l.startExampleUserComponentText,
    'buck-drive-cycle' => l.startExampleBuckDriveCycleText,
    'buck-optimizer' => l.startExampleBuckOptimizerText,
    'buck-inductor-design' => l.startExampleBuckInductorDesignText,
    'boost-converter' => l.startExampleBoostText,
    'dab-800v-400v' => l.startExampleDabText,
    'full-bridge-dc-dc' => l.startExampleFullBridgeText,
    'flyback-converter' => l.startExampleFlybackText,
    'push-pull-converter' => l.startExamplePushPullText,
    'cllc-converter' => l.startExampleCllcText,
    'bidirectional-cll' => l.startExampleBidirectionalCllText,
    _ => '',
  };
}

/// The examples of the start page, in display order.
const exampleProjects = [
  ExampleProject(id: 'buck-inductor'),
  ExampleProject(id: 'half-bridge'),
  ExampleProject(id: 'b6-heatsink'),
  ExampleProject(id: 'user-component'),
  ExampleProject(id: 'buck-drive-cycle', page: AppTab.mission),
  ExampleProject(id: 'buck-optimizer', page: AppTab.optimizer),
  ExampleProject(id: 'buck-inductor-design', page: AppTab.magnetics),
  ExampleProject(id: 'boost-converter'),
  ExampleProject(id: 'dab-800v-400v'),
  ExampleProject(id: 'full-bridge-dc-dc'),
  ExampleProject(id: 'flyback-converter'),
  ExampleProject(id: 'push-pull-converter'),
  ExampleProject(id: 'cllc-converter'),
  ExampleProject(id: 'bidirectional-cll'),
];

/// The example with file name [id] (`buck-optimizer`); `null` if there is none.
ExampleProject? exampleById(String id) =>
    exampleProjects.where((e) => e.id == id).firstOrNull;

/// The pages listed under "More tools": every page but the project (the start page is part of
/// it) and the developer pages, in navigation order.
const moreToolPages = [
  AppTab.field,
  AppTab.schematic,
  AppTab.magnetics,
  AppTab.mission,
  AppTab.optimizer,
  AppTab.plot,
  AppTab.measurement,
];

/// One sentence on what page [tab] is for, in the language of [l].
String appTabPurpose(AppLocalizations l, AppTab tab) => switch (tab) {
  AppTab.project => l.startToolProjectText,
  AppTab.field => l.startToolFieldText,
  AppTab.schematic => l.startToolSchematicText,
  AppTab.magnetics => l.startToolMagneticsText,
  AppTab.mission => l.startToolMissionText,
  AppTab.optimizer => l.startToolOptimizerText,
  AppTab.plot => l.startToolPlotText,
  AppTab.buck => l.startToolBuckText,
  AppTab.measurement => l.startToolMeasurementText,
};

/// Reads the `.jouleon` text of an example; tests may override it.
final exampleLoaderProvider = Provider<Future<String> Function(ExampleProject)>(
  (ref) =>
      (e) => rootBundle.loadString(e.asset),
);

/// Whether the start page is shown in the results pane (until a project is opened, created or
/// calculated, or the page is closed; Datei › Startseite shows it again).
final startVisibleProvider = NotifierProvider<StartVisible, bool>(
  StartVisible.new,
);

class StartVisible extends Notifier<bool> {
  @override
  bool build() => true;

  void show() => state = true;
  void hide() => state = false;
}

/// The guided steps: icon, title and text (looked up in the language of the caller).
final startSteps =
    <
      (
        IconData,
        String Function(AppLocalizations),
        String Function(AppLocalizations),
      )
    >[
      (
        Icons.account_tree_outlined,
        (l) => l.startStepTopologyTitle,
        (l) => l.startStepTopologyText,
      ),
      (Icons.memory, (l) => l.startStepPartsTitle, (l) => l.startStepPartsText),
      (
        Icons.ac_unit,
        (l) => l.startStepCoolingTitle,
        (l) => l.startStepCoolingText,
      ),
      (
        Icons.play_arrow,
        (l) => l.startStepCalculateTitle,
        (l) => l.startStepCalculateText,
      ),
      (
        Icons.picture_as_pdf_outlined,
        (l) => l.startStepReportTitle,
        (l) => l.startStepReportText,
      ),
    ];

/// The start page. [onOpenExample] gets the example's file text, [onNew] starts the
/// "new project" dialog.
class StartPanel extends ConsumerStatefulWidget {
  const StartPanel({
    super.key,
    required this.onOpenExample,
    required this.onNew,
    this.showTools = true,
    this.prompts,
  });

  /// Whether to list the other pages; the assistant layout has them in its "+" menu.
  final bool showTools;

  /// Example questions to the assistant, shown under the project examples.
  final Widget? prompts;

  final Future<void> Function(ExampleProject example, String json)
  onOpenExample;
  final VoidCallback onNew;

  @override
  ConsumerState<StartPanel> createState() => _StartPanelState();
}

class _StartPanelState extends ConsumerState<StartPanel> {
  String? _loading;

  Future<void> _open(ExampleProject e) async {
    setState(() => _loading = e.id);
    try {
      final json = await ref.read(exampleLoaderProvider)(e);
      await widget.onOpenExample(e, json);
    } finally {
      if (mounted) setState(() => _loading = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SingleChildScrollView(
      key: const Key('start.panel'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  context.l10n.startWelcomeTitle,
                  style: theme.textTheme.headlineSmall,
                ),
              ),
              TextButton.icon(
                key: const Key('start.close'),
                onPressed: ref.read(startVisibleProvider.notifier).hide,
                icon: const Icon(Icons.close),
                label: Text(context.l10n.startCloseButton),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(context.l10n.startIntroText),
          const SizedBox(height: 20),
          Text(
            context.l10n.startExamplesTitle,
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final e in exampleProjects)
                SizedBox(
                  width: 280,
                  child: Card(
                    child: InkWell(
                      key: Key('start.example.${e.id}'),
                      onTap: _loading == null ? () => _open(e) : null,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    e.title(context.l10n),
                                    style: theme.textTheme.titleSmall,
                                  ),
                                ),
                                if (_loading == e.id)
                                  const SizedBox.square(
                                    dimension: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              e.description(context.l10n),
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          FilledButton.tonalIcon(
            key: const Key('start.new'),
            onPressed: widget.onNew,
            icon: const Icon(Icons.add),
            label: Text(context.l10n.startNewButton),
          ),
          if (widget.prompts case final prompts?) ...[
            const SizedBox(height: 24),
            prompts,
          ],
          const SizedBox(height: 24),
          Text(
            context.l10n.startStepsTitle,
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          for (final (i, (icon, title, text)) in startSteps.indexed)
            ListTile(
              key: Key('start.step.$i'),
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(child: Icon(icon, size: 20)),
              title: Text('${i + 1}. ${title(context.l10n)}'),
              subtitle: Text(text(context.l10n)),
            ),
          if (widget.showTools) ...[
            const SizedBox(height: 24),
            const MoreToolsSection(),
          ],
        ],
      ),
    );
  }
}

/// "More tools": each page of [moreToolPages] with its purpose and a button. A page that is
/// switched off gets "Enable and open" (switches it on for good, like Settings › Tabs, and
/// shows it); a page that is on gets "Open".
class MoreToolsSection extends ConsumerWidget {
  const MoreToolsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final visible = ref.watch(visibleTabsProvider);
    return Column(
      key: const Key('start.tools'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l.startToolsTitle, style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(l.startToolsIntro, style: theme.textTheme.bodySmall),
        const SizedBox(height: 8),
        for (final tab in moreToolPages)
          ListTile(
            key: Key('start.tool.${tab.name}'),
            contentPadding: EdgeInsets.zero,
            leading: Icon(appTabIcon(tab)),
            title: Text(appTabLabel(l, tab)),
            subtitle: Text(appTabPurpose(l, tab)),
            trailing: visible.contains(tab)
                ? OutlinedButton(
                    key: Key('start.tool.${tab.name}.open'),
                    onPressed: () =>
                        ref.read(navigationRequestProvider.notifier).show(tab),
                    child: Text(l.startToolOpenButton),
                  )
                : FilledButton.tonal(
                    key: Key('start.tool.${tab.name}.enable'),
                    onPressed: () =>
                        ref.read(navigationRequestProvider.notifier).open(tab),
                    child: Text(l.startToolEnableOpenButton),
                  ),
          ),
      ],
    );
  }
}

// Start page of the conversation: open a bundled example, start a new project, and the guided
// steps topology → parts → cooling → calculate → report.
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../platform.dart';
import '../../shell/app_view.dart';
import '../sketch/sketch_page.dart';
import 'c_controller_example.dart';

/// One bundled example project (`assets/examples/`, a copy of `examples/projects/`).
class ExampleProject {
  const ExampleProject({required this.id, this.page = AppView.project});

  /// File name without extension, e.g. `buck-inductor`.
  final String id;

  /// The view the example is about: opening the example shows it, e.g. the load profile for the
  /// drive-cycle example. [AppView.project]: the example is calculated right away (analytic
  /// mode) and its results are shown.
  final AppView page;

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
    'controlled-buck' => l.startExampleControlledBuckTitle,
    'emc-half-bridge' => l.startExampleEmcTitle,
    'emc-half-bridge-filter' => l.startExampleEmcFilterTitle,
    'emc-isolated-bridge' => l.startExampleEmcIsolatedTitle,
    'mains-rectifier' => l.startExampleMainsRectifierTitle,
    'inverter-leg-temperature' => l.startExampleInverterLegTitle,
    'heatsink-warm-up' => l.startExampleHeatsinkTitle,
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
    'controlled-buck' => l.startExampleControlledBuckText,
    'emc-half-bridge' => l.startExampleEmcText,
    'emc-half-bridge-filter' => l.startExampleEmcFilterText,
    'emc-isolated-bridge' => l.startExampleEmcIsolatedText,
    'mains-rectifier' => l.startExampleMainsRectifierText,
    'inverter-leg-temperature' => l.startExampleInverterLegText,
    'heatsink-warm-up' => l.startExampleHeatsinkText,
    'hysteresis-buck' => l.startExampleHysteresisBuckText,
    'cllc-frequency-control' => l.startExampleCllcFrequencyText,
    'dab-phase-control' => l.startExampleDabPhaseText,
    'thyristor-bridge' => l.startExampleThyristorBridgeText,
    'thyristor-bridge-three-phase' =>
      l.startExampleThyristorBridgeThreePhaseText,
    _ => '',
  };
}

/// The examples of the start page, in display order.
const exampleProjects = [
  ExampleProject(id: 'buck-inductor'),
  ExampleProject(id: 'half-bridge'),
  ExampleProject(id: 'b6-heatsink'),
  ExampleProject(id: 'user-component'),
  ExampleProject(id: 'controlled-buck'),
  ExampleProject(id: 'buck-drive-cycle', page: AppView.mission),
  ExampleProject(id: 'buck-optimizer', page: AppView.optimizer),
  ExampleProject(id: 'buck-inductor-design', page: AppView.magnetics),
  ExampleProject(id: 'boost-converter'),
  ExampleProject(id: 'dab-800v-400v'),
  ExampleProject(id: 'full-bridge-dc-dc'),
  ExampleProject(id: 'flyback-converter'),
  ExampleProject(id: 'push-pull-converter'),
  ExampleProject(id: 'cllc-converter'),
  ExampleProject(id: 'bidirectional-cll'),
  ExampleProject(id: 'emc-half-bridge', page: AppView.emc),
  ExampleProject(id: 'emc-half-bridge-filter', page: AppView.emc),
  ExampleProject(id: 'emc-isolated-bridge', page: AppView.emc),
  ExampleProject(id: 'mains-rectifier'),
  ExampleProject(id: 'inverter-leg-temperature'),
  ExampleProject(id: 'heatsink-warm-up'),
  ExampleProject(id: 'hysteresis-buck'),
  ExampleProject(id: 'cllc-frequency-control'),
  ExampleProject(id: 'dab-phase-control'),
  ExampleProject(id: 'thyristor-bridge'),
  ExampleProject(id: 'thyristor-bridge-three-phase'),
];

/// The example with file name [id] (`buck-optimizer`); `null` if there is none.
ExampleProject? exampleById(String id) =>
    exampleProjects.where((e) => e.id == id).firstOrNull;

/// Reads the `.jouleon` text of an example; tests may override it.
final exampleLoaderProvider = Provider<Future<String> Function(ExampleProject)>(
  (ref) =>
      (e) => rootBundle.loadString(e.asset),
);

/// Whether the start page is shown in the conversation (until a project is opened, created or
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
    this.prompts,
  });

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
          LayoutBuilder(
            builder: (context, c) => Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final e in exampleProjects)
                  SizedBox(
                    // One column fills a phone.
                    width: c.maxWidth < 2 * 280 ? c.maxWidth : 280,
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
                if (!kIsWeb && isDesktopPlatform)
                  SizedBox(
                    width: c.maxWidth < 2 * 280 ? c.maxWidth : 280,
                    child: const CControllerCard(),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              FilledButton.tonalIcon(
                key: const Key('start.new'),
                onPressed: widget.onNew,
                icon: const Icon(Icons.add),
                label: Text(context.l10n.startNewButton),
              ),
              FilledButton.tonalIcon(
                key: const Key('start.sketch'),
                onPressed: () => openSketchImport(context),
                icon: const Icon(Icons.draw_outlined),
                label: Text(context.l10n.startSketchButton),
              ),
            ],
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
        ],
      ),
    );
  }
}

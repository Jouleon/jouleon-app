// Help pages ("?"), one per screen of the navigation rail, in German and English.
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../about.dart';

/// Screen a help page belongs to (same order as the navigation rail).
enum HelpTopic {
  project,
  field,
  schematic,
  magnetics,
  mission,
  optimizer,
  plot,
  buck,
  measurement,
  settings,
}

/// Online address of the user guide (`docs/user/README.md` of the Jouleon repository).
const userGuideUrl =
    'https://github.com/lki1354/Jouleon/blob/main/docs/user/README.md';

/// One section of a help page: heading, paragraphs (lines starting with "• " are list
/// items) and the anchor of the matching section of the user guide (`docs/user/README.md`).
typedef HelpSection = ({String heading, List<String> lines, String? doc});

/// Title and sections of each help page in the language the app currently shows. The texts
/// are ARB messages (`help<Topic><Section>Heading`, `...Line<N>`); the section list lives here.
Map<HelpTopic, (String, List<HelpSection>)> get helpPages =>
    buildHelpPages(currentL10n);

/// [helpPages] for the translations [l].
Map<HelpTopic, (String, List<HelpSection>)> buildHelpPages(
  AppLocalizations l,
) => {
  HelpTopic.project: (
    l.helpProjectTitle,
    [
      (
        heading: l.helpProjectStepsHeading,
        doc: '#2-first-project',
        lines: [
          l.helpProjectStepsLine1,
          l.helpProjectStepsLine2,
          l.helpProjectStepsLine3,
          l.helpProjectStepsLine4,
          l.helpProjectStepsLine5,
        ],
      ),
      (
        heading: l.helpProjectInputsHeading,
        doc: '#3-topologies',
        lines: [l.helpProjectInputsLine1],
      ),
      (
        heading: l.helpProjectOwnPartsHeading,
        doc: '#using-your-own-parts-in-a-project',
        lines: [
          l.helpProjectOwnPartsLine1,
          l.helpProjectOwnPartsLine2,
          l.helpProjectOwnPartsLine3,
        ],
      ),
      (
        heading: l.helpProjectInductorHeading,
        doc: '#7-inductor',
        lines: [l.helpProjectInductorLine1],
      ),
      (
        heading: l.helpProjectResultsHeading,
        doc: '#6-results-warnings-and-parameter-sweep',
        lines: [
          l.helpProjectResultsLine1,
          l.helpProjectResultsLine2,
          l.helpProjectResultsLine3,
        ],
      ),
      (
        heading: l.helpProjectReportHeading,
        doc: '#9-reports',
        lines: [l.helpProjectReportLine1],
      ),
      (
        heading: l.helpProjectAssistantHeading,
        doc: '#11-assistant-and-models',
        lines: [l.helpProjectAssistantLine1],
      ),
      (
        heading: l.helpProjectFilesHeading,
        doc: '#13-files-and-folders',
        lines: [l.helpProjectFilesLine1],
      ),
    ],
  ),
  HelpTopic.field: (
    l.helpFieldTitle,
    [
      (
        heading: l.helpFieldTemplatesHeading,
        doc: '#8-field-page-2d',
        lines: [l.helpFieldTemplatesLine1],
      ),
      (
        heading: l.helpFieldRunHeading,
        doc: '#8-field-page-2d',
        lines: [l.helpFieldRunLine1, l.helpFieldRunLine2],
      ),
      (
        heading: l.helpFieldApplyHeading,
        doc: '#8-field-page-2d',
        lines: [l.helpFieldApplyLine1],
      ),
      (
        heading: l.helpFieldThermalHeading,
        doc: '#8-field-page-2d',
        lines: [
          l.helpFieldThermalLine1,
          l.helpFieldThermalLine2,
          l.helpFieldThermalLine3,
          l.helpFieldThermalLine4,
          l.helpFieldThermalLine5,
        ],
      ),
      (
        heading: l.helpFieldTransientHeading,
        doc: '#8-field-page-2d',
        lines: [l.helpFieldTransientLine1, l.helpFieldTransientLine2],
      ),
      (
        heading: l.helpFieldGeometryHeading,
        doc: '#8-field-page-2d',
        lines: [
          l.helpFieldGeometryLine1,
          l.helpFieldGeometryLine2,
          l.helpFieldGeometryLine3,
          l.helpFieldGeometryLine4,
          l.helpFieldGeometryLine5,
        ],
      ),
      (
        heading: l.helpFieldGmshHeading,
        doc: '#8-field-page-2d',
        lines: [l.helpFieldGmshLine1],
      ),
    ],
  ),
  HelpTopic.schematic: (
    l.helpSchematicTitle,
    [
      (
        heading: l.helpSchematicDrawHeading,
        doc: '#15-schematic-editor',
        lines: [
          l.helpSchematicDrawLine1,
          l.helpSchematicDrawLine2,
          l.helpSchematicDrawLine3,
          l.helpSchematicDrawLine4,
        ],
      ),
      (
        heading: l.helpSchematicEditHeading,
        doc: '#15-schematic-editor',
        lines: [
          l.helpSchematicEditLine1,
          l.helpSchematicEditLine2,
          l.helpSchematicEditLine3,
          l.helpSchematicEditLine4,
        ],
      ),
      (
        heading: l.helpSchematicSimulateHeading,
        doc: '#15-schematic-editor',
        lines: [l.helpSchematicSimulateLine1, l.helpSchematicSimulateLine2],
      ),
      (
        heading: l.helpSchematicFilesHeading,
        doc: '#15-schematic-editor',
        lines: [l.helpSchematicFilesLine1, l.helpSchematicFilesLine2],
      ),
    ],
  ),
  HelpTopic.magnetics: (
    l.helpMagneticsTitle,
    [
      (
        heading: l.helpMagneticsInductorHeading,
        doc: '#16-magnetics-designer',
        lines: [
          l.helpMagneticsInductorLine1,
          l.helpMagneticsInductorLine2,
          l.helpMagneticsInductorLine3,
          l.helpMagneticsInductorLine4,
        ],
      ),
    ],
  ),
  HelpTopic.mission: (
    l.helpMissionTitle,
    [
      (
        heading: l.helpMissionMode4Heading,
        doc: '#17-load-profiles-mode-4',
        lines: [l.helpMissionMode4Line1, l.helpMissionMode4Line2],
      ),
    ],
  ),
  HelpTopic.optimizer: (
    l.helpOptimizerTitle,
    [
      (
        heading: l.helpOptimizerParamsHeading,
        doc: '#18-optimizer',
        lines: [
          l.helpOptimizerParamsLine1,
          l.helpOptimizerParamsLine2,
          l.helpOptimizerParamsLine3,
        ],
      ),
    ],
  ),
  HelpTopic.plot: (
    l.helpPlotTitle,
    [
      (heading: l.helpPlotDataHeading, doc: null, lines: [l.helpPlotDataLine1]),
      (heading: l.helpPlotExprHeading, doc: null, lines: [l.helpPlotExprLine1]),
      (
        heading: l.helpPlotCursorHeading,
        doc: null,
        lines: [l.helpPlotCursorLine1],
      ),
    ],
  ),
  HelpTopic.buck: (
    l.helpBuckTitle,
    [
      (
        heading: l.helpBuckQuickHeading,
        doc: null,
        lines: [l.helpBuckQuickLine1],
      ),
    ],
  ),
  HelpTopic.measurement: (
    l.helpMeasurementTitle,
    [
      (
        heading: l.helpMeasurementChainHeading,
        doc: null,
        lines: [
          l.helpMeasurementChainLine1,
          l.helpMeasurementChainLine2,
          l.helpMeasurementChainLine3,
        ],
      ),
    ],
  ),
  HelpTopic.settings: (
    l.helpSettingsTitle,
    [
      (
        heading: l.helpSettingsMcpHeading,
        doc: '#12-mcp-server-for-ai-agents',
        lines: [l.helpSettingsMcpLine1],
      ),
      (
        heading: l.helpSettingsAssistantHeading,
        doc: '#11-assistant-and-models',
        lines: [l.helpSettingsAssistantLine1],
      ),
      (
        heading: l.helpSettingsDatasheetHeading,
        doc: '#10-datasheet-import-and-your-own-part-library',
        lines: [l.helpSettingsDatasheetLine1],
      ),
      (
        heading: l.helpSettingsErrorsHeading,
        doc: '#14-troubleshooting',
        lines: [l.helpSettingsErrorsLine1, l.helpSettingsErrorsLine2],
      ),
    ],
  ),
};

/// Full-page help of [topic].
class HelpPage extends StatelessWidget {
  const HelpPage({super.key, required this.topic});

  final HelpTopic topic;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final (title, sections) = buildHelpPages(l10n)[topic]!;
    return Scaffold(
      key: Key('help.${topic.name}'),
      appBar: AppBar(
        title: Text(l10n.helpPageTitle(title)),
        actions: [
          TextButton.icon(
            key: const Key('help.about'),
            icon: const Icon(Icons.info_outline),
            label: Text(l10n.aboutButton),
            onPressed: () => showJouleonAbout(context),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          _GuideLink(anchor: '', label: l10n.helpGuideFullLabel),
          const SizedBox(height: 16),
          for (final s in sections) ...[
            Text(s.heading, style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            if (s.doc != null) _GuideLink(anchor: s.doc!),
            for (final l in s.lines)
              Padding(
                padding: EdgeInsets.only(
                  left: l.startsWith('• ') ? 12 : 0,
                  bottom: 6,
                ),
                child: Text(l, style: theme.textTheme.bodyMedium),
              ),
            const SizedBox(height: 16),
          ],
        ],
      ),
    );
  }
}

/// Address of the user guide, optionally at [anchor] (e.g. `#9-reports`), with a copy
/// button. Jouleon opens no browser itself (no network access from the app).
class _GuideLink extends StatelessWidget {
  const _GuideLink({required this.anchor, this.label});

  final String anchor;

  /// Text before the address; the generic "user guide" label if `null`.
  final String? label;

  @override
  Widget build(BuildContext context) {
    final url = '$userGuideUrl$anchor';
    final small = Theme.of(context).textTheme.bodySmall;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          const Icon(Icons.menu_book_outlined, size: 16),
          const SizedBox(width: 6),
          // Label and address share a line where they fit (desktop) and wrap on phones.
          Flexible(
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('${label ?? context.l10n.helpGuideLabel}: ', style: small),
                SelectableText(url, key: Key('help.doc$anchor'), style: small),
              ],
            ),
          ),
          IconButton(
            tooltip: context.l10n.helpCopyAddressTooltip,
            iconSize: 16,
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.copy),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: url));
              if (context.mounted) {
                ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                  SnackBar(content: Text(context.l10n.helpAddressCopied)),
                );
              }
            },
          ),
        ],
      ),
    );
  }
}

/// "?" button that opens the help page of [topic] (also F1 where the shell binds it).
class HelpButton extends StatelessWidget {
  const HelpButton({super.key, required this.topic});

  final HelpTopic topic;

  /// Opens the help page of [topic].
  static void open(BuildContext context, HelpTopic topic) => Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => HelpPage(topic: topic)));

  @override
  Widget build(BuildContext context) => IconButton(
    key: const Key('help.open'),
    tooltip: context.l10n.helpOpenTooltip,
    icon: const Icon(Icons.help_outline),
    onPressed: () => open(context, topic),
  );
}

/// F1, the shortcut of [HelpButton].
const helpKey = SingleActivator(LogicalKeyboardKey.f1);

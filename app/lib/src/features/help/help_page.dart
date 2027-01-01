// Help pages (F1), in German and English.
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../encyclopedia/encyclopedia_dialog.dart';
import '../../../l10n/l10n.dart';
import '../../about.dart';
import '../../crash_report.dart' show openExternalProvider;
import '../../layout.dart';
import '../../widgets/outline_page.dart';

/// What a help page is about.
enum HelpTopic {
  project,
  field,
  schematic,
  magnetics,
  mission,
  optimizer,
  plot,
  emc,
  buck,
  measurement,
  settings,
}

/// Online address of the user guide (`docs/user/README.md` of the repository jouleon/jouleon-app).
const userGuideUrl =
    'https://github.com/jouleon/jouleon-app/blob/main/docs/user/README.md';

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
        heading: l.helpProjectPagesHeading,
        doc: null,
        lines: [l.helpProjectPagesLine1],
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
        heading: l.helpFirstStepsHeading,
        doc: null,
        lines: [
          l.helpFieldFirstStepsLine1,
          l.helpFieldFirstStepsLine2,
          l.helpFieldFirstStepsLine3,
          l.helpFieldFirstStepsLine4,
          l.helpFieldFirstStepsLine5,
        ],
      ),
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
        heading: l.helpFieldStrayHeading,
        doc: '#8-field-page-2d',
        lines: [l.helpFieldStrayLine1, l.helpFieldStrayLine2],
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
        heading: l.helpFirstStepsHeading,
        doc: null,
        lines: [
          l.helpSchematicFirstStepsLine1,
          l.helpSchematicFirstStepsLine2,
          l.helpSchematicFirstStepsLine3,
          l.helpSchematicFirstStepsLine4,
          l.helpSchematicFirstStepsLine5,
        ],
      ),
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
          l.helpSchematicEditLine5,
          l.helpSchematicEditLine6,
        ],
      ),
      (
        heading: l.helpSchematicSimulateHeading,
        doc: '#15-schematic-editor',
        lines: [
          l.helpSchematicSimulateLine1,
          l.helpSchematicSimulateLine2,
          l.helpSchematicSimulateLine3,
        ],
      ),
      (
        heading: l.helpFrequencyHeading,
        doc: '#frequency-response-bode',
        lines: [
          l.helpFrequencyLine1,
          l.helpFrequencyLine2,
          l.helpFrequencyLine3,
        ],
      ),
      (
        heading: l.helpThyristorHeading,
        doc: '#thyristors-and-firing-angle',
        lines: [l.helpThyristorLine1, l.helpThyristorLine2],
      ),
      (
        heading: l.helpSchematicFilesHeading,
        doc: '#15-schematic-editor',
        lines: [l.helpSchematicFilesLine1, l.helpSchematicFilesLine2],
      ),
      (
        heading: l.helpSketchHeading,
        doc: '#schematic-from-a-photo-of-a-drawing',
        lines: [l.helpSketchLine1, l.helpSketchLine2, l.helpSketchLine3],
      ),
    ],
  ),
  HelpTopic.magnetics: (
    l.helpMagneticsTitle,
    [
      (
        heading: l.helpFirstStepsHeading,
        doc: null,
        lines: [
          l.helpMagneticsFirstStepsLine1,
          l.helpMagneticsFirstStepsLine2,
          l.helpMagneticsFirstStepsLine3,
          l.helpMagneticsFirstStepsLine4,
        ],
      ),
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
        heading: l.helpFirstStepsHeading,
        doc: null,
        lines: [
          l.helpMissionFirstStepsLine1,
          l.helpMissionFirstStepsLine2,
          l.helpMissionFirstStepsLine3,
          l.helpMissionFirstStepsLine4,
        ],
      ),
      (
        heading: l.helpMissionMode4Heading,
        doc: '#17-load-profiles-mode-4',
        lines: [
          l.helpMissionMode4Line1,
          l.helpMissionMode4Line2,
          l.helpMissionMode4Line3,
        ],
      ),
    ],
  ),
  HelpTopic.optimizer: (
    l.helpOptimizerTitle,
    [
      (
        heading: l.helpFirstStepsHeading,
        doc: null,
        lines: [
          l.helpOptimizerFirstStepsLine1,
          l.helpOptimizerFirstStepsLine2,
          l.helpOptimizerFirstStepsLine3,
          l.helpOptimizerFirstStepsLine4,
        ],
      ),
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
      (
        heading: l.helpFirstStepsHeading,
        doc: null,
        lines: [
          l.helpPlotFirstStepsLine1,
          l.helpPlotFirstStepsLine2,
          l.helpPlotFirstStepsLine3,
          l.helpPlotFirstStepsLine4,
        ],
      ),
      (heading: l.helpPlotDataHeading, doc: null, lines: [l.helpPlotDataLine1]),
      (heading: l.helpPlotExprHeading, doc: null, lines: [l.helpPlotExprLine1]),
      (
        heading: l.helpPlotCursorHeading,
        doc: null,
        lines: [l.helpPlotCursorLine1],
      ),
      (
        heading: l.helpPlotSpectrumHeading,
        doc: '#spectrum-and-power',
        lines: [l.helpPlotSpectrumLine1, l.helpPlotSpectrumLine2],
      ),
      (
        heading: l.helpPlotEdgeHeading,
        doc: '#switching-edges-with-real-mosfets',
        lines: [l.helpPlotEdgeLine1, l.helpPlotEdgeLine2, l.helpPlotEdgeLine3],
      ),
    ],
  ),
  HelpTopic.emc: (
    l.helpEmcTitle,
    [
      (
        heading: l.helpFirstStepsHeading,
        doc: '#conducted-emission-emc',
        lines: [
          l.helpEmcFirstStepsLine1,
          l.helpEmcFirstStepsLine2,
          l.helpEmcFirstStepsLine3,
        ],
      ),
      (
        heading: l.helpEmcReadHeading,
        doc: null,
        lines: [l.helpEmcReadLine1, l.helpEmcReadLine2, l.helpEmcReadLine3],
      ),
      (
        heading: l.helpEmcFilterHeading,
        doc: null,
        lines: [
          l.helpEmcFilterLine1,
          l.helpEmcFilterLine2,
          l.helpEmcFilterLine3,
        ],
      ),
      (
        heading: l.helpEmcRadiatedHeading,
        doc: '#radiated-emission-estimate',
        lines: [
          l.helpEmcRadiatedLine1,
          l.helpEmcRadiatedLine2,
          l.helpEmcRadiatedLine3,
        ],
      ),
      (
        heading: l.helpEmcMeasureHeading,
        doc: null,
        lines: [l.helpEmcMeasureLine1],
      ),
    ],
  ),
  HelpTopic.buck: (
    l.helpBuckTitle,
    [
      (
        heading: l.helpFirstStepsHeading,
        doc: null,
        lines: [
          l.helpBuckFirstStepsLine1,
          l.helpBuckFirstStepsLine2,
          l.helpBuckFirstStepsLine3,
        ],
      ),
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
        heading: l.helpFirstStepsHeading,
        doc: null,
        lines: [
          l.helpMeasurementFirstStepsLine1,
          l.helpMeasurementFirstStepsLine2,
          l.helpMeasurementFirstStepsLine3,
        ],
      ),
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
        heading: l.helpFirstStepsHeading,
        doc: null,
        lines: [
          l.helpSettingsFirstStepsLine1,
          l.helpSettingsFirstStepsLine2,
          l.helpSettingsFirstStepsLine3,
          l.helpSettingsFirstStepsLine4,
        ],
      ),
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
  const HelpPage({super.key, required this.topic, this.onTopic});

  final HelpTopic topic;

  /// Shows a menu with the help pages (the help tab, which stays open); gets the chosen one.
  final void Function(HelpTopic topic)? onTopic;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final (title, sections) = buildHelpPages(l10n)[topic]!;
    final about = TextButton.icon(
      key: const Key('help.about'),
      icon: const Icon(Icons.info_outline),
      label: Text(l10n.aboutButton),
      onPressed: () => showJouleonAbout(context),
    );
    final onTopic = this.onTopic;
    return Scaffold(
      key: Key('help.${topic.name}'),
      appBar: isInPane(context)
          ? null
          : AppBar(title: Text(l10n.helpPageTitle(title)), actions: [about]),
      body: OutlinePage(
        // Another help page starts at its top.
        key: ValueKey(topic),
        padding: const EdgeInsets.all(24),
        children: [
          if (onTopic != null) ...[
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              children: [
                DropdownButton<HelpTopic>(
                  key: const Key('help.topic'),
                  value: topic,
                  items: [
                    for (final MapEntry(key: t, value: (name, _))
                        in buildHelpPages(l10n).entries)
                      DropdownMenuItem(value: t, child: Text(name)),
                  ],
                  onChanged: (t) => onTopic(t ?? topic),
                ),
                about,
              ],
            ),
            const SizedBox(height: 16),
          ],
          _GuideLink(anchor: '', label: l10n.helpGuideFullLabel),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('help.encyclopedia'),
              icon: const Icon(Icons.menu_book_outlined),
              label: Text(l10n.helpEncyclopediaButton),
              onPressed: () => showEncyclopedia(context),
            ),
          ),
          const SizedBox(height: 16),
          for (final s in sections) ...[
            OutlineHeading(s.heading, level: 2),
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

/// Address of the user guide, optionally at [anchor] (e.g. `#9-reports`), as a link that
/// opens the browser ([openExternalProvider]; web: a new tab), with a copy button. If no
/// browser can be opened, the address is copied instead and a message says so.
class _GuideLink extends ConsumerWidget {
  const _GuideLink({required this.anchor, this.label});

  final String anchor;

  /// Text before the address; the generic "user guide" label if `null`.
  final String? label;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final url = '$userGuideUrl$anchor';
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    final l10n = context.l10n;

    Future<void> copy({required bool failed}) async {
      await Clipboard.setData(ClipboardData(text: url));
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(
              failed ? l10n.helpOpenFailedCopied : l10n.helpAddressCopied,
            ),
          ),
        );
      }
    }

    Future<void> open() async {
      final ok = await ref.read(openExternalProvider)(url);
      if (!ok) await copy(failed: true);
    }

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
                Text('${label ?? l10n.helpGuideLabel}: ', style: small),
                Tooltip(
                  message: l10n.helpOpenInBrowserTooltip,
                  child: InkWell(
                    key: Key('help.doc$anchor'),
                    onTap: open,
                    child: Text(
                      url,
                      style: small?.copyWith(
                        color: theme.colorScheme.primary,
                        decoration: TextDecoration.underline,
                        decorationColor: theme.colorScheme.primary,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: l10n.helpCopyAddressTooltip,
            iconSize: 16,
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.copy),
            onPressed: () => copy(failed: false),
          ),
        ],
      ),
    );
  }
}

/// F1: the help of the shown view.
const helpKey = SingleActivator(LogicalKeyboardKey.f1);

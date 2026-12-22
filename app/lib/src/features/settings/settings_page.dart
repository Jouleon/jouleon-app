// Settings screen: the interface language (V23-APP-01), the MCP server hosted by the app
// (P3-APP-06, desktop only), the built-in assistant (P6-APP-01), the user library with the
// datasheet import and the pages shown in the navigation (2.13.1).
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../about.dart';
import '../../developer_pages.dart';
import '../../layout.dart';
import '../../platform.dart';
import '../../shell/app_view.dart' show ViewHost;
import '../../shell/saved_conversations.dart';
import '../assistant/assistant_settings_card.dart';
import '../datasheet/datasheet_import.dart';
import '../mcp/mcp_controller.dart';
import '../workspace/workspace_card.dart';
import 'language_settings.dart';
import 'layout_settings.dart';
import 'tab_settings.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    // Side tabs offer every page all the time: nothing to switch on or off.
    final sideTabs = ViewHost.maybeOf(context) != null;
    // A column in a scroll view instead of a lazy ListView: the cards are few, and all of them
    // stay in the tree (and findable) however far down they are. Every card has the same
    // width (at most [settingsCardWidth]); the most used settings come first.
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: settingsCardWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l10n.settingsTitle,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 16),
              const LanguageCard(),
              const SizedBox(height: 16),
              if (!isPhone(context)) ...[
                const LayoutCard(),
                const SizedBox(height: 16),
              ],
              if (!sideTabs) ...[const TabsCard(), const SizedBox(height: 16)],
              const AssistantSettingsCard(),
              const SizedBox(height: 16),
              // Only the assistant layout has saved conversations.
              if (sideTabs) ...[
                const SavedConversationsCard(),
                const SizedBox(height: 16),
              ],
              const UserLibraryCard(),
              const SizedBox(height: 16),
              // Git workspace (sync, versions, branches); the web demo has no Git.
              if (!kIsWeb) ...[
                const WorkspaceCard(),
                const SizedBox(height: 16),
              ],
              if (isDesktopPlatform)
                const McpSettingsCard()
              else
                Text(
                  l10n.settingsMcpDesktopOnly,
                  key: const Key('settings.desktopOnly'),
                ),
              const SizedBox(height: 16),
              const Align(alignment: Alignment.topLeft, child: AboutButton()),
            ],
          ),
        ),
      ),
    );
  }
}

/// Width of the settings cards (logical pixels); all cards share it.
const settingsCardWidth = 720.0;

/// Choice of the interface language: System / Deutsch / English. Takes effect at once.
class LanguageCard extends ConsumerWidget {
  const LanguageCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final language = ref.watch(languageProvider);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.settingsLanguageLabel,
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            SegmentedButton<AppLanguage>(
              key: const Key('settings.language'),
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                  value: AppLanguage.system,
                  label: Text(l10n.settingsLanguageSystem),
                ),
                ButtonSegment(
                  value: AppLanguage.de,
                  label: Text(l10n.settingsLanguageDe),
                ),
                ButtonSegment(
                  value: AppLanguage.en,
                  label: Text(l10n.settingsLanguageEn),
                ),
              ],
              selected: {language},
              onSelectionChanged: (s) =>
                  ref.read(languageProvider.notifier).set(s.first),
            ),
            const SizedBox(height: 8),
            Text(l10n.settingsLanguageHint, style: theme.textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}

/// Choice of the window layout: classic (navigation rail) or the assistant with side tabs.
/// Takes effect at once; the open project and everything calculated stay.
class LayoutCard extends ConsumerWidget {
  const LayoutCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.settingsLayoutLabel, style: theme.textTheme.titleMedium),
            const SizedBox(height: 12),
            SegmentedButton<AppLayout>(
              key: const Key('settings.layout'),
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                  value: AppLayout.classic,
                  label: Text(l10n.settingsLayoutClassic),
                ),
                ButtonSegment(
                  value: AppLayout.assistant,
                  label: Text(l10n.settingsLayoutAssistant),
                ),
              ],
              selected: {ref.watch(layoutProvider)},
              onSelectionChanged: (s) =>
                  ref.read(layoutProvider.notifier).set(s.first),
            ),
            const SizedBox(height: 8),
            Text(l10n.settingsLayoutHint, style: theme.textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}

/// Choice of the pages shown in the navigation (every page but the settings can be switched
/// off), with a button back to the default (Project, Schematic, Plot). Takes effect at once.
class TabsCard extends ConsumerWidget {
  const TabsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final visible = ref.watch(visibleTabsProvider);
    final controller = ref.read(visibleTabsProvider.notifier);
    // The demo page is offered in debug and profile builds only.
    final devPages = ref.watch(developerPagesProvider);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.settingsTabsLabel,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                TextButton(
                  key: const Key('settings.tabs.reset'),
                  onPressed: controller.reset,
                  child: Text(l10n.settingsTabsReset),
                ),
              ],
            ),
            const SizedBox(height: 4),
            // One switch per row: rows keep their place when one is switched (chips grew
            // with their check mark and moved the next one under the pointer).
            for (final t in AppTab.values)
              if (devPages || t != AppTab.buck)
                SwitchListTile(
                  key: Key('settings.tabs.${t.name}'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  secondary: Icon(appTabIcon(t)),
                  title: Text(appTabLabel(l10n, t)),
                  value: visible.contains(t),
                  onChanged: (on) => controller.setVisible(t, on),
                ),
            const SizedBox(height: 8),
            Text(l10n.settingsTabsHint, style: theme.textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}

/// Switch, port field and connection instructions of the app's MCP server.
class McpSettingsCard extends ConsumerStatefulWidget {
  const McpSettingsCard({super.key});

  @override
  ConsumerState<McpSettingsCard> createState() => _McpSettingsCardState();
}

class _McpSettingsCardState extends ConsumerState<McpSettingsCard> {
  late final TextEditingController _port;

  @override
  void initState() {
    super.initState();
    _port = TextEditingController(text: '${ref.read(mcpProvider).port}');
  }

  @override
  void dispose() {
    _port.dispose();
    super.dispose();
  }

  /// Port from the field, or `null` if it is not 0 … 65535.
  int? get _parsedPort {
    final p = int.tryParse(_port.text.trim());
    return p != null && p >= 0 && p <= maxPort ? p : null;
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(mcpProvider);
    final ctl = ref.read(mcpProvider.notifier);
    // The stored port arrives after the first build (see McpController).
    ref.listen(mcpProvider.select((s) => s.port), (_, port) {
      if (_parsedPort != port) _port.text = '$port';
    });
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final portValid = _parsedPort != null;
    final info = s.info;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile(
              key: const Key('mcp.enabled'),
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.settingsMcpEnableTitle),
              subtitle: Text(l10n.settingsMcpEnableSubtitle),
              value: s.running,
              onChanged: s.busy || (!s.running && !portValid)
                  ? null
                  : ctl.setEnabled,
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: 200,
              child: TextField(
                key: const Key('mcp.port'),
                controller: _port,
                enabled: !s.running && !s.busy,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(
                  labelText: l10n.settingsMcpPortLabel,
                  helperText: s.running
                      ? l10n.settingsMcpPortHelperRunning
                      : l10n.settingsMcpPortHelperIdle,
                  errorText: portValid
                      ? null
                      : l10n.settingsMcpPortError(maxPort),
                ),
                onChanged: (_) {
                  final p = _parsedPort;
                  if (p != null) ctl.setPort(p);
                  setState(() {});
                },
              ),
            ),
            if (s.error != null) ...[
              const SizedBox(height: 12),
              Text(
                l10n.settingsMcpStartFailed(s.error!),
                key: const Key('mcp.error'),
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ],
            if (info != null) ...[
              const SizedBox(height: 16),
              Text(
                l10n.settingsMcpRunningOn,
                style: theme.textTheme.labelLarge,
              ),
              SelectableText(info.url, key: const Key('mcp.url')),
              const SizedBox(height: 12),
              Text(
                l10n.settingsMcpConnectHint,
                style: theme.textTheme.labelLarge,
              ),
              const SizedBox(height: 4),
              _CommandBox(command: claudeAddCommand(info.url, info.token)),
              const SizedBox(height: 12),
              Text(
                l10n.settingsMcpTokenLabel,
                style: theme.textTheme.labelLarge,
              ),
              const SizedBox(height: 4),
              Text(l10n.settingsMcpTokenHint),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: SelectableText(
                      info.token,
                      key: const Key('mcp.token'),
                      style: const TextStyle(fontFamily: 'monospace'),
                    ),
                  ),
                  TextButton.icon(
                    key: const Key('mcp.renewToken'),
                    onPressed: s.busy ? null : ctl.renewToken,
                    icon: const Icon(Icons.autorenew),
                    label: Text(l10n.settingsMcpRenewToken),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CommandBox extends StatelessWidget {
  const _CommandBox({required this.command});

  final String command;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(6),
      ),
      padding: const EdgeInsets.only(left: 12),
      child: Row(
        children: [
          Expanded(
            child: SelectableText(
              command,
              key: const Key('mcp.command'),
              style: const TextStyle(fontFamily: 'monospace'),
            ),
          ),
          IconButton(
            key: const Key('mcp.copy'),
            tooltip: context.l10n.settingsMcpCopyTooltip,
            icon: const Icon(Icons.copy),
            onPressed: () async {
              final copied = context.l10n.settingsMcpCopied;
              await Clipboard.setData(ClipboardData(text: command));
              if (!context.mounted) return;
              ScaffoldMessenger.of(context)
                  .showSnackBar(SnackBar(content: Text(copied)));
            },
          ),
        ],
      ),
    );
  }
}

/// Small status icon for the navigation rail: shown only while the server runs.
class McpStatusIndicator extends ConsumerWidget {
  const McpStatusIndicator({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final info = ref.watch(mcpProvider).info;
    if (info == null) return const SizedBox.shrink();
    return Tooltip(
      message: context.l10n.settingsMcpIndicatorTooltip(info.url),
      child: Icon(
        Icons.hub,
        key: const Key('mcp.indicator'),
        color: Theme.of(context).colorScheme.primary,
      ),
    );
  }
}

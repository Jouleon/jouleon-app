// Settings screen: the MCP server hosted by the app (P3-APP-06, desktop only), the built-in
// assistant (P6-APP-01) and the user library with the datasheet import.
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../about.dart';
import '../../platform.dart';
import '../assistant/assistant_settings_card.dart';
import '../datasheet/datasheet_import.dart';
import '../mcp/mcp_controller.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text('Einstellungen', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 16),
        Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: isDesktopPlatform
                ? const McpSettingsCard()
                : const Text(
                    'Der MCP-Server für KI-Agenten ist nur in der Desktop-App '
                    'verfügbar.',
                    key: Key('settings.desktopOnly'),
                  ),
          ),
        ),
        const SizedBox(height: 16),
        Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: const AssistantSettingsCard(),
          ),
        ),
        const SizedBox(height: 16),
        Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: const UserLibraryCard(),
          ),
        ),
        const SizedBox(height: 16),
        const Align(alignment: Alignment.topLeft, child: AboutButton()),
      ],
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
              title: const Text('MCP-Server aktivieren'),
              subtitle: const Text(
                'KI-Agenten (z. B. Claude Code) lesen das offene Projekt und rufen '
                'Jouleon-Werkzeuge auf. Nur auf diesem Rechner (127.0.0.1) erreichbar, '
                'ohne Anmeldung; Agenten können das Projekt nicht ändern.',
              ),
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
                  labelText: 'Port',
                  helperText: s.running
                      ? 'Zum Ändern Server ausschalten'
                      : '0 = freien Port wählen',
                  errorText: portValid ? null : 'Port 0 … $maxPort',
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
                'Start fehlgeschlagen: ${s.error}',
                key: const Key('mcp.error'),
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ],
            if (info != null) ...[
              const SizedBox(height: 16),
              Text('Läuft auf', style: theme.textTheme.labelLarge),
              SelectableText(info.url, key: const Key('mcp.url')),
              const SizedBox(height: 12),
              Text(
                'In Claude Code verbinden (Ressource jouleon://project/current ist '
                'das hier geöffnete Projekt):',
                style: theme.textTheme.labelLarge,
              ),
              const SizedBox(height: 4),
              _CommandBox(command: claudeAddCommand(info.url)),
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
            tooltip: 'Befehl kopieren',
            icon: const Icon(Icons.copy),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: command));
              if (!context.mounted) return;
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(const SnackBar(content: Text('Befehl kopiert')));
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
      message: 'MCP-Server läuft: ${info.url}',
      child: Icon(
        Icons.hub,
        key: const Key('mcp.indicator'),
        color: Theme.of(context).colorScheme.primary,
      ),
    );
  }
}

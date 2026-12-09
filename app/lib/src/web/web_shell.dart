// App shell of the web demo (v2.5.0): the project workspace (mode 1 loss balance, results,
// sweep, PDF report) under a banner that says what the demo is. The other screens of the app
// (schematic editor, 2D field, magnetics, load profile, optimizer, assistant, settings) are
// desktop and Android only.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../about.dart';
import '../app.dart' show buildProjectResults;
import '../features/project/project_page.dart';
import '../features/settings/language_settings.dart';
import 'browser_file.dart';
import 'web_services.dart';

/// Home of the web demo: banner and project workspace.
class WebDemoShell extends StatelessWidget {
  const WebDemoShell({super.key});

  @override
  Widget build(BuildContext context) => const Column(
    children: [
      WebDemoBanner(),
      Expanded(
        child: ProjectWorkspace(
          resultsBuilder: buildProjectResults,
          appBarActions: [_LanguageMenu(), _AboutButton()],
        ),
      ),
    ],
  );
}

/// "Web demo: same calculation core as the desktop app; everything is calculated in this
/// browser" with links to the benchmark report of the release and to the desktop app.
class WebDemoBanner extends StatelessWidget {
  const WebDemoBanner({super.key, this.openUrl = openInNewTab});

  /// Opens a link; tests replace it.
  final void Function(String url) openUrl;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return Material(
      key: const Key('webDemo.banner'),
      color: scheme.secondaryContainer,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Row(
            children: [
              Icon(Icons.public, size: 18, color: scheme.onSecondaryContainer),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  l10n.webDemoBanner,
                  style: TextStyle(color: scheme.onSecondaryContainer),
                ),
              ),
              const SizedBox(width: 8),
              TextButton.icon(
                key: const Key('webDemo.benchmark'),
                onPressed: () => openUrl(benchmarkReportUrl),
                icon: const Icon(Icons.speed_outlined, size: 18),
                label: Text(l10n.webDemoBenchmark),
              ),
              TextButton.icon(
                key: const Key('webDemo.download'),
                onPressed: () => openUrl(desktopAppDownloadUrl),
                icon: const Icon(Icons.download_outlined, size: 18),
                label: Text(l10n.webDemoDesktopApp),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Interface language of this visit (System / Deutsch / English).
class _LanguageMenu extends ConsumerWidget {
  const _LanguageMenu();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final current = ref.watch(languageProvider);
    return PopupMenuButton<AppLanguage>(
      key: const Key('webDemo.language'),
      tooltip: l10n.settingsLanguageLabel,
      icon: const Icon(Icons.translate),
      initialValue: current,
      onSelected: ref.read(languageProvider.notifier).set,
      itemBuilder: (context) => [
        PopupMenuItem(
          value: AppLanguage.system,
          child: Text(l10n.settingsLanguageSystem),
        ),
        PopupMenuItem(
          value: AppLanguage.de,
          child: Text(l10n.settingsLanguageDe),
        ),
        PopupMenuItem(
          value: AppLanguage.en,
          child: Text(l10n.settingsLanguageEn),
        ),
      ],
    );
  }
}

class _AboutButton extends StatelessWidget {
  const _AboutButton();

  @override
  Widget build(BuildContext context) => IconButton(
    key: const Key('webDemo.about'),
    tooltip: context.l10n.webDemoAbout,
    icon: const Icon(Icons.info_outline),
    onPressed: () => showJouleonAbout(context),
  );
}

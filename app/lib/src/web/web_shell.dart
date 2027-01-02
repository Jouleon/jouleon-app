// App shell of the web demo (v2.5.0, side tabs since v3.5.0, jouleon/jouleon#385): the shell of
// the app with typed commands and the tabs project, results with sweeps, schematic, plot,
// report and help (`webDemoViews`), under a banner that says what the demo is. Free questions are
// answered by a language model in the browser that the visitor loads first (web_model_offer.dart).
// The other views are desktop and Android only.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../about.dart';
import '../features/project/project_controller.dart';
import '../features/schematic/schematic_project.dart'
    show unsavedDrawingProvider;
import '../features/settings/language_settings.dart';
import '../features/settings/theme_settings.dart';
import '../shell/assistant_shell.dart';
import 'browser_file.dart';
import 'web_model_offer.dart';
import 'web_services.dart';

/// Narrower than this (logical px) the banner uses its compact form (short text, icon buttons)
/// and slides away while the page below scrolls down.
const double webDemoCompactWidth = 600;

/// Whether the visit holds something that would be lost: changes of the project, or a drawing in
/// the schematic editor that is not part of it.
final unsavedWorkProvider = Provider<bool>(
  (ref) =>
      ref.watch(projectProvider.select((s) => s.dirty)) ||
      ref.watch(unsavedDrawingProvider),
);

/// Home of the web demo: banner and app shell.
///
/// The banner can be closed with its X or swiped away (sideways or up); it then stays hidden for
/// this visit. On narrow (phone) screens it also slides away while the page scrolls down and
/// comes back at the top of the page.
///
/// The browser asks before the page is reloaded or left with unsaved changes: nothing is stored,
/// and F5, which simulates in the schematic editor, reloads the page elsewhere.
class WebDemoShell extends ConsumerStatefulWidget {
  const WebDemoShell({super.key});

  @override
  ConsumerState<WebDemoShell> createState() => _WebDemoShellState();
}

class _WebDemoShellState extends ConsumerState<WebDemoShell> {
  bool _closed = false;
  bool _scrolledAway = false;
  late final void Function() _stopAsking;

  @override
  void initState() {
    super.initState();
    _stopAsking = askBeforeLeaving(() => ref.read(unsavedWorkProvider));
  }

  @override
  void dispose() {
    _stopAsking();
    super.dispose();
  }

  bool _onScroll(ScrollUpdateNotification n) {
    if (n.metrics.axis != Axis.vertical) return false;
    final compact = MediaQuery.sizeOf(context).width < webDemoCompactWidth;
    final away = compact && n.metrics.pixels > 24 && (n.scrollDelta ?? 0) >= 0;
    final back = n.metrics.pixels <= 0;
    if (away && !_scrolledAway) setState(() => _scrolledAway = true);
    if (back && _scrolledAway) setState(() => _scrolledAway = false);
    return false;
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      ClipRect(
        child: AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
          alignment: Alignment.topCenter,
          child: _closed || _scrolledAway
              ? const SizedBox(width: double.infinity)
              : WebDemoBanner(onClose: () => setState(() => _closed = true)),
        ),
      ),
      Expanded(
        child: NotificationListener<ScrollUpdateNotification>(
          onNotification: _onScroll,
          child: const AssistantShell(
            sidebarActions: [
              WebDemoModelRemove(),
              _LanguageMenu(),
              _ColorThemeMenu(),
              _AboutButton(),
            ],
          ),
        ),
      ),
    ],
  );
}

/// "Web demo: same calculation core as the desktop app; everything is calculated in this
/// browser" with links to the benchmark report of the release and to the desktop app.
///
/// Narrower than [webDemoCompactWidth] it shows a short text in a small font and icon-only
/// buttons. With [onClose] it has an X and can be swiped away sideways or up.
class WebDemoBanner extends StatelessWidget {
  const WebDemoBanner({super.key, this.openUrl = openInNewTab, this.onClose});

  /// Opens a link; tests replace it.
  final void Function(String url) openUrl;

  /// Called when the user closes the banner (X or swipe); null: the banner cannot be closed.
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final onColor = scheme.onSecondaryContainer;
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < webDemoCompactWidth;
        final textStyle =
            (compact
                    ? Theme.of(context).textTheme.bodySmall
                    : Theme.of(context).textTheme.bodyMedium)
                ?.copyWith(color: onColor);
        final dense = compact ? VisualDensity.compact : VisualDensity.standard;
        Widget link(Key key, String url, IconData icon, String label) => compact
            ? IconButton(
                key: key,
                tooltip: label,
                visualDensity: dense,
                iconSize: 18,
                color: onColor,
                onPressed: () => openUrl(url),
                icon: Icon(icon),
              )
            : TextButton.icon(
                key: key,
                onPressed: () => openUrl(url),
                icon: Icon(icon, size: 18),
                label: Text(label),
              );
        Widget banner = Material(
          key: const Key('webDemo.banner'),
          color: scheme.secondaryContainer,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                compact ? 12 : 16,
                compact ? 2 : 6,
                onClose == null ? (compact ? 12 : 16) : 4,
                compact ? 2 : 6,
              ),
              child: Row(
                children: [
                  if (!compact) ...[
                    Icon(Icons.public, size: 18, color: onColor),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: Text(
                      compact ? l10n.webDemoBannerShort : l10n.webDemoBanner,
                      style: textStyle,
                      maxLines: compact ? 2 : null,
                      overflow: compact ? TextOverflow.ellipsis : null,
                    ),
                  ),
                  const SizedBox(width: 4),
                  link(
                    const Key('webDemo.benchmark'),
                    benchmarkReportUrl,
                    Icons.speed_outlined,
                    l10n.webDemoBenchmark,
                  ),
                  link(
                    const Key('webDemo.download'),
                    desktopAppDownloadUrl,
                    Icons.download_outlined,
                    l10n.webDemoDesktopApp,
                  ),
                  if (onClose != null)
                    IconButton(
                      key: const Key('webDemo.close'),
                      tooltip: l10n.webDemoBannerClose,
                      visualDensity: dense,
                      iconSize: 18,
                      color: onColor,
                      onPressed: onClose,
                      icon: const Icon(Icons.close),
                    ),
                ],
              ),
            ),
          ),
        );
        final close = onClose;
        if (close != null) {
          // Swipe sideways (Dismissible) or up (fling) to close.
          banner = GestureDetector(
            onVerticalDragEnd: (d) {
              if ((d.primaryVelocity ?? 0) < -200) close();
            },
            child: Dismissible(
              key: const Key('webDemo.banner.swipe'),
              direction: DismissDirection.horizontal,
              onDismissed: (_) => close(),
              child: banner,
            ),
          );
        }
        return banner;
      },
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

/// Colours of this visit (System / Light / Dark / Future).
class _ColorThemeMenu extends ConsumerWidget {
  const _ColorThemeMenu();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return PopupMenuButton<AppColorTheme>(
      key: const Key('webDemo.theme'),
      tooltip: l10n.settingsThemeLabel,
      icon: const Icon(Icons.palette_outlined),
      initialValue: ref.watch(colorThemeProvider),
      onSelected: ref.read(colorThemeProvider.notifier).set,
      itemBuilder: (context) => [
        for (final t in AppColorTheme.values)
          PopupMenuItem(value: t, child: Text(t.label(l10n))),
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

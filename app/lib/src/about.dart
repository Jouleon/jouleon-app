// About dialog (version, licence, "Report on GitHub" and the log) and the licence notices of bundled third-party code.
//
// Flutter's own packages register their licences in `LicenseRegistry` automatically; the
// notices bundled as assets (llama.cpp, the training data of the part recognition, the report
// fonts) are added by [registerBundledLicenses], so the licence page of the About dialog lists
// everything that ships with the app.
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import 'crash_report.dart';
import 'error_log.dart';
import 'platform_android.dart';
import 'rust/api.dart';

/// Licence notices bundled as assets: (packages, asset path).
const bundledLicenses = [
  (['llama.cpp', 'ggml'], 'assets/licenses/LICENSE-llama.cpp.txt'),
  (
    ['CGHD (training data of the part recognition)'],
    'assets/licenses/NOTICE-CGHD.txt',
  ),
  (['Noto Sans (report font)'], 'assets/fonts/OFL-NotoSans.txt'),
  (['Noto Sans Math (report font)'], 'assets/fonts/OFL-NotoSansMath.txt'),
];

/// Jouleon's own licence, shown on the licence page.
const jouleonLicense =
    '''GNU Affero General Public License v3.0 or later (AGPL-3.0-or-later)

Jouleon – electro-thermal loss simulation for power electronics.
Copyright (C) 2026 Lukas Riegler and the Jouleon contributors.

This program is free software: you can redistribute it and/or modify it under the terms of the
GNU Affero General Public License as published by the Free Software Foundation, either version 3
of the License, or (at your option) any later version, with an additional permission under
section 7 for Google ML Kit, Google Play services and Android AICore.

This program is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY;
without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.

The source code, the full licence text (LICENSE) and the terms of the additional permission and
of the commercial licence (LICENSING.md) are at https://github.com/jouleon/jouleon.
The name "Jouleon" and its logos are not covered by this licence (TRADEMARKS.md).''';

bool _registered = false;

/// Adds Jouleon's own licence and [bundledLicenses] to `LicenseRegistry` (once).
void registerBundledLicenses() {
  if (_registered) return;
  _registered = true;
  LicenseRegistry.addLicense(() async* {
    yield const LicenseEntryWithLineBreaks(['Jouleon'], jouleonLicense);
    for (final (packages, asset) in bundledLicenses) {
      try {
        yield LicenseEntryWithLineBreaks(
          packages,
          await rootBundle.loadString(asset),
        );
      } catch (_) {
        // A missing asset must not break the licence page.
      }
    }
  });
}

/// App version: the version of the Rust core, which is the release version of Jouleon.
String appVersion() {
  try {
    return coreVersion();
  } catch (_) {
    return '?';
  }
}

/// Shows the About dialog with version, licence and the button to the licence page.
void showJouleonAbout(BuildContext context) {
  registerBundledLicenses();
  showAboutDialog(
    context: context,
    applicationName: 'Jouleon',
    applicationVersion: context.l10n.aboutVersion(appVersion()),
    applicationIcon: const Icon(Icons.bolt, size: 40),
    applicationLegalese: context.l10n.aboutLegalese,
    children: [
      const SizedBox(height: 12),
      Text(context.l10n.aboutLicenseHint, key: const Key('about.licenseHint')),
      const SizedBox(height: 12),
      // Report a problem from every platform, also without an error (pre-filled GitHub issue).
      Text(context.l10n.aboutReportHint, key: const Key('about.reportHint')),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          OutlinedButton.icon(
            key: const Key('about.report'),
            icon: const Icon(Icons.bug_report_outlined),
            label: Text(context.l10n.errorDialogReportButton),
            onPressed: () => reportProblem(context, ErrorReporter.instance),
          ),
          if (ErrorReporter.instance.log.file != null && canShareLog)
            OutlinedButton.icon(
              key: const Key('about.shareLog'),
              icon: const Icon(Icons.description_outlined),
              label: Text(
                AndroidPlatform.available
                    ? context.l10n.errorDialogShareLogButton
                    : context.l10n.errorDialogOpenLogFolderButton,
              ),
              onPressed: () =>
                  shareOrOpenLog(context, ErrorReporter.instance.log),
            ),
        ],
      ),
    ],
  );
}

/// "About Jouleon" button.
class AboutButton extends StatelessWidget {
  const AboutButton({super.key});

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    key: const Key('about.open'),
    icon: const Icon(Icons.info_outline),
    label: Text(context.l10n.aboutButton),
    onPressed: () => showJouleonAbout(context),
  );
}

// About dialog (version, licence) and the licence notices of bundled third-party code.
//
// Flutter's own packages register their licences in `LicenseRegistry` automatically; the
// notices bundled as assets (llama.cpp, the report fonts) are added by
// [registerBundledLicenses], so the licence page of the About dialog lists everything that
// ships with the app.
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';

import 'rust/api.dart';

/// Licence notices bundled as assets: (packages, asset path).
const bundledLicenses = [
  (['llama.cpp', 'ggml'], 'assets/licenses/LICENSE-llama.cpp.txt'),
  (['Noto Sans (report font)'], 'assets/fonts/OFL-NotoSans.txt'),
  (['Noto Sans Math (report font)'], 'assets/fonts/OFL-NotoSansMath.txt'),
];

/// Jouleon's own licence, shown on the licence page.
const jouleonLicense = '''MIT License

Jouleon – electro-thermal loss simulation for power electronics.
The full licence text is the file LICENSE in the Jouleon source repository.''';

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
    applicationVersion: 'Version ${appVersion()}',
    applicationIcon: const Icon(Icons.bolt, size: 40),
    applicationLegalese:
        '© Jouleon-Autoren, MIT-Lizenz.\n'
        'Elektrothermische Verlustsimulation für Leistungselektronik. Alle Zahlen '
        'kommen aus dem Rust-Rechenkern; Bibliotheksteile „example-*“ sind '
        'Beispielteile ohne echtes Datenblatt.',
    children: const [
      SizedBox(height: 12),
      Text(
        '„Lizenzen anzeigen“ listet die Lizenzen aller mitgelieferten '
        'Bibliotheken (Flutter-Pakete, llama.cpp, Schriften).',
        key: Key('about.licenseHint'),
      ),
    ],
  );
}

/// "Über Jouleon" button.
class AboutButton extends StatelessWidget {
  const AboutButton({super.key});

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    key: const Key('about.open'),
    icon: const Icon(Icons.info_outline),
    label: const Text('Über Jouleon'),
    onPressed: () => showJouleonAbout(context),
  );
}

// Start page of the project workspace: open a bundled example, start a new project, and the
// guided steps topology → parts → cooling → calculate → report.
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// One bundled example project (`assets/examples/`, a copy of `examples/projects/`).
class ExampleProject {
  const ExampleProject({
    required this.id,
    required this.title,
    required this.description,
  });

  /// File name without extension, e.g. `buck-inductor`.
  final String id;
  final String title;
  final String description;

  /// Asset path of the `.jouleon` file.
  String get asset => 'assets/examples/$id.jouleon';
}

/// The examples of the start page, in display order.
const exampleProjects = [
  ExampleProject(
    id: 'buck-inductor',
    title: 'Buck 48 V → 12 V mit Speicherdrossel',
    description:
        '20 A, 200 kHz, zwei Si-MOSFETs je Bauteil gekühlt; Ferritkern mit '
        'Folienwicklung (Kern- und Wicklungsverluste).',
  ),
  ExampleProject(
    id: 'half-bridge',
    title: 'SiC-Halbbrücke 800 V → 400 V',
    description: '20 A, 50 kHz, zwei SiC-MOSFETs.',
  ),
  ExampleProject(
    id: 'b6-heatsink',
    title: 'B6-Wechselrichter auf gemeinsamem Kühlkörper',
    description:
        '600 V, 100 A Scheitelwert, 16 kHz; sechs IGBTs und sechs Dioden auf '
        'einem Kühlkörper.',
  ),
  ExampleProject(
    id: 'user-component',
    title: 'Buck mit eigenem Bauteil im Projekt',
    description:
        '48 V → 12 V, 20 A, 200 kHz; der High-Side-Schalter ist ein eigenes '
        'Bauteil, das in der Projektdatei gespeichert ist (wie ein Teil aus dem '
        'Datenblatt-Import).',
  ),
  ExampleProject(
    id: 'buck-drive-cycle',
    title: 'Buck mit 10-Minuten-Fahrzyklus (Lastprofil)',
    description:
        '48 V → 12 V auf gemeinsamem Kühlkörper; Laststrom und Umgebung folgen '
        'einem Lastprofil (Seite „Lastprofil“, Simulationsmodus 4).',
  ),
  ExampleProject(
    id: 'buck-optimizer',
    title: 'Buck: Schaltfrequenz optimieren',
    description:
        'Gesamtverlust über f_sw minimieren mit T_j ≤ 125 °C (Seite '
        '„Optimierer“).',
  ),
  ExampleProject(
    id: 'buck-inductor-design',
    title: 'Buck mit Drosselauslegung (EE-Kern)',
    description:
        'EE-Kern mit Luftspalt und Runddraht; L, B̂, Verluste und ΔT auf der '
        'Seite „Magnetik“.',
  ),
];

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

/// The guided steps, each with its icon.
const startSteps = [
  (
    Icons.account_tree_outlined,
    'Topologie wählen',
    'Datei › Neu… oder ein Beispiel öffnen: Buck, Halbbrücke oder B6.',
  ),
  (
    Icons.memory,
    'Bauteile wählen',
    'Links unter „Bauteile“ je Platz ein Bibliotheksteil; beim B6 alle zwölf '
        'Plätze auf einmal über „B6 aus einem IGBT + einer Diode“.',
  ),
  (
    Icons.ac_unit,
    'Kühlung festlegen',
    'Unter „Thermik“: je Bauteil oder gemeinsamer Kühlkörper, mit '
        'Wärmewiderständen in K/W.',
  ),
  (
    Icons.play_arrow,
    'Berechnen',
    '„Berechnen“ (Strg+Enter) zeigt hier Verlustbilanz, T_j und den '
        'Parameter-Sweep.',
  ),
  (
    Icons.picture_as_pdf_outlined,
    'Bericht',
    '„Bericht als PDF exportieren…“ über der Verlustbilanz.',
  ),
];

/// The start page. [onOpenExample] gets the example's file text, [onNew] starts the
/// "new project" dialog.
class StartPanel extends ConsumerStatefulWidget {
  const StartPanel({
    super.key,
    required this.onOpenExample,
    required this.onNew,
  });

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
                  'Willkommen bei Jouleon',
                  style: theme.textTheme.headlineSmall,
                ),
              ),
              TextButton.icon(
                key: const Key('start.close'),
                onPressed: ref.read(startVisibleProvider.notifier).hide,
                icon: const Icon(Icons.close),
                label: const Text('Schließen'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            'Elektrothermische Verlustrechnung für Leistungselektronik. '
            'Ein Beispiel öffnen oder ein neues Projekt anlegen.',
          ),
          const SizedBox(height: 20),
          Text('Beispiel öffnen', style: theme.textTheme.titleMedium),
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
                                    e.title,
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
                              e.description,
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
            label: const Text('Neues Projekt …'),
          ),
          const SizedBox(height: 24),
          Text('So geht’s', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          for (final (i, (icon, title, text)) in startSteps.indexed)
            ListTile(
              key: Key('start.step.$i'),
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(child: Icon(icon, size: 20)),
              title: Text('${i + 1}. $title'),
              subtitle: Text(text),
            ),
        ],
      ),
    );
  }
}

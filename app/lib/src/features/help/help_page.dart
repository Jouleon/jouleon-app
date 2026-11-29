// Help pages ("?"), one per screen of the navigation rail, in German.
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Screen a help page belongs to (same order as the navigation rail).
enum HelpTopic { project, field, plot, buck, settings }

/// One section of a help page: heading and paragraphs (lines starting with "• " are list
/// items).
typedef HelpSection = ({String heading, List<String> lines});

/// Title and sections of each help page.
const Map<HelpTopic, (String, List<HelpSection>)> helpPages = {
  HelpTopic.project: (
    'Projekt',
    [
      (
        heading: 'In fünf Schritten zum Bericht',
        lines: [
          '• Topologie: Datei › Neu… (Strg+N) wählt Buck, Halbbrücke oder '
              'B6-Wechselrichter; oder ein Beispiel auf der Startseite öffnen.',
          '• Arbeitspunkt: Spannungen, Ströme und Schaltfrequenz eingeben. Zahlen '
              'nehmen SI-Präfixe an (200k, 4.7µ, 10m). Beim Buck wird entweder '
              'ΔI_L oder L vorgegeben; mit L berechnet der Rechenkern ΔI_L.',
          '• Bauteile: je Platz ein Bibliotheksteil. Beim B6 setzt „B6 aus einem '
              'IGBT + einer Diode“ alle zwölf Plätze auf einmal; danach bleibt '
              'jeder Platz einzeln änderbar. Teile „example-*“ sind Beispielteile '
              'ohne echtes Datenblatt.',
          '• Kühlung: je Bauteil (R_th Gehäuse → Umgebung) oder gemeinsamer '
              'Kühlkörper (R_th Gehäuse → Kühlkörper und Kühlkörper → Umgebung).',
          '• Berechnen (Strg+Enter): rechts erscheinen Verlustbilanz, '
              'Sperrschichttemperaturen und Parameter-Sweep; „Bericht als PDF '
              'exportieren…“ speichert alles als PDF.',
        ],
      ),
      (
        heading: 'Eingaben',
        lines: [
          'Fährt die Maus über ein Eingabefeld, zeigt ein Hinweis Bedeutung, Einheit '
              'und gültigen Bereich. Alle Werte sind SI-Einheiten, Temperaturen in °C. '
              'Ungültige Eingaben meldet das rote Feld oben; „Berechnen“ ist dann '
              'gesperrt.',
        ],
      ),
      (
        heading: 'Ergebnisse und Hinweise',
        lines: [
          'Alle Zahlen kommen aus dem Rust-Rechenkern. „Hinweise zur Gültigkeit“ '
              'erscheinen, wenn ein Modell außerhalb seines Bereichs genutzt wird '
              '(z. B. Kernverluste außerhalb des Steinmetz-Fitbereichs oder Buck im '
              'Lückbetrieb); die Werte werden trotzdem berechnet.',
          'Der Sweep rechnet einen Parameter von „Von“ bis „Bis“ (Von < Bis).',
          'Modi: „Analytisch“ (schnell), „Schaltzyklus“ (Zeitbereich) und '
              '„Eingeschwungen“ (Shooting); die beiden letzten lassen sich abbrechen.',
        ],
      ),
      (
        heading: 'Dateien',
        lines: [
          'Strg+O öffnet, Strg+S speichert, Strg+Umschalt+S speichert unter. Projekte '
              'sind .jouleon-Dateien (JSON); ältere Formatversionen werden beim Öffnen '
              'übernommen.',
        ],
      ),
    ],
  ),
  HelpTopic.field: (
    'Feld 2D',
    [
      (
        heading: 'Vorlagen',
        lines: [
          'Wirbelstrom-Vorlagen (Runddraht, Folienwicklung, …) zeigen Stromdichte, '
              'Verlustdichte oder Flussdichte und die Feldlinien (Linien gleichen '
              'Vektorpotentials A_z). Elektrostatik-Vorlagen (Koax, Mikrostreifen) '
              'liefern C\', beim Mikrostreifen auch ε_eff und Z0, und zeigen die '
              'Äquipotentiallinien.',
        ],
      ),
      (
        heading: 'Rechnen und Abbrechen',
        lines: [
          'Die Rechnung läuft im Rust-Kern; der Fortschrittsbalken zeigt den Anteil '
              'der erledigten Arbeit. „Abbrechen“ stoppt die Rechnung im Kern.',
          'Bild: Mausrad zoomt, Ziehen verschiebt, Doppelklick zeigt alles. '
              '„Feldlinien“ blendet die Linien ein oder aus.',
        ],
      ),
      (
        heading: 'In das Projekt übernehmen',
        lines: [
          'Der R_ac(f)-Sweep liefert F_R(f); „In Projekt übernehmen“ schreibt die '
              'Tabelle (oder bei der Folienwicklung die Feldrechnung selbst) in die '
              'Drossel des geöffneten Buck-Projekts.',
        ],
      ),
    ],
  ),
  HelpTopic.plot: (
    'Plot',
    [
      (
        heading: 'Plot-Prototyp',
        lines: [
          'Zeigt ein Demo-Signal mit vielen Abtastwerten. Mausrad zoomt, Ziehen '
              'verschiebt; die Daten werden im Rust-Kern auf die Bildschirmbreite '
              'reduziert.',
        ],
      ),
    ],
  ),
  HelpTopic.buck: (
    'Buck (Demo)',
    [
      (
        heading: 'Schnellrechnung',
        lines: [
          'Verluste eines synchronen Buck mit einem Bibliotheks-MOSFET, ohne '
              'Projektdatei. Für vollständige Rechnungen mit Kühlung, Drossel und '
              'Bericht die Seite „Projekt“ verwenden.',
        ],
      ),
    ],
  ),
  HelpTopic.settings: (
    'Einstellungen',
    [
      (
        heading: 'MCP-Server',
        lines: [
          'Startet einen lokalen MCP-Server, über den ein KI-Assistent die '
              'Jouleon-Werkzeuge aufruft. Der Assistent rechnet nie selbst; alle Zahlen '
              'kommen aus dem Rechenkern. Der Server lauscht nur auf diesem Rechner.',
        ],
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
    final (title, sections) = helpPages[topic]!;
    return Scaffold(
      key: Key('help.${topic.name}'),
      appBar: AppBar(title: Text('Hilfe: $title')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          for (final s in sections) ...[
            Text(s.heading, style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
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
    tooltip: 'Hilfe zu dieser Seite (F1)',
    icon: const Icon(Icons.help_outline),
    onPressed: () => open(context, topic),
  );
}

/// F1, the shortcut of [HelpButton].
const helpKey = SingleActivator(LogicalKeyboardKey.f1);

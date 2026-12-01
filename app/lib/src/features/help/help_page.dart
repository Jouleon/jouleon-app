// Help pages ("?"), one per screen of the navigation rail, in German.
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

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
  settings,
}

/// Online address of the user guide (`docs/user/README.md` of the Jouleon repository).
const userGuideUrl =
    'https://github.com/lki1354/Jouleon/blob/main/docs/user/README.md';

/// One section of a help page: heading, paragraphs (lines starting with "• " are list
/// items) and the anchor of the matching section of the user guide (`docs/user/README.md`).
typedef HelpSection = ({String heading, List<String> lines, String? doc});

/// Title and sections of each help page.
const Map<HelpTopic, (String, List<HelpSection>)> helpPages = {
  HelpTopic.project: (
    'Projekt',
    [
      (
        heading: 'In fünf Schritten zum Bericht',
        doc: '#2-first-project',
        lines: [
          '• Topologie: Datei › Neu… (Strg+N) wählt Buck, Halbbrücke oder '
              'B6-Wechselrichter; oder ein Beispiel auf der Startseite öffnen '
              '(Datei › Startseite).',
          '• Arbeitspunkt: Spannungen, Ströme und Schaltfrequenz eingeben. Zahlen '
              'nehmen SI-Präfixe an (200k, 4.7µ, 10m). Beim Buck wird entweder '
              'ΔI_L oder L vorgegeben; mit L berechnet der Rechenkern ΔI_L.',
          '• Bauteile: je Platz ein Bauteil. Beim B6 setzt „B6 aus einem '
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
        doc: '#3-topologies',
        lines: [
          'Fährt die Maus über ein Eingabefeld, zeigt ein Hinweis Bedeutung, Einheit '
              'und gültigen Bereich. Alle Werte sind SI-Einheiten, Temperaturen in °C. '
              'Ungültige Eingaben meldet das rote Feld oben; „Berechnen“ ist dann '
              'gesperrt.',
        ],
      ),
      (
        heading: 'Eigene Bauteile',
        doc: '#using-your-own-parts-in-a-project',
        lines: [
          'Die Bauteilauswahl zeigt die eingebaute Bibliothek, Teile aus der eigenen '
              'Bibliothek („eigene Bibliothek“, aus dem Datenblatt-Import unter '
              'Einstellungen) und im Projekt gespeicherte Teile („eigenes Bauteil“).',
          'Wird ein Teil der eigenen Bibliothek gewählt, kopiert Jouleon es in die '
              'Projektdatei. Unter der Auswahl stehen Herkunft und Datenblatt-Quelle. '
              'So rechnet das Projekt auch auf einem anderen Rechner gleich.',
          'Das Projekt behält seine Kopie, auch wenn das Teil in der Bibliothek '
              'später geändert wird. Nicht mehr benutzte Kopien entfallen beim '
              'Speichern.',
        ],
      ),
      (
        heading: 'Drossel',
        doc: '#7-inductor',
        lines: [
          'Beim Buck lässt sich eine Speicherdrossel mit Kern (Bibliotheksmaterial '
              'oder eigene Steinmetz-Parameter), Wicklung und Wärmepfad angeben. '
              'F_R(f) der Wicklung kommt aus einer Tabelle, nach Dowell oder aus der '
              'Feldrechnung der Seite „Feld 2D“.',
        ],
      ),
      (
        heading: 'Ergebnisse und Hinweise',
        doc: '#6-results-warnings-and-parameter-sweep',
        lines: [
          'Alle Zahlen kommen aus dem Rust-Rechenkern. „Hinweise zur Gültigkeit“ '
              'erscheinen, wenn ein Modell außerhalb seines Bereichs genutzt wird '
              '(z. B. Kernverluste außerhalb des Steinmetz-Fitbereichs oder Buck im '
              'Lückbetrieb); die Werte werden trotzdem berechnet.',
          'Der Sweep rechnet einen Parameter von „Von“ bis „Bis“ (Von < Bis).',
          'Modi: „Analytisch“ (schnell), „Schaltzyklus“ (Zeitbereich) und '
              '„Eingeschwungen“ (Shooting); die beiden letzten lassen sich abbrechen '
              'und zeigen die Kurvenformen einer Periode.',
        ],
      ),
      (
        heading: 'Bericht',
        doc: '#9-reports',
        lines: [
          '„Bericht als PDF exportieren…“ speichert Eingaben, Bauteile mit Herkunft, '
              'Verlustbilanz, Hinweise und die Sweep-Kurven als PDF.',
        ],
      ),
      (
        heading: 'Assistent',
        doc: '#11-assistant-and-models',
        lines: [
          'Strg+Umschalt+A öffnet den Assistenten. Er kennt das geöffnete Projekt '
              '(auch ungespeicherte Änderungen) und beantwortet Fragen dazu mit den '
              'Rechenwerkzeugen von Jouleon; er rechnet nie selbst und ändert das '
              'Projekt nicht. Einschalten unter Einstellungen › Assistent.',
        ],
      ),
      (
        heading: 'Dateien',
        doc: '#13-files-and-folders',
        lines: [
          'Strg+O öffnet, Strg+S speichert, Strg+Umschalt+S speichert unter. Projekte '
              'sind .jouleon-Dateien (JSON, Format 7); ältere Formatversionen werden '
              'beim Öffnen übernommen. Eine Datei einer neueren Jouleon-Version wird '
              'nicht geöffnet: dann Jouleon aktualisieren.',
        ],
      ),
    ],
  ),
  HelpTopic.field: (
    'Feld 2D',
    [
      (
        heading: 'Vorlagen',
        doc: '#8-field-page-2d',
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
        doc: '#8-field-page-2d',
        lines: [
          'Die Rechnung läuft im Rust-Kern; der Fortschrittsbalken zeigt den Anteil '
              'der erledigten Arbeit. „Abbrechen“ stoppt die Rechnung im Kern.',
          'Bild: Mausrad zoomt, Ziehen verschiebt, Doppelklick zeigt alles. '
              '„Feldlinien“ blendet die Linien ein oder aus.',
        ],
      ),
      (
        heading: 'In das Projekt übernehmen',
        doc: '#8-field-page-2d',
        lines: [
          'Der R_ac(f)-Sweep liefert F_R(f); „In Projekt übernehmen“ schreibt die '
              'Tabelle (oder bei der Folienwicklung die Feldrechnung selbst) in die '
              'Drossel des geöffneten Buck-Projekts.',
        ],
      ),
      (
        heading: 'Thermisch (Wärmeleitung F6)',
        doc: '#8-field-page-2d',
        lines: [
          'Vorlagen „Isolierter Runddraht“ und „Stromschiene auf Platte“ mit '
              'Wärmeleitfähigkeiten λ in W/(m·K), Konvektion h in W/(m²·K) zur '
              'Umgebungstemperatur T_amb und (Stromschiene) einem Kühlkörper T_KK.',
          '• Wärmequelle q: gleichmäßige Quellendichte im Leiter in W/m³.',
          '• Aus Verlusten: die Verlustdichte einer Wirbelstromrechnung (F3) für '
              'I_eff bei f auf dem Netz des Modells, mit A = 0 am Außenrand.',
          '• Elektrothermisch: dasselbe mit σ(T) = σ_20/(1 + α·(T − 20 °C)) bei der '
              'mittleren Leitertemperatur, iteriert bis zum Gleichgewicht.',
          'Ergebnis: Temperaturbild mit Isothermen, T_max, T_min, mittlere '
              'Leitertemperatur und der Wärmestrom je Rand in W/m.',
        ],
      ),
      (
        heading: 'Transient (F5)',
        doc: '#8-field-page-2d',
        lines: [
          'Koax-Schleife (Litze) oder massiver Runddraht im Zeitbereich: Strom als '
              'Sinus oder Sprung vorgegeben, oder ein Spannungssprung über einen '
              'Vorwiderstand R. Gezeigt werden i(t), v(t), die ohmschen Verluste P(t) '
              'und die magnetische Energie W_mag(t); die Kurven werden im Rust-Kern auf '
              'die Bildschirmbreite reduziert.',
          'Zeitschritt h und Endzeit bestimmen die Zahl der Schritte. Auf '
              'Mobilgeräten sind Schritte und Netzgröße begrenzt; große Rechnungen '
              'laufen am Desktop.',
        ],
      ),
      (
        heading: 'Geometrie-Editor',
        doc: '#8-field-page-2d',
        lines: [
          'Eigene Querschnitte aus Rechtecken, Kreisen und Polygonen (Koordinaten '
              'in m, SI-Präfixe wie 1.5m erlaubt). Jede Form hat ein Material '
              '(ohne Material: Hohlraum), kann Leiter einer Spule sein (Richtung +z '
              'oder −z) und Elektrode oder Masse für die Kapazitätsrechnung.',
          'Formen dürfen ineinander liegen, sich aber nicht teilweise überlappen. '
              'Genau eine Form muss alle anderen umschließen, oder die Luftbox ist an.',
          'Die Vorschau zeigt die Eingabe sofort; der Rechenkern prüft das Modell '
              'kurz nach jeder Änderung und meldet Fehler unter der betroffenen Form.',
          "Rechnen: L' (F2, alle Spulen), R' und L' einer Spule bei f (F3) oder "
              "C' der Elektroden (F4), jeweils mit Feldbild. F2/F3 brauchen den Rand "
              'A = 0 an einer Form oder die Luftbox.',
          '„Speichern unter…“ und „Öffnen…“ lesen und schreiben das Modell als '
              'JSON-Datei (Format von jouleon-fem2d, Version 1).',
        ],
      ),
      (
        heading: 'Gmsh-Import',
        doc: '#8-field-page-2d',
        lines: [
          'Netze aus Gmsh (.msh, ASCII 4.1 oder 2.2) werden mit der gewählten '
              'Einheit eingelesen. Die Vorschau zeigt das Netz und die 2D-Gruppen; '
              'je Gruppe Dielektrikum (ε_r), Elektrode (U) oder Masse wählen und '
              "„C' berechnen (F4)“ rechnet die Kapazitätsmatrix und das Feldbild.",
        ],
      ),
    ],
  ),
  HelpTopic.schematic: (
    'Schaltplan',
    [
      (
        heading: 'Zeichnen',
        doc: '#15-schematic-editor',
        lines: [
          '• Symbol wählen (links oder Taste: 1 R, 2 C, 3 L, 4 U-Quelle, 5 I-Quelle, '
              '6 MOSFET, 7 Diode, G Masse, L Netzname, P Messpunkt) und in die Fläche '
              'klicken. R dreht um 90°, M spiegelt, Esc beendet das Platzieren.',
          '• Leitung (W): Klicks setzen Ecken, die Leitung läuft immer waagrecht und '
              'senkrecht im Raster. Sie endet auf einem Pin oder einer anderen Leitung, '
              'mit Doppelklick, Enter oder Esc.',
          '• Leitungen, die sich nur kreuzen, sind nicht verbunden; ein '
              'Verbindungspunkt (J) verbindet sie. Ein Leitungsende auf einer anderen '
              'Leitung (T-Stück) verbindet immer.',
          '• Netznamen mit gleichem Namen sind ein Netz; „0“ oder „gnd“ ist Masse. '
              'Ein Messpunkt zeigt die Spannung seines Netzes im Ergebnis.',
        ],
      ),
      (
        heading: 'Bearbeiten',
        doc: '#15-schematic-editor',
        lines: [
          'Klick wählt aus, Umschalt+Klick ergänzt, Ziehen aus der leeren Fläche wählt '
              'per Rahmen, Ziehen eines ausgewählten Objekts verschiebt (Pfeiltasten: '
              'um ein Raster). Entf löscht, Strg+C/X/V kopiert, schneidet aus, fügt ein, '
              'Strg+A wählt alles, Strg+Z/Strg+Y macht rückgängig und wiederholt.',
          'Rechte oder mittlere Maustaste verschiebt die Ansicht, das Mausrad zoomt, '
              'F passt den ganzen Plan ein.',
          'Touch (Android, Tablet): Tippen wirkt wie ein Klick, Doppeltippen beendet '
              'eine Leitung. Ein Finger auf einem Bauteil verschiebt es, sonst die '
              'Ansicht; zwei Finger zoomen. ✓ beendet die Leitung, ✕ bricht ab. '
              'Eigenschaften und Simulation liegen unten in eigenen Ansichten.',
          'Rechts stehen die Werte des gewählten Symbols. Zahlen nehmen SI-Präfixe an '
              '(1k, 4.7µ, 10m); gespeichert wird in SI-Einheiten. Fehler der Prüfung '
              'markiert der Plan rot am Symbol; ein Klick in der Liste wählt es aus.',
        ],
      ),
      (
        heading: 'Simulieren',
        doc: '#15-schematic-editor',
        lines: [
          '„Transient“ rechnet von 0 bis zur Endzeit, „Eingeschwungen“ sucht den '
              'periodisch eingeschwungenen Zustand (Periode: aus der ersten '
              'Schaltfrequenz oder eingeben). F5 startet. Die Kurven der Messpunkte '
              'erscheinen im Plot, darunter die mittlere Leistung jedes Elements.',
          'Alle Zahlen kommen aus dem Rust-Rechenkern; der Plan wird dort in eine '
              'Netzliste übersetzt.',
        ],
      ),
      (
        heading: 'Dateien',
        doc: '#15-schematic-editor',
        lines: [
          'Strg+O öffnet, Strg+S speichert Schaltpläne als .jsch.json. Eine '
              'SPICE-Netzliste lässt sich importieren (die Symbole werden automatisch '
              'platziert) und exportieren.',
          'Auf schmalen Bildschirmen zeigt die Seite den Plan nur an.',
        ],
      ),
    ],
  ),
  HelpTopic.magnetics: (
    'Magnetik',
    [
      (
        heading: 'Drossel auslegen',
        doc: '#16-magnetics-designer',
        lines: [
          'Für die Speicherdrossel eines Buck-Projekts: Kern aus der Bibliothek, '
              'Material (Bibliothek oder eigene Steinmetz-Werte mit μ_r und B_sat), '
              'Luftspalt und Leiter (Runddraht, Folie, Litze) eingeben.',
          '„Bewerten“ zeigt L, B̂, Sättigungsreserve, Kern- und Wicklungsverluste, '
              'ΔT und Füllfaktor. Alle Zahlen kommen aus dem Rechenkern.',
          '„Vorschlag“ sucht Windungszahl und Luftspalt für ein Ziel-L; ein Kandidat '
              'wird erst nach Bestätigung der Änderungen übernommen.',
          '„R_ac aus 2D-Feld“ öffnet die Seite Feld 2D: dort F_R(f) rechnen und '
              '„In Projekt übernehmen“; der Entwurf nutzt dann diese Tabelle.',
        ],
      ),
    ],
  ),
  HelpTopic.mission: (
    'Lastprofil',
    [
      (
        heading: 'Simulationsmodus 4: Lastprofil',
        doc: '#17-load-profiles-mode-4',
        lines: [
          'Ein Lastprofil ist eine Zeitreihe von Projektparametern (z. B. '
              'Laststrom, Umgebungstemperatur). Tabelle bearbeiten oder CSV '
              'importieren: Kopfzeile „time [s];load_current [A];…“, Trennzeichen „;“.',
          '„Profil rechnen“ simuliert T_j(t) und P(t) aller Halbleiter; die Rechnung '
              'läuft im Hintergrund und kann abgebrochen werden. Die Rainflow-Tabelle '
              'zeigt die größten Temperaturzyklen ΔT_j.',
        ],
      ),
    ],
  ),
  HelpTopic.optimizer: (
    'Optimierer',
    [
      (
        heading: 'Parameter optimieren',
        doc: '#18-optimizer',
        lines: [
          '1 bis 3 Projektparameter mit Grenzen wählen, Ziel (Gesamtverlust, '
              'Wirkungsgrad, max. T_j) und optional Grenzwerte (T_j,max, B̂_max).',
          '„Raster rechnen“ wertet ein Gitter aus (bei zwei Parametern als '
              'Heatmap). „Optimieren“ sucht den besten Punkt.',
          '„Besten Punkt übernehmen“ zeigt alle Änderungen am Projekt und übernimmt '
              'sie erst nach Bestätigung. Rechnungen sind abbrechbar.',
        ],
      ),
    ],
  ),
  HelpTopic.plot: (
    'Plot',
    [
      (
        heading: 'Plot-Prototyp',
        doc: null,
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
        doc: null,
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
        doc: '#12-mcp-server-for-ai-agents',
        lines: [
          'Startet einen lokalen MCP-Server, über den ein KI-Assistent die '
              'Jouleon-Werkzeuge aufruft. Der Assistent rechnet nie selbst; alle Zahlen '
              'kommen aus dem Rechenkern. Der Server lauscht nur auf diesem Rechner.',
        ],
      ),
      (
        heading: 'Assistent und Modelle',
        doc: '#11-assistant-and-models',
        lines: [
          'Standardmäßig aus. „Lokales Modell“ rechnet auf diesem Rechner (keine '
              'Daten verlassen ihn); „Empfohlene Modelle“ lädt ein Modell mit '
              'Prüfsumme. „Cloud“ nutzt einen eigenen API-Schlüssel und erst nach '
              'Zustimmung; gesendet werden Gespräch, Werkzeugergebnisse und das '
              'geöffnete Projekt.',
        ],
      ),
      (
        heading: 'Datenblatt-Import und eigene Bibliothek',
        doc: '#10-datasheet-import-and-your-own-part-library',
        lines: [
          '„Datenblatt importieren …“ liest ein PDF und schlägt Werte mit Seite und '
              'Zitat vor. Nichts wird ohne Bestätigung gespeichert. Gespeicherte Teile '
              'sind danach in jedem Projekt unter „Bauteile“ wählbar.',
        ],
      ),
      (
        heading: 'Fehlerprotokoll, Version und Lizenzen',
        doc: '#14-troubleshooting',
        lines: [
          'Unerwartete Fehler zeigt Jouleon mit „Details“ an; „Details kopieren“ '
              'kopiert den Text für eine Fehlermeldung. Alle Fehler stehen zusätzlich '
              'in logs/jouleon.log im Datenordner (rotiert, höchstens vier Dateien).',
          '„Über Jouleon“ zeigt Version und Lizenzen aller mitgelieferten '
              'Bibliotheken.',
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
      appBar: AppBar(
        title: Text('Hilfe: $title'),
        actions: [
          TextButton.icon(
            key: const Key('help.about'),
            icon: const Icon(Icons.info_outline),
            label: const Text('Über Jouleon'),
            onPressed: () => showJouleonAbout(context),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const _GuideLink(anchor: '', label: 'Ausführliche Anleitung'),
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
  const _GuideLink({required this.anchor, this.label = 'Anleitung'});

  final String anchor;
  final String label;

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
                Text('$label: ', style: small),
                SelectableText(url, key: Key('help.doc$anchor'), style: small),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Adresse kopieren',
            iconSize: 16,
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.copy),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: url));
              if (context.mounted) {
                ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                  const SnackBar(content: Text('Adresse kopiert')),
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
    tooltip: 'Hilfe zu dieser Seite (F1)',
    icon: const Icon(Icons.help_outline),
    onPressed: () => open(context, topic),
  );
}

/// F1, the shortcut of [HelpButton].
const helpKey = SingleActivator(LogicalKeyboardKey.f1);

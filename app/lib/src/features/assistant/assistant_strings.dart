// Display texts of the assistant panel, its settings and the datasheet import, in German and
// English. The language follows the assistant's language setting (German by default, like the
// rest of the app). Texts that come from Rust (errors, tool results) are shown as Rust wrote
// them; see messages.dart for the German renderings of core errors.

/// Texts of one language.
class AssistantStrings {
  const AssistantStrings._({
    required this.code,
    required this.panelTitle,
    required this.badgeLocal,
    required this.badgeCloud,
    required this.badgeLocalTooltip,
    required this.badgeCloudTooltip,
    required this.offHint,
    required this.openSettings,
    required this.connecting,
    required this.inputHint,
    required this.send,
    required this.cancel,
    required this.clearChat,
    required this.examples,
    required this.toolTrace,
    required this.arguments,
    required this.result,
    required this.toolError,
    required this.running,
    required this.unverifiedTooltip,
    required this.unverifiedSummary,
    required this.cancelled,
    required this.errorPrefix,
    required this.connectFailed,
    required this.retry,
    required this.togglePanel,
    required this.you,
    required this.assistant,
    // Settings
    required this.settingsTitle,
    required this.modeOff,
    required this.modeLocal,
    required this.modeCloud,
    required this.modeOffHint,
    required this.modeLocalHint,
    required this.modeCloudHint,
    required this.language,
    required this.modelFile,
    required this.pickModel,
    required this.noModel,
    required this.contextSize,
    required this.threads,
    required this.threadsHelper,
    required this.recommendedModels,
    required this.download,
    required this.downloading,
    required this.verifying,
    required this.downloadDone,
    required this.downloadFailed,
    required this.manualDownload,
    required this.manualDownloadHint,
    required this.use,
    required this.cloudModel,
    required this.apiKey,
    required this.apiKeyStorageNote,
    required this.optInTitle,
    required this.optInBody,
    required this.optInCheckbox,
    required this.optInConfirm,
    required this.optInCancel,
    required this.optInRevoke,
    required this.optInGiven,
    required this.copied,
    required this.licence,
    required this.minRam,
  });

  /// ISO 639-1 code of the language.
  final String code;
  final String panelTitle;
  final String badgeLocal;
  final String badgeCloud;
  final String badgeLocalTooltip;
  final String badgeCloudTooltip;

  /// Panel line naming the open project the assistant sees.
  String seesProject(String name) => code == 'de'
      ? 'Kennt das geöffnete Projekt „$name“'
      : 'Knows the open project "$name"';

  /// Panel line when the open project cannot be passed (invalid inputs).
  String get noProject => code == 'de'
      ? 'Kennt kein Projekt (Eingaben ungültig)'
      : 'Knows no project (invalid inputs)';

  final String offHint;
  final String openSettings;
  final String connecting;
  final String inputHint;
  final String send;
  final String cancel;
  final String clearChat;
  final String examples;
  final String toolTrace;
  final String arguments;
  final String result;
  final String toolError;
  final String running;
  final String unverifiedTooltip;
  final String Function(int n) unverifiedSummary;
  final String cancelled;
  final String errorPrefix;
  final String connectFailed;
  final String retry;
  final String togglePanel;
  final String you;
  final String assistant;
  final String settingsTitle;
  final String modeOff;
  final String modeLocal;
  final String modeCloud;
  final String modeOffHint;
  final String modeLocalHint;
  final String modeCloudHint;
  final String language;
  final String modelFile;
  final String pickModel;
  final String noModel;
  final String contextSize;
  final String threads;
  final String threadsHelper;
  final String recommendedModels;
  final String download;
  final String downloading;
  final String verifying;
  final String downloadDone;
  final String downloadFailed;
  final String manualDownload;
  final String manualDownloadHint;
  final String use;
  final String cloudModel;
  final String apiKey;
  final String apiKeyStorageNote;
  final String optInTitle;
  final String optInBody;
  final String optInCheckbox;
  final String optInConfirm;
  final String optInCancel;
  final String optInRevoke;
  final String optInGiven;
  final String copied;
  final String licence;
  final String minRam;

  /// The texts for [code] (`de` or `en`); German for anything else.
  static AssistantStrings of(String code) => code == 'en' ? en : de;

  static final de = AssistantStrings._(
    code: 'de',
    panelTitle: 'Assistent',
    badgeLocal: 'lokal',
    badgeCloud: 'Cloud',
    badgeLocalTooltip: 'Lokales Modell: keine Daten verlassen diesen Rechner.',
    badgeCloudTooltip:
        'Cloud: Gesprächstext und Werkzeugergebnisse gehen an Anthropic.',
    offHint:
        'Der Assistent ist ausgeschaltet. Unter Einstellungen → Assistent lässt '
        'sich ein lokales Modell oder die Cloud einschalten. Alle anderen '
        'Funktionen arbeiten ohne Assistent.',
    openSettings: 'Einstellungen öffnen',
    connecting: 'Modell wird geladen …',
    inputHint: 'Frage an den Assistenten',
    send: 'Senden',
    cancel: 'Abbrechen',
    clearChat: 'Gespräch leeren',
    examples: 'Beispiele',
    toolTrace: 'Werkzeugaufrufe',
    arguments: 'Argumente',
    result: 'Ergebnis',
    toolError: 'Fehler des Werkzeugs',
    running: 'läuft …',
    unverifiedTooltip:
        'nicht durch ein Werkzeug belegt / not backed by a tool result',
    unverifiedSummary: (n) => n == 1
        ? '1 Zahl ist nicht durch ein Werkzeugergebnis belegt (markiert).'
        : '$n Zahlen sind nicht durch ein Werkzeugergebnis belegt (markiert).',
    cancelled: 'Abgebrochen.',
    errorPrefix: 'Fehler',
    connectFailed: 'Assistent konnte nicht gestartet werden',
    retry: 'Erneut versuchen',
    togglePanel: 'Assistent ein-/ausblenden (Strg+Umschalt+A)',
    you: 'Sie',
    assistant: 'Assistent',
    settingsTitle: 'Assistent',
    modeOff: 'Aus',
    modeLocal: 'Lokales Modell',
    modeCloud: 'Cloud',
    modeOffHint:
        'Kein Assistent (Standard). Jouleon funktioniert vollständig ohne.',
    modeLocalHint:
        'Ein GGUF-Modell läuft auf diesem Rechner (llama.cpp). Keine Daten '
        'verlassen das Gerät.',
    modeCloudHint:
        'Anthropic-API mit eigenem API-Schlüssel. Erst nach ausdrücklicher '
        'Zustimmung.',
    language: 'Sprache des Assistenten',
    modelFile: 'Modelldatei (.gguf)',
    pickModel: 'Datei wählen …',
    noModel: 'Keine Modelldatei gewählt',
    contextSize: 'Kontextgröße (Token)',
    threads: 'Threads',
    threadsHelper: '0 = alle Kerne',
    recommendedModels: 'Empfohlene Modelle',
    download: 'Herunterladen',
    downloading: 'Lädt …',
    verifying: 'SHA-256 wird geprüft …',
    downloadDone: 'Heruntergeladen und geprüft',
    downloadFailed: 'Download fehlgeschlagen',
    manualDownload: 'Manueller Download',
    manualDownloadHint:
        'Für dieses Modell ist noch keine geprüfte Prüfsumme hinterlegt; es '
        'wird daher nicht automatisch geladen. Link:',
    use: 'Verwenden',
    cloudModel: 'Modellname',
    apiKey: 'API-Schlüssel (Anthropic)',
    apiKeyStorageNote:
        'Der Schlüssel wird unverschlüsselt in der Einstellungsdatei '
        'assistant.json im Jouleon-Konfigurationsordner gespeichert '
        '(nur für Ihr Benutzerkonto lesbar), nicht im Schlüsselbund des '
        'Betriebssystems.',
    optInTitle: 'Cloud-Assistent einschalten?',
    optInBody:
        'Mit dem Cloud-Assistenten verlassen Daten dieses Gerät:\n\n'
        '• Der Text des Gesprächs (Ihre Fragen und die Antworten) und\n'
        '• die Ergebnisse der Jouleon-Werkzeuge, die der Assistent aufruft '
        '(Eingabewerte und berechnete Verluste, Temperaturen, Bauteil-Daten),\n\n'
        'werden bei jeder Nachricht an Anthropic (api.anthropic.com) gesendet und '
        'dort nach den Bedingungen Ihres API-Kontos verarbeitet. Projektdateien '
        'werden nicht hochgeladen. Die Berechnungen selbst laufen weiterhin lokal '
        'in Jouleon.',
    optInCheckbox:
        'Ich habe verstanden, dass Gesprächstext und Werkzeugergebnisse an '
        'Anthropic gesendet werden.',
    optInConfirm: 'Cloud einschalten',
    optInCancel: 'Abbrechen',
    optInRevoke: 'Zustimmung zurückziehen',
    optInGiven: 'Zustimmung erteilt: Gesprächstext und Werkzeugergebnisse gehen an Anthropic.',
    copied: 'Kopiert',
    licence: 'Lizenz',
    minRam: 'RAM mind.',
  );

  static final en = AssistantStrings._(
    code: 'en',
    panelTitle: 'Assistant',
    badgeLocal: 'local',
    badgeCloud: 'Cloud',
    badgeLocalTooltip: 'Local model: no data leaves this computer.',
    badgeCloudTooltip:
        'Cloud: conversation text and tool results are sent to Anthropic.',
    offHint:
        'The assistant is off. Turn on a local model or the cloud under '
        'Settings → Assistant. Everything else works without the assistant.',
    openSettings: 'Open settings',
    connecting: 'Loading model …',
    inputHint: 'Ask the assistant',
    send: 'Send',
    cancel: 'Cancel',
    clearChat: 'Clear chat',
    examples: 'Examples',
    toolTrace: 'Tool calls',
    arguments: 'Arguments',
    result: 'Result',
    toolError: 'Tool error',
    running: 'running …',
    unverifiedTooltip:
        'nicht durch ein Werkzeug belegt / not backed by a tool result',
    unverifiedSummary: (n) => n == 1
        ? '1 number is not backed by a tool result (marked).'
        : '$n numbers are not backed by a tool result (marked).',
    cancelled: 'Cancelled.',
    errorPrefix: 'Error',
    connectFailed: 'The assistant could not be started',
    retry: 'Retry',
    togglePanel: 'Show/hide assistant (Ctrl+Shift+A)',
    you: 'You',
    assistant: 'Assistant',
    settingsTitle: 'Assistant',
    modeOff: 'Off',
    modeLocal: 'Local model',
    modeCloud: 'Cloud',
    modeOffHint: 'No assistant (default). Jouleon works fully without it.',
    modeLocalHint:
        'A GGUF model runs on this computer (llama.cpp). No data leaves the '
        'device.',
    modeCloudHint: 'Anthropic API with your own API key. Only after your explicit consent.',
    language: 'Assistant language',
    modelFile: 'Model file (.gguf)',
    pickModel: 'Choose file …',
    noModel: 'No model file selected',
    contextSize: 'Context size (tokens)',
    threads: 'Threads',
    threadsHelper: '0 = all cores',
    recommendedModels: 'Recommended models',
    download: 'Download',
    downloading: 'Downloading …',
    verifying: 'Checking SHA-256 …',
    downloadDone: 'Downloaded and verified',
    downloadFailed: 'Download failed',
    manualDownload: 'Manual download',
    manualDownloadHint:
        'No verified checksum is known for this model yet, so it is not '
        'downloaded automatically. Link:',
    use: 'Use',
    cloudModel: 'Model name',
    apiKey: 'API key (Anthropic)',
    apiKeyStorageNote:
        'The key is stored unencrypted in the settings file assistant.json in '
        "Jouleon's config folder (readable by your user account only), not in "
        "the operating system's keychain.",
    optInTitle: 'Turn on the cloud assistant?',
    optInBody:
        'With the cloud assistant, data leaves this device:\n\n'
        '• the text of the conversation (your questions and the answers) and\n'
        '• the results of the Jouleon tools the assistant calls (input values '
        'and calculated losses, temperatures, part data)\n\n'
        'are sent to Anthropic (api.anthropic.com) with every message and '
        "processed there under the terms of your API account. Project files are "
        'not uploaded. The calculations themselves still run locally in Jouleon.',
    optInCheckbox:
        'I understand that conversation text and tool results are sent to '
        'Anthropic.',
    optInConfirm: 'Turn on cloud',
    optInCancel: 'Cancel',
    optInRevoke: 'Withdraw consent',
    optInGiven: 'Consent given: conversation text and tool results are sent to Anthropic.',
    copied: 'Copied',
    licence: 'Licence',
    minRam: 'min. RAM',
  );
}

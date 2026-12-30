// Datasheet import (P6-APP-01 with P6-LIB-01): pick a PDF → candidate table (value, unit as
// printed, page, quote, origin) → the user confirms or edits every value and types what the
// tables do not give → the confirmed record is saved into the user library with its source.
//
// The extraction, every check and the record are Rust's (`jouleon_library::datasheet` through
// `jouleon-ffi`); the candidate travels as JSON. Without a model only the deterministic
// extractor is used; with the assistant on, "Complete with assistant" asks it for missing values
// through the `propose_component` tool, and they arrive unconfirmed like the others.
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../messages.dart';
import '../../rust/api.dart';
import '../../shell/app_view.dart';
import '../../units.dart';
import '../../widgets/outline_page.dart';
import '../assistant/assistant_controller.dart';
import '../assistant/assistant_settings.dart';
import '../workspace/sync_controller.dart';
import '../workspace/vcs_service.dart';
import '../../../l10n/l10n.dart';
import 'freewheel_fields.dart';
import 'plecs_import.dart';

// ------------------------------------------------------------------------------------------
// Services
// ------------------------------------------------------------------------------------------

/// The datasheet bridge calls; replaced by a fake in widget tests.
abstract interface class DatasheetService {
  Future<DatasheetExtractDto> extract(List<int> pdf);
  DatasheetViewDto confirmField(String candidateJson, String key);
  DatasheetViewDto setUserValue(
    String candidateJson,
    String key,
    double valueSi,
    String unit,
    String note,
  );
  DatasheetViewDto setMetadata(String candidateJson, DatasheetMetaDto meta);
  DatasheetViewDto mergeProposal(String candidateJson, String proposalJson);

  /// Returns the new user library file text.
  Future<String> save(
    String candidateJson,
    DatasheetConfirmDto input,
    String? userLibraryJson,
  );
  List<ComponentInfo> components(String userLibraryJson);
}

/// Characters of the document excerpt handed to the assistant.
const excerptChars = 6000;

class RustDatasheetService implements DatasheetService {
  const RustDatasheetService();

  @override
  Future<DatasheetExtractDto> extract(List<int> pdf) => datasheetExtract(
    pdf: Uint8List.fromList(pdf),
    maxExcerptChars: excerptChars,
  );

  @override
  DatasheetViewDto confirmField(String candidateJson, String key) =>
      datasheetConfirmField(candidateJson: candidateJson, key: key);

  @override
  DatasheetViewDto setUserValue(
    String candidateJson,
    String key,
    double valueSi,
    String unit,
    String note,
  ) => datasheetSetUserValue(
    candidateJson: candidateJson,
    key: key,
    valueSi: valueSi,
    unit: unit,
    note: note,
  );

  @override
  DatasheetViewDto setMetadata(String candidateJson, DatasheetMetaDto meta) =>
      datasheetSetMetadata(candidateJson: candidateJson, meta: meta);

  @override
  DatasheetViewDto mergeProposal(String candidateJson, String proposalJson) =>
      datasheetMergeProposal(
        candidateJson: candidateJson,
        proposalJson: proposalJson,
      );

  @override
  Future<String> save(
    String candidateJson,
    DatasheetConfirmDto input,
    String? userLibraryJson,
  ) => datasheetSaveToLibrary(
    candidateJson: candidateJson,
    input: input,
    userLibraryJson: userLibraryJson,
  );

  @override
  List<ComponentInfo> components(String userLibraryJson) =>
      userLibraryComponents(userLibraryJson: userLibraryJson);
}

final datasheetServiceProvider = Provider<DatasheetService>(
  (ref) => const RustDatasheetService(),
);

/// The user library file (a `jouleon-library` library file, format of `write_library`).
abstract interface class UserLibraryStore {
  /// The file text, `null` if there is none yet.
  Future<String?> load();
  Future<void> save(String json);

  /// Where the file is (for display), `null` if unknown.
  String? get location;
}

/// `user_library.json` in [jouleonDataDir]. Does nothing under `flutter test`.
class FileUserLibraryStore implements UserLibraryStore {
  const FileUserLibraryStore();

  File? _file() {
    if (Platform.environment.containsKey('FLUTTER_TEST')) return null;
    final d = jouleonDataDir();
    return d == null
        ? null
        : File('${d.path}${Platform.pathSeparator}user_library.json');
  }

  @override
  String? get location => _file()?.path;

  @override
  Future<String?> load() async {
    final f = _file();
    if (f == null || !await f.exists()) return null;
    return f.readAsString();
  }

  @override
  Future<void> save(String json) async {
    final f = _file();
    if (f == null) return;
    await f.parent.create(recursive: true);
    // Write next to it first, so a crash never leaves half a library.
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(json, flush: true);
    await tmp.rename(f.path);
  }
}

/// The workspace's own library (`library/parts/*.json`, one record per file) as a library
/// file text (Git support G4). Saving writes the record files and, in automatic mode, commits
/// them ([SyncController.afterSave]).
class WorkspaceUserLibraryStore implements UserLibraryStore {
  const WorkspaceUserLibraryStore(this.root, this.vcs, this.onSaved);

  final String root;
  final VcsService vcs;
  final Future<void> Function(String path) onSaved;

  @override
  String? get location => '$root${Platform.pathSeparator}library';

  @override
  Future<String?> load() => vcs.libraryLoad(root);

  @override
  Future<void> save(String json) async {
    await vcs.librarySave(root, json);
    await onSaved('$root${Platform.pathSeparator}library');
  }
}

/// The user library: `user_library.json`, or with an active Git workspace its record files.
final userLibraryStoreProvider = Provider<UserLibraryStore>((ref) {
  final root = ref.watch(activeWorkspaceRootProvider);
  if (root == null) return const FileUserLibraryStore();
  return WorkspaceUserLibraryStore(
    root,
    ref.read(vcsServiceProvider),
    (path) => ref.read(syncProvider.notifier).afterSave(path),
  );
});

/// A picked PDF.
typedef PickedPdf = ({String name, List<int> bytes, String? path});

/// Asks for a PDF; `null` if cancelled. Replaced in widget tests.
final pdfPickerProvider = Provider<Future<PickedPdf?> Function()>(
  (ref) => () async {
    final f = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'PDF', extensions: ['pdf']),
      ],
    );
    if (f == null) return null;
    return (name: f.name, bytes: await f.readAsBytes(), path: f.path);
  },
);

/// The user library: file text and its records.
class UserLibraryState {
  const UserLibraryState({this.json, this.components = const [], this.error});

  final String? json;
  final List<ComponentInfo> components;
  final String? error;
}

final userLibraryProvider =
    AsyncNotifierProvider<UserLibraryController, UserLibraryState>(
      UserLibraryController.new,
    );

class UserLibraryController extends AsyncNotifier<UserLibraryState> {
  @override
  Future<UserLibraryState> build() async {
    // A sync of the workspace may bring records of another device.
    ref.watch(syncProvider.select((s) => s.status?.head));
    try {
      final json = await ref.watch(userLibraryStoreProvider).load();
      return _parse(json);
    } catch (e) {
      return UserLibraryState(error: e.toString());
    }
  }

  UserLibraryState _parse(String? json) {
    if (json == null || json.trim().isEmpty) return const UserLibraryState();
    try {
      return UserLibraryState(
        json: json,
        components: ref.read(datasheetServiceProvider).components(json),
      );
    } catch (e) {
      return UserLibraryState(json: json, error: e.toString());
    }
  }

  /// The stored library read again, for adding a record to it: saving replaces the whole
  /// library, so records that a sync brought in the meantime must be in the text. Throws if it
  /// cannot be read, because saving would then delete its records.
  Future<String?> reload() async {
    final json = await ref.read(userLibraryStoreProvider).load();
    final s = _parse(json);
    state = AsyncData(s);
    if (s.error != null) throw Exception(s.error);
    return s.json;
  }

  /// Stores [json] (from [DatasheetService.save]).
  Future<void> replace(String json) async {
    await ref.read(userLibraryStoreProvider).save(json);
    state = AsyncData(_parse(json));
  }
}

// ------------------------------------------------------------------------------------------
// Strings
// ------------------------------------------------------------------------------------------

/// Texts of the datasheet import, looked up by the ids the dialog and the extractor use
/// (`origin` and `status` of a field come from Rust as ids).
class DatasheetStrings {
  const DatasheetStrings(this._l);

  final AppLocalizations _l;

  String operator [](String key) => switch (key) {
    'library' => _l.datasheetLibrary,
    'libraryHint' => _l.datasheetLibraryHint,
    'libraryNotInProjects' => _l.datasheetLibraryNotInProjects,
    'empty' => _l.datasheetEmpty,
    'import' => _l.datasheetImport,
    'reading' => _l.datasheetReading,
    'title' => _l.datasheetTitle,
    'meta' => _l.datasheetMeta,
    'partNumber' => _l.datasheetPartNumber,
    'manufacturer' => _l.datasheetManufacturer,
    'documentTitle' => _l.datasheetDocumentTitle,
    'documentNumber' => _l.datasheetDocumentNumber,
    'revision' => _l.datasheetRevision,
    'values' => _l.datasheetValues,
    'valuesHint' => _l.datasheetValuesHint,
    'symbol' => _l.datasheetSymbol,
    'value' => _l.datasheetValue,
    'unitDoc' => _l.datasheetUnitDoc,
    'page' => _l.datasheetPage,
    'quote' => _l.datasheetQuote,
    'origin' => _l.datasheetOrigin,
    'status' => _l.datasheetStatus,
    'confirm' => _l.datasheetConfirm,
    'edit' => _l.datasheetEdit,
    'enter' => _l.datasheetEnter,
    'missing' => _l.datasheetMissing,
    'unconfirmed' => _l.datasheetUnconfirmed,
    'confirmed' => _l.datasheetConfirmed,
    'edited' => _l.datasheetEdited,
    'heuristic' => _l.datasheetHeuristic,
    'assistant' => _l.datasheetAssistant,
    'user' => _l.datasheetUser,
    'required' => _l.datasheetRequired,
    'optional' => _l.datasheetOptional,
    'info' => _l.datasheetInfo,
    'record' => _l.datasheetRecord,
    'id' => _l.datasheetId,
    'description' => _l.datasheetDescription,
    'technology' => _l.datasheetTechnology,
    'package' => _l.datasheetPackage,
    'discrete' => _l.datasheetDiscrete,
    'module' => _l.datasheetModule,
    'reviewer' => _l.datasheetReviewer,
    'url' => _l.datasheetUrl,
    'save' => _l.datasheetSave,
    'cancel' => _l.datasheetCancel,
    'saved' => _l.datasheetSaved,
    'refine' => _l.datasheetRefine,
    'refining' => _l.datasheetRefining,
    'refineNone' => _l.datasheetRefineNone,
    'refineAdded' => _l.datasheetRefineAdded,
    'editTitle' => _l.datasheetEditTitle,
    'valueIn' => _l.datasheetValueIn,
    'prefixHint' => _l.datasheetPrefixHint,
    'note' => _l.datasheetNote,
    'ok' => _l.datasheetOk,
    'invalidNumber' => _l.datasheetInvalidNumber,
    'conditions' => _l.datasheetConditions,
    'pages' => _l.datasheetPages,
    'notes' => _l.datasheetNotes,
    'kind' => _l.datasheetKind,
    'mosfet' => _l.datasheetMosfet,
    'igbt' => _l.datasheetIgbt,
    _ => key,
  };
}

DatasheetStrings _strings() => DatasheetStrings(currentL10n);

String _errText(Object e) {
  final s = e.toString();
  for (final p in ['AnyhowException(', 'Exception: ', 'Bad state: ']) {
    if (s.startsWith(p)) {
      final r = s.substring(p.length);
      return p.endsWith('(') && r.endsWith(')')
          ? r.substring(0, r.length - 1)
          : r;
    }
  }
  return s;
}

// ------------------------------------------------------------------------------------------
// Settings card
// ------------------------------------------------------------------------------------------

class UserLibraryCard extends ConsumerStatefulWidget {
  const UserLibraryCard({super.key});

  @override
  ConsumerState<UserLibraryCard> createState() => _UserLibraryCardState();
}

class _UserLibraryCardState extends ConsumerState<UserLibraryCard> {
  bool _reading = false;
  String? _error;

  /// Values still being checked are shown first; they end with "save" or "cancel" there.
  /// Also asked after a file was read, because the app stays usable meanwhile.
  bool _showRunning() {
    if (!ref.read(partImportRunningProvider)) return false;
    ViewHost.maybeOf(context)?.open(AppView.datasheet);
    return true;
  }

  Future<void> _import() async {
    if (_showRunning()) return;
    final pdf = await ref.read(pdfPickerProvider)();
    if (pdf == null || !mounted) return;
    setState(() {
      _reading = true;
      _error = null;
    });
    try {
      final r = await ref.read(datasheetServiceProvider).extract(pdf.bytes);
      if (!mounted) return;
      setState(() => _reading = false);
      if (_showRunning()) return;
      // The values are checked in a tab, so the rest of the app stays usable.
      ref.read(datasheetDraftProvider.notifier).start((
        extract: r,
        fileName: pdf.name,
      ));
      ViewHost.maybeOf(context)?.open(AppView.datasheet);
    } catch (e) {
      if (mounted) {
        setState(() {
          _reading = false;
          _error = _errText(e);
        });
      }
    }
  }

  Future<void> _importPlecs() async {
    if (_showRunning()) return;
    setState(() => _error = null);
    try {
      final file = await ref.read(plecsPickerProvider)();
      if (file == null || !mounted || _showRunning()) return;
      final model = ref.read(plecsServiceProvider).read(file.bytes);
      ref.read(plecsDraftProvider.notifier).start((
        model: model,
        file: file.bytes,
        fileName: file.name,
      ));
      ViewHost.maybeOf(context)?.open(AppView.datasheet);
    } catch (e) {
      if (mounted) setState(() => _error = localizedError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = _strings();
    final lib = ref.watch(userLibraryProvider);
    final theme = Theme.of(context);
    final st = lib.value;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            OutlineHeading(t['library'], level: 2),
            const SizedBox(height: 4),
            Text(t['libraryHint']),
            Text(t['libraryNotInProjects'], style: theme.textTheme.bodySmall),
            const SizedBox(height: 8),
            if (st != null && st.components.isEmpty && st.error == null)
              Text(t['empty'], key: const Key('library.empty')),
            if (st?.error != null)
              Text(
                st!.error!,
                style: TextStyle(color: theme.colorScheme.error),
              ),
            for (final c in st?.components ?? const <ComponentInfo>[])
              ListTile(
                key: Key('library.part.${c.id}'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text('${c.id} – ${c.description}'),
                subtitle: Text(
                  [
                    c.technology,
                    if (c.datasheet != null)
                      '${c.datasheet!.title}, ${c.datasheet!.revision}',
                  ].join(' · '),
                ),
              ),
            const SizedBox(height: 8),
            // Wraps on phones instead of overflowing.
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  key: const Key('library.import'),
                  icon: const Icon(Icons.picture_as_pdf_outlined),
                  label: Text(t['import']),
                  onPressed: _reading ? null : _import,
                ),
                FilledButton.tonalIcon(
                  key: const Key('library.importPlecs'),
                  icon: const Icon(Icons.upload_file_outlined),
                  label: Text(context.l10n.plecsImport),
                  onPressed: _reading ? null : _importPlecs,
                ),
                if (_reading) ...[
                  const SizedBox(width: 4),
                  const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  Text(t['reading']),
                ],
              ],
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _error!,
                  key: const Key('library.error'),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------------------------------
// Import
// ------------------------------------------------------------------------------------------

/// A read datasheet whose values the user is checking in the datasheet tab.
typedef DatasheetDraft = ({DatasheetExtractDto extract, String fileName});

/// The import in progress in the datasheet tab; `null` if there is none. It survives closing
/// the tab, so that no checked value is lost.
final datasheetDraftProvider =
    NotifierProvider<DatasheetDraftController, DatasheetDraft?>(
      DatasheetDraftController.new,
    );

class DatasheetDraftController extends Notifier<DatasheetDraft?> {
  @override
  DatasheetDraft? build() => null;

  void start(DatasheetDraft draft) => state = draft;

  void clear() => state = null;
}

/// `true` while a datasheet or a PLECS model is open in the datasheet tab: there is one import at
/// a time, and its entries are not saved yet.
final partImportRunningProvider = Provider<bool>(
  (ref) =>
      ref.watch(datasheetDraftProvider) != null ||
      ref.watch(plecsDraftProvider) != null,
);

/// The import of parts (tab "Datasheet"): the user library with its import buttons, or the
/// values of the datasheet or PLECS model being imported.
class DatasheetView extends ConsumerWidget {
  const DatasheetView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void saved() =>
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_strings()['saved'])));

    final draft = ref.watch(datasheetDraftProvider);
    final plecs = ref.watch(plecsDraftProvider);
    if (draft == null && plecs != null) {
      return PlecsImportForm(
        key: ObjectKey(plecs),
        draft: plecs,
        onDone: (ok) {
          ref.read(plecsDraftProvider.notifier).clear();
          if (ok) saved();
        },
      );
    }
    if (draft == null) {
      return const SingleChildScrollView(
        padding: EdgeInsets.all(16),
        child: UserLibraryCard(),
      );
    }
    return DatasheetImportForm(
      key: ObjectKey(draft),
      extract: draft.extract,
      fileName: draft.fileName,
      onDone: (ok) {
        ref.read(datasheetDraftProvider.notifier).clear();
        if (ok) saved();
      },
    );
  }
}

/// A lower-case library id from a part number (the user may change it).
String suggestPartId(String partNumber) => partNumber
    .trim()
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9.]+'), '-')
    .replaceAll(RegExp(r'^-+|-+$'), '');

/// The values read from a datasheet, to confirm, correct and save into the user library.
class DatasheetImportForm extends ConsumerStatefulWidget {
  const DatasheetImportForm({
    super.key,
    required this.extract,
    required this.fileName,
    required this.onDone,
  });

  final DatasheetExtractDto extract;
  final String fileName;

  /// Called at the end: `true` if the part was saved, `false` if the user cancelled.
  final void Function(bool saved) onDone;

  @override
  ConsumerState<DatasheetImportForm> createState() =>
      _DatasheetImportFormState();
}

class _DatasheetImportFormState extends ConsumerState<DatasheetImportForm> {
  late DatasheetViewDto _view = widget.extract.view;
  String? _error;
  String? _info;
  bool _busy = false;
  String _package = 'discrete';
  final _freewheel = FreewheelInput();

  late final _meta = <String, TextEditingController>{
    'partNumber': TextEditingController(text: _view.partNumber),
    'manufacturer': TextEditingController(text: _view.manufacturer),
    'documentTitle': TextEditingController(text: _view.documentTitle),
    'documentNumber': TextEditingController(text: _view.documentNumber ?? ''),
    'revision': TextEditingController(text: _view.revision),
  };
  final _record = <String, TextEditingController>{
    for (final k in ['id', 'description', 'technology', 'reviewer', 'url'])
      k: TextEditingController(),
  };

  @override
  void initState() {
    super.initState();
    _record['id']!.text = suggestPartId(_view.partNumber);
  }

  @override
  void dispose() {
    for (final c in [..._meta.values, ..._record.values]) {
      c.dispose();
    }
    _freewheel.dispose();
    super.dispose();
  }

  DatasheetService get _svc => ref.read(datasheetServiceProvider);

  void _apply(DatasheetViewDto Function() f) {
    try {
      final v = f();
      setState(() {
        _view = v;
        _error = null;
      });
    } catch (e) {
      setState(() => _error = _errText(e));
    }
  }

  void _applyMeta() => _apply(
    () => _svc.setMetadata(
      _view.candidateJson,
      DatasheetMetaDto(
        partNumber: _meta['partNumber']!.text,
        manufacturer: _meta['manufacturer']!.text,
        documentTitle: _meta['documentTitle']!.text,
        documentNumber: _meta['documentNumber']!.text,
        revision: _meta['revision']!.text,
      ),
    ),
  );

  Future<void> _edit(DatasheetFieldDto f, DatasheetStrings t) async {
    final r = await showDialog<(double, String)>(
      context: context,
      builder: (_) => _ValueDialog(field: f, strings: t),
    );
    if (r == null) return;
    _apply(
      () => _svc.setUserValue(_view.candidateJson, f.key, r.$1, f.unitSi, r.$2),
    );
  }

  /// Asks the assistant for the values of the excerpt through the `propose_component` tool
  /// and adds what it proposes (unconfirmed).
  Future<void> _refine(DatasheetStrings t) async {
    final ctl = ref.read(assistantProvider.notifier);
    final lang = ref.read(assistantProvider).settings.language;
    setState(() {
      _busy = true;
      _info = t['refining'];
      _error = null;
    });
    final prompt = lang == 'en'
        ? 'Read the following datasheet excerpt of a ${_view.deviceKind} and call the '
              'tool propose_component with every value you find (unit as printed, page '
              'and the quoted line). Do not guess values.\n\n${widget.extract.excerpt}'
        : 'Lies den folgenden Datenblattauszug eines ${_view.deviceKind} und rufe das '
              'Werkzeug propose_component mit allen gefundenen Werten auf (Einheit wie '
              'gedruckt, Seite und zitierte Zeile). Keine Werte raten.\n\n'
              '${widget.extract.excerpt}';
    await ctl.send(prompt);
    if (!mounted) return;
    final turns = ref.read(assistantProvider).turns;
    final proposals = turns.isEmpty
        ? const <ToolTrace>[]
        : turns.last.tools
              .where(
                (x) =>
                    x.name == 'propose_component' &&
                    !x.isError &&
                    x.resultJson != null,
              )
              .toList();
    var merged = false;
    for (final p in proposals) {
      try {
        _view = _svc.mergeProposal(_view.candidateJson, p.resultJson!);
        merged = true;
      } catch (e) {
        _error = _errText(e);
      }
    }
    setState(() {
      _busy = false;
      _info = merged ? t['refineAdded'] : t['refineNone'];
    });
  }

  Future<void> _save() async {
    _applyMeta();
    if (_error != null) return;
    final freewheel = _freewheel.read();
    if (freewheel == null) {
      setState(() => _error = currentL10n.datasheetInvalidNumber);
      return;
    }
    setState(() => _busy = true);
    try {
      final lib = await ref.read(userLibraryProvider.notifier).reload();
      final out = await _svc.save(
        _view.candidateJson,
        DatasheetConfirmDto(
          id: _record['id']!.text,
          description: _record['description']!.text,
          technology: _record['technology']!.text,
          package: _view.deviceKind == 'igbt' ? _package : null,
          reviewer: _record['reviewer']!.text,
          url: _record['url']!.text,
          freewheel: freewheel,
        ),
        lib,
      );
      await ref.read(userLibraryProvider.notifier).replace(out);
      if (mounted) widget.onDone(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _errText(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = _strings();
    final theme = Theme.of(context);
    final assistantOn = ref.watch(
      assistantProvider.select((s) => s.settings.mode != AssistantMode.off),
    );

    Widget field(
      String key,
      Map<String, TextEditingController> m, {
      double width = 260,
      VoidCallback? onDone,
    }) => SizedBox(
      width: width,
      child: TextField(
        key: Key('datasheet.$key'),
        controller: m[key],
        decoration: InputDecoration(labelText: t[key], isDense: true),
        onEditingComplete: onDone,
        onTapOutside: onDone == null ? null : (_) => onDone(),
      ),
    );

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${t['title']}: ${widget.fileName}',
                  style: theme.textTheme.titleLarge,
                ),
              ),
              Text(
                context.l10n.datasheetPagesAndKind(
                  widget.extract.pageCount,
                  t[_view.deviceKind],
                ),
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: OutlinePage(
              padding: EdgeInsets.zero,
              children: [
                OutlineHeading(t['meta'], style: theme.textTheme.titleSmall),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    for (final k in _meta.keys)
                      field(k, _meta, onDone: _applyMeta),
                  ],
                ),
                if (_view.notes.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(t['notes'], style: theme.textTheme.labelMedium),
                  for (final n in _view.notes)
                    Text('• $n', style: theme.textTheme.bodySmall),
                ],
                const SizedBox(height: 16),
                Row(
                  children: [
                    OutlineHeading(
                      t['values'],
                      style: theme.textTheme.titleSmall,
                    ),
                    const Spacer(),
                    if (assistantOn)
                      OutlinedButton.icon(
                        key: const Key('datasheet.refine'),
                        icon: const Icon(Icons.auto_awesome_outlined),
                        label: Text(t['refine']),
                        onPressed: _busy ? null : () => _refine(t),
                      ),
                  ],
                ),
                Text(t['valuesHint'], style: theme.textTheme.bodySmall),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: _FieldTable(
                    view: _view,
                    strings: t,
                    onConfirm: (f) => _apply(
                      () => _svc.confirmField(_view.candidateJson, f.key),
                    ),
                    onEdit: (f) => _edit(f, t),
                  ),
                ),
                const SizedBox(height: 16),
                OutlineHeading(t['record'], style: theme.textTheme.titleSmall),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    field('id', _record),
                    field('description', _record, width: 420),
                    field('technology', _record),
                    field('reviewer', _record),
                    field('url', _record, width: 420),
                    if (_view.deviceKind == 'igbt')
                      SizedBox(
                        width: 260,
                        child: DropdownButtonFormField<String>(
                          key: const Key('datasheet.package'),
                          initialValue: _package,
                          decoration: InputDecoration(
                            labelText: t['package'],
                            isDense: true,
                          ),
                          items: [
                            DropdownMenuItem(
                              value: 'discrete',
                              child: Text(t['discrete']),
                            ),
                            DropdownMenuItem(
                              value: 'module',
                              child: Text(t['module']),
                            ),
                          ],
                          onChanged: (v) =>
                              setState(() => _package = v ?? _package),
                        ),
                      ),
                  ],
                ),
                if (_view.deviceKind == 'mosfet') ...[
                  const SizedBox(height: 12),
                  FreewheelFields(
                    input: _freewheel,
                    onChanged: () => setState(() {}),
                  ),
                ],
              ],
            ),
          ),
          if (_info != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_info!, key: const Key('datasheet.info')),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _error!,
                key: const Key('datasheet.error'),
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                key: const Key('datasheet.cancel'),
                onPressed: _busy ? null : () => widget.onDone(false),
                child: Text(t['cancel']),
              ),
              const SizedBox(width: 8),
              FilledButton(
                key: const Key('datasheet.save'),
                onPressed: _busy ? null : _save,
                child: Text(t['save']),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _FieldTable extends StatelessWidget {
  const _FieldTable({
    required this.view,
    required this.strings,
    required this.onConfirm,
    required this.onEdit,
  });

  final DatasheetViewDto view;
  final DatasheetStrings strings;
  final void Function(DatasheetFieldDto) onConfirm;
  final void Function(DatasheetFieldDto) onEdit;

  @override
  Widget build(BuildContext context) {
    final t = strings;
    final scheme = Theme.of(context).colorScheme;
    String conditions(DatasheetFieldDto f) => f.conditions
        .map(
          (c) =>
              '${c.symbol} = ${c.unitSi.isEmpty ? '${c.valueSi} ${c.unitInDocument}' : formatSiAny(c.valueSi, c.unitSi)}',
        )
        .join(', ');
    return DataTable(
      key: const Key('datasheet.table'),
      columnSpacing: 16,
      dataRowMaxHeight: double.infinity,
      columns: [
        DataColumn(label: Text(t['symbol'])),
        const DataColumn(label: SizedBox.shrink()),
        DataColumn(label: Text(t['value'])),
        DataColumn(label: Text(t['unitDoc'])),
        DataColumn(label: Text(t['page'])),
        DataColumn(label: Text(t['quote'])),
        DataColumn(label: Text(t['origin'])),
        DataColumn(label: Text(t['status'])),
      ],
      rows: [
        for (final f in view.fields)
          DataRow(
            key: ValueKey('datasheet.row.${f.key}'),
            color: WidgetStatePropertyAll(
              f.required_ && f.state == 'missing'
                  ? scheme.errorContainer.withValues(alpha: 0.4)
                  : f.state == 'unconfirmed'
                  ? scheme.tertiaryContainer.withValues(alpha: 0.3)
                  : null,
            ),
            cells: [
              DataCell(
                Tooltip(
                  message: f.hint,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(f.symbol),
                      Text(
                        f.required_
                            ? t['required']
                            : (f.stored ? t['optional'] : t['info']),
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                    ],
                  ),
                ),
              ),
              DataCell(
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (f.state == 'unconfirmed')
                      TextButton(
                        key: Key('datasheet.confirm.${f.key}'),
                        onPressed: () => onConfirm(f),
                        child: Text(t['confirm']),
                      ),
                    TextButton(
                      key: Key('datasheet.edit.${f.key}'),
                      onPressed: () => onEdit(f),
                      child: Text(f.valueSi == null ? t['enter'] : t['edit']),
                    ),
                  ],
                ),
              ),
              DataCell(
                Text(
                  f.valueSi == null ? '–' : formatSiAny(f.valueSi!, f.unitSi),
                  key: Key('datasheet.value.${f.key}'),
                ),
              ),
              DataCell(Text(f.unitInDocument)),
              DataCell(Text(f.page?.toString() ?? '–')),
              DataCell(
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        f.quote,
                        style: const TextStyle(fontSize: 12),
                        softWrap: true,
                      ),
                      if (f.conditions.isNotEmpty)
                        Text(
                          '${t['conditions']}: ${conditions(f)}',
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                      if (f.note != null)
                        Text(
                          f.note!,
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                    ],
                  ),
                ),
              ),
              DataCell(Text(f.origin.isEmpty ? '' : t[f.origin])),
              DataCell(
                Text(
                  f.status.isEmpty ? t['missing'] : t[f.status],
                  key: Key('datasheet.status.${f.key}'),
                ),
              ),
            ],
          ),
      ],
    );
  }
}

/// Entry of one value: number with SI prefix in the key's SI unit, plus a note.
class _ValueDialog extends StatefulWidget {
  const _ValueDialog({required this.field, required this.strings});

  final DatasheetFieldDto field;
  final DatasheetStrings strings;

  @override
  State<_ValueDialog> createState() => _ValueDialogState();
}

class _ValueDialogState extends State<_ValueDialog> {
  late final _value = TextEditingController(
    text: widget.field.valueSi == null
        ? ''
        : formatSiInput(
            widget.field.valueSi!,
            prefix: unitTakesPrefix(widget.field.unitSi),
          ),
  );
  final _note = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _value.dispose();
    _note.dispose();
    super.dispose();
  }

  void _ok() {
    final v = unitTakesPrefix(widget.field.unitSi)
        ? parseSi(_value.text)
        : double.tryParse(_value.text.trim().replaceAll(',', '.'));
    if (v == null) {
      setState(() => _error = widget.strings['invalidNumber']);
      return;
    }
    Navigator.of(context).pop((v, _note.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.strings;
    final f = widget.field;
    return AlertDialog(
      key: const Key('datasheet.valueDialog'),
      title: Text('${t['editTitle']}: ${f.symbol}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(f.hint, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 8),
          TextField(
            key: const Key('datasheet.valueDialog.value'),
            controller: _value,
            autofocus: true,
            decoration: InputDecoration(
              labelText: '${t['valueIn']} ${displayUnit(f.unitSi)}',
              helperText: unitTakesPrefix(f.unitSi) ? t['prefixHint'] : null,
              errorText: _error,
              suffixText: displayUnit(f.unitSi),
            ),
            onSubmitted: (_) => _ok(),
          ),
          TextField(
            key: const Key('datasheet.valueDialog.note'),
            controller: _note,
            decoration: InputDecoration(labelText: t['note']),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(t['cancel']),
        ),
        FilledButton(
          key: const Key('datasheet.valueDialog.ok'),
          onPressed: _ok,
          child: Text(t['ok']),
        ),
      ],
    );
  }
}

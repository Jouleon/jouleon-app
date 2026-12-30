// Import of a PLECS thermal model (.xml), as manufacturers offer it for their MOSFETs: pick the
// file → the operating point of the converter (current, voltage, temperature, gate resistances) →
// preview of the values there → save into the user library with the file as source.
//
// Reading, tables and formulas are Rust's (`jouleon_io::plecs` through `jouleon-ffi`).
import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../messages.dart';
import '../../rust/plecs.dart';
import '../../units.dart';
import 'datasheet_import.dart';
import 'freewheel_fields.dart';
import '../../widgets/outline_page.dart';

/// The bridge calls; replaced by a fake in widget tests.
abstract interface class PlecsService {
  PlecsModelDto read(List<int> file);
  PlecsValuesDto values(List<int> file, PlecsConditionsDto at);

  /// Returns the new user library file text.
  String save(
    List<int> file,
    PlecsConditionsDto at,
    PlecsRecordDto record,
    String? userLibraryJson,
  );
}

class RustPlecsService implements PlecsService {
  const RustPlecsService();

  @override
  PlecsModelDto read(List<int> file) => plecsRead(file: file);

  @override
  PlecsValuesDto values(List<int> file, PlecsConditionsDto at) =>
      plecsValues(file: file, at: at);

  @override
  String save(
    List<int> file,
    PlecsConditionsDto at,
    PlecsRecordDto record,
    String? userLibraryJson,
  ) => plecsSaveToLibrary(
    file: file,
    at: at,
    record: record,
    userLibraryJson: userLibraryJson,
  );
}

final plecsServiceProvider = Provider<PlecsService>(
  (ref) => const RustPlecsService(),
);

/// A picked file.
typedef PickedPlecs = ({String name, List<int> bytes});

/// Asks for a PLECS model; `null` if cancelled. Replaced in widget tests.
final plecsPickerProvider = Provider<Future<PickedPlecs?> Function()>(
  (ref) => () async {
    final f = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'PLECS',
          extensions: ['xml'],
          mimeTypes: ['text/xml', 'application/xml'],
        ),
      ],
    );
    if (f == null) return null;
    return (name: f.name, bytes: await f.readAsBytes());
  },
);

/// A read PLECS model whose operating point the user is choosing in the datasheet tab.
typedef PlecsDraft = ({PlecsModelDto model, List<int> file, String fileName});

/// The PLECS import in progress in the datasheet tab; `null` if there is none.
final plecsDraftProvider = NotifierProvider<PlecsDraftController, PlecsDraft?>(
  PlecsDraftController.new,
);

class PlecsDraftController extends Notifier<PlecsDraft?> {
  @override
  PlecsDraft? build() => null;

  void start(PlecsDraft draft) => state = draft;

  void clear() => state = null;
}

/// Operating point, values and record of a PLECS model.
class PlecsImportForm extends ConsumerStatefulWidget {
  const PlecsImportForm({super.key, required this.draft, required this.onDone});

  final PlecsDraft draft;

  /// Called at the end: `true` if the part was saved, `false` if the user cancelled.
  final void Function(bool saved) onDone;

  @override
  ConsumerState<PlecsImportForm> createState() => _PlecsImportFormState();
}

class _PlecsImportFormState extends ConsumerState<PlecsImportForm> {
  late final PlecsModelDto _model = widget.draft.model;

  late final _i = TextEditingController(text: formatSiInput(_model.proposal.i));
  late final _v = TextEditingController(text: formatSiInput(_model.proposal.v));
  late final _tj = TextEditingController(
    text: formatSiInput(_model.proposal.tJ, prefix: false),
  );
  late final _variables = {
    for (final v in _model.variables)
      v.name: TextEditingController(
        text: formatSiInput(v.defaultValue, prefix: false),
      ),
  };
  late final _vMax = TextEditingController(
    text: _model.vDsMax == null ? '' : formatSiInput(_model.vDsMax!),
  );
  late final _id = TextEditingController(
    text: suggestPartId(_model.partNumber),
  );
  late final _description = TextEditingController(
    text: '${_model.manufacturer} ${_model.partNumber}'.trim(),
  );
  final _technology = TextEditingController();
  final _reviewer = TextEditingController();
  final _revision = TextEditingController();
  final _url = TextEditingController();
  final _freewheel = FreewheelInput();

  PlecsValuesDto? _values;

  /// Why there are no values at the entered operating point.
  String? _valuesError;

  /// Why saving failed.
  String? _error;

  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _evaluate();
  }

  @override
  void dispose() {
    for (final c in [
      _i,
      _v,
      _tj,
      ..._variables.values,
      _vMax,
      _id,
      _description,
      _technology,
      _reviewer,
      _revision,
      _url,
    ]) {
      c.dispose();
    }
    _freewheel.dispose();
    super.dispose();
  }

  /// The entered operating point, `null` if an entry is not a number.
  PlecsConditionsDto? _conditions() {
    final i = parseSi(_i.text);
    final v = parseSi(_v.text);
    final tJ = parseSi(_tj.text);
    if (i == null || v == null || tJ == null) return null;
    final variables = <PlecsVariableValueDto>[];
    for (final MapEntry(:key, :value) in _variables.entries) {
      final x = parseSi(value.text);
      if (x == null) return null;
      variables.add(PlecsVariableValueDto(name: key, value: x));
    }
    return PlecsConditionsDto(i: i, v: v, tJ: tJ, variables: variables);
  }

  void _evaluate() {
    _values = null;
    _valuesError = null;
    final at = _conditions();
    if (at == null) {
      _valuesError = currentL10n.datasheetInvalidNumber;
      return;
    }
    try {
      _values = ref.read(plecsServiceProvider).values(widget.draft.file, at);
    } catch (e) {
      _valuesError = localizedError(e);
    }
  }

  Future<void> _save() async {
    final at = _conditions();
    final vMax = _vMax.text.trim().isEmpty ? null : parseSi(_vMax.text);
    if (at == null || (_vMax.text.trim().isNotEmpty && vMax == null)) {
      setState(() => _error = currentL10n.datasheetInvalidNumber);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final library = await ref.read(userLibraryProvider.notifier).reload();
      final url = _url.text.trim();
      final revision = _revision.text.trim();
      final out = ref
          .read(plecsServiceProvider)
          .save(
            widget.draft.file,
            at,
            PlecsRecordDto(
              id: _id.text,
              description: _description.text,
              technology: _technology.text,
              reviewer: _reviewer.text,
              revision: revision.isEmpty ? null : revision,
              url: url.isEmpty ? null : url,
              vDsMax: vMax,
              freewheel: _freewheel.read()!,
            ),
            library,
          );
      await ref.read(userLibraryProvider.notifier).replace(out);
      if (mounted) widget.onDone(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = localizedError(e);
        });
      }
    }
  }

  Widget _field(
    String key,
    String label,
    TextEditingController controller, {
    double width = 165,
    String unit = '',
    String? helper,
    bool evaluates = false,
  }) => SizedBox(
    width: width,
    child: TextField(
      key: Key('plecs.$key'),
      controller: controller,
      decoration: InputDecoration(
        labelText: label,
        helperText: helper,
        helperMaxLines: 3,
        suffixText: unit,
        isDense: true,
      ),
      onChanged: evaluates ? (_) => setState(_evaluate) : null,
    ),
  );

  /// The rating as it was understood: `1.200` is 1.2 V.
  String _ratingHelp() {
    final v = parseSi(_vMax.text);
    return v == null ? '–' : '= ${formatSiAny(v, 'V')}';
  }

  /// Description of the file and its range for one variable.
  String _variableHelp(PlecsVariableDto v) => [
    if (v.description.isNotEmpty) v.description,
    if (v.min != null && v.max != null)
      context.l10n.plecsRange(formatSiAny(v.min!, ''), formatSiAny(v.max!, '')),
  ].join('\n');

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final error = TextStyle(color: theme.colorScheme.error);

    Widget value(String key, String label, double? x, String unit) => SizedBox(
      width: 165,
      child: ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        title: Text(label),
        subtitle: Text(
          x == null ? '–' : formatSiAny(x, unit),
          key: Key('plecs.value.$key'),
          style: theme.textTheme.titleMedium,
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${l.plecsTitle}: ${_model.partNumber}',
            style: theme.textTheme.titleLarge,
          ),
          Text(
            [
              _model.manufacturer,
              _model.deviceType,
              widget.draft.fileName,
            ].where((s) => s.isNotEmpty).join(' · '),
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          Expanded(
            child: OutlinePage(
              padding: EdgeInsets.zero,
              children: [
                if (!_model.isMosfet)
                  Text(
                    l.plecsNotMosfet,
                    key: const Key('plecs.notMosfet'),
                    style: error,
                  ),
                OutlineHeading(
                  l.plecsConditions,
                  style: theme.textTheme.titleSmall,
                ),
                Text(l.plecsConditionsHint, style: theme.textTheme.bodySmall),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    _field('i', l.plecsCurrent, _i, unit: 'A', evaluates: true),
                    _field('v', l.plecsVoltage, _v, unit: 'V', evaluates: true),
                    _field(
                      'tj',
                      l.plecsJunction,
                      _tj,
                      unit: '°C',
                      evaluates: true,
                    ),
                    for (final v in _model.variables)
                      _field(
                        'variable.${v.name}',
                        v.name,
                        _variables[v.name]!,
                        helper: _variableHelp(v),
                        evaluates: true,
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                OutlineHeading(
                  l.plecsValues,
                  style: theme.textTheme.titleSmall,
                ),
                if (_valuesError != null)
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      _valuesError!,
                      key: const Key('plecs.valuesError'),
                      style: error,
                    ),
                  ),
                Wrap(
                  spacing: 12,
                  children: [
                    value('e_on', 'E_on', _values?.eOn, 'J'),
                    value('e_off', 'E_off', _values?.eOff, 'J'),
                    value('r_ds_on', 'R_DS(on), T_j', _values?.rDsOn, 'Ω'),
                    value(
                      'r_ds_on_25',
                      'R_DS(on), 25 °C',
                      _values?.rDsOn25,
                      'Ω',
                    ),
                    value('v_diode', l.plecsDiode, _values?.vDiode, 'V'),
                    value('r_th_jc', 'R_th,jc', _model.rThJc, 'K/W'),
                  ],
                ),
                for (final n in _values?.notes ?? const <String>[])
                  Text(
                    '• ${localizedError(n)}',
                    style: theme.textTheme.bodySmall,
                  ),
                if (_model.comment.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  ExpansionTile(
                    key: const Key('plecs.comment'),
                    tilePadding: EdgeInsets.zero,
                    title: Text(l.plecsComment),
                    expandedAlignment: Alignment.centerLeft,
                    children: [SelectableText(_model.comment.join('\n'))],
                  ),
                ],
                const SizedBox(height: 16),
                OutlineHeading(
                  l.datasheetRecord,
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    _field('id', l.datasheetId, _id, width: 260),
                    _field(
                      'description',
                      l.datasheetDescription,
                      _description,
                      width: 420,
                    ),
                    _field(
                      'technology',
                      l.datasheetTechnology,
                      _technology,
                      width: 260,
                    ),
                    _field(
                      'vMax',
                      l.plecsRating,
                      _vMax,
                      unit: 'V',
                      helper: _ratingHelp(),
                      evaluates: true,
                    ),
                    _field(
                      'reviewer',
                      l.datasheetReviewer,
                      _reviewer,
                      width: 260,
                    ),
                    _field('revision', l.plecsRevision, _revision, width: 260),
                    _field('url', l.plecsUrl, _url, width: 420),
                  ],
                ),
                const SizedBox(height: 12),
                // The second energy would have to be read at the operating point above.
                FreewheelFields(
                  input: _freewheel,
                  secondEnergy: false,
                  onChanged: () => setState(() {}),
                ),
              ],
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  _error!,
                  key: const Key('plecs.error'),
                  style: error,
                ),
              ),
            ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                key: const Key('plecs.cancel'),
                onPressed: _busy ? null : () => widget.onDone(false),
                child: Text(l.datasheetCancel),
              ),
              const SizedBox(width: 8),
              FilledButton(
                key: const Key('plecs.save'),
                onPressed: _busy || !_model.isMosfet || _values == null
                    ? null
                    : _save,
                child: Text(l.datasheetSave),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

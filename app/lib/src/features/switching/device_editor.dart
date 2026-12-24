// Dialog with the datasheet values of a MOSFET for real switching edges. The checks are Rust's
// (`detailed_device_check`); here only the text of a field must be a number.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../messages.dart';
import '../../rust/detail.dart';
import '../../units.dart';
import 'detailed_devices.dart';

/// Asks for the values of a device and saves them. With [replaces] the device [initial] of that id
/// is changed. Else a new one is added: its fields start empty, so that no value of another part
/// gets its name, and [initial] only shows how to write them. Returns the id, `null` if cancelled.
Future<String?> editDetailedDevice(
  BuildContext context, {
  required DetailedDeviceDto initial,
  String? replaces,
}) => showDialog<String>(
  context: context,
  barrierDismissible: false,
  builder: (_) => DetailedDeviceDialog(initial: initial, replaces: replaces),
);

/// A number field: key (also the test key), unit and value.
class _Num {
  _Num(this.unit, double? value, {double? example})
    : text = TextEditingController(text: _format(value, unit)),
      hint = _format(example, unit);

  static String _format(double? v, String unit) =>
      v == null ? '' : formatInput(v, unit, prefix: unitTakesPrefix(unit));

  final String unit;

  /// Shown while the field is empty.
  final String hint;
  final TextEditingController text;

  /// The value in the SI unit, `null` if the text is not a number.
  double? get value {
    final v = parseInput(text.text.trim(), unit);
    return v != null && v.isFinite ? v : null;
  }
}

class DetailedDeviceDialog extends ConsumerStatefulWidget {
  const DetailedDeviceDialog({super.key, required this.initial, this.replaces});

  final DetailedDeviceDto initial;
  final String? replaces;

  @override
  ConsumerState<DetailedDeviceDialog> createState() =>
      _DetailedDeviceDialogState();
}

class _DetailedDeviceDialogState extends ConsumerState<DetailedDeviceDialog> {
  late final DetailedDeviceDto _d = widget.initial;
  late final bool _isNew = widget.replaces == null;
  late final _source = _isNew ? null : _d.source;
  late final _body = _d.body;
  late final _recovery = _body?.recovery;

  late final Map<String, TextEditingController> _texts = {
    'id': TextEditingController(text: widget.replaces ?? ''),
    'description': TextEditingController(
      text: widget.replaces == null ? '' : _d.description,
    ),
    'title': TextEditingController(text: _source?.title),
    'manufacturer': TextEditingController(text: _source?.manufacturer),
    'revision': TextEditingController(text: _source?.revision),
    'page': TextEditingController(text: _source?.page),
    'by': TextEditingController(text: _source?.by),
  };

  /// A field without a neutral default: empty for a new device.
  _Num _num0(String unit, double? v) =>
      _isNew ? _Num(unit, null, example: v) : _Num(unit, v);

  late final Map<String, _Num> _nums = {
    'v_ds_max': _num0('V', _d.vDsMax),
    'v_gs_1': _num0('V', _d.transferLow.vGs),
    'i_d_1': _num0('A', _d.transferLow.iD),
    'v_gs_2': _num0('V', _d.transferHigh.vGs),
    'i_d_2': _num0('A', _d.transferHigh.iD),
    'v_gs_on': _num0('V', _d.vGsOn),
    'r_ds_on_25': _num0('Ω', _d.rDsOn25),
    'r_ds_on_tc': _num0('1/K', _d.rDsOnTc),
    'r_g_int': _num0('Ω', _d.rGInt),
    'l_d': _num0('H', _d.lD),
    'l_s': _num0('H', _d.lS),
    'l_g': _num0('H', _d.lG),
    'alpha': _Num('', _isNew ? 2 : _d.alpha),
    'v_th_tc': _Num('V/K', _isNew ? 0 : _d.vThTc),
    'mobility_exp': _Num('', _isNew ? 0 : _d.mobilityExp),
    'lambda': _Num('1/V', _isNew ? 0 : _d.lambda),
    'dibl': _Num('', _isNew ? 0 : _d.dibl),
    'v_f0': _num0('V', _body?.vF0),
    'r_f': _num0('Ω', _body?.rF),
    'v_f0_tc': _Num('V/K', _isNew ? 0 : _body?.vF0Tc ?? 0),
    'r_f_tc': _Num('1/K', _isNew ? 0 : _body?.rFTc ?? 0),
    'i_f': _num0('A', _recovery?.iF),
    'di_dt': _num0('A/s', _recovery?.diDt),
    'q_rr': _num0('C', _recovery?.qRr),
    'i_rm': _num0('A', _recovery?.iRm),
  };

  /// V_DS, C_iss, C_oss, C_rss per row.
  late final List<List<_Num>> _rows = [
    for (final c in _d.capacitances) _row(c, example: _isNew),
  ];

  late bool _hasBody = _body != null;
  late bool _hasRecovery = _recovery != null;
  late bool _kelvin = !_isNew && _d.kelvinSource;
  final _more = ExpansibleController();

  /// The fields of "more values".
  static const _moreKeys = {
    'alpha',
    'v_th_tc',
    'mobility_exp',
    'lambda',
    'dibl',
    'v_f0_tc',
    'r_f_tc',
  };

  /// Fields that hold no number, after an attempt to save.
  Set<_Num> _wrong = const {};
  String? _error;
  bool _busy = false;

  static List<_Num> _row(CapacitanceRowDto? c, {bool example = false}) => [
    for (final (unit, v) in [
      ('V', c?.vDs),
      ('F', c?.cIss),
      ('F', c?.cOss),
      ('F', c?.cRss),
    ])
      example ? _Num(unit, null, example: v) : _Num(unit, v),
  ];

  /// The rows that are filled in; the first one if none is.
  List<List<_Num>> get _usedRows {
    final used = [
      for (final r in _rows)
        if (r.any((n) => n.text.text.trim().isNotEmpty)) r,
    ];
    return used.isEmpty ? [_rows.first] : used;
  }

  void _removeRow(List<_Num> r) {
    setState(() => _rows.remove(r));
    // The fields still hold the controllers until the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final n in r) {
        n.text.dispose();
      }
    });
  }

  @override
  void dispose() {
    _more.dispose();
    for (final t in _texts.values) {
      t.dispose();
    }
    for (final n in [..._nums.values, ..._rows.expand((r) => r)]) {
      n.text.dispose();
    }
    super.dispose();
  }

  /// Fields that are not in use, because the device has no body diode or no recovery.
  Set<String> get _unused => {
    if (!_hasBody) ...['v_f0', 'r_f', 'v_f0_tc', 'r_f_tc'],
    if (!_hasBody || !_hasRecovery) ...['i_f', 'di_dt', 'q_rr', 'i_rm'],
  };

  Future<void> _save() async {
    final rows = _usedRows;
    final used = [
      for (final e in _nums.entries)
        if (!_unused.contains(e.key)) e.value,
      ...rows.expand((r) => r),
    ];
    final wrong = {
      for (final n in used)
        if (n.value == null) n,
    };
    setState(() {
      _wrong = wrong;
      _error = wrong.isEmpty ? null : context.l10n.switchingDeviceNumbers;
    });
    if (wrong.any((n) => _moreKeys.any((k) => _nums[k] == n))) _more.expand();
    if (wrong.isNotEmpty) return;
    double n(String key) => _nums[key]!.value!;
    String t(String key) => _texts[key]!.text.trim();
    final device = DetailedDeviceDto(
      id: t('id'),
      description: t('description').isEmpty ? t('id') : t('description'),
      vDsMax: n('v_ds_max'),
      transferLow: TransferPointDto(vGs: n('v_gs_1'), iD: n('i_d_1')),
      transferHigh: TransferPointDto(vGs: n('v_gs_2'), iD: n('i_d_2')),
      alpha: n('alpha'),
      vThTc: n('v_th_tc'),
      mobilityExp: n('mobility_exp'),
      lambda: n('lambda'),
      dibl: n('dibl'),
      vGsOn: n('v_gs_on'),
      rDsOn25: n('r_ds_on_25'),
      rDsOnTc: n('r_ds_on_tc'),
      rGInt: n('r_g_int'),
      capacitances: [
        for (final r in rows)
          CapacitanceRowDto(
            vDs: r[0].value!,
            cIss: r[1].value!,
            cOss: r[2].value!,
            cRss: r[3].value!,
          ),
      ],
      body: !_hasBody
          ? null
          : BodyDiodeDto(
              vF0: n('v_f0'),
              vF0Tc: n('v_f0_tc'),
              rF: n('r_f'),
              rFTc: n('r_f_tc'),
              recovery: !_hasRecovery
                  ? null
                  : RecoveryPointDto(
                      iF: n('i_f'),
                      diDt: n('di_dt'),
                      qRr: n('q_rr'),
                      iRm: n('i_rm'),
                    ),
            ),
      lD: n('l_d'),
      lS: n('l_s'),
      lG: n('l_g'),
      kelvinSource: _kelvin,
      // An `example-…` device has invented values and no datasheet.
      source: t('id').toLowerCase().startsWith('example-')
          ? null
          : DetailSourceDto(
              title: t('title'),
              manufacturer: t('manufacturer'),
              revision: t('revision'),
              page: t('page'),
              by: t('by'),
            ),
    );
    setState(() => _busy = true);
    try {
      await ref
          .read(detailedDevicesProvider.notifier)
          .put(device, replaces: widget.replaces);
      if (mounted) Navigator.of(context).pop(device.id);
    } catch (e) {
      if (mounted) setState(() => _error = localizedError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _num(String key, String label, {double width = 150}) =>
      _numField(_nums[key]!, label, Key('switching.device.$key'), width: width);

  Widget _numField(_Num n, String label, Key key, {double width = 150}) =>
      SizedBox(
        width: width,
        child: TextField(
          key: key,
          controller: n.text,
          decoration: InputDecoration(
            isDense: true,
            labelText: label,
            hintText: n.hint.isEmpty ? null : n.hint,
            suffixText: n.unit.isEmpty ? null : n.unit,
            errorText: _wrong.contains(n)
                ? context.l10n.schematicFieldNotANumberError
                : null,
            errorMaxLines: 2,
          ),
        ),
      );

  Widget _text(String key, String label, {double width = 230}) => SizedBox(
    width: width,
    child: TextField(
      key: Key('switching.device.$key'),
      controller: _texts[key],
      decoration: InputDecoration(isDense: true, labelText: label),
    ),
  );

  Widget _section(String title, List<Widget> fields, {String? hint}) => Padding(
    padding: const EdgeInsets.only(top: 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleSmall),
        if (hint != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(hint, style: Theme.of(context).textTheme.bodySmall),
          ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: fields,
        ),
      ],
    ),
  );

  Widget _check(String key, String label, bool value, ValueChanged<bool> set) =>
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Checkbox(
            key: Key('switching.device.$key'),
            value: value,
            onChanged: (v) => setState(() => set(v ?? false)),
          ),
          Flexible(child: Text(label)),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return AlertDialog(
      title: Text(
        widget.replaces == null
            ? l.switchingDeviceNew
            : l.switchingDeviceEdit(widget.replaces!),
      ),
      content: SizedBox(
        width: 700,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.replaces == null
                    ? l.switchingDeviceNewHint
                    : l.switchingDeviceEditHint,
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  _text('id', l.switchingDeviceId),
                  _text(
                    'description',
                    l.switchingDeviceDescription,
                    width: 400,
                  ),
                ],
              ),
              _section(l.switchingDeviceSource, [
                _text('title', l.switchingDeviceSourceTitle),
                _text('manufacturer', l.switchingDeviceManufacturer),
                _text('revision', l.switchingDeviceRevision),
                _text('page', l.switchingDevicePage),
                _text('by', l.switchingDeviceBy),
              ]),
              _section(l.switchingDeviceChannel, [
                _num('v_ds_max', 'V_DS,max'),
                _num('r_ds_on_25', 'R_DS(on) (25 °C)'),
                _num('v_gs_on', l.switchingDeviceAtVgs),
                _num('r_ds_on_tc', l.switchingDeviceRdsTc),
              ]),
              _section(l.switchingDeviceTransfer, [
                _num('v_gs_1', 'V_GS 1'),
                _num('i_d_1', 'I_D 1'),
                _num('v_gs_2', 'V_GS 2'),
                _num('i_d_2', 'I_D 2'),
              ], hint: l.switchingDeviceTransferHint),
              _section(l.switchingDeviceCapacitances, [
                for (final (k, r) in _rows.indexed)
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (final (c, name) in const [
                        'V_DS',
                        'C_iss',
                        'C_oss',
                        'C_rss',
                      ].indexed)
                        _numField(
                          r[c],
                          name,
                          Key('switching.device.cap.$k.$c'),
                          width: 130,
                        ),
                      IconButton(
                        key: Key('switching.device.cap.$k.delete'),
                        tooltip: l.switchingDeviceRowDelete,
                        icon: const Icon(Icons.delete_outline),
                        onPressed: _rows.length < 2
                            ? null
                            : () => _removeRow(r),
                      ),
                    ],
                  ),
                OutlinedButton.icon(
                  key: const Key('switching.device.cap.add'),
                  icon: const Icon(Icons.add),
                  label: Text(l.switchingDeviceRowAdd),
                  onPressed: () => setState(() => _rows.add(_row(null))),
                ),
              ], hint: l.switchingDeviceCapacitancesHint),
              _section(l.switchingDeviceGate, [
                _num('r_g_int', l.switchingDeviceRgInt, width: 230),
              ]),
              _section(l.switchingDeviceBody, [
                _check(
                  'hasBody',
                  l.switchingDeviceHasBody,
                  _hasBody,
                  (v) => _hasBody = v,
                ),
                if (_hasBody) ...[
                  _num('v_f0', 'V_F0'),
                  _num('r_f', 'r_F'),
                  _check(
                    'hasRecovery',
                    l.switchingDeviceHasRecovery,
                    _hasRecovery,
                    (v) => _hasRecovery = v,
                  ),
                  if (_hasRecovery) ...[
                    _num('i_f', 'I_F'),
                    _num('di_dt', 'di/dt'),
                    _num('q_rr', 'Q_rr'),
                    _num('i_rm', 'I_rrm'),
                  ],
                ],
              ], hint: _hasBody ? l.switchingDeviceBodyHint : null),
              _section(l.switchingDevicePackage, [
                _num('l_d', l.switchingDeviceLd),
                _num('l_s', l.switchingDeviceLs),
                _num('l_g', l.switchingDeviceLg),
                _check(
                  'kelvin',
                  l.switchingDeviceKelvin,
                  _kelvin,
                  (v) => _kelvin = v,
                ),
              ], hint: l.switchingDevicePackageHint),
              ExpansionTile(
                key: const Key('switching.device.more'),
                controller: _more,
                tilePadding: EdgeInsets.zero,
                childrenPadding: const EdgeInsets.only(bottom: 12),
                title: Text(l.switchingDeviceMore),
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        _num('alpha', l.switchingDeviceAlpha, width: 230),
                        _num('v_th_tc', l.switchingDeviceVthTc, width: 230),
                        _num(
                          'mobility_exp',
                          l.switchingDeviceMobility,
                          width: 230,
                        ),
                        _num('lambda', l.switchingDeviceLambda, width: 230),
                        _num('dibl', l.switchingDeviceDibl, width: 230),
                        if (_hasBody) ...[
                          _num('v_f0_tc', l.switchingDeviceVf0Tc, width: 230),
                          _num('r_f_tc', l.switchingDeviceRfTc, width: 230),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        if (_error != null)
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Text(
              _error!,
              key: const Key('switching.device.error'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        TextButton(
          key: const Key('switching.device.cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l.switchingCancel),
        ),
        FilledButton(
          key: const Key('switching.device.save'),
          onPressed: _busy ? null : _save,
          child: Text(l.switchingDeviceSave),
        ),
      ],
    );
  }
}

// Characteristic of an inductor that saturates or of a capacitor that depends on the voltage: its line
// in the property panel and the dialog that sets it. The curves, the checks and the inductor of a core
// are calculated in Rust (jouleon-ffi `nonlinear`); this file only holds the inputs.
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../messages.dart';
import '../../rust/nonlinear.dart';
import '../../rust/schematic.dart';
import '../../units.dart';
import '../../widgets/line_plot.dart';
import '../encyclopedia/book_button.dart';
import '../encyclopedia/encyclopedia.dart';
import '../magnetics/magnetics_page.dart' show magneticCoresProvider;
import '../project/project_controller.dart' show magneticMaterialsProvider;
import 'schematic_model.dart';

/// Name of a kind of characteristic.
String characteristicKindName(CharacteristicKind k) => switch (k) {
  CharacteristicKind.softKnee => currentL10n.schematicCharacteristicSoftKnee,
  CharacteristicKind.incrementalInductance =>
    currentL10n.schematicCharacteristicIncrementalL,
  CharacteristicKind.apparentInductance =>
    currentL10n.schematicCharacteristicApparentL,
  CharacteristicKind.flux => currentL10n.schematicCharacteristicFlux,
  CharacteristicKind.core => currentL10n.schematicCharacteristicCore,
  CharacteristicKind.derating => currentL10n.schematicCharacteristicDerating,
  CharacteristicKind.incrementalCapacitance =>
    currentL10n.schematicCharacteristicIncrementalC,
  CharacteristicKind.charge => currentL10n.schematicCharacteristicCharge,
};

/// What the pairs of the table of [k] are, with units.
String _tableLabel(CharacteristicKind k) => switch (k) {
  CharacteristicKind.incrementalInductance ||
  CharacteristicKind.apparentInductance =>
    currentL10n.schematicCharacteristicTableL,
  CharacteristicKind.flux => currentL10n.schematicCharacteristicTableFlux,
  CharacteristicKind.derating =>
    currentL10n.schematicCharacteristicTableDerating,
  CharacteristicKind.charge => currentL10n.schematicCharacteristicTableCharge,
  _ => currentL10n.schematicCharacteristicTableC,
};

/// An example of the pairs of [k], read by [parseSiPairs].
String _tableExample(CharacteristicKind k) => formatSiPairs(switch (k) {
  CharacteristicKind.incrementalInductance ||
  CharacteristicKind.apparentInductance => const [
    (0, 10e-6),
    (10, 8e-6),
    (20, 4e-6),
  ],
  CharacteristicKind.flux => const [(0, 0), (10, 90e-6), (20, 150e-6)],
  CharacteristicKind.derating => const [(0, 1), (25, 0.7), (50, 0.4)],
  CharacteristicKind.charge => const [(0, 0), (25, 22e-6), (50, 35e-6)],
  _ => const [(0, 1e-6), (25, 0.7e-6), (50, 0.4e-6)],
});

/// The line of the property panel: constant value or the kind of the characteristic, with the
/// buttons that set and remove it.
class CharacteristicSection extends StatelessWidget {
  const CharacteristicSection({
    super.key,
    required this.symbol,
    required this.onChanged,
  });

  final SchematicSymbolDto symbol;
  final ValueChanged<SchematicSymbolDto> onChanged;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final now = symbolCharacteristic(symbol: symbol);
    final inductor = symbol.kind == SchematicSymbolKind.inductor;
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            inductor
                ? l.schematicSaturationTitle
                : l.schematicVoltageDependenceTitle,
            style: theme.textTheme.titleSmall,
          ),
          Text(
            now == null
                ? l.schematicCharacteristicNone
                : characteristicKindName(now.kind),
            key: const Key('schematic.characteristic.kind'),
            style: theme.textTheme.bodySmall,
          ),
          Wrap(
            spacing: 8,
            children: [
              TextButton.icon(
                key: const Key('schematic.characteristic.edit'),
                onPressed: () async {
                  final next = await showDialog<SchematicSymbolDto>(
                    context: context,
                    builder: (_) => CharacteristicDialog(symbol: symbol),
                  );
                  if (next != null) onChanged(next);
                },
                icon: const Icon(Icons.show_chart, size: 18),
                label: Text(
                  now == null
                      ? l.schematicCharacteristicAdd
                      : l.schematicCharacteristicEdit,
                ),
              ),
              if (now != null)
                TextButton.icon(
                  key: const Key('schematic.characteristic.remove'),
                  onPressed: () =>
                      onChanged(symbolWithCharacteristic(symbol: symbol)),
                  icon: const Icon(Icons.delete_outline, size: 18),
                  label: Text(l.schematicCharacteristicRemove),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Sets the characteristic of [symbol]; pops the changed symbol.
class CharacteristicDialog extends ConsumerStatefulWidget {
  const CharacteristicDialog({super.key, required this.symbol});

  final SchematicSymbolDto symbol;

  @override
  ConsumerState<CharacteristicDialog> createState() =>
      _CharacteristicDialogState();
}

class _CharacteristicDialogState extends ConsumerState<CharacteristicDialog> {
  /// Points of the preview.
  static const _points = 200;

  late final List<CharacteristicKind> _kinds = characteristicKinds(
    kind: widget.symbol.kind,
  );
  late CharacteristicKind _kind;
  final _fields = <String, TextEditingController>{};
  String? _core, _material;
  bool _fringing = true;

  /// The current inputs as a symbol and their curve, or the error of Rust.
  SchematicSymbolDto? _next;
  CharacteristicCurveDto? _curve;
  String? _error;

  TextEditingController _field(String key) =>
      _fields.putIfAbsent(key, TextEditingController.new);

  void _set(String key, double? value, String unit) =>
      _field(key).text = value == null ? '' : formatInput(value, unit);

  double? _value(String key, String unit) =>
      parseInput(_field(key).text.trim(), unit);

  @override
  void initState() {
    super.initState();
    final d = symbolCharacteristic(symbol: widget.symbol);
    _kind = d?.kind ?? _kinds.first;
    _set('iSat', d?.iSat, 'A');
    _set('drop', d == null ? 0.3 : d.drop, '');
    _set('lMin', d?.lMin, 'H');
    _set('turns', d?.turns?.toDouble(), '');
    _set('gap', d?.gap ?? 0, 'm');
    _set('tCore', 100, '°C');
    _set('iMax', null, 'A');
    if (d != null && d.x.isNotEmpty) {
      _field('table').text = formatSiPairs([
        for (var k = 0; k < d.x.length; k++) (d.x[k], d.y[k]),
      ]);
    }
    _update();
  }

  @override
  void dispose() {
    for (final c in _fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  /// The inputs as DTO; `null` while a value is missing.
  CharacteristicDto? _dto() {
    final none = Float64List(0);
    switch (_kind) {
      case CharacteristicKind.softKnee:
        final iSat = _value('iSat', 'A'), drop = _value('drop', '');
        final lMin = _value('lMin', 'H');
        if (iSat == null || drop == null || lMin == null) return null;
        return CharacteristicDto(
          kind: _kind,
          iSat: iSat,
          drop: drop,
          lMin: lMin,
          x: none,
          y: none,
        );
      case CharacteristicKind.core:
        final turns = _value('turns', ''), gap = _value('gap', 'm');
        final tCore = _value('tCore', '°C'), iMax = _value('iMax', 'A');
        final core = _core, material = _material;
        if (core == null ||
            material == null ||
            turns == null ||
            turns < 1 ||
            turns != turns.roundToDouble() ||
            gap == null ||
            tCore == null ||
            iMax == null) {
          return null;
        }
        return CharacteristicDto(
          kind: _kind,
          x: none,
          y: none,
          core: InductorCoreDto(
            core: core,
            material: material,
            turns: turns.toInt(),
            gap: gap,
            fringing: _fringing,
            tCore: tCore,
            iMax: iMax,
          ),
        );
      default:
        final pairs = parseSiPairs(_field('table').text);
        if (pairs == null || pairs.isEmpty) return null;
        return CharacteristicDto(
          kind: _kind,
          x: Float64List.fromList([for (final p in pairs) p.$1]),
          y: Float64List.fromList([for (final p in pairs) p.$2]),
        );
    }
  }

  void _update() {
    _next = null;
    _curve = null;
    _error = null;
    final d = _dto();
    if (d == null) return;
    try {
      final s = symbolWithCharacteristic(
        symbol: widget.symbol,
        characteristic: d,
      );
      _curve = symbolCharacteristicCurve(symbol: s, points: _points);
      _next = s;
    } catch (e) {
      _error = localizedError(e);
    }
  }

  Widget _input(String key, String label, String unit) => SizedBox(
    width: 170,
    child: TextField(
      key: Key('schematic.characteristic.$key'),
      controller: _field(key),
      decoration: InputDecoration(
        isDense: true,
        labelText: label,
        suffixText: unit.isEmpty ? null : inputUnit(unit),
      ),
      onChanged: (_) => setState(_update),
    ),
  );

  Widget _choice(
    String key,
    String label,
    String? value,
    List<String> ids,
    ValueChanged<String?> set,
  ) => DropdownButtonFormField<String>(
    key: Key('schematic.characteristic.$key'),
    isExpanded: true,
    initialValue: value,
    decoration: InputDecoration(isDense: true, labelText: label),
    items: [
      for (final id in ids)
        DropdownMenuItem(
          value: id,
          child: Text(id, overflow: TextOverflow.ellipsis),
        ),
    ],
    onChanged: (v) => setState(() {
      set(v);
      _update();
    }),
  );

  List<Widget> _inputs(BuildContext context) {
    final l = context.l10n;
    Widget row(List<Widget> children) =>
        Wrap(spacing: 12, runSpacing: 12, children: children);
    return switch (_kind) {
      CharacteristicKind.softKnee => [
        row([
          _input('iSat', l.schematicCharacteristicISat, 'A'),
          _input('drop', l.schematicCharacteristicDrop, ''),
          _input('lMin', l.schematicCharacteristicLMin, 'H'),
        ]),
        const SizedBox(height: 8),
        Text(
          l.schematicCharacteristicSoftKneeHint,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
      CharacteristicKind.core => [
        _choice('core', l.magneticsCoreLabel, _core, [
          for (final c in ref.watch(magneticCoresProvider)) c.id,
        ], (v) => _core = v),
        const SizedBox(height: 12),
        _choice('material', l.schematicCharacteristicMaterial, _material, [
          for (final m in ref.watch(magneticMaterialsProvider)) m.id,
        ], (v) => _material = v),
        const SizedBox(height: 12),
        row([
          _input('turns', l.schematicParamCoreTurns, ''),
          _input('gap', l.schematicCharacteristicGap, 'm'),
          _input('tCore', l.schematicCharacteristicTCore, '°C'),
          _input('iMax', l.schematicCharacteristicIMax, 'A'),
        ]),
        CheckboxListTile(
          key: const Key('schematic.characteristic.fringing'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(l.schematicCharacteristicFringing),
          value: _fringing,
          onChanged: (v) => setState(() {
            _fringing = v ?? true;
            _update();
          }),
        ),
        Text(
          l.schematicCharacteristicCoreHint,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
      _ => [
        TextField(
          key: const Key('schematic.characteristic.table'),
          controller: _field('table'),
          minLines: 2,
          maxLines: 6,
          decoration: InputDecoration(
            labelText: _tableLabel(_kind),
            helperText: l.schematicCharacteristicTableHint(
              _tableExample(_kind),
            ),
            helperMaxLines: 3,
            errorText: parseSiPairs(_field('table').text) == null
                ? l.schematicPwlError
                : null,
            errorMaxLines: 3,
          ),
          onChanged: (_) => setState(_update),
        ),
      ],
    };
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final inductor = widget.symbol.kind == SchematicSymbolKind.inductor;
    final curve = _curve;
    final next = _next;
    return AlertDialog(
      key: const Key('schematic.characteristic.dialog'),
      title: WithBook(
        Article.nonlinearLc,
        child: Text(
          inductor
              ? l.schematicSaturationTitle
              : l.schematicVoltageDependenceTitle,
        ),
      ),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<CharacteristicKind>(
                key: const Key('schematic.characteristic.kindChoice'),
                isExpanded: true,
                initialValue: _kind,
                decoration: InputDecoration(
                  isDense: true,
                  labelText: l.schematicCharacteristicKindLabel,
                ),
                items: [
                  for (final k in _kinds)
                    DropdownMenuItem(
                      value: k,
                      child: Text(
                        characteristicKindName(k),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (k) => setState(() {
                  if (k == null || k == _kind) return;
                  _kind = k;
                  // The numbers of another table mean something else.
                  _field('table').clear();
                  _update();
                }),
              ),
              const SizedBox(height: 12),
              ..._inputs(context),
              const SizedBox(height: 12),
              if (_error case final e?)
                Text(
                  e,
                  key: const Key('schematic.characteristic.error'),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              if (curve != null && next != null) ...[
                Text(
                  [
                    inductor
                        ? l.schematicCharacteristicPreviewL
                        : l.schematicCharacteristicPreviewC,
                    if (next.param('l') case final v?
                        when _kind == CharacteristicKind.core)
                      'L = ${formatSi(v, 'H', digits: 3)}',
                  ].join(' · '),
                  key: const Key('schematic.characteristic.preview'),
                  style: theme.textTheme.bodySmall,
                ),
                SizedBox(
                  height: 200,
                  child: LinePlot(
                    series: [
                      PlotSeries(
                        label: '',
                        decimate: (lo, hi, _) =>
                            samplesInRange(curve.x, curve.incremental, lo, hi),
                      ),
                    ],
                    xStart: curve.x.first,
                    xEnd: curve.x.last,
                    xUnit: inductor ? 'A' : 'V',
                    yUnit: inductor ? 'H' : 'F',
                    showStatus: false,
                    autofocus: false,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('schematic.characteristic.cancel'),
          onPressed: () => Navigator.pop(context),
          child: Text(l.schematicCharacteristicCancel),
        ),
        FilledButton(
          key: const Key('schematic.characteristic.apply'),
          onPressed: next == null ? null : () => Navigator.pop(context, next),
          child: Text(l.schematicCharacteristicApply),
        ),
      ],
    );
  }
}

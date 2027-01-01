// The controller of an own circuit: the section in the run settings (add, switch on and off, tune
// the parameters) and the dialog that edits its connections and its script. The checks, with the
// line of a mistake, come from Rust (`schematic_controller_check`).
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../encyclopedia/encyclopedia.dart';
import '../encyclopedia/book_button.dart';
import '../../../l10n/l10n.dart';
import '../../layout.dart';
import '../../messages.dart';
import '../../rust/schematic.dart';
import '../../widgets/field_width.dart';
import 'circuit_controller.dart';
import 'schematic_api.dart';
import 'schematic_fields.dart';
import 'schematic_model.dart';

/// Section "Controller" of the simulation settings [settings] of [schematic].
class ControllerSection extends ConsumerWidget {
  const ControllerSection({
    super.key,
    required this.schematic,
    required this.settings,
    required this.onChanged,
    this.locked = false,
    this.hint,
  });

  final SchematicDto schematic;
  final SchematicSimDto settings;

  /// Called with the settings with the changed controller.
  final void Function(SchematicSimDto settings) onChanged;

  /// `true` while a run is going on.
  final bool locked;

  /// Note below a controller, e.g. where it is stored.
  final String? hint;

  void _set(CircuitController? c) =>
      onChanged(withController(settings, c?.toJson()));

  Future<void> _edit(
    BuildContext context,
    CircuitController c, {
    bool added = false,
  }) async {
    final edited = await showDialog<CircuitController>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ControllerDialog(schematic: schematic, controller: c),
    );
    // "Apply" without a change is no edit of the project.
    if (edited == null || (!added && edited.toJson() == c.toJson())) return;
    _set(edited);
  }

  Future<void> _add(BuildContext context, WidgetRef ref, String key) async {
    final CircuitController c;
    try {
      c = CircuitController.parse(
        ref.read(schematicApiProvider).newController(schematic, key),
      );
    } catch (e) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(localizedError(e))));
      return;
    }
    await _edit(context, c, added: true);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final json = settings.controllerJson;
    if (json == null) {
      return PopupMenuButton<String>(
        key: const Key('controller.add'),
        enabled: !locked,
        tooltip: l.schematicControllerAddTooltip,
        onSelected: (key) => _add(context, ref, key),
        itemBuilder: (_) => [
          for (final key in ref.read(schematicApiProvider).controllerTemplates)
            PopupMenuItem(
              key: Key('controller.add.$key'),
              value: key,
              child: Text(controllerTemplateName(l, key)),
            ),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.add, size: 18, color: theme.colorScheme.primary),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  l.schematicControllerAdd,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: theme.colorScheme.primary,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    final CircuitController c;
    try {
      c = CircuitController.parse(json);
    } catch (e) {
      return Text(localizedError(e));
    }
    final transient = settings.analysis == SchematicAnalysis.transient;
    return Column(
      key: const Key('controller.section'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Checkbox(
                  key: const Key('controller.enabled'),
                  value: c.enabled,
                  onChanged: locked
                      ? null
                      : (v) => _set(c.copyWith(enabled: v ?? false)),
                ),
                Flexible(child: Text(l.schematicControllerEnabled)),
              ],
            ),
            OutlinedButton.icon(
              key: const Key('controller.edit'),
              onPressed: locked ? null : () => _edit(context, c),
              icon: const Icon(Icons.code),
              label: Text(l.schematicControllerEdit),
            ),
            IconButton(
              key: const Key('controller.remove'),
              tooltip: l.schematicControllerRemove,
              onPressed: locked ? null : () => _remove(context),
              icon: const Icon(Icons.delete_outline),
            ),
            if (c.enabled)
              for (final (k, p) in c.parameters.indexed)
                SizedBox(
                  width: fieldWidthForLabel(context, p.name, min: 110),
                  child: SiField(
                    key: Key('controller.parameter.${p.name}'),
                    label: p.name,
                    unit: '',
                    value: p.value,
                    onCommit: (v) {
                      if (v != null) _set(c.withParameter(k, v));
                    },
                  ),
                ),
          ],
        ),
        if (c.enabled && !transient)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              l.schematicControllerTransientOnly,
              key: const Key('controller.transientOnly'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        if (hint case final hint?)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              hint,
              key: const Key('controller.hint'),
              style: theme.textTheme.bodySmall,
            ),
          ),
      ],
    );
  }

  Future<void> _remove(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(c.l10n.schematicControllerRemoveTitle),
        content: Text(c.l10n.schematicControllerRemoveText),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(c.l10n.schematicControllerCancel),
          ),
          FilledButton(
            key: const Key('controller.remove.confirm'),
            onPressed: () => Navigator.pop(c, true),
            child: Text(c.l10n.schematicControllerRemove),
          ),
        ],
      ),
    );
    if (ok ?? false) _set(null);
  }
}

/// Name of the ready-made controller [key].
String controllerTemplateName(AppLocalizations l, String key) => switch (key) {
  'pi' => l.schematicControllerTemplatePi,
  'pid' => l.schematicControllerTemplatePid,
  'hysteresis' => l.schematicControllerTemplateHysteresis,
  'frequency' => l.schematicControllerTemplateFrequency,
  'phase' => l.schematicControllerTemplatePhase,
  _ => key,
};

/// Edits [controller] of [schematic]; pops the changed controller, or `null` on "Cancel".
class ControllerDialog extends ConsumerStatefulWidget {
  const ControllerDialog({
    super.key,
    required this.schematic,
    required this.controller,
  });

  final SchematicDto schematic;
  final CircuitController controller;

  @override
  ConsumerState<ControllerDialog> createState() => _ControllerDialogState();
}

/// Rows of the lists with an id, so that the text fields stay with their row.
class _Row<T> {
  _Row(this.value) : id = _next++;

  static int _next = 0;
  final int id;
  T value;
}

class _ControllerDialogState extends ConsumerState<ControllerDialog> {
  late CircuitController _c = widget.controller;
  late final _inputs = [for (final x in _c.inputs) _Row(x)];
  late final _outputs = [for (final x in _c.outputs) _Row(x)];
  late final _comparators = [for (final x in _c.comparators) _Row(x)];
  late final _parameters = [for (final x in _c.parameters) _Row(x)];
  late final _script = TextEditingController(text: _c.script);
  late final List<String> _signals, _gates;
  ControllerIssueDto? _issue;

  SchematicApi get _api => ref.read(schematicApiProvider);

  @override
  void initState() {
    super.initState();
    List<String> list(List<String> Function() f) {
      try {
        return f();
      } catch (_) {
        return const [];
      }
    }

    _signals = list(() => _api.controllerSignals(widget.schematic));
    _gates = list(() => _api.controllerGates(widget.schematic));
    _issue = _check();
    _script.addListener(() {
      if (_script.text != _c.script) _changed();
    });
  }

  @override
  void dispose() {
    _script.dispose();
    super.dispose();
  }

  CircuitController _current() => _c.copyWith(
    inputs: [for (final r in _inputs) r.value],
    outputs: [for (final r in _outputs) r.value],
    comparators: [for (final r in _comparators) r.value],
    parameters: [for (final r in _parameters) r.value],
    script: _script.text,
  );

  ControllerIssueDto? _check() =>
      _api.checkController(widget.schematic, _c.toJson());

  /// Takes the fields over and checks them.
  void _changed([CircuitController? timing]) => setState(() {
    if (timing != null) _c = timing;
    _c = _current();
    _issue = _check();
  });

  /// "Apply": the number fields hand over their value when they lose the focus, which the focus
  /// manager does in a microtask of its own.
  void _apply() {
    FocusManager.instance.primaryFocus?.unfocus();
    scheduleMicrotask(() {
      if (mounted) Navigator.pop(context, _current());
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final narrow = MediaQuery.sizeOf(context).width < expandedWidth;
    final settings = _settings(context);
    final script = ScriptField(controller: _script, errorLine: _issue?.line);
    final body = narrow
        ? ListView(
            padding: const EdgeInsets.all(12),
            children: [
              SizedBox(height: 360, child: script),
              const SizedBox(height: 12),
              settings,
            ],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: 400,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: settings,
                ),
              ),
              const VerticalDivider(width: 1),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: script,
                ),
              ),
            ],
          );
    final content = Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
          child: Row(
            children: [
              Expanded(
                child: WithBook(
                  Article.digitalControl,
                  child: Text(
                    l.schematicControllerTitle,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
              ),
              IconButton(
                key: const Key('controller.help'),
                tooltip: l.schematicControllerHelp,
                onPressed: () => _help(context),
                icon: const Icon(Icons.help_outline),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(child: body),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: _status(context),
              ),
              TextButton(
                key: const Key('controller.cancel'),
                onPressed: () => Navigator.pop(context),
                child: Text(l.schematicControllerCancel),
              ),
              // Also with a mistake: an unfinished script can be kept.
              FilledButton(
                key: const Key('controller.apply'),
                onPressed: _apply,
                child: Text(l.schematicControllerApply),
              ),
            ],
          ),
        ),
      ],
    );
    return narrow
        ? Dialog.fullscreen(
            key: const Key('controller.dialog'),
            child: SafeArea(child: content),
          )
        : Dialog(
            key: const Key('controller.dialog'),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1180, maxHeight: 820),
              child: content,
            ),
          );
  }

  Widget _status(BuildContext context) {
    final l = context.l10n;
    final issue = _issue;
    final scheme = Theme.of(context).colorScheme;
    if (issue == null) {
      return Text(
        l.schematicControllerOk,
        key: const Key('controller.ok'),
        style: TextStyle(color: scheme.primary),
      );
    }
    final line = issue.line, text = localizedControllerError(issue.message);
    return Text(
      line == null ? text : l.schematicControllerIssueAt(line, text),
      key: const Key('controller.issue'),
      style: TextStyle(color: scheme.error),
    );
  }

  void _help(BuildContext context) => showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(c.l10n.schematicControllerHelp),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: SelectableText(
            c.l10n.schematicControllerHelpText('#{ duty: 0.25 }'),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: Text(c.l10n.schematicControllerClose),
        ),
      ],
    ),
  );

  Widget _settings(BuildContext context) {
    final l = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _title(l.schematicControllerInputs, 'inputs', () {
          _inputs.add(
            _Row((
              name: _free('x', _inputs.map((r) => r.value.name)),
              signal: _signals.firstOrNull ?? 'v(out)',
            )),
          );
        }),
        for (final r in _inputs) _inputRow(context, r),
        const SizedBox(height: 16),
        _title(l.schematicControllerOutputs, 'outputs', () {
          _outputs.add(
            _Row((
              name: _free('duty', _outputs.map((r) => r.value.name)),
              kind: dutyOutput,
              gates: const [],
              initial: 0,
            )),
          );
        }),
        for (final r in _outputs) ..._outputRow(context, r),
        const SizedBox(height: 16),
        _title(l.schematicControllerComparators, 'comparators', () {
          final level = _levels.firstOrNull;
          _comparators.add(
            _Row((
              name: _free('limit', _comparators.map((r) => r.value.name)),
              signal: _signals.firstOrNull ?? 'v(out)',
              level: level == null ? 1.0 : null,
              levelOutput: level,
              slope: 0.0,
              edge: 'rising',
            )),
          );
        }),
        for (final r in _comparators) ..._comparatorRow(context, r),
        const SizedBox(height: 16),
        _title(l.schematicControllerParameters, 'parameters', () {
          _parameters.add(
            _Row((
              name: _free('k', _parameters.map((r) => r.value.name)),
              value: 1.0,
            )),
          );
        }),
        for (final r in _parameters)
          _line(
            key: 'parameter',
            row: r,
            rows: _parameters,
            name: r.value.name,
            onName: (n) => r.value = (name: n, value: r.value.value),
            child: SiField(
              key: Key('controller.dialog.value.${r.value.name}'),
              label: l.schematicControllerValue,
              unit: '',
              value: r.value.value,
              onCommit: (v) {
                if (v == null) return;
                r.value = (name: r.value.name, value: v);
                _changed();
              },
            ),
          ),
        const SizedBox(height: 16),
        Text(
          l.schematicControllerTiming,
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 8),
        SiField(
          key: const Key('controller.dialog.tSample'),
          label: l.schematicControllerSample,
          hint: l.schematicControllerSampleAuto,
          unit: 's',
          value: _c.tSample,
          optional: true,
          onCommit: (v) => _changed(_c.copyWith(tSample: () => v)),
        ),
        const SizedBox(height: 8),
        SiField(
          key: const Key('controller.dialog.tDelay'),
          label: l.schematicControllerDelay,
          hint: l.schematicControllerDelayAuto,
          unit: 's',
          value: _c.tDelay,
          optional: true,
          onCommit: (v) => _changed(_c.copyWith(tDelay: () => v)),
        ),
        if (_comparators.isNotEmpty) ...[
          const SizedBox(height: 8),
          SiField(
            key: const Key('controller.dialog.tComparator'),
            label: l.schematicControllerComparatorDelay,
            unit: 's',
            value: _c.tComparator,
            onCommit: (v) => _changed(_c.copyWith(tComparator: v ?? 0)),
          ),
        ],
      ],
    );
  }

  /// [base] or [base] with the first free number.
  String _free(String base, Iterable<String> taken) {
    final names = taken.toSet();
    if (!names.contains(base)) return base;
    var k = 2;
    while (names.contains('$base$k')) {
      k++;
    }
    return '$base$k';
  }

  Widget _title(String text, String key, VoidCallback add) => Row(
    children: [
      Expanded(
        child: Text(text, style: Theme.of(context).textTheme.titleSmall),
      ),
      IconButton(
        key: Key('controller.dialog.$key.add'),
        tooltip: context.l10n.schematicControllerAddRow,
        onPressed: () {
          add();
          _changed();
        },
        icon: const Icon(Icons.add),
      ),
    ],
  );

  /// A row: name, [child], delete.
  Widget _line<T>({
    required String key,
    required _Row<T> row,
    required List<_Row<T>> rows,
    required String name,
    required void Function(String name) onName,
    required Widget child,
  }) => Padding(
    key: ValueKey('controller.dialog.$key.${row.id}'),
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 2,
          child: TextFormField(
            key: Key('controller.dialog.$key.${rows.indexOf(row)}.name'),
            initialValue: name,
            decoration: InputDecoration(
              isDense: true,
              labelText: context.l10n.schematicControllerName,
            ),
            onChanged: (n) {
              onName(n.trim());
              _changed();
            },
          ),
        ),
        const SizedBox(width: 8),
        Expanded(flex: 3, child: child),
        IconButton(
          key: Key('controller.dialog.$key.${rows.indexOf(row)}.delete'),
          tooltip: context.l10n.schematicControllerDeleteRow,
          onPressed: () {
            rows.remove(row);
            _changed();
          },
          icon: const Icon(Icons.close, size: 18),
        ),
      ],
    ),
  );

  Widget _inputRow(BuildContext context, _Row<ControllerInput> r) => _line(
    key: 'input',
    row: r,
    rows: _inputs,
    name: r.value.name,
    onName: (n) => r.value = (name: n, signal: r.value.signal),
    child: _signalField(
      context,
      key: 'controller.dialog.input.${_inputs.indexOf(r)}.signal',
      value: r.value.signal,
      onChanged: (s) => r.value = (name: r.value.name, signal: s),
    ),
  );

  /// Typed or chosen: `v(a, b)` between two nets is not in the list.
  Widget _signalField(
    BuildContext context, {
    required String key,
    required String value,
    required void Function(String signal) onChanged,
  }) => Autocomplete<String>(
    initialValue: TextEditingValue(text: value),
    optionsBuilder: (v) =>
        _signals.contains(v.text.trim()) || v.text.trim().isEmpty
        ? _signals
        : _signals.where(
            (s) => s.toLowerCase().contains(v.text.trim().toLowerCase()),
          ),
    onSelected: (s) {
      onChanged(s);
      _changed();
    },
    fieldViewBuilder: (context, text, focus, submit) => TextField(
      key: Key(key),
      controller: text,
      focusNode: focus,
      decoration: InputDecoration(
        isDense: true,
        labelText: context.l10n.schematicControllerSignal,
      ),
      onChanged: (s) {
        onChanged(s.trim());
        _changed();
      },
      onSubmitted: (_) => submit(),
    ),
  );

  /// Names of the thresholds that the script sets.
  List<String> get _levels => [
    for (final r in _outputs)
      if (r.value.kind.type == 'level') r.value.name,
  ];

  /// The type [type] with limits that fit the switches of the drawing: half to twice their drawn
  /// frequency, or a quarter of a period to both sides.
  ControllerOutputKind _kind(String type) {
    if (type == 'phase') return (type: type, min: -0.25, max: 0.25);
    if (type != 'frequency') return (type: type, min: null, max: null);
    final f = widget.schematic.symbols
        .where((s) => _gates.contains(s.name))
        .map((s) => s.param('f_sw') ?? s.param('f_line'))
        .nonNulls
        .firstOrNull;
    return (type: type, min: 0.5 * (f ?? 1e5), max: 2 * (f ?? 1e5));
  }

  /// A drop-down list of [items] (key, text).
  Widget _choice(
    String key,
    String label,
    String value,
    List<(String, String)> items,
    void Function(String) onChanged,
  ) => DropdownButtonFormField<String>(
    key: ValueKey((key, value)),
    isExpanded: true,
    initialValue: value,
    decoration: InputDecoration(isDense: true, labelText: label),
    items: [
      for (final (k, text) in items)
        DropdownMenuItem(
          value: k,
          child: Text(
            text,
            key: Key('$key.$k'),
            overflow: TextOverflow.ellipsis,
          ),
        ),
    ],
    onChanged: (v) {
      if (v == null) return;
      onChanged(v);
      _changed();
    },
  );

  List<Widget> _comparatorRow(
    BuildContext context,
    _Row<ControllerComparator> r,
  ) {
    final l = context.l10n;
    final key = 'controller.dialog.comparator.${_comparators.indexOf(r)}';
    void set({
      String? name,
      String? signal,
      (double?, String?)? level,
      double? slope,
      String? edge,
    }) {
      final v = r.value;
      r.value = (
        name: name ?? v.name,
        signal: signal ?? v.signal,
        level: level == null ? v.level : level.$1,
        levelOutput: level == null ? v.levelOutput : level.$2,
        slope: slope ?? v.slope,
        edge: edge ?? v.edge,
      );
    }

    final v = r.value;
    // The names of outputs carry a prefix, so that none can be taken for the fixed value.
    final level = v.levelOutput == null ? 'fixed' : 'output:${v.levelOutput}';
    final unit = switch (v.signal.isEmpty ? '' : v.signal[0]) {
      'v' => 'V',
      'i' => 'A',
      't' => '°C',
      _ => '',
    };
    return [
      _line(
        key: 'comparator',
        row: r,
        rows: _comparators,
        name: v.name,
        onName: (n) => set(name: n),
        child: _signalField(
          context,
          key: '$key.signal',
          value: v.signal,
          onChanged: (s) => set(signal: s),
        ),
      ),
      Padding(
        key: ValueKey('controller.dialog.comparator.${r.id}.more'),
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: _choice(
                    '$key.level',
                    l.schematicControllerThreshold,
                    level,
                    [
                      ('fixed', l.schematicControllerThresholdFixed),
                      for (final n in {..._levels, ?v.levelOutput})
                        ('output:$n', n),
                    ],
                    (k) => set(
                      level: k == 'fixed'
                          ? (v.level ?? 1.0, null)
                          : (null, k.substring('output:'.length)),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _choice(
                    '$key.edge',
                    l.schematicControllerEdge,
                    v.edge,
                    [
                      ('rising', l.schematicControllerEdgeRising),
                      ('falling', l.schematicControllerEdgeFalling),
                      ('both', l.schematicControllerEdgeBoth),
                    ],
                    (k) => set(edge: k),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                if (v.levelOutput == null) ...[
                  Expanded(
                    child: SiField(
                      key: Key('$key.value'),
                      label: l.schematicControllerValue,
                      unit: unit,
                      value: v.level,
                      onCommit: (x) {
                        if (x == null) return;
                        set(level: (x, null));
                        _changed();
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: SiField(
                    key: Key('$key.slope'),
                    label: l.schematicControllerSlope,
                    unit: unit.isEmpty ? '' : '$unit/s',
                    value: v.slope,
                    onCommit: (x) {
                      set(slope: x ?? 0);
                      _changed();
                    },
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _outputRow(BuildContext context, _Row<ControllerOutput> r) {
    void set({
      String? name,
      ControllerOutputKind? kind,
      List<String>? gates,
      double? Function()? initial,
    }) {
      final v = r.value;
      r.value = (
        name: name ?? v.name,
        kind: kind ?? v.kind,
        gates: gates ?? v.gates,
        initial: initial != null ? initial() : v.initial,
      );
    }

    final l = context.l10n;
    final kind = r.value.kind;
    final key = 'controller.dialog.output.${_outputs.indexOf(r)}';
    final unit = kind.type == 'frequency' ? 'Hz' : '';
    SiField limit(
      String name,
      String label,
      double? value,
      ControllerOutputKind Function(double) change,
    ) => SiField(
      key: Key('$key.$name'),
      label: label,
      unit: unit,
      value: value,
      onCommit: (v) {
        if (v == null) return;
        set(kind: change(v));
        _changed();
      },
    );

    return [
      _line(
        key: 'output',
        row: r,
        rows: _outputs,
        name: r.value.name,
        onName: (n) => set(name: n),
        child: SiField(
          key: Key('$key.initial'),
          label: l.schematicControllerInitial,
          hint: switch (kind.type) {
            'duty' || 'frequency' => l.schematicControllerInitialAuto,
            _ => '0',
          },
          unit: unit,
          value: r.value.initial,
          optional: true,
          onCommit: (v) {
            set(initial: () => v);
            _changed();
          },
        ),
      ),
      Padding(
        key: ValueKey('controller.dialog.output.${r.id}.kind'),
        padding: const EdgeInsets.only(bottom: 8),
        child: _choice(
          '$key.kind',
          l.schematicControllerKind,
          kind.type,
          [
            ('duty', l.schematicControllerKindDuty),
            ('frequency', l.schematicControllerKindFrequency),
            ('phase', l.schematicControllerKindPhase),
            ('state', l.schematicControllerKindState),
            ('level', l.schematicControllerKindLevel),
          ],
          (k) => set(
            kind: _kind(k),
            gates: k == 'level' ? const [] : null,
            initial: () => null,
          ),
        ),
      ),
      if (kind.min != null || kind.max != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            children: [
              Expanded(
                child: limit(
                  'min',
                  l.schematicControllerMin,
                  kind.min,
                  (v) => (type: kind.type, min: v, max: kind.max),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: limit(
                  'max',
                  l.schematicControllerMax,
                  kind.max,
                  (v) => (type: kind.type, min: kind.min, max: v),
                ),
              ),
            ],
          ),
        ),
      // A threshold has no switches.
      if (kind.type != 'level' || r.value.gates.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Semantics(
            container: true,
            explicitChildNodes: true,
            label: l.schematicControllerGates(r.value.name),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                // Also names that are not in the drawing any more, so that they can be taken out.
                for (final g in {..._gates, ...r.value.gates})
                  FilterChip(
                    key: Key('$key.gate.$g'),
                    label: Text(g),
                    selected: r.value.gates.contains(g),
                    onSelected: (on) {
                      set(
                        gates: [
                          for (final x in r.value.gates)
                            if (x != g) x,
                          if (on) g,
                        ],
                      );
                      _changed();
                    },
                  ),
              ],
            ),
          ),
        ),
    ];
  }
}

/// Text field for a script: fixed-width font, line numbers, Tab indents (Shift+Tab takes it back,
/// a selection moves as a whole), Esc leaves the field; [errorLine] (from 1) is marked. Long
/// lines scroll sideways.
class ScriptField extends StatefulWidget {
  const ScriptField({super.key, required this.controller, this.errorLine});

  final TextEditingController controller;
  final int? errorLine;

  @override
  State<ScriptField> createState() => _ScriptFieldState();
}

class _ScriptFieldState extends State<ScriptField> {
  final _vertical = ScrollController(), _horizontal = ScrollController();

  static const _style = TextStyle(
    fontFamily: 'monospace',
    fontFamilyFallback: ['Consolas', 'Courier New'],
    fontSize: 13,
    height: 1.5,
  );
  static const _strut = StrutStyle(
    fontSize: 13,
    height: 1.5,
    forceStrutHeight: true,
  );

  @override
  void dispose() {
    _vertical.dispose();
    _horizontal.dispose();
    super.dispose();
  }

  static const _tab = '    ';

  void _indent() {
    final v = widget.controller.value;
    if (!v.selection.isValid) return;
    if (v.selection.textInside(v.text).contains('\n')) {
      _shiftLines((line) => line.isEmpty ? line : '$_tab$line');
      return;
    }
    widget.controller.value = TextEditingValue(
      text: v.text.replaceRange(v.selection.start, v.selection.end, _tab),
      selection: TextSelection.collapsed(
        offset: v.selection.start + _tab.length,
      ),
    );
  }

  void _outdent() =>
      _shiftLines((line) => line.replaceFirst(RegExp('^( {1,4}|\t)'), ''));

  /// Changes the lines of the selection, which stays on them.
  void _shiftLines(String Function(String line) shift) {
    final v = widget.controller.value;
    final sel = v.selection;
    if (!sel.isValid) return;
    final from = sel.start == 0
        ? 0
        : v.text.lastIndexOf('\n', sel.start - 1) + 1;
    // A selection that ends at the start of a line does not include that line.
    final last = sel.isCollapsed ? sel.end : sel.end - 1;
    final next = v.text.indexOf('\n', last);
    final to = next < 0 ? v.text.length : next;
    final old = v.text.substring(from, to).split('\n');
    final lines = old.map(shift).toList();
    final moved = lines.first.length - old.first.length;
    final block = lines.join('\n');
    final start = (sel.start + moved).clamp(from, from + block.length);
    // Not before the last line, also when the end was inside the indent that is gone.
    final lastLine = from + block.length - lines.last.length;
    final shifted = sel.end + block.length - (to - from);
    final end = shifted < lastLine ? lastLine : shifted;
    widget.controller.value = TextEditingValue(
      text: v.text.replaceRange(from, to, block),
      selection: TextSelection(
        baseOffset: start,
        extentOffset: end < start ? start : end,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      child: LayoutBuilder(
        builder: (context, box) => Scrollbar(
          controller: _vertical,
          child: SingleChildScrollView(
            controller: _vertical,
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: ListenableBuilder(
                    listenable: widget.controller,
                    builder: (context, _) => _lineNumbers(scheme),
                  ),
                ),
                Expanded(
                  child: Scrollbar(
                    controller: _horizontal,
                    child: SingleChildScrollView(
                      controller: _horizontal,
                      scrollDirection: Axis.horizontal,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minWidth: (box.maxWidth - 80).clamp(80, 4000),
                          minHeight: (box.maxHeight - 24).clamp(80, 4000),
                        ),
                        child: IntrinsicWidth(
                          child: CallbackShortcuts(
                            bindings: {
                              const SingleActivator(LogicalKeyboardKey.tab):
                                  _indent,
                              const SingleActivator(
                                LogicalKeyboardKey.tab,
                                shift: true,
                              ): _outdent,
                              // Tab is taken, so this is the way on by keyboard.
                              const SingleActivator(
                                LogicalKeyboardKey.escape,
                              ): () => FocusManager.instance.primaryFocus
                                  ?.nextFocus(),
                            },
                            child: Semantics(
                              label: context.l10n.schematicControllerScript,
                              child: TextField(
                                key: const Key('controller.script'),
                                controller: widget.controller,
                                maxLines: null,
                                keyboardType: TextInputType.multiline,
                                autocorrect: false,
                                enableSuggestions: false,
                                smartDashesType: SmartDashesType.disabled,
                                smartQuotesType: SmartQuotesType.disabled,
                                style: _style,
                                strutStyle: _strut,
                                decoration: const InputDecoration(
                                  border: InputBorder.none,
                                  enabledBorder: InputBorder.none,
                                  focusedBorder: InputBorder.none,
                                  filled: false,
                                  isCollapsed: true,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _lineNumbers(ColorScheme scheme) {
    final n = '\n'.allMatches(widget.controller.text).length + 1;
    return Text.rich(
      TextSpan(
        children: [
          for (var k = 1; k <= n; k++)
            TextSpan(
              text: k == n ? '$k' : '$k\n',
              style: k == widget.errorLine
                  ? TextStyle(color: scheme.error, fontWeight: FontWeight.bold)
                  : null,
            ),
        ],
      ),
      key: const Key('controller.script.lines'),
      textAlign: TextAlign.right,
      style: _style.copyWith(color: scheme.outline),
      strutStyle: _strut,
    );
  }
}

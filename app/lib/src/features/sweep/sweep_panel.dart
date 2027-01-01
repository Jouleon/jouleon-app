// The one sweep panel (#286) of the project page, the optimizer page and the own-circuit
// page: 1 to 3 axes, each a parameter from the project's registry over a grid or an explicit
// value list, the run with progress and cancel, and the result with its output selector. The
// sweep is the project's `sweep` section (saved with the project); the last result is also the
// "Sweep" source of the plot tab.
//
// No physics here: the check and every point are Rust (`project_sweep_check`,
// `project_sweep_grid_controlled`).
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../device_limits.dart';
import '../../rust/optimizer.dart';
import '../../units.dart';
import '../encyclopedia/book_button.dart';
import '../encyclopedia/encyclopedia.dart';
import '../project/project_controller.dart';
import '../results/results_format.dart' show resultDeviceLabel;
import '../schematic/schematic_api.dart';
import '../studies/study_widgets.dart';
import '../../../l10n/l10n.dart';
import 'sweep_model.dart';
import 'sweep_view.dart';

/// Editor, run and result of the project's sweep.
class SweepPanel extends ConsumerWidget {
  const SweepPanel({super.key, required this.kind});

  final SweepPanelKind kind;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final st = ref.watch(projectProvider);
    final project = st.project;
    final ctl = ref.read(projectProvider.notifier);
    final l = context.l10n;
    final targets = sweepTargetsFor(st.file, ref.read(schematicApiProvider));
    final sweep = project.sweep;
    void set(ProjectSweepDto? s) => ctl.setSweep(s);

    if (sweep == null) {
      return Wrap(
        key: const Key('sweep.panel'),
        spacing: 12,
        runSpacing: 8,
        children: [
          if (targets.isNotEmpty)
            OutlinedButton.icon(
              key: const Key('sweep.add'),
              icon: const Icon(Icons.stacked_line_chart),
              label: Text(l.sweepAddButton),
              // Read the project at press time: an edit of the same frame counts.
              onPressed: () => set(
                ProjectSweepDto(
                  axes: _startAxes(ref, targets),
                  outputs: const [],
                ),
              ),
            )
          else
            Text(l.sweepNoTargets),
        ],
      );
    }

    void setAxes(List<SweepAxisDto> axes) =>
        set(ProjectSweepDto(axes: axes, outputs: sweep.outputs));
    void setAxis(int k, SweepAxisDto a) => setAxes([...sweep.axes]..[k] = a);

    String? problem;
    try {
      problem = ref.read(sweepApiProvider).check(st.file, sweep);
    } catch (_) {
      problem = null;
    }
    final total = sweep.axes.fold<int>(1, (a, x) => a * axisCount(x));
    final budget = gridPointBudget();
    final limit = budget == null
        ? maxSweepGridPoints
        : (budget < maxSweepGridPoints ? budget : maxSweepGridPoints);
    final run = ref.watch(projectSweepRunProvider);
    final runCtl = ref.read(projectSweepRunProvider.notifier);
    final canRun =
        st.canCalculate && problem == null && total <= limit && !run.running;

    return Column(
      key: const Key('sweep.panel'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var k = 0; k < sweep.axes.length; k++)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _AxisEditor(
              index: k,
              axis: sweep.axes[k],
              targets: targets,
              canRemove: sweep.axes.length > 1,
              onChanged: (a) => setAxis(k, a),
              onRemove: () => setAxes([...sweep.axes]..removeAt(k)),
              defaultFor: (t) => defaultAxis(project, t),
            ),
          ),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (sweep.axes.length < maxSweepAxes)
              TextButton.icon(
                key: const Key('sweep.addAxis'),
                icon: const Icon(Icons.add),
                label: Text(l.sweepAddAxisButton),
                onPressed: () {
                  final free = targets.where((t) => !sweep.axes.any(t.matches));
                  if (free.isEmpty) return;
                  setAxes([
                    ...sweep.axes,
                    defaultAxis(ref.read(projectProvider).project, free.first),
                  ]);
                },
              ),
            if (kind == SweepPanelKind.optimizer &&
                optimizerAxes(project).isNotEmpty)
              TextButton.icon(
                key: const Key('sweep.fromOptimizer'),
                icon: const Icon(Icons.tune),
                label: Text(l.sweepFromOptimizerButton),
                onPressed: () =>
                    setAxes(optimizerAxes(ref.read(projectProvider).project)),
              ),
            TextButton.icon(
              key: const Key('sweep.remove'),
              icon: const Icon(Icons.delete_outline),
              label: Text(l.sweepRemoveButton),
              // Read the project at press time: an edit of the same frame counts.
              onPressed: () => set(null),
            ),
            // The optimizer page has the symbol in its heading.
            if (kind != SweepPanelKind.optimizer)
              const BookButton(Article.optimizer),
            Text(
              l.sweepGridSize(total),
              key: const Key('sweep.total'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
        if (problem != null)
          ErrorText(problem, key: const Key('sweep.problem')),
        if (total > limit) ErrorText(l.sweepTooManyPoints(total, limit)),
        const SizedBox(height: 8),
        if (run.running)
          RunStatusBar(progress: run.progress, onCancel: runCtl.cancel)
        else
          FilledButton.icon(
            key: const Key('sweep.run'),
            onPressed: canRun ? () => runCtl.run(kind) : null,
            icon: const Icon(Icons.play_arrow),
            label: Text(l.sweepRunButton),
          ),
        if (run.error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: ErrorText(
              l.sweepFailed(run.error!),
              key: const Key('sweep.error'),
            ),
          ),
        if (run.result case final r?
            when !run.running && sameAxes(r.sweep, sweep)) ...[
          const SizedBox(height: 12),
          SweepResultView(
            out: r.out,
            targets: [for (final a in r.sweep.axes) targetOf(a, targets)],
            selected: sweep.outputs,
            deviceLabel: (id) => resultDeviceLabel(project, id),
            onSelect: (keys) =>
                set(ProjectSweepDto(axes: sweep.axes, outputs: keys)),
          ),
          Text(
            l.sweepPlotTabHint,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ],
    );
  }

  /// First axes of a new sweep: the optimizer's parameters on the optimizer page, else the
  /// first target.
  List<SweepAxisDto> _startAxes(
    WidgetRef ref,
    List<SweepTargetOption> targets,
  ) {
    final project = ref.read(projectProvider).project;
    final fromOptimizer = kind == SweepPanelKind.optimizer
        ? optimizerAxes(project)
        : const <SweepAxisDto>[];
    return fromOptimizer.isNotEmpty
        ? fromOptimizer
        : [defaultAxis(project, targets.first)];
  }
}

/// One axis: target, grid or value list, and its range.
class _AxisEditor extends StatelessWidget {
  const _AxisEditor({
    required this.index,
    required this.axis,
    required this.targets,
    required this.canRemove,
    required this.onChanged,
    required this.onRemove,
    required this.defaultFor,
  });

  final int index;
  final SweepAxisDto axis;
  final List<SweepTargetOption> targets;
  final bool canRemove;
  final ValueChanged<SweepAxisDto> onChanged;
  final VoidCallback onRemove;
  final SweepAxisDto Function(SweepTargetOption) defaultFor;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final k = index;
    final target = targetOf(axis, targets);
    final known = targets.any((t) => t.id == target.id);
    final explicit = axis.values != null;
    final prefix = unitTakesPrefix(target.unit) && !target.isInteger;
    return Wrap(
      spacing: 12,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(
          width: 260,
          child: DropdownButtonFormField<String>(
            key: Key('sweep.target.$k'),
            initialValue: known ? target.id : null,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: l.sweepAxisLabel(k + 1),
              isDense: true,
            ),
            items: [
              for (final t in targets)
                DropdownMenuItem(
                  value: t.id,
                  child: Text(t.axisLabel, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (id) {
              final t = targets.where((t) => t.id == id).firstOrNull;
              if (t != null) onChanged(defaultFor(t));
            },
          ),
        ),
        SegmentedButton<bool>(
          key: Key('sweep.mode.$k'),
          segments: [
            ButtonSegment(value: false, label: Text(l.sweepModeGrid)),
            ButtonSegment(value: true, label: Text(l.sweepModeValues)),
          ],
          selected: {explicit},
          onSelectionChanged: (s) {
            if (s.first == explicit) return;
            if (s.first) {
              onChanged(
                editAxis(
                  axis,
                  values: () => Float64List.fromList(_gridPreview(axis)),
                ),
              );
            } else {
              final v = axis.values ?? Float64List(0);
              final lo = v.isEmpty
                  ? axis.lower
                  : v.reduce((a, b) => a < b ? a : b);
              final hi = v.isEmpty
                  ? axis.upper
                  : v.reduce((a, b) => a > b ? a : b);
              onChanged(
                editAxis(
                  axis,
                  values: () => null,
                  lower: lo,
                  upper: hi,
                  points: v.length < 2 ? 11 : v.length,
                ),
              );
            }
          },
        ),
        if (explicit)
          _ValuesField(
            key: Key('sweep.values.$k'),
            values: axis.values!,
            unit: target.unit,
            prefix: prefix,
            onChanged: (v) => onChanged(editAxis(axis, values: () => v)),
          )
        else ...[
          SiField(
            key: Key('sweep.lower.$k'),
            label: l.sweepLower,
            value: axis.lower,
            unit: target.unit,
            prefix: prefix,
            width: 130,
            onChanged: (v) {
              if (v != null) onChanged(editAxis(axis, lower: v));
            },
          ),
          SiField(
            key: Key('sweep.upper.$k'),
            label: l.sweepUpper,
            value: axis.upper,
            unit: target.unit,
            prefix: prefix,
            width: 130,
            onChanged: (v) {
              if (v != null) onChanged(editAxis(axis, upper: v));
            },
          ),
          SiField(
            key: Key('sweep.points.$k'),
            label: l.sweepPoints,
            value: axis.points.toDouble(),
            unit: '',
            prefix: false,
            width: 100,
            onChanged: (v) {
              if (v != null && v >= 1) {
                onChanged(editAxis(axis, points: v.round()));
              }
            },
          ),
          SegmentedButton<SpacingDto>(
            key: Key('sweep.spacing.$k'),
            segments: [
              ButtonSegment(
                value: SpacingDto.linear,
                label: Text(l.optimizerSpacingLinear),
              ),
              ButtonSegment(
                value: SpacingDto.log,
                label: Text(l.optimizerSpacingLog),
              ),
            ],
            selected: {axis.spacing},
            onSelectionChanged: (s) =>
                onChanged(editAxis(axis, spacing: s.first)),
          ),
        ],
        if (canRemove)
          IconButton(
            key: Key('sweep.removeAxis.$k'),
            tooltip: l.sweepRemoveAxisTooltip,
            icon: const Icon(Icons.close),
            onPressed: onRemove,
          ),
      ],
    );
  }

  /// Start values of a list made from a grid: its end points and evenly spaced values
  /// between them (display only; Rust computes the real grid).
  static List<double> _gridPreview(SweepAxisDto a) {
    final n = a.points < 1 ? 1 : a.points;
    if (n == 1) return [a.lower];
    return [
      for (var k = 0; k < n; k++) a.lower + (a.upper - a.lower) * k / (n - 1),
    ];
  }
}

/// Text field of an explicit value list: numbers with SI prefixes, separated by `;` or
/// blanks (and `,` in English).
class _ValuesField extends StatefulWidget {
  const _ValuesField({
    super.key,
    required this.values,
    required this.unit,
    required this.prefix,
    required this.onChanged,
  });

  final Float64List values;
  final String unit;
  final bool prefix;
  final ValueChanged<Float64List> onChanged;

  @override
  State<_ValuesField> createState() => _ValuesFieldState();
}

class _ValuesFieldState extends State<_ValuesField> {
  late final TextEditingController _c = TextEditingController(
    text: _text(widget.values),
  );
  bool _error = false;

  String _text(Float64List v) =>
      [for (final x in v) formatInput(x, widget.unit, prefix: widget.prefix)]
          .join('; ');

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _parse(String t) {
    final parts = t
        .split(isGerman ? RegExp(r'[;\s]+') : RegExp(r'[;,\s]+'))
        .where((s) => s.isNotEmpty)
        .toList();
    final v = [for (final p in parts) parseInput(p, widget.unit)];
    final ok = v.isNotEmpty && v.every((x) => x != null);
    setState(() => _error = !ok);
    if (ok) widget.onChanged(Float64List.fromList([for (final x in v) x!]));
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 360,
    child: TextField(
      controller: _c,
      decoration: InputDecoration(
        labelText: context.l10n.sweepValuesLabel,
        helperText: context.l10n.sweepValuesHelp,
        suffixText: widget.unit.isEmpty ? null : inputUnit(widget.unit),
        isDense: true,
        errorText: _error ? context.l10n.studiesFieldNumberError : null,
      ),
      onChanged: _parse,
    ),
  );
}

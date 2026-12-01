// "Feld 2D" page: a field template with its SI inputs, the field image (triangles coloured by
// value, legend, region outlines, zoom/pan), the R_ac(f) / F_R(f) sweep over a log frequency
// axis, and "In Projekt übernehmen" into the buck inductor of the open project.
//
// Every number comes from jouleon-fem2d through jouleon-ffi; Dart formats and plots.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../rust/api.dart';
import '../../layout.dart';
import '../../units.dart';
import '../../widgets/colormap.dart';
import '../../widgets/field_map_view.dart';
import '../../widgets/log_frequency_plot.dart';
import '../project/project_controller.dart';
import 'field_controller.dart';
import 'field_templates.dart';
import 'geometry_tab.dart';
import 'thermal_tab.dart';
import 'transient_tab.dart';

/// Number input with SI prefixes and unit for the field page (errors go to
/// [FieldController.setFieldError]).
class FieldNumberField extends ConsumerStatefulWidget {
  const FieldNumberField({
    super.key,
    required this.fieldKey,
    required this.label,
    required this.unit,
    required this.value,
    required this.onChanged,
    this.prefix = true,
    this.integer = false,
    this.positive = true,
    this.signed = false,
    this.onError,
  });

  /// Widget key `field.<fieldKey>` and error bookkeeping id.
  final String fieldKey;
  final String label;
  final String unit;
  final double value;
  final ValueChanged<double> onChanged;
  final bool prefix;

  /// Only whole numbers ≥ 1.
  final bool integer;

  /// Only values > 0 (all inputs of the templates except a gap).
  final bool positive;

  /// Any finite value (temperatures in °C, coordinates); overrides [positive].
  final bool signed;

  /// Error bookkeeping of the owning tab; default [FieldController.setFieldError].
  final void Function(String key, bool hasError)? onError;

  @override
  ConsumerState<FieldNumberField> createState() => _FieldNumberFieldState();
}

class _FieldNumberFieldState extends ConsumerState<FieldNumberField> {
  late final _controller = TextEditingController(
    text: formatSiInput(widget.value, prefix: widget.prefix),
  );
  String? _error;

  void _changed(String text) {
    final v = parseSi(text);
    final String? error;
    if (v == null || !v.isFinite) {
      error = 'Keine Zahl';
    } else if (widget.integer && (v < 1 || v != v.roundToDouble())) {
      error = 'Ganzzahl ≥ 1';
    } else if (!widget.signed && (widget.positive ? v <= 0 : v < 0)) {
      error = widget.positive ? 'Muss > 0 sein' : 'Muss ≥ 0 sein';
    } else {
      error = null;
    }
    setState(() => _error = error);
    final onError =
        widget.onError ?? ref.read(fieldProvider.notifier).setFieldError;
    onError(widget.fieldKey, error != null);
    if (error == null) widget.onChanged(v!);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    key: Key('field.${widget.fieldKey}'),
    controller: _controller,
    onChanged: _changed,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    decoration: InputDecoration(
      labelText: widget.label,
      suffixText: widget.unit.isEmpty ? null : widget.unit,
      errorText: _error,
      isDense: true,
    ),
  );
}

/// Display text of a field quantity.
String fieldQuantityLabel(FieldQuantityDto q) => switch (q) {
  FieldQuantityDto.currentDensity => 'Stromdichte |J|',
  FieldQuantityDto.lossDensity => 'Verlustdichte p',
  FieldQuantityDto.fluxDensity => 'Flussdichte |B|',
  FieldQuantityDto.vectorPotential => 'Vektorpotential A_z',
  FieldQuantityDto.electricField => 'Feldstärke |E|',
  FieldQuantityDto.potential => 'Potential φ',
  FieldQuantityDto.temperature => 'Temperatur T',
};

/// The "Feld 2D" screen: tabs for the templates (F2–F4), heat conduction (F6), transients
/// (F5) and the geometry editor with Gmsh import.
class FieldPage extends StatelessWidget {
  const FieldPage({super.key});

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 4,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TabBar(
          key: const Key('field.tabs'),
          isScrollable: isCompact(context),
          tabs: const [
            Tab(key: Key('field.tab.templates'), text: 'Vorlagen'),
            Tab(key: Key('field.tab.thermal'), text: 'Thermisch'),
            Tab(key: Key('field.tab.transient'), text: 'Transient'),
            Tab(key: Key('field.tab.geometry'), text: 'Geometrie'),
          ],
        ),
        const Expanded(
          child: TabBarView(
            // Dragging pans the field maps; tabs switch by tapping only.
            physics: NeverScrollableScrollPhysics(),
            children: [
              FieldTemplatesTab(),
              ThermalTab(),
              TransientTab(),
              GeometryTab(),
            ],
          ),
        ),
      ],
    ),
  );
}

/// Two-pane layout of a field tab: [inputs] left (340 px) and [results] right on the desktop,
/// stacked in one scrolling column below the desktop width.
Widget fieldTabLayout(
  BuildContext context, {
  required Widget inputs,
  required List<Widget> results,
}) {
  if (!isExpanded(context)) {
    return SingleChildScrollView(
      padding: EdgeInsets.all(isCompact(context) ? 12 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [inputs, const Divider(height: 32), ...results],
      ),
    );
  }
  return Padding(
    padding: const EdgeInsets.all(16),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(width: 340, child: SingleChildScrollView(child: inputs)),
        const VerticalDivider(width: 32),
        Expanded(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: results,
            ),
          ),
        ),
      ],
    ),
  );
}

/// The template tab (eddy-current and electrostatic templates, R_ac(f) sweep).
class FieldTemplatesTab extends ConsumerWidget {
  const FieldTemplatesTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final results = [
      Text('Feldbild', style: theme.textTheme.titleLarge),
      const SizedBox(height: 8),
      const _FieldImage(),
      const SizedBox(height: 24),
      const _SweepResults(),
    ];
    return fieldTabLayout(context, inputs: const _Inputs(), results: results);
  }
}

class _Inputs extends ConsumerWidget {
  const _Inputs();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(fieldProvider);
    final ctl = ref.read(fieldProvider.notifier);
    final theme = Theme.of(context);
    final info = s.info;
    Widget heading(String t) => Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 4),
      child: Text(t, style: theme.textTheme.titleMedium),
    );
    final quantities = info.eddy
        ? const [FieldQuantityDto.currentDensity, FieldQuantityDto.lossDensity]
        : const [FieldQuantityDto.electricField, FieldQuantityDto.potential];
    return Column(
      // Re-create the fields (and their text) with the template.
      key: ValueKey(s.template),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Feld 2D', style: theme.textTheme.titleLarge),
        const SizedBox(height: 12),
        DropdownButtonFormField<FieldTemplate>(
          key: const Key('field.template'),
          initialValue: s.template,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Vorlage'),
          items: [
            for (final t in fieldTemplates)
              DropdownMenuItem(
                value: t.template,
                child: Text(
                  t.label,
                  key: Key('field.template.${t.template.name}'),
                ),
              ),
          ],
          onChanged: (t) {
            if (t != null) ctl.selectTemplate(t);
          },
        ),
        const SizedBox(height: 4),
        Text(info.description, style: theme.textTheme.bodySmall),
        heading('Geometrie und Material'),
        for (final p in info.params)
          FieldNumberField(
            fieldKey: p.key,
            label: p.label,
            unit: p.unit,
            prefix: p.prefix,
            integer: p.integer,
            positive: p.key != 'gap',
            value: s.currentValues[p.key]!,
            onChanged: (v) => ctl.setValue(p.key, v),
          ),
        heading('Feldbild'),
        if (info.eddy) ...[
          FieldNumberField(
            fieldKey: 'frequency',
            label: 'f (Frequenz)',
            unit: 'Hz',
            positive: false,
            value: s.frequency,
            onChanged: ctl.setFrequency,
          ),
          FieldNumberField(
            fieldKey: 'currentPeak',
            label: 'Î (Scheitelwert des Stroms)',
            unit: 'A',
            value: s.currentPeak,
            onChanged: ctl.setCurrentPeak,
          ),
        ] else
          FieldNumberField(
            fieldKey: 'voltage',
            label: 'U (Leiterspannung)',
            unit: 'V',
            value: s.voltage,
            onChanged: ctl.setVoltage,
          ),
        const SizedBox(height: 8),
        DropdownButtonFormField<FieldQuantityDto>(
          key: const Key('field.quantity'),
          initialValue: s.quantity,
          decoration: const InputDecoration(labelText: 'Größe'),
          items: [
            for (final q in quantities)
              DropdownMenuItem(value: q, child: Text(fieldQuantityLabel(q))),
          ],
          onChanged: (q) {
            if (q != null) ctl.setQuantity(q);
          },
        ),
        DropdownButtonFormField<int>(
          key: const Key('field.refinement'),
          initialValue: s.refinement,
          decoration: const InputDecoration(
            labelText: 'Verfeinerung (jede ×4 Dreiecke)',
          ),
          items: [
            for (var r = 0; r <= 3; r++)
              DropdownMenuItem(value: r, child: Text('$r')),
          ],
          onChanged: (r) {
            if (r != null) ctl.setRefinement(r);
          },
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          key: const Key('field.compute'),
          onPressed: s.valid && !s.mapBusy ? ctl.computeField : null,
          icon: const Icon(Icons.grid_on),
          label: Text(info.eddy ? 'Feld berechnen' : 'Feld und C\' berechnen'),
        ),
        if (info.eddy) ...[
          heading('R_ac(f)-Sweep'),
          FieldNumberField(
            fieldKey: 'fMin',
            label: 'f_min',
            unit: 'Hz',
            value: s.fMin,
            onChanged: (v) => ctl.setSweepRange(fMin: v),
          ),
          FieldNumberField(
            fieldKey: 'fMax',
            label: 'f_max',
            unit: 'Hz',
            value: s.fMax,
            onChanged: (v) => ctl.setSweepRange(fMax: v),
          ),
          FieldNumberField(
            fieldKey: 'points',
            label: 'Punkte (logarithmisch verteilt)',
            unit: '',
            prefix: false,
            integer: true,
            value: s.points.toDouble(),
            onChanged: (v) => ctl.setSweepRange(points: v.round()),
          ),
          const SizedBox(height: 12),
          FilledButton.tonalIcon(
            key: const Key('field.sweep'),
            onPressed: s.valid && !s.sweepBusy && s.fMax > s.fMin
                ? ctl.computeSweep
                : null,
            icon: const Icon(Icons.show_chart),
            label: const Text('R_ac(f) berechnen'),
          ),
        ],
        if (s.mapBusy || s.sweepBusy) ...[
          const SizedBox(height: 12),
          FieldProgressBar(progress: () => ctl.progress),
          const SizedBox(height: 4),
          Row(
            children: [
              const Expanded(child: Text('Wird in Rust berechnet …')),
              TextButton(
                key: const Key('field.cancel'),
                onPressed: ctl.cancel,
                child: const Text('Abbrechen'),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _FieldImage extends ConsumerWidget {
  const _FieldImage();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(fieldProvider);
    final ctl = ref.read(fieldProvider.notifier);
    final theme = Theme.of(context);
    final map = s.map;
    final es = s.electrostatic;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (s.mapError != null)
          Text(
            'Feldrechnung fehlgeschlagen: ${s.mapError}',
            key: const Key('field.error'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
        if (es != null)
          Wrap(
            spacing: 32,
            children: [
              fieldValue(
                'field.cPerM',
                "C' (Kapazitätsbelag)",
                formatSi(es.cFPerM, 'F/m'),
              ),
              if (es.epsEff case final e?)
                fieldValue(
                  'field.epsEff',
                  'ε_eff',
                  formatSiInput(e, prefix: false),
                ),
              if (es.z0Ohm case final z?)
                fieldValue('field.z0', 'Z0', formatSi(z, 'Ω')),
            ],
          ),
        if (map == null)
          SizedBox(
            height: 120,
            child: Center(
              child: Text(
                'Noch kein Feld berechnet.',
                key: const Key('field.empty'),
              ),
            ),
          )
        else ...[
          Row(
            children: [
              Expanded(
                child: Text(
                  '${fieldQuantityLabel(map.quantity)} · '
                  '${map.values.length} Dreiecke angezeigt '
                  '(${map.trianglesSolved} gerechnet'
                  '${map.values.length > fieldMaxTriangles ? '; Basisnetz feiner als $fieldMaxTriangles Dreiecke, Netzfeinheit senken' : ''}) · '
                  'Mausrad: Zoom, Ziehen: Verschieben, Doppelklick: alles',
                  key: const Key('field.info'),
                  style: theme.textTheme.bodySmall,
                ),
              ),
              if (s.isoLines.isNotEmpty) ...[
                FilterChip(
                  key: const Key('field.isoLines'),
                  label: Text(
                    s.info.eddy ? 'Feldlinien' : 'Äquipotentiallinien',
                  ),
                  selected: s.showIsoLines,
                  onSelected: ctl.setShowIsoLines,
                ),
                const SizedBox(width: 8),
              ],
              SegmentedButton<ColorScale>(
                key: const Key('field.scale'),
                segments: const [
                  ButtonSegment(
                    value: ColorScale.linear,
                    label: Text('linear'),
                  ),
                  ButtonSegment(value: ColorScale.log, label: Text('log')),
                ],
                selected: {s.scale},
                onSelectionChanged: (v) => ctl.setScale(v.single),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 460,
            child: FieldMapView(
              key: const Key('field.view'),
              map: map,
              scale: s.scale,
              isoLines: s.showIsoLines ? s.isoLines : const [],
            ),
          ),
          if (s.template == FieldTemplate.microstrip)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Halbmodell x ≥ 0: die Anordnung ist symmetrisch zu x = 0.',
                key: const Key('field.halfModel'),
                style: theme.textTheme.bodySmall,
              ),
            ),
        ],
      ],
    );
  }
}

/// A labelled result value (label above, value with [key] below).
Widget fieldValue(String key, String label, String value) => Builder(
  builder: (context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: theme.textTheme.labelMedium),
        Text(value, key: Key(key), style: theme.textTheme.titleMedium),
      ],
    );
  },
);

class _SweepResults extends ConsumerWidget {
  const _SweepResults();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(fieldProvider);
    if (!s.info.eddy) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final sw = s.sweep;
    final isBuck = ref.watch(
      projectProvider.select((p) => p.project.study.topology == Topology.buck),
    );
    void apply(ApplyKind kind) {
      final ok = ref.read(fieldProvider.notifier).apply(kind);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            ok
                ? kind == ApplyKind.table
                      ? 'F_R-Tabelle in die Drossel des Projekts übernommen.'
                      : 'Feldrechnung in die Drossel des Projekts übernommen.'
                : 'Nicht übernommen: das Projekt ist kein Buck-Projekt.',
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('R_ac(f) und F_R(f)', style: theme.textTheme.titleLarge),
        const SizedBox(height: 8),
        if (s.sweepError != null)
          Text(
            'Sweep fehlgeschlagen: ${s.sweepError}',
            key: const Key('field.sweepError'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
        if (sw == null)
          const Text('Noch kein Sweep berechnet.', key: Key('field.noSweep'))
        else ...[
          Text(
            "R'_dc = ${formatSi(sw.result.rDcOhmPerM, 'Ω/m')} · "
            '${sw.result.points.length} Frequenzen · '
            'Vorlage ${templateInfo(sw.template).label}',
            key: const Key('field.rDc'),
          ),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, box) {
              final plots = [
                LogFrequencyPlot(
                  key: const Key('field.plot.fr'),
                  points: [
                    for (final p in sw.result.points) (f: p.fHz, y: p.fR),
                  ],
                  yLabel: 'F_R = R_ac/R_dc',
                  yUnit: '',
                ),
                LogFrequencyPlot(
                  key: const Key('field.plot.rac'),
                  points: [
                    for (final p in sw.result.points)
                      (f: p.fHz, y: p.rAcOhmPerM),
                  ],
                  yLabel: "R'_ac",
                  yUnit: 'Ω/m',
                  yFromZero: true,
                ),
              ];
              return box.maxWidth > 900
                  ? Row(children: [for (final p in plots) Expanded(child: p)])
                  : Column(children: plots);
            },
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.icon(
                key: const Key('field.apply.table'),
                onPressed: isBuck ? () => apply(ApplyKind.table) : null,
                icon: const Icon(Icons.input),
                label: const Text('In Projekt übernehmen (F_R-Tabelle)'),
              ),
              if (sw.template == FieldTemplate.foilWinding)
                OutlinedButton.icon(
                  key: const Key('field.apply.fem2d'),
                  onPressed: isBuck ? () => apply(ApplyKind.fem2d) : null,
                  icon: const Icon(Icons.functions),
                  label: const Text('In Projekt übernehmen (Feldrechnung)'),
                ),
              if (!isBuck)
                Text(
                  'Nur für Buck-Projekte (Speicherdrossel).',
                  style: theme.textTheme.bodySmall,
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// Progress bar of a running solve, polled every 200 ms from the Rust `FieldControl`
/// (fraction done 0 … 1; indeterminate until the first report).
class FieldProgressBar extends StatefulWidget {
  const FieldProgressBar({super.key, required this.progress});

  final FieldProgress? Function() progress;

  @override
  State<FieldProgressBar> createState() => FieldProgressBarState();
}

class FieldProgressBarState extends State<FieldProgressBar> {
  Timer? _timer;
  FieldProgress? _p;

  @override
  void initState() {
    super.initState();
    _p = widget.progress();
    _timer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      final p = widget.progress();
      if (p != _p) setState(() => _p = p);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = _p;
    final started = p != null && p.steps > BigInt.zero;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LinearProgressIndicator(
          key: const Key('field.busy'),
          value: started ? p.fraction.clamp(0.0, 1.0) : null,
        ),
        if (started)
          Text(
            '${(100 * p.fraction).clamp(0, 100).toStringAsFixed(0)} %'
            '${p.steps > BigInt.one ? ' · Schritt ${p.step} von ${p.steps}' : ''}'
            ' · Iteration ${p.iteration}',
            key: const Key('field.progressText'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
      ],
    );
  }
}

// context.l10n.field2dTitle page: a field template with its SI inputs, the field image (triangles coloured by
// value, legend, region outlines, zoom/pan), the R_ac(f) / F_R(f) sweep over a log frequency
// axis, and "Apply to project" into the filter inductor of the open project.
//
// Every number comes from jouleon-fem2d through jouleon-ffi; Dart formats and plots.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../encyclopedia/encyclopedia.dart';
import '../encyclopedia/book_button.dart';
import '../../rust/api.dart';
import '../../rust/stray.dart';
import '../../layout.dart';
import '../../units.dart';
import '../../widgets/colormap.dart';
import '../../widgets/field_3d_view.dart';
import '../../widgets/log_frequency_plot.dart';
import '../../widgets/outline_page.dart';
import '../project/project_controller.dart';
import 'field_controller.dart';
import 'field_probe.dart';
import 'field_templates.dart';
import 'geometry_tab.dart';
import 'stray_field.dart';
import 'thermal_tab.dart';
import 'transient_tab.dart';
import '../../../l10n/l10n.dart';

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
    this.max,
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

  /// Largest allowed value, null without limit.
  final int? max;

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
    text: formatInput(widget.value, widget.unit, prefix: widget.prefix),
  );
  String? _error;

  /// Error bookkeeping of the owning tab at the time [_error] was reported, null without error.
  void Function(String key, bool hasError)? _reportedTo;

  @override
  void didUpdateWidget(FieldNumberField old) {
    super.didUpdateWidget(old);
    // Fields without keys in a row share their states when the row changes (another solve kind
    // or drive): this state now belongs to another input and shows that input's value.
    if (old.fieldKey == widget.fieldKey) return;
    _withdrawError(old.fieldKey);
    _error = null;
    _controller.text = formatInput(
      widget.value,
      widget.unit,
      prefix: widget.prefix,
    );
  }

  /// The invalid text of [key] is gone, so its error must not block the calculation any more.
  /// After the frame, because providers must not change while widgets are built.
  void _withdrawError(String key) {
    final report = _reportedTo;
    _reportedTo = null;
    if (report == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => report(key, false));
  }

  void _changed(String text) {
    // Lengths are typed in mm ([inputUnit]); the value stays in m.
    final v = parseInput(text, widget.unit);
    final String? error;
    if (v == null || !v.isFinite) {
      error = context.l10n.field2dInputNotANumber;
    } else if (widget.integer && (v < 1 || v != v.roundToDouble())) {
      error = context.l10n.field2dInputIntegerMin1;
    } else if (widget.max case final max? when v > max) {
      error = context.l10n.field2dInputMustBeAtMost(max);
    } else if (!widget.signed && (widget.positive ? v <= 0 : v < 0)) {
      error = widget.positive
          ? context.l10n.field2dInputMustBePositive
          : context.l10n.field2dInputMustBeNonNegative;
    } else {
      error = null;
    }
    setState(() => _error = error);
    final onError =
        widget.onError ?? ref.read(fieldProvider.notifier).setFieldError;
    onError(widget.fieldKey, error != null);
    _reportedTo = error == null ? null : onError;
    if (error == null) widget.onChanged(v!);
  }

  @override
  void dispose() {
    _withdrawError(widget.fieldKey);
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
      suffixText: widget.unit.isEmpty ? null : inputUnit(widget.unit),
      errorText: _error,
      isDense: true,
    ),
  );
}

/// Display text of a field quantity.
String fieldQuantityLabel(FieldQuantityDto q) => switch (q) {
  FieldQuantityDto.currentDensity => currentL10n.field2dQuantityCurrentDensity,
  FieldQuantityDto.lossDensity => currentL10n.field2dQuantityLossDensity,
  FieldQuantityDto.fluxDensity => currentL10n.field2dQuantityFluxDensity,
  FieldQuantityDto.vectorPotential =>
    currentL10n.field2dQuantityVectorPotential,
  FieldQuantityDto.electricField => currentL10n.field2dQuantityElectricField,
  FieldQuantityDto.potential => currentL10n.field2dQuantityPotential,
  FieldQuantityDto.temperature => currentL10n.field2dQuantityTemperature,
  FieldQuantityDto.heatFluxDensity =>
    currentL10n.field2dQuantityHeatFluxDensity,
  FieldQuantityDto.magneticFlux => currentL10n.field2dQuantityMagneticFlux,
};

/// The context.l10n.field2dTitle screen: tabs for the templates (F2–F4), heat conduction (F6), transients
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
          tabs: [
            Tab(
              key: Key('field.tab.templates'),
              text: context.l10n.field2dTabTemplates,
            ),
            Tab(
              key: Key('field.tab.thermal'),
              text: context.l10n.field2dTabThermal,
            ),
            Tab(
              key: Key('field.tab.transient'),
              text: context.l10n.field2dTabTransient,
            ),
            Tab(
              key: Key('field.tab.geometry'),
              text: context.l10n.field2dTabGeometry,
            ),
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

/// Heading of a part of a field tab, with room above; an entry of the page's outline. [book]: the
/// article that explains the result below it.
Widget fieldHeading(String title, {Article? book}) {
  final heading = OutlineHeading(title, level: 2);
  return Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 4),
    child: book == null ? heading : WithBook(book, child: heading),
  );
}

/// Two-pane layout of a field tab: [inputs] left (340 px) and [results] right on the desktop,
/// stacked in one scrolling column below the desktop width.
///
/// The single column has an outline of its headings ([OutlineHeading]) at the right edge.
/// [stacked]: its contents, if they are not just [inputs] and [results] one after the other.
Widget fieldTabLayout(
  BuildContext context, {
  required List<Widget> inputs,
  required List<Widget> results,
  List<Widget>? stacked,
}) {
  if (!isExpanded(context)) {
    return OutlinePage(
      padding: EdgeInsets.all(isCompact(context) ? 12 : 16),
      children: stacked ?? [...inputs, const Divider(height: 32), ...results],
    );
  }
  return Padding(
    padding: const EdgeInsets.all(16),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 340,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: inputs,
            ),
          ),
        ),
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
    final eddy = ref.watch(fieldProvider.select((s) => s.info.eddy));
    final results = [
      WithBook(
        eddy ? Article.fieldMagnetic : Article.fieldElectric,
        child: OutlineHeading(context.l10n.field2dFieldImageTitle),
      ),
      const SizedBox(height: 8),
      const _FieldImage(),
      const SizedBox(height: 24),
      const _SweepResults(),
      const _TemplateStray(),
    ];
    return fieldTabLayout(context, inputs: const [_Inputs()], results: results);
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
    final quantities = info.eddy
        ? const [
            FieldQuantityDto.currentDensity,
            FieldQuantityDto.lossDensity,
            FieldQuantityDto.fluxDensity,
          ]
        : const [FieldQuantityDto.electricField, FieldQuantityDto.potential];
    return Column(
      // Re-create the fields (and their text) with the template.
      key: ValueKey(s.template),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WithBook(
          Article.fieldMethod,
          child: OutlineHeading(context.l10n.field2dTitle),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<FieldTemplate>(
          key: const Key('field.template'),
          initialValue: s.template,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: context.l10n.field2dTemplateLabel,
          ),
          items: [
            for (final t in fieldTemplates)
              DropdownMenuItem(
                value: t.template,
                child: Text(
                  fieldTemplateLabel(context.l10n, t.template),
                  key: Key('field.template.${t.template.name}'),
                ),
              ),
          ],
          onChanged: (t) {
            if (t != null) ctl.selectTemplate(t);
          },
        ),
        const SizedBox(height: 4),
        Text(
          fieldTemplateDescription(context.l10n, s.template),
          style: theme.textTheme.bodySmall,
        ),
        fieldHeading(context.l10n.field2dGeometryAndMaterial),
        for (final p in info.params)
          FieldNumberField(
            fieldKey: p.key,
            label: fieldParamLabel(context.l10n, p.label),
            unit: p.unit,
            prefix: p.prefix,
            integer: p.integer,
            // Foils may touch, the bars of a pair not.
            positive: p.key != 'gap' || s.template != FieldTemplate.foilWinding,
            value: s.currentValues[p.key]!,
            onChanged: (v) => ctl.setValue(p.key, v),
          ),
        fieldHeading(context.l10n.field2dFieldImageTitle),
        if (info.eddy) ...[
          FieldNumberField(
            fieldKey: 'frequency',
            label: context.l10n.field2dFrequencyLabel,
            unit: 'Hz',
            positive: false,
            value: s.frequency,
            onChanged: ctl.setFrequency,
          ),
          FieldNumberField(
            fieldKey: 'currentPeak',
            label: context.l10n.field2dCurrentPeakLabel,
            unit: 'A',
            value: s.currentPeak,
            onChanged: ctl.setCurrentPeak,
          ),
        ] else
          FieldNumberField(
            fieldKey: 'voltage',
            label: context.l10n.field2dVoltageLabel,
            unit: 'V',
            value: s.voltage,
            onChanged: ctl.setVoltage,
          ),
        const SizedBox(height: 8),
        DropdownButtonFormField<FieldQuantityDto>(
          key: const Key('field.quantity'),
          initialValue: s.quantity,
          decoration: InputDecoration(
            labelText: context.l10n.field2dQuantityLabel,
          ),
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
          decoration: InputDecoration(
            labelText: context.l10n.field2dRefinementLabel,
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
          label: Text(
            info.eddy
                ? context.l10n.field2dComputeFieldTitle
                : context.l10n.field2dComputeFieldAndCTitle,
          ),
        ),
        if (info.eddy) ...[
          fieldHeading(context.l10n.field2dSweepTitle),
          FieldNumberField(
            fieldKey: 'fMin',
            label: context.l10n.field2dFMinLabel,
            unit: 'Hz',
            value: s.fMin,
            onChanged: (v) => ctl.setSweepRange(fMin: v),
          ),
          FieldNumberField(
            fieldKey: 'fMax',
            label: context.l10n.field2dFMaxLabel,
            unit: 'Hz',
            value: s.fMax,
            onChanged: (v) => ctl.setSweepRange(fMax: v),
          ),
          FieldNumberField(
            fieldKey: 'points',
            label: context.l10n.field2dPointsLabel,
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
            label: Text(context.l10n.field2dComputeSweepButton),
          ),
        ],
        if (s.mapBusy || s.sweepBusy) ...[
          const SizedBox(height: 12),
          FieldProgressBar(progress: () => ctl.progress),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(child: Text(context.l10n.field2dBusyInRust)),
              TextButton(
                key: const Key('field.cancel'),
                onPressed: ctl.cancel,
                child: Text(context.l10n.field2dCancelButton),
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
            context.l10n.field2dFieldFailed(s.mapError!),
            key: const Key('field.error'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
        if (es != null)
          Wrap(
            spacing: 32,
            children: [
              fieldValue(
                'field.cPerM',
                context.l10n.field2dCapacitancePerLength,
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
                context.l10n.field2dNoFieldYet,
                key: const Key('field.empty'),
              ),
            ),
          )
        else ...[
          // Wraps on a phone: the controls go below the info text.
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                map.values.length > fieldMaxTriangles
                    ? context.l10n.field2dFieldInfoCapped(
                        fieldQuantityLabel(map.quantity),
                        map.values.length,
                        map.trianglesSolved,
                        fieldMaxTriangles,
                      )
                    : context.l10n.field2dFieldInfo(
                        fieldQuantityLabel(map.quantity),
                        map.values.length,
                        map.trianglesSolved,
                      ),
                key: const Key('field.info'),
                style: theme.textTheme.bodySmall,
              ),
              if (s.isoLines.isNotEmpty)
                FilterChip(
                  key: const Key('field.isoLines'),
                  label: Text(
                    s.info.eddy
                        ? context.l10n.field2dIsoLinesFlux
                        : context.l10n.field2dIsoLinesEquipotential,
                  ),
                  selected: s.showIsoLines,
                  onSelected: ctl.setShowIsoLines,
                ),
              SegmentedButton<ColorScale>(
                key: const Key('field.scale'),
                segments: [
                  ButtonSegment(
                    value: ColorScale.linear,
                    label: Text(context.l10n.field2dScaleLinear),
                  ),
                  ButtonSegment(
                    value: ColorScale.log,
                    label: Text(context.l10n.field2dScaleLog),
                  ),
                ],
                selected: {s.scale},
                onSelectionChanged: (v) => ctl.setScale(v.single),
              ),
            ],
          ),
          const SizedBox(height: 8),
          FieldProbeView(
            source: s.probeSource,
            height: 520,
            image: (markers, onPoint) => FieldMapPanel(
              map: map,
              kind: Field3dKind.planar,
              scale: s.scale,
              isoLines: s.showIsoLines ? s.isoLines : const [],
              markers: markers,
              onPoint: onPoint,
              focus: s.focus,
            ),
          ),
          if (s.template == FieldTemplate.microstrip)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                context.l10n.field2dHalfModel,
                key: const Key('field.halfModel'),
                style: theme.textTheme.bodySmall,
              ),
            ),
        ],
      ],
    );
  }
}

/// The stray field of the templates that are open to the outside.
class _TemplateStray extends ConsumerWidget {
  const _TemplateStray();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(fieldProvider);
    final line = switch (s.template) {
      FieldTemplate.twoWire => const (Offset(5e-3, 0), Offset(50e-3, 0)),
      FieldTemplate.busbarPair => const (Offset(15e-3, 0), Offset(100e-3, 0)),
      _ => null,
    };
    if (line == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: StrayFieldCard(
        key: ValueKey(s.template),
        source: s.valid
            ? StraySourceDto(
                template: eddyTemplateDto(s.template, s.currentValues),
                frequency: s.frequency,
                currentPeak: s.currentPeak,
                refinement: s.refinement,
              )
            : null,
        axisymmetric: false,
        line: line,
      ),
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
    final hasInductor = studyHasInductor(
      topology: ref.watch(
        projectProvider.select((p) => p.project.study.topology),
      ),
    );
    void apply(ApplyKind kind) {
      final ok = ref.read(fieldProvider.notifier).apply(kind);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            ok
                ? kind == ApplyKind.table
                      ? context.l10n.field2dAppliedTable
                      : context.l10n.field2dAppliedFem2d
                : context.l10n.field2dNotApplied,
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WithBook(
          Article.fieldMagnetic,
          child: OutlineHeading(context.l10n.field2dSweepResultsTitle),
        ),
        const SizedBox(height: 8),
        if (s.sweepError != null)
          Text(
            context.l10n.field2dSweepFailed(s.sweepError!),
            key: const Key('field.sweepError'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
        if (sw == null)
          Text(context.l10n.field2dNoSweepYet, key: Key('field.noSweep'))
        else ...[
          Text(
            context.l10n.field2dRDcSummary(
              formatSi(sw.result.rDcOhmPerM, 'Ω/m'),
              sw.result.points.length,
              fieldTemplateLabel(context.l10n, sw.template),
            ),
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
                onPressed: hasInductor ? () => apply(ApplyKind.table) : null,
                icon: const Icon(Icons.input),
                label: Text(context.l10n.field2dApplyTable),
              ),
              if (sw.template == FieldTemplate.foilWinding)
                OutlinedButton.icon(
                  key: const Key('field.apply.fem2d'),
                  onPressed: hasInductor ? () => apply(ApplyKind.fem2d) : null,
                  icon: const Icon(Icons.functions),
                  label: Text(context.l10n.field2dApplyFem2d),
                ),
              if (!hasInductor)
                Text(
                  context.l10n.field2dBuckOnly,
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
            p.steps > BigInt.one
                ? context.l10n.field2dProgressStep(
                    formatSiInput(
                      (100 * p.fraction).clamp(0, 100).roundToDouble(),
                      prefix: false,
                    ),
                    '${p.step}',
                    '${p.steps}',
                    '${p.iteration}',
                  )
                : context.l10n.field2dProgress(
                    formatSiInput(
                      (100 * p.fraction).clamp(0, 100).roundToDouble(),
                      prefix: false,
                    ),
                    '${p.iteration}',
                  ),
            key: const Key('field.progressText'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
      ],
    );
  }
}

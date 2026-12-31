// Parameter editor of the open project: study inputs per topology, part pickers and the
// thermal setup. Edits go to [ProjectController.update]; all checks are done by Rust.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../rust/api.dart';
import '../../rust/schematic.dart' show ThermalNetworkUse;
import '../../units.dart';
import '../../widgets/outline_page.dart';
import '../../widgets/segment_label.dart';
import '../../messages.dart';
import '../help/field_help.dart';
import 'circuit_parts.dart';
import '../schematic/circuit_controller.dart' show withPassives;
import '../schematic/schematic_api.dart';
import '../schematic/schematic_project.dart';
import '../schematic/schematic_run.dart';
import 'circuit_project.dart';
import 'passive_losses.dart';
import 'project_controller.dart';
import 'inductor_form.dart';
import 'lc_calculator.dart';
import 'project_edit.dart';
import 'simulation_form.dart';
import 'template_form.dart';
import 'template_registry.dart';
import '../sweep/sweep_model.dart';
import '../sweep/sweep_panel.dart';
import '../../../l10n/l10n.dart';

/// Text field for one SI number. Accepts SI prefixes (`200k`, `4.7µ`) and shows the unit;
/// lengths, areas and volumes are typed in mm, mm² and mm³ without a prefix ([inputUnit]),
/// the value stays in the SI unit.
///
/// The text is initialised from [value] once; the parent re-creates the field (via the
/// project generation and form revision key) when another document is loaded or an edit is
/// undone.
class SiField extends ConsumerStatefulWidget {
  const SiField({
    required this.fieldKey,
    required this.label,
    required this.unit,
    required this.value,
    required this.onChanged,
    this.prefix = true,
    this.helper,
    this.onCleared,
    this.validator,
    this.tooltip,
    this.missingError,
    this.bounds,
    this.rangeText,
    super.key,
  });

  /// Stable id, used as widget key `project.<fieldKey>` and for the error bookkeeping.
  final String fieldKey;
  final String label;

  /// SI unit of [value]; the field shows and reads its [inputUnit] (`m²` as mm²).
  final String unit;

  /// Initial value in [unit]; `null` gives an empty field.
  final double? value;

  /// Called with each parsable value in [unit].
  final ValueChanged<double> onChanged;
  final bool prefix;
  final String? helper;

  /// If set, the field is optional: empty text is valid and calls this (e.g. "use the
  /// default").
  final VoidCallback? onCleared;

  /// Extra check of a parsed value; returns the error text, or `null` if it is accepted.
  final String? Function(double value)? validator;

  /// Hover text (meaning, unit, valid range); defaults to [fieldTooltip] of [fieldKey].
  final String? tooltip;

  /// Error text shown while the field holds no number although one is required (e.g. C_out
  /// in the switching modes); `null`: no such error. The parent decides (from the project
  /// state) whether the value is missing.
  final String? missingError;

  /// Valid range, checked while typing: a value outside marks the field red and blocks
  /// "Calculate" like a text that is no number. Defaults to the range of the field's help
  /// ([fieldBounds] of [fieldKey]), the same data its tooltip shows.
  final FieldBounds? bounds;

  /// The valid range as text for the error ("Outside the valid range: > 0"); defaults to the
  /// help's range text, or the text of [bounds].
  final String? rangeText;

  @override
  ConsumerState<SiField> createState() => _SiFieldState();
}

class _SiFieldState extends ConsumerState<SiField> {
  late final _controller = TextEditingController(
    text: widget.value == null
        ? ''
        : formatInput(widget.value!, widget.unit, prefix: widget.prefix),
  );
  String? _error;

  /// The value the field started with is outside the valid range (e.g. from a file); shown
  /// until the user edits the field.
  bool _initialOutOfRange = false;

  FieldBounds? get _bounds => widget.bounds ?? fieldBounds(widget.fieldKey);

  String _rangeError() => context.l10n.projectFieldRangeError(
    widget.rangeText ??
        fieldHelp(widget.fieldKey)?.range ??
        _bounds?.text ??
        context.l10n.helpFieldRangeFinite,
  );

  @override
  void initState() {
    super.initState();
    final v = widget.value;
    if (v != null && !(_bounds?.accepts(v) ?? true)) {
      _initialOutOfRange = true;
      // Blocks "Calculate" like a typed value outside the range (after this build).
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _initialOutOfRange) {
          ref
              .read(projectProvider.notifier)
              .setFieldError(widget.fieldKey, true);
        }
      });
    }
  }

  void _changed(String text) {
    _initialOutOfRange = false;
    if (widget.onCleared != null && text.trim().isEmpty) {
      setState(() => _error = null);
      ref.read(projectProvider.notifier).setFieldError(widget.fieldKey, false);
      widget.onCleared!();
      return;
    }
    final v = parseInput(text, widget.unit);
    final error = v == null
        ? context.l10n.projectFieldNotANumberError
        : widget.validator?.call(v) ??
              (_bounds?.accepts(v) ?? true ? null : _rangeError());
    setState(() => _error = error);
    ref
        .read(projectProvider.notifier)
        .setFieldError(widget.fieldKey, error != null);
    if (error == null) widget.onChanged(v!);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tip = widget.tooltip ?? fieldTooltip(widget.fieldKey);
    final field = _field();
    return tip == null
        ? field
        : Tooltip(
            message: tip,
            waitDuration: const Duration(milliseconds: 600),
            child: field,
          );
  }

  Widget _field() => TextField(
    key: Key('project.${widget.fieldKey}'),
    controller: _controller,
    onChanged: _changed,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    decoration: InputDecoration(
      labelText: widget.label,
      suffixText: widget.unit.isEmpty ? null : inputUnit(widget.unit),
      errorText:
          _error ??
          (_initialOutOfRange ? _rangeError() : null) ??
          widget.missingError,
      helperText: widget.helper,
    ),
  );
}

/// The complete editor for the current project.
class ProjectForm extends ConsumerWidget {
  const ProjectForm({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(projectProvider);
    final ctl = ref.read(projectProvider.notifier);
    final p = s.project;
    Widget heading(String t) => Padding(
      padding: const EdgeInsets.only(top: 24, bottom: 4),
      child: OutlineHeading(t, level: 2),
    );

    return Column(
      // Re-create all fields (and their text) when another document is loaded or an edit
      // is undone or redone.
      key: ValueKey((s.generation, s.formRevision)),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextFormField(
          key: const Key('project.name'),
          initialValue: p.name,
          decoration: InputDecoration(labelText: context.l10n.projectNameLabel),
          onChanged: (v) => ctl.update(p.copyWith(name: v)),
        ),
        const SizedBox(height: 8),
        Text(
          context.l10n.projectTopologyLine(topologyLabel(p.study.topology)),
          key: const Key('project.topology'),
        ),
        if (p.study.topology == Topology.circuit) ...[
          heading(context.l10n.projectSectionCircuit),
          const CircuitStudyForm(),
          heading(context.l10n.projectSectionParts),
          const CircuitPartsForm(),
          heading(context.l10n.passiveTitle),
          const _ProjectPassives(),
          if (p.parts.isNotEmpty) ...[
            heading(context.l10n.projectSectionThermal),
            const CircuitJunctionForm(),
            if (p.study.circuit?.junctionTemperature == null) ...[
              const SizedBox(height: 8),
              const ThermalEditor(),
            ],
          ] else if (ref
                  .read(schematicApiProvider)
                  .thermalUse(p.study.circuit!.schematic) ==
              ThermalNetworkUse.alone) ...[
            heading(context.l10n.projectSectionThermal),
            const JunctionOverTimeForm(alone: true),
            const SizedBox(height: 8),
            const ThermalEditor(ambientOnly: true),
          ],
          heading(context.l10n.projectSectionSweep),
          const SweepPanel(kind: SweepPanelKind.circuit),
        ] else
          ..._templateSections(context, ref, p, heading),
      ],
    );
  }

  /// Operating point, parts, thermal setup, inductor and simulation of a template study.
  List<Widget> _templateSections(
    BuildContext context,
    WidgetRef ref,
    ProjectDto p,
    Widget Function(String) heading,
  ) {
    final ctl = ref.read(projectProvider.notifier);
    final generic = isGenericTemplate(p.study.topology);
    return [
      heading(context.l10n.projectSectionOperatingPoint),
      // Once for the whole section, not under the first field (where it read like the
      // explanation of that field).
      Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text(
          context.l10n.projectSiPrefixHint,
          key: const Key('project.siPrefixHint'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
      if (generic)
        const TemplateOperatingPointForm()
      else
        for (final f in studyFields[p.study.topology]!)
          if (f.key == 'buck.iRipple')
            const _BuckRippleInput()
          else
            SiField(
              fieldKey: f.key,
              label: f.label,
              unit: f.unit,
              prefix: f.prefix,
              value: f.get(p.study),
              onChanged: (v) {
                final cur = ref.read(projectProvider).project;
                ctl.update(cur.copyWith(study: f.set(cur.study, v)));
              },
            ),
      heading(context.l10n.projectSectionParts),
      if (generic) const TemplatePartPickers() else const _PartPickers(),
      heading(context.l10n.projectSectionThermal),
      const ThermalEditor(),
      if (studyHasInductor(topology: p.study.topology)) ...[
        heading(context.l10n.projectSectionInductor),
        const InductorForm(),
      ],
      heading(context.l10n.projectSectionSimulation),
      const SimulationForm(),
    ];
  }
}

/// Buck ripple input: either ΔI_L directly, or the inductance L (format v6), from which the
/// core computes ΔI_L (shown as a result, through a Rust round trip).
class _BuckRippleInput extends ConsumerStatefulWidget {
  const _BuckRippleInput();

  @override
  ConsumerState<_BuckRippleInput> createState() => _BuckRippleInputState();
}

class _BuckRippleInputState extends ConsumerState<_BuckRippleInput> {
  late bool _byL = ref.read(projectProvider).project.study.buck?.l != null;

  void _edit(BuckStudyDto Function(BuckStudyDto) f) {
    final cur = ref.read(projectProvider).project;
    final ctl = ref.read(projectProvider.notifier);
    ctl.update(
      cur.copyWith(study: cur.study.copyWith(buck: f(cur.study.buck!))),
    );
  }

  void _setMode(bool byL) {
    final ctl = ref.read(projectProvider.notifier);
    setState(() => _byL = byL);
    ctl.clearFieldErrors('buck.iRipple');
    ctl.clearFieldErrors('buck.l');
    if (!byL) {
      _edit((b) => b.copyWith(l: () => null));
    } else if (ref.read(projectProvider).project.study.buck?.l == null) {
      // Empty until the user enters L; Calculate stays disabled meanwhile.
      ctl.setFieldError('buck.l', true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = ref.watch(projectProvider.select((s) => s.project));
    final b = p.study.buck!;
    final theme = Theme.of(context);
    final ripple = _byL ? buckRippleFromL(p) : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        SegmentedButton<bool>(
          key: const Key('buck.rippleMode'),
          showSelectedIcon: false,
          style: compactSegmentStyle,
          segments: [
            ButtonSegment(
              value: false,
              label: SegmentLabel(context.l10n.projectRippleByRipple),
            ),
            ButtonSegment(
              value: true,
              label: SegmentLabel(context.l10n.projectRippleByInductance),
            ),
          ],
          selected: {_byL},
          onSelectionChanged: (v) => _setMode(v.single),
        ),
        if (!_byL)
          SiField(
            key: const ValueKey('buck.iRipple'),
            fieldKey: 'buck.iRipple',
            label: context.l10n.projectRippleLabel,
            unit: 'A',
            value: b.iRipple,
            onChanged: (v) => _edit((b) => b.copyWith(iRipple: v)),
          )
        else ...[
          withLcCalculator(
            SiField(
              key: const ValueKey('buck.l'),
              fieldKey: 'buck.l',
              label: context.l10n.projectRippleInductanceLabel,
              unit: 'H',
              value: b.l,
              validator: (v) => v > 0 && v.isFinite
                  ? null
                  : context.l10n.projectFieldPositiveError,
              onChanged: (v) => _edit((b) => b.copyWith(l: () => v)),
            ),
            LcCalculatorButton(
              fieldKey: 'buck.l',
              unit: 'H',
              label: context.l10n.projectRippleInductanceLabel,
              ripple: lcRippleContextOf(p),
              onApply: (v) {
                _edit((b) => b.copyWith(l: () => v));
                final ctl = ref.read(projectProvider.notifier);
                ctl.clearFieldErrors('buck.l');
                ctl.refreshForm();
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              ripple == null
                  ? context.l10n.projectRippleFromLPending
                  : context.l10n.projectRippleFromL(formatSi(ripple, 'A')),
              key: const Key('buck.rippleFromL'),
              style: theme.textTheme.bodySmall,
            ),
          ),
        ],
      ],
    );
  }
}

/// Dropdown text of [c]: id and technology, plus a marker for an own component.
String partDropdownText(ComponentInfo c) => switch (c.origin) {
  ComponentOriginDto.builtin => '${c.id} · ${c.technology}',
  ComponentOriginDto.project => currentL10n.projectPartOriginProject(
    c.id,
    c.technology,
  ),
  ComponentOriginDto.userLibrary => currentL10n.projectPartOriginUserLibrary(
    c.id,
    c.technology,
  ),
};

/// The library part of one placement of the open project: a dropdown of the components of
/// its device class (and, below it, the source of an own component). Edits go to
/// [ProjectController.usePart].
class PartDropdown extends ConsumerWidget {
  const PartDropdown({required this.part, this.labelText, super.key});

  final PartDto part;

  /// Field label; default: placement id and device class.
  final String? labelText;

  /// Default label: the written-out role and the device class ("High-side switch
  /// (MOSFET)"); the B6 name holds the class already ("IGBT · Leg A upper"); an own circuit
  /// shows the element name ("HS (MOSFET)").
  String _label(WidgetRef ref) =>
      partDisplayLabel(ref.read(projectProvider).project, part.id);

  static void _use(
    BuildContext context,
    ProjectController ctl,
    String partId,
    ComponentInfo c,
  ) {
    try {
      ctl.usePart(partId, c);
    } catch (e) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            context.l10n.projectPartNotApplied(c.id, localizedError(e)),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final library = ref.watch(partChoicesProvider);
    final ctl = ref.read(projectProvider.notifier);
    final small = Theme.of(context).textTheme.bodySmall;
    final options = library
        .where((c) => c.kind == libraryKindOf(part.kind))
        .toList();
    final current = options.where((c) => c.id == part.libraryId).firstOrNull;
    final source = current == null ? null : componentSourceText(current);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<String>(
          key: Key('part.${part.id}'),
          initialValue: part.libraryId,
          isExpanded: true,
          decoration: InputDecoration(labelText: labelText ?? _label(ref)),
          items: [
            if (current == null)
              DropdownMenuItem(
                value: part.libraryId,
                child: Text(
                  context.l10n.projectPartNotInLibrary(part.libraryId),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            for (final c in options)
              DropdownMenuItem(
                value: c.id,
                child: Text(
                  partDropdownText(c),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (v) {
            final c = options.where((c) => c.id == v).firstOrNull;
            if (c != null) _use(context, ctl, part.id, c);
          },
        ),
        if (source != null)
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 4),
            child: Row(
              children: [
                const Icon(Icons.person_outline, size: 16),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    source,
                    key: Key('part.${part.id}.source'),
                    style: small,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _PartPickers extends ConsumerWidget {
  const _PartPickers();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final parts = ref.watch(projectProvider.select((s) => s.project.parts));
    final library = ref.watch(partChoicesProvider);
    final isB6 = ref.watch(
      projectProvider.select((s) => s.project.study.topology == Topology.b6),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (isB6)
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              key: const Key('parts.b6Uniform'),
              icon: const Icon(Icons.auto_awesome_motion_outlined),
              label: Text(context.l10n.projectB6UniformButton),
              onPressed: () => _b6Uniform(context, ref, library),
            ),
          ),
        for (final part in parts)
          // Re-created when the library id changes from outside (the B6 action).
          PartDropdown(
            key: ValueKey('${part.id}:${part.libraryId}'),
            part: part,
          ),
      ],
    );
  }
}

/// Dialog of "B6 from one IGBT + one diode": one IGBT record and one diode record for all
/// six switches and all six diodes.
Future<void> _b6Uniform(
  BuildContext context,
  WidgetRef ref,
  List<ComponentInfo> library,
) async {
  final igbts = library.where((c) => c.kind == DeviceKind.igbt).toList();
  if (igbts.isEmpty) return;
  final parts = ref.read(projectProvider).project.parts;
  String first(DeviceKind k) {
    final id = parts.where((p) => p.kind == k).firstOrNull?.libraryId;
    return igbts.any((c) => c.id == id) ? id! : igbts.first.id;
  }

  var igbt = first(DeviceKind.igbt), diode = first(DeviceKind.diode);
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        DropdownButtonFormField<String> pick(
          String key,
          String label,
          String value,
          ValueChanged<String> set,
        ) => DropdownButtonFormField<String>(
          key: Key(key),
          initialValue: value,
          isExpanded: true,
          decoration: InputDecoration(labelText: label),
          items: [
            for (final c in igbts)
              DropdownMenuItem(
                value: c.id,
                child: Text(
                  partDropdownText(c),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (v) {
            if (v != null) setState(() => set(v));
          },
        );
        return AlertDialog(
          key: const Key('dialog.b6Uniform'),
          // Scrolls on a phone in landscape.
          scrollable: true,
          title: Text(context.l10n.projectB6UniformTitle),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(context.l10n.projectB6UniformIntro),
                const SizedBox(height: 12),
                pick(
                  'dialog.b6Uniform.igbt',
                  context.l10n.projectB6UniformIgbtLabel,
                  igbt,
                  (v) => igbt = v,
                ),
                pick(
                  'dialog.b6Uniform.diode',
                  context.l10n.projectB6UniformDiodeLabel,
                  diode,
                  (v) => diode = v,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.l10n.projectB6UniformCancel),
            ),
            FilledButton(
              key: const Key('dialog.b6Uniform.apply'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(context.l10n.projectB6UniformApply),
            ),
          ],
        );
      },
    ),
  );
  if (ok != true) return;
  final ctl = ref.read(projectProvider.notifier);
  ComponentInfo info(String id) => igbts.firstWhere((c) => c.id == id);
  try {
    ctl.useB6Parts(info(igbt), info(diode));
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(context.l10n.projectNotApplied(localizedError(e))),
        ),
      );
    }
  }
}

class ThermalEditor extends ConsumerWidget {
  const ThermalEditor({super.key, this.ambientOnly = false});

  /// Only the ambient temperature: a circuit without parts.
  final bool ambientOnly;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final th = ref.watch(projectProvider.select((s) => s.project.thermal));
    final project = ref.watch(projectProvider.select((s) => s.project));
    final ctl = ref.read(projectProvider.notifier);
    final shared = th.kind == ThermalKind.sharedHeatsink;
    void edit(ThermalDto Function(ThermalDto) f) {
      final cur = ref.read(projectProvider).project;
      ctl.update(cur.copyWith(thermal: f(cur.thermal)));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!ambientOnly)
          SegmentedButton<ThermalKind>(
            key: const Key('thermal.kind'),
            // Two segments in the 440 px form: one line each.
            showSelectedIcon: false,
            style: compactSegmentStyle,
            segments: [
              ButtonSegment(
                value: ThermalKind.perDevice,
                label: SegmentLabel(context.l10n.projectThermalPerDevice),
                icon: const Icon(Icons.view_module_outlined),
              ),
              ButtonSegment(
                value: ThermalKind.sharedHeatsink,
                label: SegmentLabel(context.l10n.projectThermalSharedHeatsink),
                icon: const Icon(Icons.dehaze),
              ),
            ],
            selected: {th.kind},
            onSelectionChanged: (sel) {
              final kind = sel.single;
              // These fields are re-created (or removed) with the kind.
              ctl.clearFieldErrors('thermal.rSinkAmbient');
              ctl.clearFieldErrors('thermal.rTh.');
              edit((t) => t.withKind(kind, ctl.lastRSinkAmbient));
            },
          ),
        SiField(
          fieldKey: 'thermal.tAmbient',
          label: context.l10n.projectThermalTAmbientLabel,
          unit: '°C',
          prefix: false,
          value: th.tAmbient,
          onChanged: (v) => edit((t) => t.withTAmbient(v)),
        ),
        if (shared && !ambientOnly)
          SiField(
            fieldKey: 'thermal.rSinkAmbient',
            label: context.l10n.projectThermalSinkResistanceLabel,
            unit: 'K/W',
            value: th.rSinkAmbient,
            onChanged: (v) => edit((t) => t.withRSinkAmbient(v)),
          ),
        for (final (i, d) in th.devices.indexed)
          Builder(
            builder: (context) {
              final field = SiField(
                // The label (and meaning) changes with the kind, so re-create the field.
                key: ValueKey('${th.kind.name}.$i'),
                fieldKey: 'thermal.rTh.$i',
                // Generic templates name the placement like their part pickers.
                label: context.l10n.projectThermalRThLabel(
                  partPlacementLabel(project, d.part_) ?? d.part_,
                  shared ? 'R_th,cs' : 'R_th,ca',
                ),
                unit: 'K/W',
                value: d.rTh,
                onChanged: (v) => edit((t) => t.withDeviceRTh(i, v)),
              );
              final source = Text(switch (d.junctionCase) {
                null => context.l10n.projectThermalZthLibrary,
                final jc => context.l10n.projectThermalZthCustom(
                  jc.network.name,
                ),
              }, style: Theme.of(context).textTheme.bodySmall);
              // The Z_th,jc source goes below the field, so the field keeps the full width
              // for its written-out label.
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [field, source],
              );
            },
          ),
      ],
    );
  }
}

/// Loss data of the passive parts of an own circuit.
class _ProjectPassives extends ConsumerWidget {
  const _ProjectPassives();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(projectProvider.select((s) => s.project.study.circuit));
    if (c == null) return const SizedBox.shrink();
    return CircuitPassivesForm(
      schematic: c.schematic,
      passivesJson: c.analysis.passivesJson,
      onChanged: (json) {
        final next = withPassives(c.analysis, json);
        ref.read(projectProvider.notifier).setCircuitAnalysis(next);
        // The editor shows the same settings while it is linked.
        if (ref.read(schematicLinkedProvider)) {
          ref
              .read(schematicRunProvider.notifier)
              .set(ref.read(schematicRunProvider).withSettings(next));
        }
      },
    );
  }
}

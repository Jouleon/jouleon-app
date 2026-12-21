// Study form of the v2.3.0 converter templates, built from the template registry of Rust
// (`template_registry()`): one input per operating-point parameter (label, SI unit and valid
// range from the registry, texts from the ARB files), one choice per enum parameter, and one
// part picker per placement of every part role. No physics and no per-topology code: a new
// template appears here once it is in the registry and its texts are in the ARB files.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../rust/api.dart';
import '../../../l10n/l10n.dart';
import 'project_controller.dart';
import 'project_edit.dart';
import 'lc_calculator.dart';
import 'project_form.dart';
import 'template_registry.dart';

/// The operating-point inputs of the open template project.
class TemplateOperatingPointForm extends ConsumerWidget {
  const TemplateOperatingPointForm({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final topology = ref.watch(
      projectProvider.select((s) => s.project.study.topology),
    );
    final tpl = ref.watch(
      projectProvider.select((s) => s.project.study.template),
    );
    final info = templateInfoOf(topology);
    if (info == null || tpl == null) return const SizedBox.shrink();
    final ctl = ref.read(projectProvider.notifier);

    void edit(TemplateStudyDto Function(TemplateStudyDto) f) {
      final cur = ref.read(projectProvider).project;
      final t = cur.study.template;
      if (t != null) ctl.update(cur.withTemplate(f(t)));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final p in info.parameters)
          if (p.choices.isNotEmpty)
            _ChoiceInput(
              fieldKey: '${info.key}.${p.key}',
              parameter: p,
              selected: tpl.choiceOf(p.key) ?? p.defaultChoice,
              onChanged: (c) => edit((t) => t.withChoice(p.key, c)),
            )
          else if (p.unit == 'H' || p.unit == 'F')
            withLcCalculator(
              _field(info, p, tpl, edit),
              LcCalculatorButton(
                fieldKey: '${info.key}.${p.key}',
                unit: p.unit,
                label: templateText(p.labelKey),
                // The ripple mode sizes the filter inductor (buck L, flyback L_m) only.
                ripple:
                    p.key == 'l' || (info.key == 'flyback' && p.key == 'l_m')
                    ? lcRippleContextOf(ref.read(projectProvider).project)
                    : null,
                onApply: (v) {
                  edit((t) => t.withValue(p.key, v));
                  ctl.refreshForm();
                },
              ),
            )
          else
            _field(info, p, tpl, edit),
      ],
    );
  }

  /// The number input of the numeric parameter [p].
  Widget _field(
    TemplateInfoDto info,
    TemplateParameterDto p,
    TemplateStudyDto tpl,
    void Function(TemplateStudyDto Function(TemplateStudyDto)) edit,
  ) => Builder(
    builder: (context) => SiField(
      fieldKey: '${info.key}.${p.key}',
      label: templateText(p.labelKey),
      unit: templateUnit(p),
      prefix: templateUnitTakesPrefix(p),
      value: tpl.valueOf(p.key),
      tooltip: _tooltip(context, p),
      // The registry's range, the one the tooltip shows.
      bounds: templateBounds(p),
      rangeText: templateRangeText(p),
      onCleared: p.optional
          ? () => edit((t) => t.withValue(p.key, null))
          : null,
      onChanged: (v) => edit((t) => t.withValue(p.key, v)),
    ),
  );

  /// Hover text: the label, and the valid range where the registry states one.
  static String _tooltip(BuildContext context, TemplateParameterDto p) {
    final label = templateText(p.labelKey);
    final range = templateRangeText(p);
    return range.isEmpty
        ? label
        : context.l10n.projectTemplateFieldTooltip(label, range);
  }
}

/// Choice between the values of an enum parameter (e.g. the power direction).
class _ChoiceInput extends StatelessWidget {
  const _ChoiceInput({
    required this.fieldKey,
    required this.parameter,
    required this.selected,
    required this.onChanged,
  });

  final String fieldKey;
  final TemplateParameterDto parameter;
  final String? selected;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12, bottom: 4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          templateText(parameter.labelKey),
          style: Theme.of(context).textTheme.labelLarge,
        ),
        const SizedBox(height: 4),
        SegmentedButton<String>(
          key: Key('project.$fieldKey'),
          segments: [
            for (final c in parameter.choices)
              ButtonSegment(
                value: c.key,
                label: Text(
                  templateText(c.labelKey),
                  key: Key('project.$fieldKey.${c.key}'),
                ),
              ),
          ],
          selected: {?selected},
          onSelectionChanged: (s) => onChanged(s.single),
        ),
      ],
    ),
  );
}

/// One part picker per placement of every part role of the open template project: the role
/// (and position) as label, the library part as dropdown, and a device-class choice where the
/// role allows several (e.g. a MOSFET or a diode as the boost rectifier).
class TemplatePartPickers extends ConsumerWidget {
  const TemplatePartPickers({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final topology = ref.watch(
      projectProvider.select((s) => s.project.study.topology),
    );
    final tpl = ref.watch(
      projectProvider.select((s) => s.project.study.template),
    );
    final parts = ref.watch(projectProvider.select((s) => s.project.parts));
    final info = templateInfoOf(topology);
    if (info == null || tpl == null) return const SizedBox.shrink();
    final library = ref.watch(partChoicesProvider);
    final ctl = ref.read(projectProvider.notifier);
    final theme = Theme.of(context);

    final children = <Widget>[];
    for (final role in info.roles) {
      final ids = tpl.partsOf(role.key);
      for (final (i, id) in ids.indexed) {
        final part = parts.where((p) => p.id == id).firstOrNull;
        if (part == null) continue;
        final label = templateRoleLabel(role, i);
        children
          ..add(
            PartDropdown(
              key: ValueKey('${part.id}:${part.libraryId}:${part.kind.name}'),
              part: part,
              labelText: label,
            ),
          )
          ..addAll([
            if (role.kinds.length > 1)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: SegmentedButton<DeviceKind>(
                  key: Key('part.${part.id}.kind'),
                  showSelectedIcon: false,
                  segments: [
                    for (final k in role.kinds)
                      ButtonSegment(
                        value: k,
                        label: Text(
                          deviceKindLabel(k),
                          style: theme.textTheme.labelMedium,
                        ),
                      ),
                  ],
                  selected: {part.kind},
                  onSelectionChanged: (s) =>
                      ctl.usePartKind(part.id, s.single, library),
                ),
              ),
          ]);
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }
}

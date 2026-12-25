// Simulation section of the project editor (format v4): mode selector, the circuit values the
// switching / shooting modes need, and the solver options in an advanced section. Values are
// stored unchanged in the project file; ranges are checked by Rust when it calculates.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../rust/api.dart';
import '../../widgets/segment_label.dart';
import 'project_controller.dart';
import 'lc_calculator.dart';
import 'project_edit.dart';
import 'project_form.dart';
import 'template_registry.dart';
import '../../../l10n/l10n.dart';

/// Mode selector plus the inputs of the chosen mode.
class SimulationForm extends ConsumerWidget {
  const SimulationForm({super.key});

  static String? _positiveInteger(double v) =>
      v >= 1 && v == v.roundToDouble() && v <= 1e15
      ? null
      : currentL10n.simulationPositiveIntegerError;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sim = ref.watch(projectProvider.select((s) => s.simulation));
    final topology = ref.watch(
      projectProvider.select((s) => s.project.study.topology),
    );
    final missing = ref.watch(projectProvider.select((s) => s.missingInputs));
    final requiredInputs = requiredSimulationInputs(topology, sim.mode);
    final ctl = ref.read(projectProvider.notifier);
    void edit(SimulationDto Function(SimulationDto) f) =>
        ctl.updateSimulation(f(ref.read(projectProvider).simulation));
    final modes =
        (isGenericTemplate(topology)
            ? templateInfoOf(topology)?.modes
            : null) ??
        SimulationModeDto.values;
    final circuit = sim.mode != SimulationModeDto.analytic;
    final switching = sim.mode == SimulationModeDto.switching;

    // An optional number: empty = default of jouleon-io.
    Widget option(
      String key,
      String label,
      String unit,
      double? value,
      SimulationDto Function(SimulationDto, double?) set, {
      String? helper,
      String? Function(double value)? validator,
    }) => SiField(
      fieldKey: 'sim.$key',
      label: label,
      unit: unit,
      value: value,
      helper: helper ?? context.l10n.simulationOptionHelper,
      missingError: missing.contains('sim.$key')
          ? context.l10n.simulationRequiredError
          : null,
      validator: validator,
      onChanged: (v) => edit((s) => set(s, v)),
      onCleared: () => edit((s) => set(s, null)),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<SimulationModeDto>(
          key: const Key('sim.mode'),
          // Three segments in the 440 px form: no check mark, less padding, one line each.
          showSelectedIcon: false,
          style: compactSegmentStyle,
          segments: [
            // The modes the template offers (push-pull: analytic only for now); the mode
            // of the open project stays selectable.
            for (final m in SimulationModeDto.values)
              if (modes.contains(m) || m == sim.mode)
                ButtonSegment(
                  value: m,
                  label: SegmentLabel(
                    simulationModeLabel(m),
                    textKey: Key('sim.mode.${m.name}'),
                  ),
                ),
          ],
          selected: {sim.mode},
          onSelectionChanged: (sel) {
            // The mode's fields are re-created (from the stored values) below.
            ctl.clearFieldErrors('sim.');
            edit((s) => s.copyWith(mode: sel.single));
          },
        ),
        const SizedBox(height: 4),
        Text(switch (sim.mode) {
          SimulationModeDto.analytic => context.l10n.simulationModeAnalyticHint,
          SimulationModeDto.switching =>
            context.l10n.simulationModeSwitchingHint,
          SimulationModeDto.shooting => context.l10n.simulationModeShootingHint,
        }, style: Theme.of(context).textTheme.bodySmall),
        // Keyed by mode: a mode change re-creates the fields and their text.
        Column(
          key: ValueKey(sim.mode),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (studyHasOutputCapacitor(topology: topology)) ...[
              withLcCalculator(
                option(
                  'cOut',
                  context.l10n.simulationCOutLabel,
                  'F',
                  sim.cOut,
                  (s, v) => s.copyWith(cOut: () => v),
                  helper: requiredInputs.contains('sim.cOut')
                      ? context.l10n.simulationCOutHelper
                      : circuit ||
                            topology == Topology.fullBridge ||
                            topology == Topology.pushPull
                      ? null // default: nominal value at the operating point
                      : context.l10n.simulationCOutAnalyticHelper,
                ),
                LcCalculatorButton(
                  fieldKey: 'sim.cOut',
                  unit: 'F',
                  label: context.l10n.simulationCOutLabel,
                  ripple: lcRippleContextOf(ref.read(projectProvider).project),
                  onApply: (v) {
                    edit((s) => s.copyWith(cOut: () => v));
                    ctl.clearFieldErrors('sim.cOut');
                    ctl.refreshForm();
                  },
                ),
              ),
              option(
                'esr',
                context.l10n.simulationEsrLabel,
                'Ω',
                sim.esr,
                (s, v) => s.copyWith(esr: () => v),
                helper: context.l10n.simulationEsrHelper,
                validator: (v) =>
                    v >= 0 ? null : context.l10n.field2dInputMustBeNonNegative,
              ),
            ],
            if (circuit && topology == Topology.b6)
              option(
                'fOut',
                context.l10n.simulationFOutLabel,
                'Hz',
                sim.fOut,
                (s, v) => s.copyWith(fOut: () => v),
                helper: context.l10n.simulationFOutHelper,
              ),
            if (circuit)
              ExpansionTile(
                key: const Key('sim.advanced'),
                tilePadding: EdgeInsets.zero,
                childrenPadding: EdgeInsets.zero,
                title: Text(context.l10n.simulationAdvancedTitle),
                children: [
                  option(
                    'relTol',
                    context.l10n.simulationRelTolLabel,
                    '',
                    sim.relTol,
                    (s, v) => s.copyWith(relTol: () => v),
                  ),
                  option(
                    'ssTol',
                    context.l10n.simulationSsTolLabel,
                    '',
                    sim.ssTol,
                    (s, v) => s.copyWith(ssTol: () => v),
                  ),
                  option(
                    'hMax',
                    context.l10n.simulationHMaxLabel,
                    's',
                    sim.hMax,
                    (s, v) => s.copyWith(hMax: () => v),
                    helper: context.l10n.simulationHMaxHelper,
                  ),
                  if (switching) ...[
                    option(
                      'tStop',
                      context.l10n.simulationTStopLabel,
                      's',
                      sim.tStop,
                      (s, v) => s.copyWith(tStop: () => v),
                    ),
                    SiField(
                      fieldKey: 'sim.maxPeriods',
                      label: context.l10n.simulationMaxPeriodsLabel,
                      unit: '',
                      value: sim.maxPeriods?.toDouble(),
                      helper: context.l10n.simulationOptionHelper,
                      validator: _positiveInteger,
                      onChanged: (v) => edit(
                        (s) => s.copyWith(
                          maxPeriods: () => BigInt.from(v.round()),
                        ),
                      ),
                      onCleared: () =>
                          edit((s) => s.copyWith(maxPeriods: () => null)),
                    ),
                  ],
                ],
              ),
          ],
        ),
      ],
    );
  }
}

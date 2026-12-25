// Transformer designer of the "Magnetics" page (v2.10.0, issue #282): core and material from
// the library, air gap, the windings (turns, round wire or foil, signed current ratio), the
// winding build as an ordered list of sections from the core outwards (reorder to
// interleave), the excitation (sine / rectangular) and the evaluation.
//
// No physics here: the results (L_m, L_σ, B̂, losses per winding, temperature) come from Rust
// (`transformer_evaluate`). A project without a transformer shows the example of
// `transformer_example`; the first edit stores it in the project (`project.transformer`).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../messages.dart';
import '../../rust/api.dart';
import '../../rust/magnetics.dart';
import '../../rust/transformer.dart';
import '../../units.dart';
import '../project/project_controller.dart';
import '../project/project_edit.dart';
import '../results/results_view.dart' show BalanceWarnings;
import '../studies/study_widgets.dart';
import '../../../l10n/l10n.dart';
import 'magnetics_page.dart';

/// The example transformer (Rust `transformer_example`), the starting point of a project
/// without a transformer.
final transformerExampleProvider = Provider<TransformerDto>(
  (ref) => transformerExample(),
);

TransformerDto _copy(
  TransformerDto t, {
  String? core,
  String? material,
  double? gap,
  bool? fringing,
  List<TransformerWindingDto>? windings,
  List<WindingSectionDto>? sections,
  TransformerExcitationDto? excitation,
  List<AcFactorTableDto?>? acFactor,
}) => TransformerDto(
  core: core ?? t.core,
  material: material ?? t.material,
  gap: gap ?? t.gap,
  fringing: fringing ?? t.fringing,
  windings: windings ?? t.windings,
  sections: sections ?? t.sections,
  excitation: excitation ?? t.excitation,
  acFactor: acFactor ?? t.acFactor,
  lLeak: t.lLeak,
  tAmbient: t.tAmbient,
  steinmetzT: t.steinmetzT,
);

TransformerWindingDto _winding(
  TransformerWindingDto w, {
  int? turns,
  ConductorDto? conductor,
  double? currentRatio,
}) => TransformerWindingDto(
  turns: turns ?? w.turns,
  conductor: conductor ?? w.conductor,
  rho20: w.rho20,
  alphaT: w.alphaT,
  currentRatio: currentRatio ?? w.currentRatio,
);

WindingSectionDto _section(
  WindingSectionDto s, {
  int? winding,
  int? turns,
  int? layers,
  double? insulation,
}) => WindingSectionDto(
  winding: winding ?? s.winding,
  turns: turns ?? s.turns,
  layers: layers ?? s.layers,
  insulation: insulation ?? s.insulation,
);

TransformerExcitationDto _excitation(
  TransformerExcitationDto e, {
  TransformerExcitationKind? kind,
  double? f,
  double? v,
  double? i,
  double? duty,
}) {
  final k = kind ?? e.kind;
  return TransformerExcitationDto(
    kind: k,
    f: f ?? e.f,
    v: v ?? e.v,
    i: i ?? e.i,
    duty: k == TransformerExcitationKind.sine ? null : (duty ?? e.duty ?? 0.5),
  );
}

/// `true` for a whole number ≥ 1.
bool _count(double? v) => v != null && v >= 1 && v == v.roundToDouble();

class TransformerDesigner extends ConsumerStatefulWidget {
  const TransformerDesigner({super.key});

  @override
  ConsumerState<TransformerDesigner> createState() =>
      _TransformerDesignerState();
}

class _TransformerDesignerState extends ConsumerState<TransformerDesigner> {
  TransformerResultDto? _result;
  String? _error;
  bool _busy = false;

  TransformerDto get _current =>
      ref.read(projectProvider).project.transformer ??
      ref.read(transformerExampleProvider);

  /// Applies [f] to the shown transformer and stores the result in the project.
  void _edit(TransformerDto Function(TransformerDto) f) {
    final p = ref.read(projectProvider).project;
    ref
        .read(projectProvider.notifier)
        .update(p.copyWith(transformer: () => f(_current)));
  }

  Future<void> _evaluate() async {
    final file = ref.read(projectProvider).file;
    final t = _current;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await ref
          .read(magneticsApiProvider)
          .evaluateTransformer(
            ProjectFileDto(
              project: file.project.copyWith(transformer: () => t),
              simulation: file.simulation,
            ),
          );
      if (mounted) setState(() => _result = r);
    } catch (e) {
      if (mounted) setState(() => _error = localizedError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final stored = ref.watch(
      projectProvider.select((s) => s.project.transformer),
    );
    final TransformerDto t = stored ?? ref.watch(transformerExampleProvider);
    final theme = Theme.of(context);
    return Column(
      key: const Key('transformer.view'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (stored == null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              context.l10n.magneticsTransformerExampleHint,
              key: const Key('transformer.exampleHint'),
              style: theme.textTheme.bodySmall,
            ),
          )
        else
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('transformer.remove'),
              onPressed: () {
                final p = ref.read(projectProvider).project;
                ref
                    .read(projectProvider.notifier)
                    .update(p.copyWith(transformer: () => null));
                setState(() => _result = null);
              },
              icon: const Icon(Icons.delete_outline),
              label: Text(context.l10n.magneticsTransformerRemove),
            ),
          ),
        _coreInputs(t, theme),
        const SizedBox(height: 16),
        _windings(t, theme),
        const SizedBox(height: 16),
        _build(t, theme),
        const SizedBox(height: 16),
        _excitationInputs(t, theme),
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton.icon(
              key: const Key('transformer.evaluate'),
              onPressed: _busy ? null : _evaluate,
              icon: const Icon(Icons.calculate_outlined),
              label: Text(context.l10n.magneticsTransformerComputeButton),
            ),
            if (_busy)
              const SizedBox(width: 120, child: LinearProgressIndicator()),
          ],
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: ErrorText(
              context.l10n.magneticsTransformerFailed(
                withoutCalculationFailed(_error!),
              ),
              key: const Key('transformer.error'),
            ),
          ),
        if (_result case final r?) ...[
          const SizedBox(height: 12),
          if (r.warnings.isNotEmpty) ...[
            BalanceWarnings(
              key: const Key('transformer.warnings'),
              warnings: [for (final w in r.warnings) localizedWarning(w)],
            ),
            const SizedBox(height: 8),
          ],
          TransformerResultView(result: r),
        ],
      ],
    );
  }

  Widget _coreInputs(TransformerDto t, ThemeData theme) {
    final cores = ref.watch(magneticCoresProvider);
    final materials = ref.watch(magneticMaterialsProvider);
    final core = cores.where((c) => c.id == t.core).firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.l10n.magneticsCoreSectionTitle,
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            DropdownMenu<String>(
              key: const Key('transformer.core'),
              label: Text(context.l10n.magneticsCoreLabel),
              width: 300,
              initialSelection: t.core,
              dropdownMenuEntries: [
                for (final k in cores)
                  DropdownMenuEntry(value: k.id, label: '${k.id} (${k.shape})'),
              ],
              onSelected: (id) {
                if (id != null) _edit((x) => _copy(x, core: id));
              },
            ),
            DropdownMenu<String>(
              key: const Key('transformer.material'),
              label: Text(context.l10n.magneticsMaterialLabel),
              width: 300,
              initialSelection: t.material,
              dropdownMenuEntries: [
                for (final m in materials)
                  DropdownMenuEntry(value: m.id, label: m.id),
              ],
              onSelected: (id) {
                if (id != null) _edit((x) => _copy(x, material: id));
              },
            ),
            SiField(
              key: const Key('transformer.gap'),
              label: context.l10n.magneticsGapLabel,
              value: t.gap,
              unit: 'm',
              onChanged: (v) {
                if (v != null) _edit((x) => _copy(x, gap: v));
              },
            ),
            SizedBox(
              width: 220,
              child: SwitchListTile(
                key: const Key('transformer.fringing'),
                contentPadding: EdgeInsets.zero,
                title: Text(context.l10n.magneticsFringingTitle),
                value: t.fringing,
                onChanged: (v) => _edit((x) => _copy(x, fringing: v)),
              ),
            ),
          ],
        ),
        if (core != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              context.l10n.magneticsCoreInfo(
                core.description,
                formatSi(core.aE, 'm²'),
                formatSi(core.lE, 'm'),
                formatSi(core.aW, 'm²'),
                formatSi(core.mlt, 'm'),
              ),
              style: theme.textTheme.bodySmall,
            ),
          ),
        for (final m in materials)
          if (m.id == t.material)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                m.description,
                key: const Key('transformer.materialInfo'),
                style: theme.textTheme.bodySmall,
              ),
            ),
      ],
    );
  }

  void _editWinding(
    int k,
    TransformerWindingDto Function(TransformerWindingDto) f,
  ) => _edit(
    (x) => _copy(
      x,
      windings: [for (final (i, w) in x.windings.indexed) i == k ? f(w) : w],
    ),
  );

  Widget _windings(TransformerDto t, ThemeData theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.l10n.magneticsTransformerWindingsTitle,
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        for (final (k, w) in t.windings.indexed)
          Card(
            key: Key('transformer.winding.$k'),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    context.l10n.magneticsTransformerWindingTitle(k + 1),
                    style: theme.textTheme.titleSmall,
                  ),
                  SiField(
                    key: Key('transformer.winding.$k.turns'),
                    label: context.l10n.magneticsTurnsLabel,
                    value: w.turns.toDouble(),
                    unit: '',
                    prefix: false,
                    width: 100,
                    onChanged: (v) {
                      if (_count(v)) {
                        _editWinding(k, (x) => _winding(x, turns: v!.toInt()));
                      }
                    },
                  ),
                  SegmentedButton<ConductorKind>(
                    key: Key('transformer.winding.$k.kind'),
                    segments: [
                      ButtonSegment(
                        value: ConductorKind.round,
                        label: Text(context.l10n.magneticsConductorRound),
                      ),
                      ButtonSegment(
                        value: ConductorKind.foil,
                        label: Text(context.l10n.magneticsConductorFoil),
                      ),
                    ],
                    selected: {
                      w.conductor.kind == ConductorKind.foil
                          ? ConductorKind.foil
                          : ConductorKind.round,
                    },
                    onSelectionChanged: (s) => _editWinding(
                      k,
                      (x) => _winding(x, conductor: defaultConductor(s.first)),
                    ),
                  ),
                  ..._conductorFields(k, w.conductor),
                  SiField(
                    key: Key('transformer.winding.$k.ratio'),
                    label: context.l10n.magneticsTransformerCurrentRatioLabel,
                    value: w.currentRatio,
                    unit: '',
                    prefix: false,
                    width: 180,
                    onChanged: (v) {
                      if (v != null) {
                        _editWinding(k, (x) => _winding(x, currentRatio: v));
                      }
                    },
                  ),
                  if (k > 0)
                    IconButton(
                      key: Key('transformer.winding.$k.remove'),
                      tooltip: context.l10n.magneticsTransformerRemoveWinding,
                      onPressed: () => _edit(
                        (x) => _copy(
                          x,
                          windings: [...x.windings]..removeAt(k),
                          sections: [
                            for (final s in x.sections)
                              if (s.winding != k)
                                s.winding > k
                                    ? _section(s, winding: s.winding - 1)
                                    : s,
                          ],
                          acFactor: [
                            for (final (i, a) in x.acFactor.indexed)
                              if (i != k) a,
                          ],
                        ),
                      ),
                      icon: const Icon(Icons.delete_outline),
                    ),
                ],
              ),
            ),
          ),
        TextButton.icon(
          key: const Key('transformer.addWinding'),
          // A copy of the last winding with one section of its turns at the outside; the
          // user edits turns, conductor and current ratio.
          onPressed: () => _edit((x) {
            final last = x.windings.last;
            return _copy(
              x,
              windings: [...x.windings, last],
              sections: [
                ...x.sections,
                WindingSectionDto(
                  winding: x.windings.length,
                  turns: last.turns,
                  layers: 1,
                  insulation: 0,
                ),
              ],
            );
          }),
          icon: const Icon(Icons.add),
          label: Text(context.l10n.magneticsTransformerAddWinding),
        ),
      ],
    );
  }

  List<Widget> _conductorFields(int k, ConductorDto c) {
    void set(ConductorDto n) =>
        _editWinding(k, (x) => _winding(x, conductor: n));
    ConductorDto cw({
      double? d,
      double? dOuter,
      double? thickness,
      double? width,
      double? insulation,
    }) => ConductorDto(
      kind: c.kind,
      d: d ?? c.d,
      dOuter: dOuter ?? c.dOuter,
      thickness: thickness ?? c.thickness,
      width: width ?? c.width,
      insulation: insulation ?? c.insulation,
      strands: c.strands,
      dStrand: c.dStrand,
    );
    Widget field(
      String name,
      String label,
      double? value,
      ConductorDto Function(double) f,
    ) => SiField(
      key: Key('transformer.winding.$k.$name'),
      label: label,
      value: value,
      unit: 'm',
      width: 140,
      onChanged: (v) {
        if (v != null) set(f(v));
      },
    );
    return switch (c.kind) {
      ConductorKind.foil => [
        field(
          'thickness',
          context.l10n.magneticsFoilThicknessLabel,
          c.thickness,
          (v) => cw(thickness: v),
        ),
        field(
          'width',
          context.l10n.magneticsFoilWidthLabel,
          c.width,
          (v) => cw(width: v),
        ),
        field(
          'insulation',
          context.l10n.magneticsInsulationLabel,
          c.insulation,
          (v) => cw(insulation: v),
        ),
      ],
      _ => [
        field(
          'd',
          context.l10n.magneticsBareDiameterLabel,
          c.d,
          (v) => cw(d: v),
        ),
        field(
          'dOuter',
          context.l10n.magneticsOuterDiameterLabel,
          c.dOuter,
          (v) => cw(dOuter: v),
        ),
      ],
    };
  }

  void _editSection(int j, WindingSectionDto Function(WindingSectionDto) f) =>
      _edit(
        (x) => _copy(
          x,
          sections: [
            for (final (i, s) in x.sections.indexed) i == j ? f(s) : s,
          ],
        ),
      );

  void _move(int j, int to) => _edit((x) {
    final l = [...x.sections];
    final s = l.removeAt(j);
    l.insert(to, s);
    return _copy(x, sections: l);
  });

  Widget _build(TransformerDto t, ThemeData theme) {
    final n = t.sections.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.l10n.magneticsTransformerBuildTitle,
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        for (final (j, s) in t.sections.indexed)
          Padding(
            key: Key('transformer.section.$j'),
            padding: const EdgeInsets.only(bottom: 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('${j + 1}.', style: theme.textTheme.titleSmall),
                DropdownMenu<int>(
                  key: Key('transformer.section.$j.winding'),
                  label: Text(
                    context.l10n.magneticsTransformerSectionWindingLabel,
                  ),
                  width: 140,
                  initialSelection: s.winding,
                  dropdownMenuEntries: [
                    for (var k = 0; k < t.windings.length; k++)
                      DropdownMenuEntry(value: k, label: '${k + 1}'),
                  ],
                  onSelected: (k) {
                    if (k != null) {
                      _editSection(j, (x) => _section(x, winding: k));
                    }
                  },
                ),
                SiField(
                  key: Key('transformer.section.$j.turns'),
                  label: context.l10n.magneticsTurnsLabel,
                  value: s.turns.toDouble(),
                  unit: '',
                  prefix: false,
                  width: 90,
                  onChanged: (v) {
                    if (_count(v)) {
                      _editSection(j, (x) => _section(x, turns: v!.toInt()));
                    }
                  },
                ),
                SiField(
                  key: Key('transformer.section.$j.layers'),
                  label: context.l10n.magneticsTransformerSectionLayersLabel,
                  value: s.layers.toDouble(),
                  unit: '',
                  prefix: false,
                  width: 90,
                  onChanged: (v) {
                    if (_count(v)) {
                      _editSection(j, (x) => _section(x, layers: v!.toInt()));
                    }
                  },
                ),
                SiField(
                  key: Key('transformer.section.$j.insulation'),
                  label:
                      context.l10n.magneticsTransformerSectionInsulationLabel,
                  value: s.insulation,
                  unit: 'm',
                  width: 140,
                  onChanged: (v) {
                    if (v != null) {
                      _editSection(j, (x) => _section(x, insulation: v));
                    }
                  },
                ),
                IconButton(
                  key: Key('transformer.section.$j.up'),
                  tooltip: context.l10n.magneticsTransformerMoveIn,
                  onPressed: j > 0 ? () => _move(j, j - 1) : null,
                  icon: const Icon(Icons.arrow_upward),
                ),
                IconButton(
                  key: Key('transformer.section.$j.down'),
                  tooltip: context.l10n.magneticsTransformerMoveOut,
                  onPressed: j + 1 < n ? () => _move(j, j + 1) : null,
                  icon: const Icon(Icons.arrow_downward),
                ),
                IconButton(
                  key: Key('transformer.section.$j.remove'),
                  tooltip: context.l10n.magneticsTransformerRemoveSection,
                  onPressed: n > 1
                      ? () => _edit(
                          (x) =>
                              _copy(x, sections: [...x.sections]..removeAt(j)),
                        )
                      : null,
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ),
          ),
        TextButton.icon(
          key: const Key('transformer.addSection'),
          onPressed: () => _edit(
            (x) => _copy(
              x,
              sections: [
                ...x.sections,
                x.sections.isEmpty
                    ? WindingSectionDto(
                        winding: 0,
                        turns: x.windings.first.turns,
                        layers: 1,
                        insulation: 0,
                      )
                    : x.sections.last,
              ],
            ),
          ),
          icon: const Icon(Icons.add),
          label: Text(context.l10n.magneticsTransformerAddSection),
        ),
      ],
    );
  }

  Widget _excitationInputs(TransformerDto t, ThemeData theme) {
    final e = t.excitation;
    final sine = e.kind == TransformerExcitationKind.sine;
    void set(TransformerExcitationDto n) =>
        _edit((x) => _copy(x, excitation: n));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.l10n.magneticsTransformerExcitationTitle,
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SegmentedButton<TransformerExcitationKind>(
              key: const Key('transformer.excitation.kind'),
              segments: [
                ButtonSegment(
                  value: TransformerExcitationKind.sine,
                  label: Text(context.l10n.magneticsTransformerSine),
                ),
                ButtonSegment(
                  value: TransformerExcitationKind.rectangular,
                  label: Text(context.l10n.magneticsTransformerRectangular),
                ),
              ],
              selected: {e.kind},
              onSelectionChanged: (s) =>
                  set(_excitation(_current.excitation, kind: s.single)),
            ),
            SiField(
              key: const Key('transformer.excitation.f'),
              label: context.l10n.magneticsTransformerFrequencyLabel,
              value: e.f,
              unit: 'Hz',
              onChanged: (v) {
                if (v != null) set(_excitation(_current.excitation, f: v));
              },
            ),
            SiField(
              key: const Key('transformer.excitation.v'),
              label: sine
                  ? context.l10n.magneticsTransformerVoltageRmsLabel
                  : context.l10n.magneticsTransformerVoltageAmplitudeLabel,
              value: e.v,
              unit: 'V',
              width: 180,
              onChanged: (v) {
                if (v != null) set(_excitation(_current.excitation, v: v));
              },
            ),
            SiField(
              key: const Key('transformer.excitation.i'),
              label: sine
                  ? context.l10n.magneticsTransformerCurrentRmsLabel
                  : context.l10n.magneticsTransformerCurrentAmplitudeLabel,
              value: e.i,
              unit: 'A',
              width: 180,
              onChanged: (v) {
                if (v != null) set(_excitation(_current.excitation, i: v));
              },
            ),
            if (!sine)
              SiField(
                key: const Key('transformer.excitation.duty'),
                label: context.l10n.magneticsTransformerDutyLabel,
                value: e.duty,
                unit: '',
                prefix: false,
                width: 120,
                onChanged: (v) {
                  if (v != null) {
                    set(_excitation(_current.excitation, duty: v));
                  }
                },
              ),
          ],
        ),
      ],
    );
  }
}

String _percent(double v) => '${formatFixedDecimals(100 * v, 1)} %';

/// Results of [transformerEvaluate]: inductances, flux, core and winding losses, temperature.
class TransformerResultView extends StatelessWidget {
  const TransformerResultView({super.key, required this.result});

  final TransformerResultDto result;

  @override
  Widget build(BuildContext context) {
    final r = result;
    final theme = Theme.of(context);
    final l = context.l10n;
    final saturated = r.saturationMargin < 0;
    final rows = <(String, String, String)>[
      (l.magneticsTransformerResultLm, formatSi(r.lM, 'H'), 'lM'),
      (l.magneticsTransformerResultLleak, formatSi(r.lLeak, 'H'), 'lLeak'),
      ('B̂', formatSi(r.bPeak, 'T'), 'bPeak'),
      (l.magneticsResultBSat, formatSi(r.bSat, 'T'), 'bSat'),
      (
        l.magneticsResultSaturationMargin,
        saturated
            ? l.magneticsResultSaturated(_percent(r.saturationMargin))
            : _percent(r.saturationMargin),
        'margin',
      ),
      (l.magneticsResultCoreLoss, formatSi(r.pCore, 'W'), 'pCore'),
      ('c_T', formatFixedDecimals(r.cT, 3), 'cT'),
      (l.magneticsResultWindingLoss, formatSi(r.pWinding, 'W'), 'pWinding'),
      (l.magneticsResultTotalLoss, formatSi(r.pTotal, 'W'), 'pTotal'),
      (l.magneticsResultRise, '${formatFixedDecimals(r.deltaT, 1)} K', 'dT'),
      (l.magneticsResultTemperature, formatCelsius(r.t), 't'),
      (l.magneticsTransformerResultBuild, formatSi(r.build, 'm'), 'build'),
    ];
    return Card(
      key: const Key('transformer.result'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 32,
              runSpacing: 6,
              children: [
                for (final (label, value, key) in rows)
                  SizedBox(
                    width: 300,
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(label, style: theme.textTheme.bodySmall),
                        ),
                        Text(
                          value,
                          key: Key('transformer.result.$key'),
                          style: key == 'margin' && saturated
                              ? TextStyle(color: theme.colorScheme.error)
                              : null,
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              l.magneticsTransformerResultWindingsTitle,
              style: theme.textTheme.titleSmall,
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                key: const Key('transformer.result.windings'),
                headingRowHeight: 32,
                dataRowMinHeight: 24,
                dataRowMaxHeight: 32,
                columnSpacing: 16,
                columns: [
                  DataColumn(
                    label: Text(l.magneticsTransformerSectionWindingLabel),
                  ),
                  DataColumn(label: Text('I_rms'), numeric: true),
                  DataColumn(label: Text('R_dc'), numeric: true),
                  DataColumn(label: Text('F_R'), numeric: true),
                  DataColumn(label: Text('P'), numeric: true),
                ],
                rows: [
                  for (final (k, w) in r.windings.indexed)
                    DataRow(
                      cells: [
                        DataCell(Text('${k + 1}')),
                        DataCell(Text(formatSi(w.iRms, 'A'))),
                        DataCell(Text(formatSi(w.rDc, 'Ω'))),
                        DataCell(
                          Text(
                            '${formatFixedDecimals(w.fRFundamental, 3)}'
                            '${w.extrapolated ? ' *' : ''}',
                          ),
                        ),
                        DataCell(
                          Text(
                            formatSi(w.p, 'W'),
                            key: Key('transformer.result.p.$k'),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

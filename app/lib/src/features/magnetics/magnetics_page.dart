// "Magnetics" page (magnetics designer, V20-APP-02): design inputs of the filter inductor of the
// open project (core from the library, material from the library or own Steinmetz values with
// μ_r and B_sat, turns, air gap, conductor), the evaluation (L, B̂, saturation margin, losses,
// ΔT, fill) and the turns/gap proposal with confirmed apply.
//
// No physics here: every result comes from Rust (`magnetics_evaluate`, `magnetics_propose`);
// a candidate is applied as a diff the user confirms (`magnetics_apply_candidate`,
// `project_file_diff`).
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../encyclopedia/encyclopedia.dart';
import '../encyclopedia/book_button.dart';
import '../../messages.dart';
import '../../platform_android.dart';
import '../../rust/api.dart';
import '../../shell/app_view.dart';
import '../../rust/magnetics.dart';
import '../../rust/params.dart';
import '../../rust/transformer.dart';
import '../../units.dart';
import '../../widgets/outline_page.dart';
import '../project/inductor_form.dart' show acFactorSummary;
import '../project/project_controller.dart';
import '../project/project_edit.dart';
import '../results/results_view.dart' show BalanceWarnings;
import '../start/start_actions.dart';
import '../studies/study_widgets.dart';
import '../../widgets/empty_state.dart';
import 'transformer_designer.dart';
import '../../../l10n/l10n.dart';

/// Core shapes of the built-in library.
final magneticCoresProvider = Provider<List<MagneticCoreInfo>>(
  (ref) => listMagneticCores(),
);

/// Bridge calls of the designer; tests may override them.
class MagneticsApi {
  const MagneticsApi();

  Future<MagneticsResultDto> evaluate(ProjectFileDto f) =>
      magneticsEvaluate(file: f);

  /// Copy of the project whose loss balance uses the inductor of the design.
  Future<ProjectFileDto> applyToLosses(ProjectFileDto f) =>
      magneticsApplyToLossBalance(file: f);

  Future<DesignProposalDto> propose(ProjectFileDto f, DesignTargetDto t) =>
      magneticsPropose(file: f, target: t);

  Future<TransformerResultDto> evaluateTransformer(ProjectFileDto f) =>
      transformerEvaluate(file: f);
}

final magneticsApiProvider = Provider<MagneticsApi>(
  (ref) => const MagneticsApi(),
);

ConductorDto _conductor(
  ConductorKind kind, {
  double? d,
  double? dOuter,
  double? thickness,
  double? width,
  double? insulation,
  int? strands,
  double? dStrand,
}) => ConductorDto(
  kind: kind,
  d: d,
  dOuter: dOuter,
  thickness: thickness,
  width: width,
  insulation: insulation,
  strands: strands,
  dStrand: dStrand,
);

/// Default conductor of each kind (generic example values in m).
ConductorDto defaultConductor(ConductorKind k) => switch (k) {
  ConductorKind.round => _conductor(k, d: 1e-3, dOuter: 1.1e-3),
  ConductorKind.foil => _conductor(
    k,
    thickness: 1e-4,
    width: 0.015,
    insulation: 5e-5,
  ),
  ConductorKind.litz => _conductor(
    k,
    strands: 100,
    dStrand: 1e-4,
    dOuter: 1.4e-3,
  ),
};

InductorDesignDto _design(
  InductorDesignDto d, {
  String? core,
  double? gap,
  bool? fringing,
  ConductorDto? conductor,
  int? Function()? layers,
  double? Function()? porosity,
  double? Function()? rho20,
  double? Function()? muR,
  List<BsatPointDto>? Function()? bSat,
  PermeabilityBiasDto? Function()? muBias,
  SteinmetzTemperatureDto? Function()? steinmetzT,
}) => InductorDesignDto(
  core: core ?? d.core,
  gap: gap ?? d.gap,
  fringing: fringing ?? d.fringing,
  conductor: conductor ?? d.conductor,
  layers: layers != null ? layers() : d.layers,
  porosity: porosity != null ? porosity() : d.porosity,
  rho20: rho20 != null ? rho20() : d.rho20,
  muR: muR != null ? muR() : d.muR,
  bSat: bSat != null ? bSat() : d.bSat,
  muBias: muBias != null ? muBias() : d.muBias,
  steinmetzT: steinmetzT != null ? steinmetzT() : d.steinmetzT,
);

/// Roll-off μ(H) = μ_r / (1 + (H/h_half)^exponent) with h_half in A/m.
PermeabilityBiasDto rolloffBias(double hHalf, double exponent) =>
    PermeabilityBiasDto(
      kind: PermeabilityBiasKind.rolloff,
      hHalf: hHalf,
      exponent: exponent,
      h: Float64List(0),
      ratio: Float64List(0),
    );

/// Generic placeholder for a newly enabled roll-off (the user enters the material's values).
final PermeabilityBiasDto defaultRolloff = rolloffBias(4000, 2);

/// Placeholder of a newly enabled c_T(T) (ct0 1, no temperature dependence).
const SteinmetzTemperatureDto defaultSteinmetzT = SteinmetzTemperatureDto(
  ct0: 1,
  ct1: 0,
  ct2: 0,
);

class MagneticsPage extends ConsumerStatefulWidget {
  const MagneticsPage({super.key, required this.onOpenField});

  /// Opens the "Field 2D" page (R_ac / F_R(f) from the field solver).
  final VoidCallback onOpenField;

  @override
  ConsumerState<MagneticsPage> createState() => _MagneticsPageState();
}

class _MagneticsPageState extends ConsumerState<MagneticsPage> {
  /// `true`: the transformer designer is shown instead of the inductor designer.
  bool _transformer = false;
  MagneticsResultDto? _result;
  String? _error;
  bool _busy = false;
  DesignProposalDto? _proposal;
  String? _proposalError;
  double? _lTarget;
  double _kSat = 0.8;
  double _fill = 0.5;
  double _nMax = 60;
  bool _gapped = true;

  /// Highest allowed component temperature of a proposal in °C; `null`: no limit.
  double? _tMax;

  void _setInductor(InductorDto i) =>
      ref.read(projectProvider.notifier).setInductor(i);

  InductorDto? get _ind => ref.read(projectProvider).project.study.inductor;

  void _editDesign(InductorDesignDto Function(InductorDesignDto) f) {
    final ind = _ind;
    if (ind?.design == null) return;
    _setInductor(ind!.copyWith(design: () => f(ind.design!)));
  }

  Future<void> _evaluate() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await ref
          .read(magneticsApiProvider)
          .evaluate(ref.read(projectProvider).file);
      if (mounted) setState(() => _result = r);
    } catch (e) {
      if (mounted) setState(() => _error = localizedError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _propose(double lTarget, double tAmbient) async {
    final n = _nMax.round();
    setState(() {
      _busy = true;
      _proposalError = null;
    });
    try {
      final p = await BackgroundRuns.guard(
        ref
            .read(magneticsApiProvider)
            .propose(
              ref.read(projectProvider).file,
              DesignTargetDto(
                lTarget: lTarget,
                kSat: _kSat,
                fillLimit: _fill,
                nMax: n,
                gapped: _gapped,
                tAmbient: tAmbient,
                tMax: _tMax,
              ),
            ),
      );
      if (mounted) setState(() => _proposal = p);
    } catch (e) {
      if (mounted) setState(() => _proposalError = localizedError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _apply(DesignCandidateDto c) async {
    final file = ref.read(projectProvider).file;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final next = magneticsApplyCandidate(
        file: file,
        turns: c.turns,
        gap: c.gap,
      );
      final changes = projectFileDiff(old: file, new_: next);
      if (!mounted) return;
      final ok = await confirmProjectChanges(
        context,
        title: context.l10n.magneticsApplyConfirmTitle,
        changes: changes,
      );
      if (ok) {
        ref.read(projectProvider.notifier).update(next.project);
        setState(() => _result = null);
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(localizedError(e))));
    }
  }

  /// Copies the evaluated design into the inductor of the loss balance after a confirmation.
  Future<void> _applyToLosses() async {
    final file = ref.read(projectProvider).file;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      final next = await ref.read(magneticsApiProvider).applyToLosses(file);
      final changes = projectFileDiff(old: file, new_: next);
      if (!mounted) return;
      setState(() => _busy = false);
      final ok = await confirmProjectChanges(
        context,
        title: context.l10n.magneticsLossApplyConfirmTitle,
        changes: changes,
      );
      if (!ok || !mounted) return;
      // The assistant or an input field may have changed the project in the meantime.
      if (ref.read(projectProvider).project != file.project) {
        messenger.showSnackBar(
          SnackBar(content: Text(context.l10n.magneticsLossApplyChanged)),
        );
        return;
      }
      ref.read(projectProvider.notifier).update(next.project);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(localizedError(e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final project = ref.watch(projectProvider.select((s) => s.project));
    final ind = project.study.inductor;
    final theme = Theme.of(context);
    final children = <Widget>[
      WithBook(
        _transformer ? Article.transformerDesign : Article.inductorDesign,
        child: OutlineHeading(
          _transformer
              ? context.l10n.magneticsTitleTransformer
              : context.l10n.magneticsTitle,
          key: const Key('magnetics.title'),
        ),
      ),
      const SizedBox(height: 8),
      SegmentedButton<bool>(
        key: const Key('magnetics.mode'),
        segments: [
          ButtonSegment(
            value: false,
            label: Text(context.l10n.magneticsModeInductor),
          ),
          ButtonSegment(
            value: true,
            label: Text(context.l10n.magneticsModeTransformer),
          ),
        ],
        selected: {_transformer},
        onSelectionChanged: (s) => setState(() => _transformer = s.single),
      ),
      const SizedBox(height: 12),
    ];
    if (_transformer) {
      children.add(const TransformerDesigner());
    } else if (!studyHasInductor(topology: project.study.topology)) {
      children.add(
        EmptyState(
          key: const Key('magnetics.noBuck'),
          text: context.l10n.magneticsNoBuck,
          actions: [
            FilledButton.icon(
              key: const Key('magnetics.newBuck'),
              onPressed: () async {
                final host = ViewHost.maybeOf(context);
                await startNewProject(ref, Topology.buck);
                // The new project brings its own tabs; the design goes on here.
                host?.open(AppView.magnetics);
              },
              icon: const Icon(Icons.add),
              label: Text(context.l10n.magneticsNewBuckButton),
            ),
            const OpenExampleButton(
              key: Key('magnetics.openExample'),
              exampleId: 'buck-inductor-design',
            ),
          ],
        ),
      );
    } else if (ind == null || ind.design == null) {
      children.add(
        EmptyState(
          key: const Key('magnetics.noDesign'),
          text: ind == null
              ? context.l10n.magneticsNoInductor
              : context.l10n.magneticsNoDesign,
          actions: [
            FilledButton.icon(
              key: const Key('magnetics.create'),
              onPressed: () => _setInductor(
                (ind ?? inductorNew()).copyWith(
                  design: () => inductorDesignNew(),
                ),
              ),
              icon: const Icon(Icons.add),
              label: Text(context.l10n.magneticsCreateButton),
            ),
            const OpenExampleButton(
              key: Key('magnetics.openExample'),
              exampleId: 'buck-inductor-design',
            ),
          ],
        ),
      );
    } else {
      children.addAll([
        _inputs(ind, ind.design!, theme),
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton.icon(
              key: const Key('magnetics.evaluate'),
              onPressed: _busy ? null : _evaluate,
              icon: const Icon(Icons.calculate_outlined),
              label: Text(context.l10n.magneticsEvaluateButton),
            ),
            OutlinedButton.icon(
              key: const Key('magnetics.openField'),
              onPressed: widget.onOpenField,
              icon: const Icon(Icons.grid_on),
              label: Text(context.l10n.magneticsOpenFieldButton),
            ),
            Text(
              context.l10n.magneticsAcSource(
                acFactorSummary(ind.winding.acFactor),
              ),
              key: const Key('magnetics.acSource'),
              style: theme.textTheme.bodySmall,
            ),
            if (_busy)
              const SizedBox(width: 120, child: LinearProgressIndicator()),
          ],
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: ErrorText(
              context.l10n.magneticsEvaluateFailed(_error!),
              key: const Key('magnetics.error'),
            ),
          ),
        if (_result != null) ...[
          const SizedBox(height: 12),
          if (_result!.warnings.isNotEmpty) ...[
            BalanceWarnings(
              key: const Key('magnetics.warnings'),
              warnings: [
                for (final w in _result!.warnings) localizedWarning(w),
              ],
            ),
            const SizedBox(height: 8),
          ],
          _ResultView(result: _result!),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.tonalIcon(
                key: const Key('magnetics.applyToLosses'),
                onPressed: _busy ? null : _applyToLosses,
                icon: const Icon(Icons.input),
                label: Text(context.l10n.magneticsLossApplyButton),
              ),
              Text(
                context.l10n.magneticsLossApplyHint,
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
          if (_rippleInductance(project, _result!) case final l?)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                context.l10n.magneticsLossApplyRipple(
                  formatSi(_result!.lSecant, 'H'),
                  formatSi(l, 'H'),
                ),
                key: const Key('magnetics.applyToLosses.ripple'),
                style: theme.textTheme.bodySmall,
              ),
            ),
        ],
        const Divider(height: 32),
        _proposalSection(ind, project, theme),
      ]);
    }
    return OutlinePage(
      key: const Key('magnetics.page'),
      padding: const EdgeInsets.all(16),
      children: children,
    );
  }

  Widget _inputs(InductorDto ind, InductorDesignDto d, ThemeData theme) {
    final cores = ref.watch(magneticCoresProvider);
    final materials = ref.watch(magneticMaterialsProvider);
    final core = cores.where((c) => c.id == d.core).firstOrNull;
    final ownMaterial = ind.core.kind == CoreMaterialKind.steinmetz;
    final c = d.conductor;
    void conductor(ConductorDto n) =>
        _editDesign((x) => _design(x, conductor: n));
    ConductorDto cw({
      double? dd,
      double? dOuter,
      double? thickness,
      double? width,
      double? insulation,
      int? strands,
      double? dStrand,
    }) => _conductor(
      c.kind,
      d: dd ?? c.d,
      dOuter: dOuter ?? c.dOuter,
      thickness: thickness ?? c.thickness,
      width: width ?? c.width,
      insulation: insulation ?? c.insulation,
      strands: strands ?? c.strands,
      dStrand: dStrand ?? c.dStrand,
    );
    final bSat = d.bSat ?? const <BsatPointDto>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        OutlineHeading(context.l10n.magneticsCoreSectionTitle, level: 2),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            DropdownMenu<String>(
              key: const Key('magnetics.core'),
              label: Text(context.l10n.magneticsCoreLabel),
              width: 320,
              initialSelection: d.core,
              dropdownMenuEntries: [
                for (final k in cores)
                  DropdownMenuEntry(value: k.id, label: '${k.id} (${k.shape})'),
              ],
              onSelected: (id) {
                if (id == null) return;
                // A toroid has no discrete gap between window legs: fringing defaults to
                // off there (library `fringing_by_default`), on for the other shapes.
                final fringing = cores
                    .where((k) => k.id == id)
                    .map((k) => k.fringingByDefault)
                    .firstOrNull;
                _editDesign((x) => _design(x, core: id, fringing: fringing));
              },
            ),
            DropdownMenu<String>(
              key: const Key('magnetics.material'),
              label: Text(context.l10n.magneticsMaterialLabel),
              width: 320,
              initialSelection: ownMaterial ? '' : ind.core.material,
              dropdownMenuEntries: [
                for (final m in materials)
                  DropdownMenuEntry(value: m.id, label: m.id),
                DropdownMenuEntry(
                  value: '',
                  label: context.l10n.magneticsOwnMaterial,
                ),
              ],
              onSelected: (id) {
                final cur = _ind;
                if (id == null || cur == null) return;
                if (id.isEmpty) {
                  final m = materials.firstOrNull;
                  _setInductor(
                    cur.copyWith(
                      core: steinmetzCore(
                        m?.k ?? 1,
                        m?.alpha ?? 1.5,
                        m?.beta ?? 2.5,
                      ),
                    ),
                  );
                } else {
                  _setInductor(cur.copyWith(core: libraryCore(id)));
                }
              },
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
              key: const Key('magnetics.coreInfo'),
              style: theme.textTheme.bodySmall,
            ),
          ),
        if (!ownMaterial)
          for (final m in materials)
            if (m.id == ind.core.material)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  m.description,
                  key: const Key('magnetics.materialInfo'),
                  style: theme.textTheme.bodySmall,
                ),
              ),
        if (ownMaterial) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              SiField(
                key: const Key('magnetics.k'),
                label: 'k',
                value: ind.core.k,
                unit: 'W/m³',
                prefix: false,
                onChanged: (v) {
                  if (v != null) {
                    _setInductor(
                      _ind!.copyWith(
                        core: steinmetzCore(
                          v,
                          ind.core.alpha!,
                          ind.core.beta!,
                          fitRange: ind.core.fitRange,
                          steinmetzT: ind.core.steinmetzT,
                        ),
                      ),
                    );
                  }
                },
              ),
              SiField(
                key: const Key('magnetics.alpha'),
                label: 'α',
                value: ind.core.alpha,
                unit: '',
                prefix: false,
                width: 100,
                onChanged: (v) {
                  if (v != null) {
                    _setInductor(
                      _ind!.copyWith(
                        core: steinmetzCore(
                          ind.core.k!,
                          v,
                          ind.core.beta!,
                          fitRange: ind.core.fitRange,
                          steinmetzT: ind.core.steinmetzT,
                        ),
                      ),
                    );
                  }
                },
              ),
              SiField(
                key: const Key('magnetics.beta'),
                label: 'β',
                value: ind.core.beta,
                unit: '',
                prefix: false,
                width: 100,
                onChanged: (v) {
                  if (v != null) {
                    _setInductor(
                      _ind!.copyWith(
                        core: steinmetzCore(
                          ind.core.k!,
                          ind.core.alpha!,
                          v,
                          fitRange: ind.core.fitRange,
                          steinmetzT: ind.core.steinmetzT,
                        ),
                      ),
                    );
                  }
                },
              ),
            ],
          ),
        ],
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SiField(
              key: const Key('magnetics.muR'),
              label: ownMaterial ? 'μ_r' : context.l10n.magneticsMuROverride,
              value: d.muR,
              unit: '',
              prefix: false,
              optional: true,
              onChanged: (v) => _editDesign((x) => _design(x, muR: () => v)),
            ),
            for (var i = 0; i < bSat.length; i++) ...[
              SiField(
                key: Key('magnetics.bSatT.$i'),
                label: context.l10n.magneticsBsatTempLabel(i + 1),
                value: bSat[i].t,
                unit: '°C',
                prefix: false,
                width: 120,
                onChanged: (v) {
                  if (v == null) return;
                  final l = [...bSat];
                  l[i] = BsatPointDto(t: v, bSat: l[i].bSat);
                  _editDesign((x) => _design(x, bSat: () => l));
                },
              ),
              SiField(
                key: Key('magnetics.bSat.$i'),
                label: context.l10n.magneticsBsatLabel(i + 1),
                value: bSat[i].bSat,
                unit: 'T',
                width: 120,
                onChanged: (v) {
                  if (v == null) return;
                  final l = [...bSat];
                  l[i] = BsatPointDto(t: l[i].t, bSat: v);
                  _editDesign((x) => _design(x, bSat: () => l));
                },
              ),
            ],
            TextButton(
              key: const Key('magnetics.addBsat'),
              onPressed: () => _editDesign(
                (x) => _design(
                  x,
                  bSat: () => [
                    ...bSat,
                    BsatPointDto(
                      t: bSat.isEmpty ? 25 : bSat.last.t + 75,
                      bSat: bSat.isEmpty ? 0.4 : bSat.last.bSat,
                    ),
                  ],
                ),
              ),
              child: Text(context.l10n.magneticsAddBsatButton),
            ),
            if (bSat.isNotEmpty)
              TextButton(
                key: const Key('magnetics.clearBsat'),
                onPressed: () =>
                    _editDesign((x) => _design(x, bSat: () => null)),
                child: Text(context.l10n.magneticsClearBsatButton),
              ),
          ],
        ),
        const SizedBox(height: 8),
        _biasInputs(d),
        const SizedBox(height: 8),
        _steinmetzTInputs(d),
        const SizedBox(height: 16),
        OutlineHeading(context.l10n.magneticsWindingSectionTitle, level: 2),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SiField(
              key: const Key('magnetics.turns'),
              label: context.l10n.magneticsTurnsLabel,
              value: ind.turns.toDouble(),
              unit: '',
              prefix: false,
              width: 120,
              onChanged: (v) {
                if (v != null && v >= 1 && v == v.roundToDouble()) {
                  _setInductor(_ind!.copyWith(turns: v.toInt()));
                }
              },
            ),
            SiField(
              key: const Key('magnetics.gap'),
              label: context.l10n.magneticsGapLabel,
              value: d.gap,
              unit: 'm',
              onChanged: (v) {
                if (v != null) _editDesign((x) => _design(x, gap: v));
              },
            ),
            SizedBox(
              width: 220,
              child: SwitchListTile(
                key: const Key('magnetics.fringing'),
                contentPadding: EdgeInsets.zero,
                title: Text(context.l10n.magneticsFringingTitle),
                value: d.fringing,
                onChanged: (v) => _editDesign((x) => _design(x, fringing: v)),
              ),
            ),
            SegmentedButton<ConductorKind>(
              key: const Key('magnetics.conductorKind'),
              segments: [
                ButtonSegment(
                  value: ConductorKind.round,
                  label: Text(context.l10n.magneticsConductorRound),
                ),
                ButtonSegment(
                  value: ConductorKind.foil,
                  label: Text(context.l10n.magneticsConductorFoil),
                ),
                ButtonSegment(
                  value: ConductorKind.litz,
                  label: Text(context.l10n.magneticsConductorLitz),
                ),
              ],
              selected: {c.kind},
              onSelectionChanged: (s) => conductor(defaultConductor(s.first)),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: switch (c.kind) {
            ConductorKind.round => [
              SiField(
                key: const Key('magnetics.d'),
                label: context.l10n.magneticsBareDiameterLabel,
                value: c.d,
                unit: 'm',
                onChanged: (v) => v == null ? null : conductor(cw(dd: v)),
              ),
              SiField(
                key: const Key('magnetics.dOuter'),
                label: context.l10n.magneticsOuterDiameterLabel,
                value: c.dOuter,
                unit: 'm',
                onChanged: (v) => v == null ? null : conductor(cw(dOuter: v)),
              ),
            ],
            ConductorKind.foil => [
              SiField(
                key: const Key('magnetics.thickness'),
                label: context.l10n.magneticsFoilThicknessLabel,
                value: c.thickness,
                unit: 'm',
                onChanged: (v) =>
                    v == null ? null : conductor(cw(thickness: v)),
              ),
              SiField(
                key: const Key('magnetics.width'),
                label: context.l10n.magneticsFoilWidthLabel,
                value: c.width,
                unit: 'm',
                onChanged: (v) => v == null ? null : conductor(cw(width: v)),
              ),
              SiField(
                key: const Key('magnetics.insulation'),
                label: context.l10n.magneticsInsulationLabel,
                value: c.insulation,
                unit: 'm',
                onChanged: (v) =>
                    v == null ? null : conductor(cw(insulation: v)),
              ),
            ],
            ConductorKind.litz => [
              SiField(
                key: const Key('magnetics.strands'),
                label: context.l10n.magneticsStrandsLabel,
                value: c.strands?.toDouble(),
                unit: '',
                prefix: false,
                width: 110,
                onChanged: (v) => v == null || v < 1 || v != v.roundToDouble()
                    ? null
                    : conductor(cw(strands: v.toInt())),
              ),
              SiField(
                key: const Key('magnetics.dStrand'),
                label: context.l10n.magneticsStrandDiameterLabel,
                value: c.dStrand,
                unit: 'm',
                onChanged: (v) => v == null ? null : conductor(cw(dStrand: v)),
              ),
              SiField(
                key: const Key('magnetics.dOuter'),
                label: context.l10n.magneticsBundleOuterLabel,
                value: c.dOuter,
                unit: 'm',
                onChanged: (v) => v == null ? null : conductor(cw(dOuter: v)),
              ),
            ],
          },
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            SiField(
              key: const Key('magnetics.layers'),
              label: context.l10n.magneticsLayersLabel,
              value: d.layers?.toDouble(),
              unit: '',
              prefix: false,
              optional: true,
              width: 200,
              onChanged: (v) {
                if (v == null || (v >= 1 && v == v.roundToDouble())) {
                  _editDesign((x) => _design(x, layers: () => v?.toInt()));
                }
              },
            ),
            SiField(
              key: const Key('magnetics.porosity'),
              label: context.l10n.magneticsPorosityLabel,
              value: d.porosity,
              unit: '',
              prefix: false,
              optional: true,
              width: 180,
              onChanged: (v) =>
                  _editDesign((x) => _design(x, porosity: () => v)),
            ),
            SiField(
              key: const Key('magnetics.rho20'),
              label: context.l10n.magneticsRho20Label,
              value: d.rho20,
              unit: 'Ω·m',
              prefix: false,
              optional: true,
              width: 200,
              onChanged: (v) => _editDesign((x) => _design(x, rho20: () => v)),
            ),
          ],
        ),
      ],
    );
  }

  /// Optional μ(H) roll-off of the design (format v12): h_half in A/m and the exponent; a
  /// table from the file is shown and can only be removed here.
  Widget _biasInputs(InductorDesignDto d) {
    final b = d.muBias;
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(
          width: 360,
          child: SwitchListTile(
            key: const Key('magnetics.muBias'),
            contentPadding: EdgeInsets.zero,
            title: Text(context.l10n.magneticsMuBiasTitle),
            value: b != null,
            onChanged: (on) => _editDesign(
              (x) => _design(x, muBias: () => on ? defaultRolloff : null),
            ),
          ),
        ),
        if (b != null && b.kind == PermeabilityBiasKind.rolloff) ...[
          SiField(
            key: const Key('magnetics.muBias.hHalf'),
            label: context.l10n.magneticsMuBiasHHalfLabel,
            value: b.hHalf,
            unit: 'A/m',
            onChanged: (v) {
              if (v != null) {
                _editDesign(
                  (x) => _design(
                    x,
                    muBias: () => rolloffBias(v, x.muBias?.exponent ?? 2),
                  ),
                );
              }
            },
          ),
          SiField(
            key: const Key('magnetics.muBias.exponent'),
            label: context.l10n.magneticsMuBiasExponentLabel,
            value: b.exponent,
            unit: '',
            prefix: false,
            width: 120,
            onChanged: (v) {
              if (v != null) {
                _editDesign(
                  (x) => _design(
                    x,
                    muBias: () => rolloffBias(x.muBias?.hHalf ?? 4000, v),
                  ),
                );
              }
            },
          ),
        ],
        if (b != null && b.kind == PermeabilityBiasKind.table)
          Text(
            context.l10n.magneticsMuBiasTable(b.h.length),
            key: const Key('magnetics.muBias.table'),
          ),
      ],
    );
  }

  /// Optional core-loss temperature factor c_T(T) of the design (format v12).
  Widget _steinmetzTInputs(InductorDesignDto d) {
    final st = d.steinmetzT;
    SteinmetzTemperatureDto with_({double? ct0, double? ct1, double? ct2}) {
      final c = _ind?.design?.steinmetzT ?? defaultSteinmetzT;
      return SteinmetzTemperatureDto(
        ct0: ct0 ?? c.ct0,
        ct1: ct1 ?? c.ct1,
        ct2: ct2 ?? c.ct2,
      );
    }

    Widget field(
      String name,
      double value,
      String unit,
      SteinmetzTemperatureDto Function(double) set,
    ) => SiField(
      key: Key('magnetics.steinmetzT.$name'),
      label: name,
      value: value,
      unit: unit,
      prefix: false,
      width: 140,
      onChanged: (v) {
        if (v != null) _editDesign((x) => _design(x, steinmetzT: () => set(v)));
      },
    );
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(
          width: 360,
          child: SwitchListTile(
            key: const Key('magnetics.steinmetzT'),
            contentPadding: EdgeInsets.zero,
            title: Text(context.l10n.magneticsSteinmetzTTitle),
            value: st != null,
            onChanged: (on) => _editDesign(
              (x) =>
                  _design(x, steinmetzT: () => on ? defaultSteinmetzT : null),
            ),
          ),
        ),
        if (st != null) ...[
          field('ct0', st.ct0, '', (v) => with_(ct0: v)),
          field('ct1', st.ct1, '1/°C', (v) => with_(ct1: v)),
          field('ct2', st.ct2, '1/°C²', (v) => with_(ct2: v)),
        ],
      ],
    );
  }

  Widget _proposalSection(
    InductorDto ind,
    ProjectDto project,
    ThemeData theme,
  ) {
    final lDefault =
        _lTarget ?? studyInductance(project: project) ?? ind.l ?? 10e-6;
    final tAmb = project.thermal.tAmbient;
    final p = _proposal;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        OutlineHeading(context.l10n.magneticsProposalTitle, level: 2),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SiField(
              key: const Key('magnetics.lTarget'),
              label: context.l10n.magneticsTargetLLabel,
              value: lDefault,
              unit: 'H',
              onChanged: (v) => _lTarget = v,
            ),
            SiField(
              key: const Key('magnetics.kSat'),
              label: context.l10n.magneticsKSatLabel,
              value: _kSat,
              unit: '',
              prefix: false,
              onChanged: (v) => _kSat = v ?? _kSat,
            ),
            SiField(
              key: const Key('magnetics.fill'),
              label: context.l10n.magneticsFillLimitLabel,
              value: _fill,
              unit: '',
              prefix: false,
              onChanged: (v) => _fill = v ?? _fill,
            ),
            SiField(
              key: const Key('magnetics.nMax'),
              label: context.l10n.magneticsNMaxLabel,
              value: _nMax,
              unit: '',
              prefix: false,
              width: 100,
              onChanged: (v) => _nMax = v ?? _nMax,
            ),
            SiField(
              key: const Key('magnetics.tMax'),
              label: context.l10n.magneticsTMaxLabel,
              value: _tMax,
              unit: '°C',
              prefix: false,
              optional: true,
              onChanged: (v) => _tMax = v,
            ),
            SizedBox(
              width: 200,
              child: SwitchListTile(
                key: const Key('magnetics.gapped'),
                contentPadding: EdgeInsets.zero,
                title: Text(context.l10n.magneticsGappedTitle),
                value: _gapped,
                onChanged: (v) => setState(() => _gapped = v),
              ),
            ),
            FilledButton.tonalIcon(
              key: const Key('magnetics.propose'),
              onPressed: _busy
                  ? null
                  : () => _propose(_lTarget ?? lDefault, tAmb),
              icon: const Icon(Icons.auto_fix_high),
              label: Text(context.l10n.magneticsProposeButton),
            ),
          ],
        ),
        if (_proposalError != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: ErrorText(
              context.l10n.magneticsProposalFailed(_proposalError!),
              key: const Key('magnetics.proposalError'),
            ),
          ),
        if (p != null) ...[
          const SizedBox(height: 8),
          Text(
            p.candidates.isEmpty
                ? context.l10n.magneticsNoCandidates
                : context.l10n.magneticsProposalSummary(
                    p.candidates.length,
                    p.smallestTurns ?? 0,
                  ),
            key: const Key('magnetics.proposalSummary'),
          ),
          if (p.candidates.isNotEmpty)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                key: const Key('magnetics.candidates'),
                columns: [
                  DataColumn(label: Text('N'), numeric: true),
                  DataColumn(label: Text('l_g')),
                  DataColumn(label: Text('L')),
                  DataColumn(label: Text('B̂')),
                  DataColumn(label: Text(context.l10n.magneticsColumnReserve)),
                  DataColumn(label: Text(context.l10n.magneticsColumnPTotal)),
                  DataColumn(label: Text('ΔT')),
                  DataColumn(label: Text(context.l10n.magneticsColumnFill)),
                  DataColumn(label: Text(context.l10n.magneticsColumnWarnings)),
                  DataColumn(label: Text('')),
                ],
                rows: [
                  for (final (i, c) in p.candidates.take(30).indexed)
                    DataRow(
                      cells: [
                        DataCell(Text('${c.turns}')),
                        DataCell(Text(formatSi(c.gap, 'm'))),
                        DataCell(Text(formatSi(c.result.l, 'H'))),
                        DataCell(Text(formatSi(c.result.bPeak, 'T'))),
                        DataCell(Text(_percent(c.result.saturationMargin))),
                        DataCell(Text(formatSi(c.result.pTotal, 'W'))),
                        DataCell(
                          Text('${formatFixedDecimals(c.result.deltaT, 1)} K'),
                        ),
                        DataCell(Text(_percent(c.result.fillOuter))),
                        DataCell(
                          c.result.warnings.isEmpty
                              ? const Text('–')
                              : Tooltip(
                                  key: Key('magnetics.candidateWarnings.$i'),
                                  message: [
                                    for (final w in c.result.warnings)
                                      localizedWarning(w),
                                  ].join('\n'),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.warning_amber,
                                        size: 16,
                                        color: theme.colorScheme.tertiary,
                                      ),
                                      Text(' ${c.result.warnings.length}'),
                                    ],
                                  ),
                                ),
                        ),
                        DataCell(
                          TextButton(
                            key: Key('magnetics.apply.$i'),
                            onPressed: () => _apply(c),
                            child: Text(context.l10n.magneticsApplyButton),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
        ],
      ],
    );
  }
}

/// Inductance in H that the project's ripple current stands for when the design [r] is more
/// than 2 % away from it; `null` when they agree or the project has no ripple.
double? _rippleInductance(ProjectDto project, MagneticsResultDto r) {
  final l = studyInductance(project: project);
  return l == null || (r.lSecant - l).abs() <= 0.02 * l ? null : l;
}

String _percent(double v) => '${formatFixedDecimals(100 * v, 1)} %';

class _ResultView extends StatelessWidget {
  const _ResultView({required this.result});

  final MagneticsResultDto result;

  @override
  Widget build(BuildContext context) {
    final r = result;
    final theme = Theme.of(context);
    final saturated = r.saturationMargin < 0;
    final marginLabel = context.l10n.magneticsResultSaturationMargin;
    final rows = <(String, String, Key?)>[
      (
        context.l10n.magneticsResultInductance,
        formatSi(r.l, 'H'),
        const Key('magnetics.result.l'),
      ),
      (
        context.l10n.magneticsResultLdc,
        formatSi(r.lDc, 'H'),
        const Key('magnetics.result.lDc'),
      ),
      (
        context.l10n.magneticsResultLsecant,
        formatSi(r.lSecant, 'H'),
        const Key('magnetics.result.lSecant'),
      ),
      ('A_L', formatSi(r.aL, 'H'), null),
      ('H_dc', formatSi(r.hDc, 'A/m'), null),
      (
        'μ_Δ/μ_r (Î)',
        _percent(r.muRatioPeak),
        const Key('magnetics.result.muRatio'),
      ),
      ('k_bias', formatFixedDecimals(r.kBias, 3), null),
      ('c_T', formatFixedDecimals(r.cT, 3), const Key('magnetics.result.cT')),
      (
        context.l10n.magneticsResultFringingFactor,
        formatFixedDecimals(r.fringingFactor, 3),
        null,
      ),
      (context.l10n.magneticsResultPeakCurrent, formatSi(r.iPeak, 'A'), null),
      (context.l10n.magneticsResultRmsCurrent, formatSi(r.iRms, 'A'), null),
      ('B̂', formatSi(r.bPeak, 'T'), const Key('magnetics.result.bPeak')),
      (
        'B_dc / B_ac',
        '${formatSi(r.bDc, 'T')} / ${formatSi(r.bAc, 'T')}',
        null,
      ),
      (context.l10n.magneticsResultBSat, formatSi(r.bSat, 'T'), null),
      (
        context.l10n.magneticsResultSaturationMargin,
        saturated
            ? context.l10n.magneticsResultSaturated(
                _percent(r.saturationMargin),
              )
            : _percent(r.saturationMargin),
        const Key('magnetics.result.margin'),
      ),
      (context.l10n.magneticsResultCoreLoss, formatSi(r.pCore, 'W'), null),
      (
        context.l10n.magneticsResultWindingLoss,
        r.windingExtrapolated
            ? context.l10n.magneticsResultExtrapolated(
                formatSi(r.pWinding, 'W'),
              )
            : formatSi(r.pWinding, 'W'),
        null,
      ),
      (
        context.l10n.magneticsResultTotalLoss,
        formatSi(r.pTotal, 'W'),
        const Key('magnetics.result.pTotal'),
      ),
      (context.l10n.magneticsResultRdc, formatSi(r.rDc, 'Ω'), null),
      (
        context.l10n.magneticsResultFr,
        formatFixedDecimals(r.fRFundamental, 3),
        null,
      ),
      (
        context.l10n.magneticsResultCurrentDensity,
        formatSi(r.jRms, 'A/m²'),
        null,
      ),
      (
        context.l10n.magneticsResultRise,
        '${formatFixedDecimals(r.deltaT, 1)} K',
        const Key('magnetics.result.dT'),
      ),
      (context.l10n.magneticsResultTemperature, formatCelsius(r.t), null),
      (
        context.l10n.magneticsResultLayers,
        '${r.layers} × ${r.turnsPerLayer}',
        null,
      ),
      (
        context.l10n.magneticsResultFill,
        '${_percent(r.fillCu)} / ${_percent(r.fillOuter)}',
        null,
      ),
    ];
    return Card(
      key: const Key('magnetics.result'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Wrap(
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
                      key: key,
                      style: label == marginLabel && saturated
                          ? TextStyle(color: theme.colorScheme.error)
                          : null,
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

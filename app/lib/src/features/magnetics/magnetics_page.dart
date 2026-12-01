// "Magnetik" page (magnetics designer, V20-APP-02): design inputs of the buck inductor of the
// open project (core from the library, material from the library or own Steinmetz values with
// μ_r and B_sat, turns, air gap, conductor), the evaluation (L, B̂, saturation margin, losses,
// ΔT, fill) and the turns/gap proposal with confirmed apply.
//
// No physics here: every result comes from Rust (`magnetics_evaluate`, `magnetics_propose`);
// a candidate is applied as a diff the user confirms (`magnetics_apply_candidate`,
// `project_file_diff`).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../messages.dart';
import '../../rust/api.dart';
import '../../rust/magnetics.dart';
import '../../rust/params.dart';
import '../../units.dart';
import '../project/inductor_form.dart' show acFactorSummary;
import '../project/project_controller.dart';
import '../project/project_edit.dart';
import '../studies/study_widgets.dart';

/// Core shapes of the built-in library.
final magneticCoresProvider = Provider<List<MagneticCoreInfo>>(
  (ref) => listMagneticCores(),
);

/// Bridge calls of the designer; tests may override them.
class MagneticsApi {
  const MagneticsApi();

  Future<MagneticsResultDto> evaluate(ProjectFileDto f) =>
      magneticsEvaluate(file: f);

  Future<DesignProposalDto> propose(ProjectFileDto f, DesignTargetDto t) =>
      magneticsPropose(file: f, target: t);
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
);

class MagneticsPage extends ConsumerStatefulWidget {
  const MagneticsPage({super.key, required this.onOpenField});

  /// Opens the "Feld 2D" page (R_ac / F_R(f) from the field solver).
  final VoidCallback onOpenField;

  @override
  ConsumerState<MagneticsPage> createState() => _MagneticsPageState();
}

class _MagneticsPageState extends ConsumerState<MagneticsPage> {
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

  void _setInductor(InductorDto i) =>
      ref.read(projectProvider.notifier).setInductor(i);

  InductorDto? get _ind =>
      ref.read(projectProvider).project.study.buck?.inductor;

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
      if (mounted) setState(() => _error = germanError(e));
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
      final p = await ref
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
            ),
          );
      if (mounted) setState(() => _proposal = p);
    } catch (e) {
      if (mounted) setState(() => _proposalError = germanError(e));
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
        title: 'Kandidat übernehmen?',
        changes: changes,
      );
      if (ok) {
        ref.read(projectProvider.notifier).update(next.project);
        setState(() => _result = null);
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(germanError(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final project = ref.watch(projectProvider.select((s) => s.project));
    final buck = project.study.buck;
    final ind = buck?.inductor;
    final theme = Theme.of(context);
    final children = <Widget>[
      Text('Magnetik: Drosselauslegung', style: theme.textTheme.titleLarge),
      const SizedBox(height: 8),
    ];
    if (buck == null) {
      children.add(
        const Text(
          'Der Drossel-Entwurf gibt es für die Speicherdrossel eines Buck-Projekts. '
          'Unter „Projekt“ einen Buck anlegen oder öffnen.',
          key: Key('magnetics.noBuck'),
        ),
      );
    } else if (ind == null || ind.design == null) {
      children.add(
        Wrap(
          spacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              ind == null
                  ? 'Das Projekt hat noch keine Drossel.'
                  : 'Die Drossel hat noch keine Auslegungsdaten.',
            ),
            FilledButton.icon(
              key: const Key('magnetics.create'),
              onPressed: () => _setInductor(
                (ind ?? inductorNew()).copyWith(
                  design: () => inductorDesignNew(),
                ),
              ),
              icon: const Icon(Icons.add),
              label: const Text('Auslegung anlegen'),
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
              label: const Text('Bewerten'),
            ),
            OutlinedButton.icon(
              key: const Key('magnetics.openField'),
              onPressed: widget.onOpenField,
              icon: const Icon(Icons.grid_on),
              label: const Text('R_ac aus 2D-Feld …'),
            ),
            Text(
              'F_R(f): ${acFactorSummary(ind.winding.acFactor)}',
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
              'Bewertung fehlgeschlagen: $_error',
              key: const Key('magnetics.error'),
            ),
          ),
        if (_result != null) ...[
          const SizedBox(height: 12),
          _ResultView(result: _result!),
        ],
        const Divider(height: 32),
        _proposalSection(buck, ind, project, theme),
      ]);
    }
    return ListView(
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
        Text('Kern und Material', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            DropdownMenu<String>(
              key: const Key('magnetics.core'),
              label: const Text('Kern (Bibliothek)'),
              width: 320,
              initialSelection: d.core,
              dropdownMenuEntries: [
                for (final k in cores)
                  DropdownMenuEntry(value: k.id, label: '${k.id} (${k.shape})'),
              ],
              onSelected: (id) {
                if (id != null) _editDesign((x) => _design(x, core: id));
              },
            ),
            DropdownMenu<String>(
              key: const Key('magnetics.material'),
              label: const Text('Material'),
              width: 320,
              initialSelection: ownMaterial ? '' : ind.core.material,
              dropdownMenuEntries: [
                for (final m in materials)
                  DropdownMenuEntry(value: m.id, label: m.id),
                const DropdownMenuEntry(
                  value: '',
                  label: 'Eigenes Material (Steinmetz)',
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
              '${core.description} · A_e ${formatSi(core.aE, 'm²')} · '
              'l_e ${formatSi(core.lE, 'm')} · A_w ${formatSi(core.aW, 'm²')} · '
              'MLT ${formatSi(core.mlt, 'm')}',
              key: const Key('magnetics.coreInfo'),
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
                        core: steinmetzCore(v, ind.core.alpha!, ind.core.beta!),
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
                        core: steinmetzCore(ind.core.k!, v, ind.core.beta!),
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
                        core: steinmetzCore(ind.core.k!, ind.core.alpha!, v),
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
              label: ownMaterial ? 'μ_r' : 'μ_r (überschreibt)',
              value: d.muR,
              unit: '',
              prefix: false,
              optional: true,
              onChanged: (v) => _editDesign((x) => _design(x, muR: () => v)),
            ),
            for (var i = 0; i < bSat.length; i++) ...[
              SiField(
                key: Key('magnetics.bSatT.$i'),
                label: 'T (B_sat ${i + 1})',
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
                label: 'B_sat ${i + 1}',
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
              child: const Text('B_sat-Punkt hinzufügen'),
            ),
            if (bSat.isNotEmpty)
              TextButton(
                key: const Key('magnetics.clearBsat'),
                onPressed: () =>
                    _editDesign((x) => _design(x, bSat: () => null)),
                child: const Text('B_sat-Tabelle entfernen'),
              ),
          ],
        ),
        const SizedBox(height: 16),
        Text('Wicklung und Luftspalt', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SiField(
              key: const Key('magnetics.turns'),
              label: 'Windungen N',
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
              label: 'Luftspalt l_g',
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
                title: const Text('Randfeld (McLyman)'),
                value: d.fringing,
                onChanged: (v) => _editDesign((x) => _design(x, fringing: v)),
              ),
            ),
            SegmentedButton<ConductorKind>(
              key: const Key('magnetics.conductorKind'),
              segments: const [
                ButtonSegment(
                  value: ConductorKind.round,
                  label: Text('Runddraht'),
                ),
                ButtonSegment(value: ConductorKind.foil, label: Text('Folie')),
                ButtonSegment(value: ConductorKind.litz, label: Text('Litze')),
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
                label: 'Durchmesser blank',
                value: c.d,
                unit: 'm',
                onChanged: (v) => v == null ? null : conductor(cw(dd: v)),
              ),
              SiField(
                key: const Key('magnetics.dOuter'),
                label: 'Außendurchmesser',
                value: c.dOuter,
                unit: 'm',
                onChanged: (v) => v == null ? null : conductor(cw(dOuter: v)),
              ),
            ],
            ConductorKind.foil => [
              SiField(
                key: const Key('magnetics.thickness'),
                label: 'Foliendicke',
                value: c.thickness,
                unit: 'm',
                onChanged: (v) =>
                    v == null ? null : conductor(cw(thickness: v)),
              ),
              SiField(
                key: const Key('magnetics.width'),
                label: 'Folienbreite',
                value: c.width,
                unit: 'm',
                onChanged: (v) => v == null ? null : conductor(cw(width: v)),
              ),
              SiField(
                key: const Key('magnetics.insulation'),
                label: 'Isolation',
                value: c.insulation,
                unit: 'm',
                onChanged: (v) =>
                    v == null ? null : conductor(cw(insulation: v)),
              ),
            ],
            ConductorKind.litz => [
              SiField(
                key: const Key('magnetics.strands'),
                label: 'Litzen n_s',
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
                label: 'Einzeldraht d_s',
                value: c.dStrand,
                unit: 'm',
                onChanged: (v) => v == null ? null : conductor(cw(dStrand: v)),
              ),
              SiField(
                key: const Key('magnetics.dOuter'),
                label: 'Bündel außen',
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
              label: 'Lagen (leer: automatisch)',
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
              label: 'Porosität η (optional)',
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
              label: 'ρ₂₀ (leer: Kupfer)',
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

  Widget _proposalSection(
    BuckStudyDto buck,
    InductorDto ind,
    ProjectDto project,
    ThemeData theme,
  ) {
    final lDefault = _lTarget ?? buck.l ?? ind.l ?? 10e-6;
    final tAmb = project.thermal.tAmbient;
    final p = _proposal;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Vorschlag: Windungszahl und Luftspalt',
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SiField(
              key: const Key('magnetics.lTarget'),
              label: 'Ziel-L',
              value: lDefault,
              unit: 'H',
              onChanged: (v) => _lTarget = v,
            ),
            SiField(
              key: const Key('magnetics.kSat'),
              label: 'k_sat (B̂ < k·B_sat)',
              value: _kSat,
              unit: '',
              prefix: false,
              onChanged: (v) => _kSat = v ?? _kSat,
            ),
            SiField(
              key: const Key('magnetics.fill'),
              label: 'Füllgrenze',
              value: _fill,
              unit: '',
              prefix: false,
              onChanged: (v) => _fill = v ?? _fill,
            ),
            SiField(
              key: const Key('magnetics.nMax'),
              label: 'N max',
              value: _nMax,
              unit: '',
              prefix: false,
              width: 100,
              onChanged: (v) => _nMax = v ?? _nMax,
            ),
            SizedBox(
              width: 200,
              child: SwitchListTile(
                key: const Key('magnetics.gapped'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Mit Luftspalt'),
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
              label: const Text('Vorschlag berechnen'),
            ),
          ],
        ),
        if (_proposalError != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: ErrorText(
              'Vorschlag fehlgeschlagen: $_proposalError',
              key: const Key('magnetics.proposalError'),
            ),
          ),
        if (p != null) ...[
          const SizedBox(height: 8),
          Text(
            p.candidates.isEmpty
                ? 'Kein Entwurf erfüllt die Anforderungen.'
                : '${p.candidates.length} mögliche Entwürfe, kleinste Windungszahl '
                      '${p.smallestTurns}; sortiert nach Gesamtverlust.',
            key: const Key('magnetics.proposalSummary'),
          ),
          if (p.candidates.isNotEmpty)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                key: const Key('magnetics.candidates'),
                columns: const [
                  DataColumn(label: Text('N'), numeric: true),
                  DataColumn(label: Text('l_g')),
                  DataColumn(label: Text('L')),
                  DataColumn(label: Text('B̂')),
                  DataColumn(label: Text('Reserve')),
                  DataColumn(label: Text('P gesamt')),
                  DataColumn(label: Text('ΔT')),
                  DataColumn(label: Text('Füllung')),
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
                          Text('${c.result.deltaT.toStringAsFixed(1)} K'),
                        ),
                        DataCell(Text(_percent(c.result.fillOuter))),
                        DataCell(
                          TextButton(
                            key: Key('magnetics.apply.$i'),
                            onPressed: () => _apply(c),
                            child: const Text('Übernehmen …'),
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

String _percent(double v) => '${(100 * v).toStringAsFixed(1)} %';

class _ResultView extends StatelessWidget {
  const _ResultView({required this.result});

  final MagneticsResultDto result;

  @override
  Widget build(BuildContext context) {
    final r = result;
    final theme = Theme.of(context);
    final saturated = r.saturationMargin < 0;
    final rows = <(String, String, Key?)>[
      ('Induktivität L', formatSi(r.l, 'H'), const Key('magnetics.result.l')),
      ('A_L', formatSi(r.aL, 'H'), null),
      ('Randfeldfaktor', r.fringingFactor.toStringAsFixed(3), null),
      ('Spitzenstrom', formatSi(r.iPeak, 'A'), null),
      ('Effektivstrom', formatSi(r.iRms, 'A'), null),
      ('B̂', formatSi(r.bPeak, 'T'), const Key('magnetics.result.bPeak')),
      (
        'B_dc / B_ac',
        '${formatSi(r.bDc, 'T')} / ${formatSi(r.bAc, 'T')}',
        null,
      ),
      ('B_sat (bei T)', formatSi(r.bSat, 'T'), null),
      (
        'Sättigungsreserve',
        '${_percent(r.saturationMargin)}${saturated ? ' – GESÄTTIGT' : ''}',
        const Key('magnetics.result.margin'),
      ),
      ('Kernverlust', formatSi(r.pCore, 'W'), null),
      (
        'Wicklungsverlust',
        '${formatSi(r.pWinding, 'W')}${r.windingExtrapolated ? ' (F_R extrapoliert)' : ''}',
        null,
      ),
      (
        'Gesamtverlust',
        formatSi(r.pTotal, 'W'),
        const Key('magnetics.result.pTotal'),
      ),
      ('R_dc (bei T)', formatSi(r.rDc, 'Ω'), null),
      ('F_R (Grundwelle)', r.fRFundamental.toStringAsFixed(3), null),
      ('Stromdichte', formatSi(r.jRms, 'A/m²'), null),
      (
        'Erwärmung ΔT',
        '${r.deltaT.toStringAsFixed(1)} K',
        const Key('magnetics.result.dT'),
      ),
      ('Temperatur', formatCelsius(r.t), null),
      ('Lagen × Windungen/Lage', '${r.layers} × ${r.turnsPerLayer}', null),
      (
        'Füllfaktor Cu / brutto',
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
                      style: label == 'Sättigungsreserve' && saturated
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

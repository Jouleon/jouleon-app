// Inductor section of the project editor (buck, format v5): core, winding, F_R(f) source and
// thermal path. Values are stored unchanged in the project; ranges are checked by Rust when
// it calculates. F_R tables and field-solver specifications come from the "Feld 2D" page.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../rust/api.dart';
import '../../units.dart';
import 'project_controller.dart';
import 'project_edit.dart';
import 'project_form.dart';

/// Display text of the F_R(f) source of a winding.
String acFactorSummary(AcFactorDto ac) => switch (ac.kind) {
  AcFactorKind.none => 'keiner (F_R = 1)',
  AcFactorKind.table =>
    ac.frequencies.isEmpty
        ? 'Tabelle (leer)'
        : 'Tabelle, ${ac.frequencies.length} Punkte, '
              '${formatSi(ac.frequencies.first, 'Hz')} … '
              '${formatSi(ac.frequencies.last, 'Hz')}',
  AcFactorKind.dowell => switch (ac.dowell) {
    null => 'Dowell',
    final d =>
      'Dowell, ${d.layers} Lagen, ${formatSi(d.thickness, 'm')}, '
          'η = ${d.porosity}',
  },
  AcFactorKind.fem2D => switch (ac.fem2D) {
    null => 'Feldrechnung',
    final f =>
      'Feldrechnung Folienwicklung, ${f.model.layers} Lagen × '
          '${formatSi(f.model.thickness, 'm')}, ${f.frequencies.length} '
          'Frequenzen (bei jeder Berechnung neu)',
  },
};

/// Display text of a Steinmetz fit range, e.g. `f 20 kHz … 500 kHz, B̂ 50 mT … 300 mT`;
/// an open bound is `…`.
String fitRangeSummary(SteinmetzFitRangeDto r) {
  String range(String sym, double? lo, double? hi, String Function(double) f) =>
      lo == null && hi == null
      ? ''
      : '$sym ${lo == null ? '…' : f(lo)} … ${hi == null ? '…' : f(hi)}';
  final parts = [
    range('f', r.fMin, r.fMax, (v) => formatSi(v, 'Hz')),
    range('B̂', r.bPeakMin, r.bPeakMax, (v) => formatSi(v, 'T')),
    range('T', r.tMin, r.tMax, formatCelsius),
  ].where((p) => p.isNotEmpty);
  return parts.isEmpty ? 'ohne Grenzen' : parts.join(', ');
}

/// Inductor editor of a buck study: on/off switch plus the inductor's inputs.
class InductorForm extends ConsumerWidget {
  const InductorForm({super.key});

  static String? _turns(double v) =>
      v >= 1 && v == v.roundToDouble() && v <= 1e6 ? null : 'Ganzzahl ≥ 1';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ind = ref.watch(
      projectProvider.select((s) => s.project.study.buck?.inductor),
    );
    final materials = ref.watch(magneticMaterialsProvider);
    final ctl = ref.read(projectProvider.notifier);
    final theme = Theme.of(context);
    InductorDto cur() =>
        ref.read(projectProvider).project.study.buck!.inductor!;
    void edit(InductorDto Function(InductorDto) f) => ctl.setInductor(f(cur()));

    final toggle = SwitchListTile(
      key: const Key('inductor.enabled'),
      contentPadding: EdgeInsets.zero,
      title: const Text('Drossel in der Verlustbilanz'),
      subtitle: const Text('Kern- und Wicklungsverluste, Wicklungstemperatur'),
      value: ind != null,
      onChanged: (on) {
        ctl.clearFieldErrors('inductor.');
        ctl.setInductor(on ? inductorNew() : null);
      },
    );
    if (ind == null) return toggle;

    final core = ind.core;
    final library = core.kind == CoreMaterialKind.library_;
    final known = materials.any((m) => m.id == core.material);
    final w = ind.winding;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        toggle,
        SiField(
          fieldKey: 'inductor.l',
          label: 'L (nur Information)',
          unit: 'H',
          value: ind.l,
          helper: 'leer = nicht angegeben; die Verluste nutzen ΔI_L',
          onChanged: (v) => edit((i) => i.copyWith(l: () => v)),
          onCleared: () => edit((i) => i.copyWith(l: () => null)),
        ),
        SiField(
          fieldKey: 'inductor.vE',
          label: 'V_e (effektives Kernvolumen)',
          unit: 'm³',
          value: ind.vE,
          onChanged: (v) => edit((i) => i.copyWith(vE: v)),
        ),
        SiField(
          fieldKey: 'inductor.aE',
          label: 'A_e (effektiver Kernquerschnitt)',
          unit: 'm²',
          value: ind.aE,
          onChanged: (v) => edit((i) => i.copyWith(aE: v)),
        ),
        SiField(
          fieldKey: 'inductor.turns',
          label: 'N (Windungen)',
          unit: '',
          prefix: false,
          value: ind.turns.toDouble(),
          validator: _turns,
          onChanged: (v) => edit((i) => i.copyWith(turns: v.round())),
        ),
        const SizedBox(height: 12),
        SegmentedButton<CoreMaterialKind>(
          key: const Key('inductor.core.kind'),
          segments: const [
            ButtonSegment(
              value: CoreMaterialKind.library_,
              label: Text('Kernmaterial aus Bibliothek'),
            ),
            ButtonSegment(
              value: CoreMaterialKind.steinmetz,
              label: Text('Eigene Steinmetz-Parameter'),
            ),
          ],
          selected: {core.kind},
          onSelectionChanged: (sel) {
            ctl.clearFieldErrors('inductor.core.');
            final m = materials.isEmpty ? null : materials.first;
            edit(
              (i) => i.copyWith(
                core: sel.single == CoreMaterialKind.library_
                    ? libraryCore(m?.id ?? 'example-ferrite')
                    // Start from the library values so that the fields are filled.
                    : steinmetzCore(m?.k ?? 1, m?.alpha ?? 1.5, m?.beta ?? 2.5),
              ),
            );
          },
        ),
        // Keyed by the core kind: a change re-creates the fields below.
        Column(
          key: ValueKey(core.kind),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (library)
              DropdownButtonFormField<String>(
                key: const Key('inductor.core.material'),
                initialValue: core.material,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Kernmaterial'),
                items: [
                  if (!known && core.material != null)
                    DropdownMenuItem(
                      value: core.material,
                      child: Text('${core.material} · nicht in der Bibliothek'),
                    ),
                  for (final m in materials)
                    DropdownMenuItem(
                      value: m.id,
                      child: Text(
                        '${m.id} · ${m.materialType} · '
                        '${formatSi(m.fMin, 'Hz')} … ${formatSi(m.fMax, 'Hz')}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (v) {
                  if (v != null) edit((i) => i.copyWith(core: libraryCore(v)));
                },
              )
            else ...[
              SiField(
                fieldKey: 'inductor.core.k',
                label: 'k (Steinmetz, f in Hz, B̂ in T)',
                unit: 'W/m³',
                value: core.k,
                onChanged: (v) => edit(
                  (i) => i.copyWith(
                    core: steinmetzCore(
                      v,
                      i.core.alpha!,
                      i.core.beta!,
                      fitRange: i.core.fitRange,
                    ),
                  ),
                ),
              ),
              SiField(
                fieldKey: 'inductor.core.alpha',
                label: 'α (Frequenzexponent)',
                unit: '',
                prefix: false,
                value: core.alpha,
                onChanged: (v) => edit(
                  (i) => i.copyWith(
                    core: steinmetzCore(
                      i.core.k!,
                      v,
                      i.core.beta!,
                      fitRange: i.core.fitRange,
                    ),
                  ),
                ),
              ),
              SiField(
                fieldKey: 'inductor.core.beta',
                label: 'β (Flussdichteexponent)',
                unit: '',
                prefix: false,
                value: core.beta,
                onChanged: (v) => edit(
                  (i) => i.copyWith(
                    core: steinmetzCore(
                      i.core.k!,
                      i.core.alpha!,
                      v,
                      fitRange: i.core.fitRange,
                    ),
                  ),
                ),
              ),
              if (core.fitRange case final r?)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'Fitbereich: ${fitRangeSummary(r)}',
                    key: const Key('inductor.core.fitRange'),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        SiField(
          fieldKey: 'inductor.rDc20',
          label: 'R_dc,20 (Wicklung bei 20 °C)',
          unit: 'Ω',
          value: w.rDc20,
          onChanged: (v) => edit(
            (i) => i.copyWith(
              winding: WindingDto(
                rDc20: v,
                alphaT: i.winding.alphaT,
                acFactor: i.winding.acFactor,
              ),
            ),
          ),
        ),
        SiField(
          fieldKey: 'inductor.alphaT',
          label: 'α_T (Temperaturkoeffizient)',
          unit: '1/K',
          value: w.alphaT,
          helper: 'leer = Kupfer, 3.93 m/K',
          onChanged: (v) => edit(
            (i) => i.copyWith(
              winding: WindingDto(
                rDc20: i.winding.rDc20,
                alphaT: v,
                acFactor: i.winding.acFactor,
              ),
            ),
          ),
          onCleared: () => edit(
            (i) => i.copyWith(
              winding: WindingDto(
                rDc20: i.winding.rDc20,
                acFactor: i.winding.acFactor,
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Text(
                'F_R(f): ${acFactorSummary(w.acFactor)}',
                key: const Key('inductor.acFactor'),
              ),
            ),
            if (w.acFactor.kind != AcFactorKind.none)
              TextButton(
                key: const Key('inductor.acFactor.clear'),
                onPressed: () => edit((i) => i.withAcFactor(noAcFactor)),
                child: const Text('Entfernen'),
              ),
          ],
        ),
        Text(
          'F_R-Tabellen und Feldrechnungen kommen von der Seite „Feld 2D“ '
          '(„In Projekt übernehmen“).',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        SiField(
          fieldKey: 'inductor.rTh',
          label: 'R_th (Wicklung → Bezugsknoten)',
          unit: 'K/W',
          value: ind.thermal.rTh,
          onChanged: (v) => edit(
            (i) => i.copyWith(
              thermal: InductorThermalDto(
                rTh: v,
                reference: i.thermal.reference,
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        SegmentedButton<ThermalReferenceDto>(
          key: const Key('inductor.reference'),
          segments: const [
            ButtonSegment(
              value: ThermalReferenceDto.ambient,
              label: Text('Bezug: Umgebung'),
            ),
            ButtonSegment(
              value: ThermalReferenceDto.heatsink,
              label: Text('Bezug: Kühlkörper'),
            ),
          ],
          selected: {ind.thermal.reference},
          onSelectionChanged: (sel) => edit(
            (i) => i.copyWith(
              thermal: InductorThermalDto(
                rTh: i.thermal.rTh,
                reference: sel.single,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

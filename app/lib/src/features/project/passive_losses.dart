// Inductors, common-mode chokes and capacitors of an own circuit: the data for their losses, which
// are stored with the circuit (`SchematicSimDto.passivesJson`), and the table of the calculated
// losses. Shared by the project page and the EMC view. Every loss and temperature comes from Rust.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../encyclopedia/encyclopedia.dart';
import '../encyclopedia/book_button.dart';
import '../../../l10n/l10n.dart';
import '../../messages.dart';
import '../../rust/api.dart';
import '../../rust/passive_loss.dart';
import '../../rust/schematic.dart';
import '../../units.dart';
import '../../widgets/horizontal_scroll.dart';
import '../schematic/schematic_fields.dart';
import '../schematic/schematic_texts.dart';
import 'inductor_form.dart' show acFactorSummary;
import 'project_controller.dart';
import 'project_edit.dart';

/// Kind of the loss data of a symbol; `null`: it has none.
PassiveKind? passiveKind(SchematicSymbolKind kind) => switch (kind) {
  SchematicSymbolKind.inductor => PassiveKind.inductor,
  SchematicSymbolKind.cmChoke => PassiveKind.choke,
  SchematicSymbolKind.capacitor => PassiveKind.capacitor,
  _ => null,
};

/// Loss data of the passive parts of [schematic]: a check box per symbol and its values.
class CircuitPassivesForm extends ConsumerWidget {
  const CircuitPassivesForm({
    super.key,
    required this.schematic,
    required this.passivesJson,
    required this.onChanged,
  });

  final SchematicDto schematic;
  final String? passivesJson;

  /// Gets the new JSON, `null` when no part has data.
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    final List<PassivePartDto> parts;
    try {
      parts = passiveParts(json: passivesJson);
    } catch (e) {
      return Text(
        localizedError(e),
        style: TextStyle(color: theme.colorScheme.error),
      );
    }
    void set(PassivePartDto p) =>
        onChanged(passivePartSet(json: passivesJson, part_: p));
    void remove(String symbol) =>
        onChanged(passivePartRemove(json: passivesJson, symbol: symbol));
    final symbols = [
      for (final s in schematic.symbols)
        if (passiveKind(s.kind) case final k? when s.name.isNotEmpty) (s, k),
    ];
    // Data of a symbol that was deleted, renamed or replaced: the calculation refuses it.
    final orphans = [
      for (final p in parts)
        if (!symbols.any((s) => s.$1.name == p.symbol && s.$2 == p.kind)) p,
    ];
    return Column(
      key: const Key('passives'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (symbols.isEmpty)
          Text(l.passiveNone, style: small)
        else
          Text(l.passiveHint, style: small),
        for (final p in orphans)
          Row(
            children: [
              Flexible(
                child: Text(
                  l.passiveOrphan(p.symbol),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
              TextButton(
                key: Key('passives.${p.symbol}.remove'),
                onPressed: () => remove(p.symbol),
                child: Text(l.passiveOrphanRemove),
              ),
            ],
          ),
        for (final (s, kind) in symbols) ...[
          CheckboxListTile(
            key: Key('passives.${s.name}'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text('${s.name} (${kindName(s.kind)})'),
            value: parts.any((p) => p.symbol == s.name && p.kind == kind),
            onChanged: (on) => on ?? false
                ? set(passivePartNew(symbol: s.name, kind: kind))
                : remove(s.name),
          ),
          for (final p in parts)
            if (p.symbol == s.name && p.kind == kind)
              Padding(
                padding: const EdgeInsets.only(left: 32, bottom: 8),
                child: _PartFields(part: p, onChanged: set),
              ),
        ],
      ],
    );
  }
}

class _PartFields extends ConsumerWidget {
  const _PartFields({required this.part, required this.onChanged});

  final PassivePartDto part;
  final ValueChanged<PassivePartDto> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final p = part;
    void set({InductorDto? inductor, double? rTh, double? esr}) => onChanged(
      PassivePartDto(
        symbol: p.symbol,
        kind: p.kind,
        inductor: inductor ?? p.inductor,
        rTh: rTh ?? p.rTh,
        esr: esr ?? p.esr,
      ),
    );
    Widget field(
      String key,
      String label,
      String unit,
      double? value,
      void Function(double v) commit,
    ) => SizedBox(
      width: 170,
      child: SiField(
        key: Key('passives.${p.symbol}.$key'),
        label: label,
        unit: unit,
        value: value,
        onCommit: (v) => commit(v!),
      ),
    );
    final ind = p.inductor;
    if (ind == null) {
      return Wrap(
        spacing: 12,
        runSpacing: 8,
        children: [
          if (p.esr != null)
            field('esr', l.passiveEsr, 'Ω', p.esr, (v) => set(esr: v)),
          field('rTh', l.passiveRTh, 'K/W', p.rTh, (v) => set(rTh: v)),
        ],
      );
    }
    final w = ind.winding;
    final materials = ref.watch(magneticMaterialsProvider);
    final own = ind.core.kind == CoreMaterialKind.steinmetz;
    final material = own ? '' : ind.core.material ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 352,
          child: DropdownButtonFormField<String>(
            key: ValueKey(('passives.material', p.symbol, material)),
            isExpanded: true,
            initialValue: material,
            decoration: InputDecoration(
              labelText: l.projectInductorCoreMaterialLabel,
            ),
            items: [
              if (own || !materials.any((m) => m.id == material))
                DropdownMenuItem(
                  value: material,
                  child: Text(
                    own
                        ? l.passiveOwnSteinmetz
                        : l.projectInductorCoreNotInLibrary(material),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              for (final m in materials)
                DropdownMenuItem(
                  value: m.id,
                  child: Text(m.id, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (id) {
              if (id != null && id.isNotEmpty) {
                set(inductor: ind.copyWith(core: libraryCore(id)));
              }
            },
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            field(
              'turns',
              l.projectInductorTurnsLabel,
              '',
              ind.turns.toDouble(),
              (v) => set(
                inductor: ind.copyWith(turns: v.round().clamp(1, 1000000)),
              ),
            ),
            field(
              'aE',
              l.projectInductorAeLabel,
              'm²',
              ind.aE,
              (v) => set(inductor: ind.copyWith(aE: v)),
            ),
            field(
              'vE',
              l.projectInductorVeLabel,
              'm³',
              ind.vE,
              (v) => set(inductor: ind.copyWith(vE: v)),
            ),
            field(
              'rDc20',
              l.projectInductorRdcLabel,
              'Ω',
              w.rDc20,
              (v) => set(
                inductor: ind.copyWith(
                  winding: WindingDto(
                    rDc20: v,
                    alphaT: w.alphaT,
                    acFactor: w.acFactor,
                  ),
                ),
              ),
            ),
            field(
              'rTh',
              l.passiveRTh,
              'K/W',
              ind.thermal.rTh,
              (v) => set(
                inductor: ind.copyWith(
                  thermal: InductorThermalDto(
                    rTh: v,
                    reference: ind.thermal.reference,
                    cTh: ind.thermal.cTh,
                  ),
                ),
              ),
            ),
          ],
        ),
        if (w.acFactor.kind != AcFactorKind.none)
          Text(
            l.projectInductorAcFactorLine(acFactorSummary(w.acFactor)),
            style: Theme.of(context).textTheme.bodySmall,
          ),
      ],
    );
  }
}

/// Losses, current and temperature of the passive parts of a calculation.
class PassiveLossTable extends StatelessWidget {
  const PassiveLossTable({super.key, required this.losses});

  final List<PassiveLossDto> losses;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    String power(double w) => w == 0 ? '–' : formatSi(w, 'W', digits: 3);
    return Column(
      key: const Key('passives.losses'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        WithBook(
          Article.passiveLosses,
          child: Text(l.passiveLossTitle, style: theme.textTheme.titleSmall),
        ),
        HorizontalScroll(
          child: DataTable(
            headingRowHeight: 36,
            dataRowMinHeight: 32,
            dataRowMaxHeight: 32,
            columnSpacing: 24,
            horizontalMargin: 0,
            columns: [
              DataColumn(label: Text(l.projectDevicesColumnPart)),
              DataColumn(label: Text(l.passiveColWinding), numeric: true),
              DataColumn(label: Text(l.passiveColCore), numeric: true),
              const DataColumn(label: Text('ESR'), numeric: true),
              DataColumn(label: Text(l.projectDevicesColumnSum), numeric: true),
              DataColumn(label: Text(l.passiveColCurrent), numeric: true),
              const DataColumn(label: Text('B̂'), numeric: true),
              DataColumn(label: Text(l.passiveColTemperature), numeric: true),
            ],
            rows: [
              for (final p in losses)
                DataRow(
                  cells: [
                    DataCell(Text(p.symbol)),
                    DataCell(Text(power(p.windingW))),
                    DataCell(Text(power(p.coreW))),
                    DataCell(Text(power(p.esrW))),
                    DataCell(
                      Text(
                        formatSi(p.totalW, 'W', digits: 3),
                        key: Key('passives.losses.${p.symbol}'),
                      ),
                    ),
                    DataCell(Text(formatSi(p.iRms, 'A', digits: 3))),
                    DataCell(
                      Text(switch (p.bMax) {
                        null => '–',
                        final b => formatSi(b, 'T', digits: 3),
                      }),
                    ),
                    DataCell(
                      Text(switch (p.t) {
                        null => '–',
                        final t => formatCelsius(t),
                      }),
                    ),
                  ],
                ),
            ],
          ),
        ),
        for (final p in losses) ...[
          if (p.saturates || p.nearlySaturates)
            Text(
              passiveSaturation(p),
              key: Key('passives.losses.${p.symbol}.saturates'),
              style: p.saturates
                  ? TextStyle(color: theme.colorScheme.error)
                  : null,
            ),
          for (final w in p.warnings)
            Text(
              '${p.symbol}: ${localizedWarning(w)}',
              style: theme.textTheme.bodySmall,
            ),
        ],
      ],
    );
  }
}

/// Warning for a core above or close to its saturation.
String passiveSaturation(PassiveLossDto p) {
  final text = p.saturates
      ? currentL10n.passiveSaturates
      : currentL10n.passiveNearlySaturates;
  return text(
    p.symbol,
    formatSi(p.bMax ?? 0, 'T', digits: 3),
    formatSi(p.bSat ?? 0, 'T', digits: 3),
  );
}

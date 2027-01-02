// Filter part of the EMC view: the filter assistant with its design next to the calculation without
// a filter, and the frequency response of the filter in the schematic. Values, levels and curves
// come from Rust (`emission_filter_design`, `emission_filter_response`); no physics here.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../encyclopedia/encyclopedia.dart';
import '../encyclopedia/book_button.dart';
import '../../../l10n/l10n.dart';
import '../../messages.dart';
import '../../rust/emc.dart';
import '../../rust/schematic.dart';
import '../../units.dart';
import '../../widgets/line_plot.dart';
import '../schematic/schematic_api.dart';
import '../schematic/schematic_controller.dart';
import '../schematic/schematic_fields.dart';
import '../schematic/schematic_run.dart';
import 'emc_controller.dart';
import 'emission_chart.dart';

/// `−3.2 dB`, `12.1 dB`.
String formatDb(double v) => '${formatFixedDecimals(v, 1)} dB';

/// The materials of the filter assistant.
final chokeMaterialsProvider = Provider<List<ChokeMaterialDto>>(
  (ref) => chokeMaterials(),
);

/// Input, button and result of the filter assistant.
class EmcFilterAssistant extends ConsumerWidget {
  const EmcFilterAssistant({super.key, required this.inputs});

  /// What a calculation now would use ([emcInputs]).
  final Object inputs;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final theme = Theme.of(context).textTheme;
    final s = ref.watch(emcProvider);
    final ctl = ref.read(emcProvider.notifier);
    final d = s.design ?? emissionFilterDesignNew();
    final limits = ref.watch(emcLimitsProvider);
    Widget field(
      String key,
      String label,
      String unit,
      double value,
      FilterDesignDto Function(double v) change,
    ) => SizedBox(
      width: 190,
      child: SiField(
        key: Key('emc.design.$key'),
        label: label,
        unit: unit,
        value: value,
        onCommit: (v) => ctl.setDesign(change(v!)),
      ),
    );
    Widget fields(List<Widget> children) =>
        Wrap(spacing: 12, runSpacing: 12, children: children);
    return Column(
      key: const Key('emc.design'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        WithBook(
          Article.emcFilter,
          child: Text(l.emcFilterAssistantTitle, style: theme.titleSmall),
        ),
        const SizedBox(height: 4),
        Text(l.emcFilterAssistantHint, style: theme.bodySmall),
        const SizedBox(height: 8),
        SegmentedButton<bool>(
          key: const Key('emc.design.yLimit'),
          showSelectedIcon: false,
          segments: [
            ButtonSegment(value: true, label: Text(l.emcFilterByLeakage)),
            ButtonSegment(value: false, label: Text(l.emcFilterByCapacitance)),
          ],
          selected: {d.byLeakage},
          onSelectionChanged: (v) => ctl.setDesign(d.with_(byLeakage: v.first)),
        ),
        const SizedBox(height: 4),
        Text(l.emcFilterLeakageHint, style: theme.bodySmall),
        const SizedBox(height: 8),
        fields([
          if (d.byLeakage) ...[
            field(
              'leakageI',
              l.emcFilterLeakageCurrent,
              'A',
              d.leakageI,
              (v) => d.with_(leakageI: v),
            ),
            field(
              'leakageV',
              l.emcFilterMainsVoltage,
              'V',
              d.leakageV,
              (v) => d.with_(leakageV: v),
            ),
            field(
              'leakageF',
              l.emcFilterMainsFrequency,
              'Hz',
              d.leakageF,
              (v) => d.with_(leakageF: v),
            ),
          ] else
            field(
              'cYMax',
              l.emcFilterCYMax,
              'F',
              d.cYMax,
              (v) => d.with_(cYMax: v),
            ),
          field(
            'reserve',
            l.emcFilterReserve,
            'dB',
            d.reserve,
            (v) => d.with_(reserve: v),
          ),
          field('cX', l.emcFilterCX, 'F', d.cX, (v) => d.with_(cX: v)),
        ]),
        const SizedBox(height: 12),
        SegmentedButton<int>(
          key: const Key('emc.design.stages'),
          showSelectedIcon: false,
          segments: [
            ButtonSegment(value: 0, label: Text(l.emcFilterStagesAuto)),
            ButtonSegment(value: 1, label: Text(l.emcFilterStages(1))),
            ButtonSegment(value: 2, label: Text(l.emcFilterStages(2))),
          ],
          selected: {d.stages ?? 0},
          onSelectionChanged: (v) => ctl.setDesign(
            d.with_(stages: () => v.first == 0 ? null : v.first),
          ),
        ),
        ExpansionTile(
          key: const Key('emc.design.assumptions'),
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(bottom: 8),
          shape: const Border(),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          title: Text(l.emcFilterAssumptions),
          subtitle: Text(l.emcFilterAssumptionsHint, style: theme.bodySmall),
          children: [
            SizedBox(
              width: 320,
              child: DropdownButtonFormField<String>(
                key: const Key('emc.design.material'),
                isExpanded: true,
                initialValue: d.material,
                decoration: InputDecoration(labelText: l.emcFilterMaterial),
                items: [
                  for (final m in ref.watch(chokeMaterialsProvider))
                    DropdownMenuItem(
                      value: m.id,
                      child: Text(m.id, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (v) => ctl.setDesign(d.with_(material: v)),
              ),
            ),
            const SizedBox(height: 12),
            fields([
              field(
                'leakageRatio',
                l.emcFilterLeakageRatio,
                '',
                d.leakageRatio,
                (v) => d.with_(leakageRatio: v),
              ),
              field(
                'rChoke',
                l.emcFilterRChoke,
                'Ω',
                d.rChoke,
                (v) => d.with_(rChoke: v),
              ),
              field(
                'cPar',
                l.schematicParamCPar,
                'F',
                d.cPar,
                (v) => d.with_(cPar: v),
              ),
              field(
                'qSelf',
                l.emcFilterQSelf,
                '',
                d.qSelf,
                (v) => d.with_(qSelf: v),
              ),
              field('esrX', 'ESR C_X', 'Ω', d.esrX, (v) => d.with_(esrX: v)),
              field('eslX', 'ESL C_X', 'H', d.eslX, (v) => d.with_(eslX: v)),
              field('esrY', 'ESR C_Y', 'Ω', d.esrY, (v) => d.with_(esrY: v)),
              field('eslY', 'ESL C_Y', 'H', d.eslY, (v) => d.with_(eslY: v)),
            ]),
            CheckboxListTile(
              key: const Key('emc.design.damping'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(l.emcFilterDamping),
              value: d.damping,
              onChanged: (v) => ctl.setDesign(d.with_(damping: v ?? false)),
            ),
          ],
        ),
        const SizedBox(height: 4),
        FilledButton.tonalIcon(
          key: const Key('emc.design.start'),
          onPressed: s.running || limits.isEmpty
              ? null
              : () {
                  // As the button "Calculate": the field being typed in first.
                  FocusManager.instance.primaryFocus?.unfocus();
                  Future.microtask(ctl.designFilter);
                },
          icon: const Icon(Icons.auto_fix_high),
          label: Text(l.emcFilterDesign),
        ),
        if (limits.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(l.emcFilterNeedsLimit, style: theme.bodySmall),
          ),
        if (s.proposal case final p?)
          _Proposal(proposal: p.value, outdated: p.inputs != inputs),
      ],
    );
  }
}

/// A design of the assistant: both calculations, the values and the choice to draw it.
class _Proposal extends ConsumerWidget {
  const _Proposal({required this.proposal, required this.outdated});

  final FilterProposalDto proposal;

  /// The circuit has changed since: drawing the filter would undo that.
  final bool outdated;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final ctl = ref.read(emcProvider.notifier);
    final p = proposal;
    final readOnly = ref.watch(emcReadOnlyProvider);
    final margin = p.after.smallestMargin;
    final before = p.before.smallestMargin;
    final warning = TextStyle(color: theme.colorScheme.error);
    final values = <(String, String)>[
      (l.emcFilterValueStages, '${p.stages}'),
      if (p.lCm > 0) (l.emcFilterValueLCm, formatSi(p.lCm, 'H', digits: 3)),
      if (p.lLine > 0)
        (l.emcFilterValueLLine, formatSi(p.lLine, 'H', digits: 3)),
      if (p.cX > 0) (l.emcFilterValueCX, formatSi(p.cX, 'F', digits: 3)),
      if (p.cY > 0)
        (
          l.emcFilterValueCY,
          p.cYDrawn > 0
              ? l.emcFilterValueCYOfDrawn(
                  formatSi(p.cY, 'F', digits: 3),
                  formatSi(p.cYMax, 'F', digits: 3),
                  formatSi(p.cYDrawn, 'F', digits: 3),
                )
              : l.emcFilterValueCYOf(
                  formatSi(p.cY, 'F', digits: 3),
                  formatSi(p.cYMax, 'F', digits: 3),
                ),
        ),
      if (p.cConverter case final c?)
        (l.emcFilterValueCConverter, formatSi(c, 'F', digits: 3)),
      if ((p.dampingR, p.dampingC) case (final r?, final c?))
        (
          l.emcFilterValueDamping,
          '${formatSi(r, 'Ω', digits: 3)}, ${formatSi(c, 'F', digits: 3)}',
        ),
    ];
    return Card(
      key: const Key('emc.proposal'),
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              margin == null || before == null
                  ? l.emcFilterNoLine
                  : l.emcFilterMargins(formatDb(before), formatDb(margin)),
              key: const Key('emc.proposal.margins'),
              style: theme.textTheme.titleSmall,
            ),
            if (!p.keepsReserve)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  l.emcFilterReserveMissed,
                  key: const Key('emc.proposal.missed'),
                  style: warning,
                ),
              ),
            const SizedBox(height: 8),
            for (final (name, value) in values)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text('$name: $value'),
              ),
            if (p.cYElsewhere.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  l.emcFilterCYElsewhere(p.cYElsewhere.join(', ')),
                  key: const Key('emc.proposal.cYElsewhere'),
                ),
              ),
            _Stability(response: p.response, supply: true),
            const SizedBox(height: 8),
            SizedBox(
              height: 360,
              child: EmissionChart(
                key: const Key('emc.proposal.chart'),
                result: p.after,
                before: p.before,
                traces: const {
                  EmissionTrace.common,
                  EmissionTrace.differential,
                },
                limits: p.after.limits,
              ),
            ),
            const SizedBox(height: 8),
            Text(l.emcFilterProposalHint, style: theme.textTheme.bodySmall),
            const SizedBox(height: 8),
            if (outdated)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  l.emcFilterOutdated,
                  key: const Key('emc.proposal.outdated'),
                  style: TextStyle(color: theme.colorScheme.tertiary),
                ),
              ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  key: const Key('emc.proposal.adopt'),
                  onPressed: outdated || readOnly ? null : ctl.adoptFilter,
                  icon: const Icon(Icons.schema_outlined),
                  label: Text(l.emcFilterAdopt),
                ),
                TextButton(
                  key: const Key('emc.proposal.drop'),
                  onPressed: ctl.dropProposal,
                  child: Text(l.emcFilterDrop),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Distance of the output impedance of a filter to the input resistance of the converter.
class _Stability extends StatelessWidget {
  const _Stability({required this.response, required this.supply});

  final FilterResponseDto response;

  /// The circuit was calculated; without a margin it has no DC supply that delivers power.
  final bool supply;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final m = response.stabilityMargin;
    final low = m != null && m < response.stabilityReserve;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text(
        m == null
            ? supply
                  ? l.emcFilterStabilityNoSupply
                  : l.emcFilterStabilityUnknown
            : low
            ? l.emcFilterStabilityLow(formatDb(m))
            : l.emcFilterStability(formatDb(m)),
        key: const Key('emc.stability'),
        style: low
            ? TextStyle(color: Theme.of(context).colorScheme.error)
            : null,
      ),
    );
  }
}

/// Insertion loss and output impedance of the filter that is in the schematic.
class EmcFilterResponse extends ConsumerWidget {
  const EmcFilterResponse({super.key, required this.inputs});

  /// What a calculation now would use ([emcInputs]).
  final Object inputs;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final theme = Theme.of(context).textTheme;
    final palette = plotColorsOf(Theme.of(context));
    final s = ref.watch(emcProvider);
    final ctl = ref.read(emcProvider.notifier);
    final marked = ref.watch(emcSettingsProvider.select((x) => x.filter));
    final nets = emissionNets(
      schematic: ref.watch(schematicProvider.select((s) => s.doc)),
    );
    // The filter may have been deleted since, or its nets renamed.
    final gone =
        marked != null &&
        !(nets.contains(marked.line1) && nets.contains(marked.line2));
    final f = gone ? null : marked;
    final r = s.response?.value;
    Widget net(
      String key,
      String label,
      String? value,
      void Function(String) set,
    ) => SizedBox(
      width: 190,
      child: DropdownButtonFormField<String>(
        key: ValueKey(('emc.filter.$key', value)),
        isExpanded: true,
        initialValue: nets.contains(value) ? value : null,
        decoration: InputDecoration(labelText: label),
        items: [
          for (final n in nets)
            DropdownMenuItem(
              value: n,
              child: Text(n, key: Key('emc.filter.$key.$n')),
            ),
        ],
        onChanged: (v) => set(v!),
      ),
    );
    return Column(
      key: const Key('emc.filter'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l.emcResponseTitle, style: theme.titleSmall),
        const SizedBox(height: 4),
        Text(l.emcResponseHint, style: theme.bodySmall),
        const SizedBox(height: 8),
        _Nets(filter: f, build: net, onChanged: ctl.setFilter),
        if (gone)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              l.emcResponseNetsGone(marked.line1, marked.line2),
              key: const Key('emc.filter.gone'),
              style: theme.bodySmall,
            ),
          ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.tonalIcon(
              key: const Key('emc.filter.start'),
              onPressed: s.running || f == null ? null : ctl.filterResponse,
              icon: const Icon(Icons.show_chart),
              label: Text(l.emcResponseStart),
            ),
            if (r != null)
              TextButton.icon(
                key: const Key('emc.filter.csv'),
                onPressed: () => _exportCsv(context, ref, r),
                icon: const Icon(Icons.output),
                label: Text(l.emcResponseCsv),
              ),
          ],
        ),
        if (r != null) ...[
          const SizedBox(height: 8),
          if (s.response!.inputs != s.responseInputs(inputs))
            Text(
              l.switchingOutdated,
              key: const Key('emc.filter.outdated'),
              style: TextStyle(color: Theme.of(context).colorScheme.tertiary),
            ),
          Text(l.emcResponseParts(r.parts.join(', '))),
          _Stability(response: r, supply: s.current(inputs) != null),
          for (final n in r.notes)
            Text(
              '• ${emissionNoteText(l, n)}',
              key: Key(['emc.filter.note', n.kind, ...n.parts].join('.')),
            ),
          const SizedBox(height: 8),
          Text(l.emcResponseLoss, style: theme.labelLarge),
          SizedBox(
            height: 300,
            child: logFrequencyPlot(
              key: const Key('emc.filter.loss'),
              f: r.f,
              curves: [
                (
                  l.emcTraceCommon,
                  traceColor(palette, EmissionTrace.common),
                  r.common,
                ),
                (
                  l.emcTraceDifferential,
                  traceColor(palette, EmissionTrace.differential),
                  r.differential,
                ),
              ],
              yFormat: formatDb,
            ),
          ),
          const SizedBox(height: 8),
          Text(l.emcResponseImpedance, style: theme.labelLarge),
          SizedBox(
            height: 260,
            child: logFrequencyPlot(
              key: const Key('emc.filter.impedance'),
              f: r.zF,
              curves: [(l.emcResponseImpedance, palette[0], r.z)],
              yFormat: (y) => formatSi(y, 'Ω', digits: 3),
              yLog: true,
            ),
          ),
          Text(l.emcResponseNote, style: theme.bodySmall),
        ],
      ],
    );
  }
}

/// The two nets on the converter side; both have to be chosen before the filter is marked.
class _Nets extends StatefulWidget {
  const _Nets({
    required this.filter,
    required this.build,
    required this.onChanged,
  });

  final EmcFilterDto? filter;
  final Widget Function(
    String key,
    String label,
    String? value,
    void Function(String) set,
  )
  build;
  final void Function(String line1, String line2) onChanged;

  @override
  State<_Nets> createState() => _NetsState();
}

class _NetsState extends State<_Nets> {
  String? _line1, _line2;

  void _set({String? line1, String? line2}) {
    final a = line1 ?? _line1 ?? widget.filter?.line1;
    final b = line2 ?? _line2 ?? widget.filter?.line2;
    setState(() {
      _line1 = a;
      _line2 = b;
    });
    if (a != null && b != null && a != b) widget.onChanged(a, b);
  }

  @override
  void didUpdateWidget(_Nets old) {
    super.didUpdateWidget(old);
    if (old.filter != widget.filter) _line1 = _line2 = null;
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final a = _line1 ?? widget.filter?.line1;
    final b = _line2 ?? widget.filter?.line2;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            widget.build(
              'line1',
              l.emcResponseNet(1),
              a,
              (v) => _set(line1: v),
            ),
            widget.build(
              'line2',
              l.emcResponseNet(2),
              b,
              (v) => _set(line2: v),
            ),
          ],
        ),
        if (a != null && a == b)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              l.emcResponseSameNet,
              key: const Key('emc.filter.sameNet'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
      ],
    );
  }
}

Future<void> _exportCsv(
  BuildContext context,
  WidgetRef ref,
  FilterResponseDto r,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final l = context.l10n;
  final fs = ref.read(schematicFileSystemProvider);
  final title = ref.read(schematicProvider).doc.title.trim();
  String message;
  try {
    final path = await fs.pickSave(
      SchematicFileKind.csv,
      suggestedName:
          '${title.isEmpty ? l.schematicDefaultFileName : title}-filter.csv',
    );
    if (path == null) return;
    await fs.write(path, emissionFilterCsv(response: r));
    message = l.emcResponseCsvSaved(path);
  } catch (e) {
    message = localizedError(e);
  }
  messenger.showSnackBar(SnackBar(content: Text(message)));
}

/// What a calculation with the present circuit and settings would use.
Object watchEmcInputs(WidgetRef ref) => emcInputs(
  ref.watch(schematicProvider.select((s) => s.doc)),
  ref.watch(schematicRunProvider.select((r) => r.settings)),
  ref.watch(emcAmbientProvider),
);

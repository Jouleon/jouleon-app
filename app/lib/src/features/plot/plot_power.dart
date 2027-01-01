// The view "Power" of the plot screen: active, reactive and apparent power, power factor and harmonic
// currents of one to three phases, compared with the limits for mains currents on request. The numbers
// come from Rust (`PowerSignals`); no physics here, and no verdict on a limit.
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../rust/spectrum.dart';
import '../../units.dart';
import '../emc/emission_chart.dart' show limitName;
import '../encyclopedia/book_button.dart';
import '../encyclopedia/encyclopedia.dart';
import 'plot_controller.dart';
import 'plot_format.dart';

/// A signal to choose from: selection key, label and unit of Rust.
typedef PowerSignal = ({String key, String label, String unit});

/// Name of a built-in limit in the language of [l].
String harmonicLimitName(AppLocalizations l, HarmonicLimitDto x) =>
    switch (x.id) {
      'iec61000-3-12-single-phase' => l.plotLimitNameUnbalanced,
      'iec61000-3-12-three-phase' => l.plotLimitNameBalanced,
      _ => limitName(x.id, x.name),
    };

/// Which equipment a built-in limit is for.
String harmonicLimitUse(AppLocalizations l, HarmonicLimitDto x) =>
    switch (x.id) {
      'iec61000-3-2-class-a' => l.plotLimitUseClassA,
      'iec61000-3-2-class-b' => l.plotLimitUseClassB,
      'iec61000-3-2-class-c' => l.plotLimitUseClassC,
      'iec61000-3-2-class-d' => l.plotLimitUseClassD,
      'iec61000-3-12-single-phase' => l.plotLimitUseSinglePhase,
      'iec61000-3-12-three-phase' => l.plotLimitUseThreePhase,
      _ => x.note,
    };

/// Text of a note in the language of [l].
String mainsNoteText(AppLocalizations l, MainsNoteDto n) {
  String a(int k) => formatSi(n.values[k], 'A', digits: 3);
  return switch ((n.kind, n.values.length)) {
    ('other_current_range', 3) => l.plotMainsNoteRange(a(0), a(1), a(2)),
    ('lowest_ratio', 1) => l.plotMainsNoteRatio(
      formatSiInput(n.values[0], prefix: false),
    ),
    ('not_settled', 1) => l.plotMainsNoteSettled(plotPercent(n.values[0])),
    ('distorted_supply', 1) => l.plotMainsNoteSupply(plotPercent(n.values[0])),
    _ => n.text,
  };
}

/// CSV text of [r]: comment lines with the power figures, then the harmonic currents of every phase.
String powerCsv(PowerResultDto r, {String? limit}) {
  String n(double? v) => v == null ? '' : formatCsvNumber(v);
  final out = StringBuffer('# Jouleon power export\n')
    ..writeln('# fundamental ${n(r.f1)} Hz, ${r.periods} periods')
    ..writeln(
      '# total: P ${n(r.p)} W, S ${n(r.s)} VA, Q1 ${n(r.q1)} var, '
      'power factor ${n(r.powerFactor)}',
    );
  if (limit != null) {
    out
      ..writeln('# limit: $limit')
      ..writeln(
        '# calculated, not measured: no test according to the standard',
      );
  }
  for (final x in r.notes) {
    out.writeln('# note: ${x.text}');
  }
  for (final (k, p) in r.phases.indexed) {
    out.writeln(
      '# phase ${k + 1}: V ${n(p.vRms)} V, I ${n(p.iRms)} A, P ${n(p.p)} W, S ${n(p.s)} VA, '
      'Q1 ${n(p.q1)} var, cos phi1 ${n(p.cosPhi1)}, power factor ${n(p.powerFactor)}, '
      'THD_F(V) ${n(p.thdV)}, THD_F(I) ${n(p.thdI)}',
    );
  }
  out.writeln('phase,order,current (A),limit (A),margin (A)');
  for (final (k, p) in r.phases.indexed) {
    final sums = [('THC', p.thc), ('PWHC', p.pwhc)];
    for (final (name, x) in [
      for (final x in p.orders) ('${x.order}', x),
      for (final (name, x) in sums)
        if (x != null) (name, x),
    ]) {
      out.writeln(
        '${k + 1},$name,${n(x.current)},${n(x.limit)},${n(x.margin)}',
      );
    }
  }
  return out.toString();
}

class PowerView extends StatelessWidget {
  const PowerView({
    super.key,
    required this.settings,
    required this.signals,
    required this.limits,
    required this.onChanged,
    required this.exportKey,
    this.result,
    this.error,
  });

  final PowerSettings settings;
  final List<PowerSignal> signals;
  final List<HarmonicLimitDto> limits;
  final ValueChanged<PowerSettings> onChanged;
  final GlobalKey exportKey;

  /// `null` until voltage and current of every phase are chosen, or with an [error].
  final PowerResultDto? result;
  final String? error;

  Widget _signal(
    String key,
    String label,
    String unit,
    String? value,
    ValueChanged<String?> onChanged,
  ) {
    final of = [
      for (final s in signals)
        if (s.unit == unit) s,
    ];
    return SizedBox(
      key: Key(key),
      width: 200,
      child: DropdownButtonFormField<String>(
        // Another source has other signals.
        key: ValueKey((key, of.map((s) => s.key).join('\n'), value)),
        isExpanded: true,
        initialValue: of.any((s) => s.key == value) ? value : null,
        decoration: InputDecoration(labelText: label, isDense: true),
        items: [
          for (final s in of)
            DropdownMenuItem(
              value: s.key,
              child: Text(
                s.label,
                key: Key('$key.${s.key}'),
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: onChanged,
      ),
    );
  }

  Widget _inputs(AppLocalizations l) {
    final phases = settings.phases;
    void set(int k, PowerPhase p) => onChanged(
      settings.copyWith(
        phases: [for (final (i, x) in phases.indexed) i == k ? p : x],
      ),
    );
    final limit = limits.where((x) => x.id == settings.limit).firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (k, p) in phases.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _signal(
                  'plot.power.v$k',
                  l.plotPowerVoltage(k + 1),
                  'V',
                  p.v,
                  (v) => set(k, (v: v, i: p.i, reverse: p.reverse)),
                ),
                _signal(
                  'plot.power.i$k',
                  l.plotPowerCurrent(k + 1),
                  'A',
                  p.i,
                  (i) => set(k, (v: p.v, i: i, reverse: p.reverse)),
                ),
                FilterChip(
                  key: Key('plot.power.reverse$k'),
                  label: Text(l.plotPowerReverse),
                  tooltip: l.plotPowerReverseTooltip,
                  selected: p.reverse,
                  onSelected: (on) => set(k, (v: p.v, i: p.i, reverse: on)),
                ),
                if (phases.length > 1)
                  IconButton(
                    key: Key('plot.power.remove$k'),
                    tooltip: l.plotDelete,
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () => onChanged(
                      settings.copyWith(
                        phases: [
                          for (final (i, x) in phases.indexed)
                            if (i != k) x,
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (phases.length < 3)
              TextButton.icon(
                key: const Key('plot.power.add'),
                icon: const Icon(Icons.add),
                label: Text(l.plotPowerAddPhase),
                onPressed: () => onChanged(
                  settings.copyWith(phases: [...phases, emptyPhase]),
                ),
              ),
            SizedBox(
              width: 340,
              child: DropdownButtonFormField<String?>(
                key: const Key('plot.power.limit'),
                isExpanded: true,
                initialValue: limit?.id,
                decoration: InputDecoration(
                  labelText: l.plotPowerLimit,
                  isDense: true,
                ),
                items: [
                  DropdownMenuItem(
                    value: null,
                    child: Text(l.plotPowerNoLimit),
                  ),
                  for (final x in limits)
                    DropdownMenuItem(
                      value: x.id,
                      child: Text(
                        harmonicLimitName(l, x),
                        key: Key('plot.power.limit.${x.id}'),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (id) =>
                    onChanged(settings.copyWith(limit: () => id)),
              ),
            ),
            if (limit?.needsRSce ?? false)
              SizedBox(
                width: 180,
                child: PlotNumberField(
                  key: const Key('plot.power.rSce'),
                  label: l.plotPowerRSce,
                  value: settings.rSce,
                  onChanged: (v) => onChanged(settings.copyWith(rSce: () => v)),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _figures(BuildContext context, PowerResultDto r) {
    final l = context.l10n;
    final all = r.phases;
    String factor(double? v) => v == null ? '–' : formatFixedDecimals(v, 3);
    List<Widget> line(
      String name,
      String Function(PowerPhaseDto) of, [
      String? total,
    ]) => [
      Text(name),
      for (final p in all) Text(of(p)),
      if (all.length > 1) Text(total ?? ''),
    ];
    return plotTable(
      context,
      key: const Key('plot.power.table'),
      heads: [
        '',
        for (var k = 1; k <= all.length; k++)
          all.length == 1 ? l.plotPowerValue : l.plotPowerPhase(k),
        if (all.length > 1) l.plotPowerTotal,
      ],
      rows: [
        line(l.plotPowerActive, (p) => formatSi(p.p, 'W'), formatSi(r.p, 'W')),
        line(
          l.plotPowerApparent,
          (p) => formatSi(p.s, 'VA'),
          formatSi(r.s, 'VA'),
        ),
        line(
          l.plotPowerReactive,
          (p) => formatSi(p.q1, 'var'),
          formatSi(r.q1, 'var'),
        ),
        line(
          l.plotPowerFactor,
          (p) => factor(p.powerFactor),
          factor(r.powerFactor),
        ),
        line('cos φ1', (p) => factor(p.cosPhi1)),
        line('V', (p) => formatSi(p.vRms, 'V')),
        line('I', (p) => formatSi(p.iRms, 'A')),
        line('THD_F(V)', (p) => plotPercent(p.thdV)),
        line('THD_F(I)', (p) => plotPercent(p.thdI)),
      ],
    );
  }

  Widget _harmonics(BuildContext context, int k, PowerPhaseDto p) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final compared = p.thc != null;
    final above = TextStyle(
      color: theme.colorScheme.error,
      fontWeight: FontWeight.bold,
    );
    List<Widget> line(String name, HarmonicRowDto x) => [
      Text(name),
      Text(formatSi(x.current, 'A')),
      if (compared) ...[
        Text(x.limit == null ? '–' : formatSi(x.limit!, 'A')),
        Text(
          x.margin == null ? '–' : formatSi(x.margin!, 'A'),
          style: (x.margin ?? 0) < 0 ? above : null,
        ),
        Text(plotPercent(x.used), style: (x.margin ?? 0) < 0 ? above : null),
      ],
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          result!.phases.length == 1
              ? l.plotPowerHarmonics
              : l.plotPowerHarmonicsOf(k + 1),
          style: theme.textTheme.titleSmall,
        ),
        plotTable(
          context,
          key: Key('plot.power.harmonics$k'),
          heads: [
            l.plotColOrder,
            l.plotColCurrent,
            if (compared) ...[l.plotColLimit, l.plotColMargin, l.plotColUsed],
          ],
          rows: [
            for (final x in p.orders) line('${x.order}', x),
            if (p.thc case final x?) line('THC', x),
            if (p.pwhc case final x?) line('PWHC', x),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    final r = result;
    final limit = limits.where((x) => x.id == settings.limit).firstOrNull;
    return ListView(
      key: const Key('plot.power'),
      children: [
        _inputs(l),
        const SizedBox(height: 12),
        if (error != null)
          Text(
            error!,
            key: const Key('plot.power.error'),
            style: TextStyle(color: theme.colorScheme.error),
          )
        else if (r == null)
          Text(l.plotPowerChoose, key: const Key('plot.power.choose'))
        else ...[
          RepaintBoundary(
            key: exportKey,
            child: ColoredBox(
              color: theme.colorScheme.surface,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l.plotPowerWindow(formatSi(r.f1, 'Hz'), r.periods),
                    style: small,
                  ),
                  const SizedBox(height: 4),
                  _figures(context, r),
                  const SizedBox(height: 12),
                  if (limit != null) Text(harmonicLimitName(l, limit)),
                  Wrap(
                    spacing: 32,
                    runSpacing: 12,
                    children: [
                      for (final (k, p) in r.phases.indexed)
                        _harmonics(context, k, p),
                    ],
                  ),
                  const SizedBox(height: 12),
                  // Part of the exported picture: the numbers need them.
                  for (final n in r.notes)
                    Text(
                      mainsNoteText(l, n),
                      key: Key('plot.power.note.${n.kind}'),
                      style: small,
                    ),
                  if (limit != null)
                    Text(
                      l.plotPowerCalculatedOnly,
                      key: const Key('plot.power.calculatedOnly'),
                      style: small,
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(l.plotPowerDefinitions, style: small),
          if (limit != null) ...[
            const SizedBox(height: 8),
            WithBook(
              Article.mainsHarmonics,
              child: Text(harmonicLimitUse(l, limit), style: small),
            ),
            Text(l.plotPowerLimitSource(limit.source), style: small),
          ],
        ],
      ],
    );
  }
}

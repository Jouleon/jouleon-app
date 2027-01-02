// Section "Radiated (estimate)" of the EMC view: cables and loops with their current, limits at 1 m,
// 3 m and 10 m, the allowed current and the field strength. Only a current from the schematic needs the
// artificial network and a calculation of the circuit. Every level comes from Rust; no physics here.
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../encyclopedia/encyclopedia.dart';
import '../encyclopedia/book_button.dart';
import '../../../l10n/l10n.dart';
import '../../rust/radiated.dart';
import '../../units.dart';
import '../../widgets/line_plot.dart';
import '../schematic/schematic_controller.dart';
import '../schematic/schematic_fields.dart';
import '../schematic/schematic_page.dart' show CommitTextField;
import '../results/results_view.dart' show RunProgressText;
import '../schematic/schematic_run.dart';
import 'emission_chart.dart';
import 'radiated_controller.dart';

/// `41.2 dBµV/m`.
String formatField(double level, {int decimals = 1}) =>
    '${formatFixedDecimals(level, decimals)} dBµV/m';

/// `12.4 dBµA`.
String formatCurrentLevel(double level, {int decimals = 1}) =>
    '${formatFixedDecimals(level, decimals)} dBµA';

/// `3 m`.
String setupName(RadiatedSetupDto s) => _metres(s.distance);

/// `0.5 m`, without an SI prefix.
String _metres(double x) => '${formatInput(x, '', prefix: false)} m';

/// Reads a number without an SI prefix or a unit: `1.5 m` in a field in m would be 1.5 mm. `null` if it is none.
double? _parsePlain(String text) =>
    RegExp(r'^[-+\d.,eE\s]+$').hasMatch(text) ? parseInput(text, '') : null;

String _limitLine(AppLocalizations l, String id, String name, bool average) =>
    average
    ? l.emcLimitAverage(limitName(id, name))
    : l.emcLimitQuasiPeak(limitName(id, name));

class EmcRadiated extends ConsumerWidget {
  const EmcRadiated({super.key, required this.askFrequencyUnit});

  /// Asks for the unit of the frequencies of a file.
  final Future<double?> Function(BuildContext context) askFrequencyUnit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final settings = ref.watch(radiatedSettingsProvider);
    final s = ref.watch(radiatedProvider);
    final ctl = ref.read(radiatedProvider.notifier);
    final fromCircuit = settings.sources.any((x) => x.circuit != null);
    // The circuit only counts with a current from it.
    final now = fromCircuit
        ? radiatedInputs(
            ref.watch(schematicProvider.select((s) => s.doc)),
            ref.watch(schematicRunProvider.select((r) => r.settings)),
          )
        : ref.watch(
            schematicRunProvider.select((r) => radiatedPart(r.emcJson)),
          );
    final full = settings.sources.length >= maxRadiatedSources;
    return Column(
      key: const Key('emc.radiated'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        WithBook(
          Article.radiatedEmission,
          child: Text(l.radTitle, style: theme.textTheme.titleMedium),
        ),
        const SizedBox(height: 4),
        Text(l.radIntro, style: theme.textTheme.bodySmall),
        const SizedBox(height: 12),
        for (final (k, source) in settings.sources.indexed)
          _Source(
            key: ValueKey(('emc.radiated.source', source.name)),
            index: k,
            source: source,
            askFrequencyUnit: askFrequencyUnit,
          ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              key: const Key('emc.radiated.addCable'),
              onPressed: full
                  ? null
                  : () => ctl.addSource(RadiatedKind.cable, l.radCable),
              icon: const Icon(Icons.add),
              label: Text(l.radAddCable),
            ),
            OutlinedButton.icon(
              key: const Key('emc.radiated.addLoop'),
              onPressed: full
                  ? null
                  : () => ctl.addSource(RadiatedKind.loop, l.radLoop),
              icon: const Icon(Icons.add),
              label: Text(l.radAddLoop),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _Limits(settings: settings, askFrequencyUnit: askFrequencyUnit),
        const SizedBox(height: 16),
        if (fromCircuit)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              l.radCircuitHint,
              key: const Key('emc.radiated.circuitHint'),
              style: theme.textTheme.bodySmall,
            ),
          ),
        if (s.running && s.circuit)
          OutlinedButton.icon(
            key: const Key('emc.radiated.cancel'),
            onPressed: ctl.cancel,
            icon: const Icon(Icons.stop),
            label: Text(l.radCancel),
          )
        else
          FilledButton.icon(
            key: const Key('emc.radiated.start'),
            onPressed: settings.sources.isEmpty || s.running
                ? null
                : () {
                    // The field being typed in hands over its value when it loses the focus, which
                    // the focus manager applies in a microtask.
                    FocusManager.instance.primaryFocus?.unfocus();
                    Future.microtask(ctl.start);
                  },
            icon: const Icon(Icons.play_arrow),
            label: Text(l.radStart),
          ),
        if (settings.sources.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(l.radNeedsSource, style: theme.textTheme.bodySmall),
          ),
        if (s.running) ...[
          const Padding(
            padding: EdgeInsets.only(top: 12, bottom: 4),
            child: LinearProgressIndicator(),
          ),
          if (s.circuit) RunProgressText(progress: () => ctl.progress),
        ],
        if (s.error case final e?)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              e,
              key: const Key('emc.radiated.error'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        if (s.result case final r?) ...[
          const SizedBox(height: 16),
          if (s.inputs != now)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                l.switchingOutdated,
                key: const Key('emc.radiated.outdated'),
                style: TextStyle(color: theme.colorScheme.tertiary),
              ),
            ),
          _Result(result: r, state: s),
        ],
      ],
    );
  }
}

/// Asks for one number with the unit [unit]; `null` if cancelled.
Future<double?> _askNumber(
  BuildContext context, {
  required String title,
  required String text,
  required String unit,
}) async {
  if (!context.mounted) return null;
  final controller = TextEditingController();
  final invalid = ValueNotifier(false);
  try {
    return await showDialog<double>(
      context: context,
      builder: (context) {
        final l = context.l10n;
        void done() {
          final v = _parsePlain(controller.text);
          if (v != null && v.isFinite) {
            Navigator.of(context).pop(v);
          } else {
            invalid.value = true;
          }
        }

        return AlertDialog(
          title: Text(title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(text),
              ValueListenableBuilder(
                valueListenable: invalid,
                builder: (context, bad, _) => TextField(
                  key: const Key('emc.radiated.number'),
                  controller: controller,
                  autofocus: true,
                  decoration: InputDecoration(
                    suffixText: unit,
                    errorText: bad ? l.schematicFieldNotANumberError : null,
                  ),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  ),
                  onSubmitted: (_) => done(),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(l.radCancel),
            ),
            FilledButton(
              key: const Key('emc.radiated.number.ok'),
              onPressed: done,
              child: Text(l.radApply),
            ),
          ],
        );
      },
    );
  } finally {
    // The route still shows the field while it closes.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => Future.delayed(const Duration(seconds: 1), () {
        controller.dispose();
        invalid.dispose();
      }),
    );
  }
}

/// Asks for one of [names]: its index, `null` if cancelled.
Future<int?> _choose(
  BuildContext context,
  String title,
  List<String> names,
) async => !context.mounted
    ? null
    : showDialog<int>(
        context: context,
        builder: (context) => SimpleDialog(
          title: Text(title),
          children: [
            for (final (k, name) in names.indexed)
              SimpleDialogOption(
                key: Key('emc.radiated.choice.$k'),
                onPressed: () => Navigator.of(context).pop(k),
                child: Text(name),
              ),
          ],
        ),
      );

/// One cable or loop.
class _Source extends ConsumerWidget {
  const _Source({
    super.key,
    required this.index,
    required this.source,
    required this.askFrequencyUnit,
  });

  final int index;
  final RadiatedSourceDto source;
  final Future<double?> Function(BuildContext context) askFrequencyUnit;

  /// Takes the current from the schematic: that of the supply cable, or for a loop of a part that the user
  /// chooses.
  Future<void> _takeFromCircuit(BuildContext context, WidgetRef ref) async {
    final ctl = ref.read(radiatedProvider.notifier);
    String? part;
    if (source.kind == RadiatedKind.loop) {
      final l = context.l10n;
      final parts = radiatedParts(schematic: ref.read(schematicProvider).doc);
      if (parts.isEmpty) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l.radCircuitNoPart)));
        return;
      }
      final k = await _choose(context, l.radCircuitChoose, parts);
      if (k == null || !context.mounted) return;
      part = parts[k];
    }
    ctl.setSource(
      index,
      source.with_(
        circuit: () => RadiatedCircuitDto(element: part),
        current: () => null,
        farEnd: RadiatedFarEnd.unknown,
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final ctl = ref.read(radiatedProvider.notifier);
    final cable = source.kind == RadiatedKind.cable;
    final key = 'emc.radiated.$index';
    void set(RadiatedSourceDto s) => ctl.setSource(index, s);
    Widget choice<T extends Enum>(
      String name,
      String label,
      T value,
      Map<T, String> texts,
      void Function(T) onChanged,
    ) => SizedBox(
      width: 250,
      child: DropdownButtonFormField<T>(
        key: ValueKey(('$key.$name', value)),
        isExpanded: true,
        initialValue: value,
        decoration: InputDecoration(isDense: true, labelText: label),
        items: [
          for (final MapEntry(key: v, value: text) in texts.entries)
            DropdownMenuItem(
              value: v,
              child: Text(
                text,
                key: Key('$key.$name.${v.name}'),
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: (v) => v == null ? null : onChanged(v),
      ),
    );
    final current = source.current;
    final circuit = source.circuit;
    // The schematic has one supply cable.
    final taken = ref.watch(
      radiatedSettingsProvider.select(
        (s) => s.sources.any(
          (x) => x.kind == RadiatedKind.cable && x.circuit != null,
        ),
      ),
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(cable ? Icons.cable : Icons.crop_square),
                const SizedBox(width: 8),
                Expanded(child: Text(cable ? l.radCableHint : l.radLoopHint)),
                IconButton(
                  key: Key('$key.remove'),
                  tooltip: l.radRemoveSource,
                  onPressed: () => ctl.setSource(index, null),
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 190,
                  child: CommitTextField(
                    key: Key('$key.name'),
                    label: l.radName,
                    value: source.name,
                    validator: (t) =>
                        t.trim().isEmpty ? l.radNameMissing : null,
                    onCommit: (t) => set(source.with_(name: t.trim())),
                  ),
                ),
                if (cable)
                  SizedBox(
                    width: 130,
                    child: CommitTextField(
                      key: Key('$key.size'),
                      label: l.radLength,
                      value: formatInput(source.size, '', prefix: false),
                      validator: (t) => _parsePlain(t) == null
                          ? l.schematicFieldNotANumberError
                          : null,
                      onCommit: (t) => set(source.with_(size: _parsePlain(t))),
                    ),
                  )
                else
                  SizedBox(
                    width: 130,
                    child: SiField(
                      key: Key('$key.size'),
                      label: l.radArea,
                      unit: 'm²',
                      value: source.size,
                      onCommit: (v) => set(source.with_(size: v)),
                    ),
                  ),
                SizedBox(
                  width: 190,
                  child: SiField(
                    key: Key('$key.height'),
                    label: l.radHeight,
                    unit: 'm',
                    value: source.height,
                    optional: true,
                    hint: l.radHeightHint,
                    onCommit: (v) => set(source.with_(height: () => v)),
                  ),
                ),
                if (cable) ...[
                  // The far end of the supply cable is the artificial network.
                  if (circuit == null)
                    choice('farEnd', l.radFarEnd, source.farEnd, {
                      RadiatedFarEnd.unknown: l.radUnknown,
                      RadiatedFarEnd.low: l.radFarEndLow,
                      RadiatedFarEnd.open: l.radFarEndOpen,
                      RadiatedFarEnd.matched: l.radFarEndMatched,
                    }, (v) => set(source.with_(farEnd: v))),
                  choice('route', l.radRoute, source.route, {
                    RadiatedRoute.unknown: l.radUnknown,
                    RadiatedRoute.horizontal: l.radRouteHorizontal,
                    RadiatedRoute.down: l.radRouteDown,
                  }, (v) => set(source.with_(route: v))),
                ],
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (current != null) ...[
                  InputChip(
                    key: Key('$key.current'),
                    label: Text(
                      l.radCurrentLoaded(
                        current.f.length,
                        formatSi(current.f.first, 'Hz', digits: 3),
                        formatSi(current.f.last, 'Hz', digits: 3),
                      ),
                    ),
                    deleteButtonTooltipMessage: l.radCurrentRemove,
                    onDeleted: () => set(source.with_(current: () => null)),
                  ),
                  choice(
                    'detector',
                    l.radDetector,
                    current.detector,
                    {
                      RadiatedDetector.peak: l.emcDetectorPeak,
                      RadiatedDetector.quasiPeak: l.emcDetectorQuasiPeak,
                      RadiatedDetector.average: l.emcDetectorAverage,
                    },
                    (v) => set(
                      source.with_(
                        current: () => RadiatedCurrentDto(
                          name: '',
                          detector: v,
                          f: current.f,
                          level: current.level,
                        ),
                      ),
                    ),
                  ),
                ],
                if (circuit != null)
                  InputChip(
                    key: Key('$key.circuit'),
                    label: Text(switch (circuit.element) {
                      final part? => l.radCircuitPart(part),
                      null => l.radCircuitCable,
                    }),
                    deleteButtonTooltipMessage: l.radCurrentRemove,
                    onDeleted: () => set(source.with_(circuit: () => null)),
                  )
                else
                  TextButton.icon(
                    key: Key('$key.circuit.take'),
                    onPressed: cable && taken
                        ? null
                        : () => _takeFromCircuit(context, ref),
                    icon: const Icon(Icons.schema_outlined),
                    label: Text(l.radCircuitTake),
                  ),
                TextButton.icon(
                  key: Key('$key.current.load'),
                  onPressed: () => ctl.loadCurrent(
                    index,
                    askUnit: () => askFrequencyUnit(context),
                    askProbe: () => _askNumber(
                      context,
                      title: l.radProbeTitle,
                      text: l.radProbeText,
                      unit: 'dBΩ',
                    ),
                    choose: (names) => _choose(context, l.radChooseCurrent, [
                      for (final n in names) measuredName(l, n),
                    ]),
                  ),
                  icon: const Icon(Icons.upload_file_outlined),
                  label: Text(l.radCurrentLoad),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Which limits to compare with, by distance.
class _Limits extends ConsumerWidget {
  const _Limits({required this.settings, required this.askFrequencyUnit});

  final RadiatedSettingsDto settings;
  final Future<double?> Function(BuildContext context) askFrequencyUnit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final theme = Theme.of(context).textTheme;
    final ctl = ref.read(radiatedProvider.notifier);
    final builtin = ref.watch(radiatedBuiltinLimitsProvider);
    final shown = [
      for (final x in builtin)
        if (settings.limits.contains(x.id)) x,
      ...settings.ownLimits,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l.emcLimitsTitle, style: theme.titleSmall),
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final x in builtin)
              FilterChip(
                key: Key('emc.radiated.limit.${x.id}'),
                label: Text(limitName(x.id, x.name)),
                selected: settings.limits.contains(x.id),
                onSelected: (on) => ctl.setLimit(x.id, on),
              ),
            // Of a project from a newer version: the calculation refuses it.
            for (final id in settings.limits)
              if (!builtin.any((x) => x.id == id))
                InputChip(
                  key: Key('emc.radiated.limit.$id'),
                  label: Text(l.emcLimitUnknown(id)),
                  selected: true,
                  deleteButtonTooltipMessage: l.emcLimitRemove,
                  onDeleted: () => ctl.setLimit(id, false),
                ),
            for (final x in settings.ownLimits)
              InputChip(
                key: Key('emc.radiated.limit.${x.id}.${x.setup.distance}'),
                label: Text('${x.name}, ${setupName(x.setup)}'),
                selected: true,
                deleteButtonTooltipMessage: l.emcLimitRemove,
                onDeleted: () => ctl.removeOwnLimit(x),
              ),
            TextButton.icon(
              key: const Key('emc.radiated.limit.own'),
              onPressed: () async {
                final k = await _choose(context, l.radLimitDistance, [
                  for (final s in settings.setups)
                    s.bench
                        ? l.radBench(setupName(s))
                        : l.radTestSite(setupName(s)),
                ]);
                if (k == null || !context.mounted) return;
                await ctl.loadLimit(
                  settings.setups[k],
                  askUnit: () => askFrequencyUnit(context),
                );
              },
              icon: const Icon(Icons.add),
              label: Text(l.radLimitOwn),
            ),
          ],
        ),
        for (final x in shown)
          if (x.source.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                l.emcLimitSource(limitName(x.id, x.name), x.source),
                style: theme.bodySmall,
              ),
            ),
        for (final note in {
          for (final x in shown)
            if (x.id.startsWith('un-r10'))
              l.radLimitNoteR10
            else if (x.id.startsWith('cispr11'))
              l.radLimitNoteCispr11,
        })
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(note, style: theme.bodySmall),
          ),
        if (shown.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(l.emcLimitCheck, style: theme.bodySmall),
          ),
      ],
    );
  }
}

/// The estimate at one distance for one source, and what it lacks.
class _Result extends ConsumerWidget {
  const _Result({required this.result, required this.state});

  final RadiatedResultDto result;
  final RadiatedState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final ctl = ref.read(radiatedProvider.notifier);
    final index = math.min(state.setup, result.setups.length - 1);
    final at = result.setups[index];
    // A loop that is too large for the distance is missing there.
    final r =
        at.sources.where((x) => x.source == state.source).firstOrNull ??
        at.sources.firstOrNull;
    final view =
        r?.field == null ||
            (state.view == RadiatedView.current && r?.calculated == null)
        ? RadiatedView.allowed
        : state.view;
    return Column(
      key: const Key('emc.radiated.result'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l.radEstimateOnly, key: const Key('emc.radiated.estimateOnly')),
        const SizedBox(height: 12),
        Wrap(
          spacing: 16,
          runSpacing: 8,
          children: [
            SegmentedButton<int>(
              key: const Key('emc.radiated.setup'),
              showSelectedIcon: false,
              segments: [
                for (final (k, s) in result.setups.indexed)
                  ButtonSegment(value: k, label: Text(setupName(s.setup))),
              ],
              selected: {index},
              onSelectionChanged: (v) => ctl.showSetup(v.first),
            ),
            if (r?.field != null)
              SegmentedButton<RadiatedView>(
                key: const Key('emc.radiated.view'),
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                    value: RadiatedView.allowed,
                    label: Text(l.radViewAllowed),
                  ),
                  if (r?.calculated != null)
                    ButtonSegment(
                      value: RadiatedView.current,
                      label: Text(l.radViewCurrent),
                    ),
                  ButtonSegment(
                    value: RadiatedView.field,
                    label: Text(l.radViewField),
                  ),
                ],
                selected: {view},
                onSelectionChanged: (v) => ctl.showView(v.first),
              ),
            if (at.sources.length > 1)
              for (final x in at.sources)
                ChoiceChip(
                  key: Key('emc.radiated.show.${x.source}'),
                  label: Text(x.source),
                  selected: x == r,
                  onSelected: (_) => ctl.showSource(x.source),
                ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          at.setup.bench
              ? l.radBench(setupName(at.setup))
              : l.radTestSite(setupName(at.setup)),
          style: theme.textTheme.bodySmall,
        ),
        if (r == null)
          const SizedBox.shrink()
        else if (view == RadiatedView.allowed && r.allowed.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text(
              l.radNoLimit(setupName(at.setup)),
              key: const Key('emc.radiated.noLimit'),
            ),
          )
        else ...[
          SizedBox(
            height: 380,
            child: RadiatedChart(
              result: r,
              limits: at.limits,
              view: view,
              key: const Key('emc.radiated.chart'),
            ),
          ),
          Text(switch (view) {
            RadiatedView.allowed => l.radAllowedHint,
            RadiatedView.current => l.radCurrentHint,
            RadiatedView.field => l.radFieldHint,
          }, style: theme.textTheme.bodySmall),
        ],
        if (r != null && r.allowed.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(l.radAllowedTitle, style: theme.textTheme.titleSmall),
          for (final a in r.allowed)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                l.radAllowedLine(
                  _limitLine(l, a.limit, a.name, a.average),
                  formatCurrentLevel(a.level),
                  formatSi(a.current, 'A', digits: 2),
                  formatSi(a.f, 'Hz', digits: 3),
                ),
                key: Key(
                  'emc.radiated.allowed.${a.limit}.${a.average ? 'average' : 'quasiPeak'}',
                ),
              ),
            ),
        ],
        if (r != null && r.margins.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(l.emcMarginsTitle, style: theme.textTheme.titleSmall),
          for (final m in r.margins)
            if (m.worst.firstOrNull case final w?)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  l.radMarginLine(
                    _limitLine(l, m.limit, m.name, m.average),
                    '${formatFixedDecimals(w.margin, 1)} dB',
                    formatSi(w.f, 'Hz', digits: 3),
                    formatField(w.level),
                    formatField(w.limit),
                  ),
                  key: Key(
                    'emc.radiated.margin.${m.limit}.${m.average ? 'average' : 'quasiPeak'}',
                  ),
                  style: w.margin < 0
                      ? TextStyle(
                          color: theme.colorScheme.error,
                          fontWeight: FontWeight.bold,
                        )
                      : null,
                ),
              ),
          const SizedBox(height: 4),
          Text(l.radMarginsHint, style: theme.textTheme.bodySmall),
        ],
        const SizedBox(height: 16),
        Text(l.radNotesTitle, style: theme.textTheme.titleSmall),
        for (final n in result.notes)
          Padding(
            key: Key(['emc.radiated.note', n.kind, ...n.names].join('.')),
            padding: const EdgeInsets.only(top: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('• '),
                Expanded(child: Text(radiatedNoteText(l, n))),
              ],
            ),
          ),
        for (final n in result.circuitNotes)
          Padding(
            key: Key(
              ['emc.radiated.circuitNote', n.kind, ...n.parts].join('.'),
            ),
            padding: const EdgeInsets.only(top: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('• '),
                Expanded(child: Text(emissionNoteText(l, n))),
              ],
            ),
          ),
        if (result.computeTimeS case final t?)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              l.emcComputeTime(formatSi(t, 's', digits: 2)),
              style: theme.textTheme.bodySmall,
            ),
          ),
      ],
    );
  }
}

/// Text of a note in the language of [l].
String radiatedNoteText(AppLocalizations l, RadiatedNoteDto n) {
  final names = n.names.join(', ');
  final value = n.value ?? 0;
  return switch (n.kind) {
    'estimate' => l.radNoteEstimate,
    'bandwidth' => l.radNoteBandwidth,
    'bench_plane' => l.radNoteBench,
    'far_end_unknown' => l.radNoteFarEnd(names),
    'route_unknown' => l.radNoteRoute(names),
    'largest_current' => l.radNoteLargest(names),
    'current_range' => l.radNoteRange(names),
    'loop_not_small' => l.radNoteLoop(names, formatSi(value, 'Hz', digits: 3)),
    'loop_too_large' => l.radNoteLoopTooLarge(names, _metres(value)),
    'detector_above' => l.radNoteDetector(names),
    'from_circuit' => l.radNoteFromCircuit(names),
    'high_cable' => l.radNoteHighCable(names, _metres(value)),
    'not_settled' => l.radNoteNotSettled(formatFixedDecimals(value, 1)),
    'permeability_range' => l.radNotePermeability(names),
    'limit_elsewhere' => l.radNoteElsewhere(
      limitName('', names),
      _metres(value),
    ),
    _ => n.text,
  };
}

const _colors = [0, 5, 2, 3];
const _limitColors = [4, 1, 7, 9];

/// The allowed current for every limit line, the current from the schematic, or the field strength with the
/// limits, over a logarithmic frequency axis. The first and the last have two curves each: the lowest and
/// the highest case.
class RadiatedChart extends StatelessWidget {
  const RadiatedChart({
    super.key,
    required this.result,
    required this.limits,
    required this.view,
  });

  final RadiatedSourceResultDto result;
  final List<RadiatedLimitDto> limits;
  final RadiatedView view;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    double log(double f) => math.log(f) / math.ln10;
    final palette = plotColorsOf(Theme.of(context));
    Color color(List<int> of, int k) => palette[of[k % of.length]];
    final allowed = view == RadiatedView.allowed;
    final calculated = view == RadiatedView.current ? result.calculated : null;
    final f = switch (view) {
      RadiatedView.allowed => result.allowed.first.band.f,
      RadiatedView.current => result.calculated!.f,
      RadiatedView.field => result.field!.f,
    };
    return LinePlot(
      series: [
        if (allowed)
          for (final (k, a) in result.allowed.indexed) ...[
            PlotSeries(
              label: l.radCurveCautious(
                _limitLine(l, a.limit, a.name, a.average),
              ),
              color: color(_colors, k),
              decimate: curveSamples(a.band.f, a.band.low),
            ),
            PlotSeries(
              label: l.radCurveHigh(_limitLine(l, a.limit, a.name, a.average)),
              color: color(_colors, k).withValues(alpha: 0.35),
              decimate: curveSamples(a.band.f, a.band.high),
            ),
          ]
        else if (calculated case final c?)
          for (final (k, (name, level)) in [
            (l.emcDetectorPeak, c.peak),
            (l.emcDetectorQuasiPeak, c.quasiPeak),
            (l.emcDetectorAverage, c.average),
          ].indexed)
            PlotSeries(
              label: name,
              color: color(_colors, k),
              decimate: curveSamples(c.f, level),
            )
        else ...[
          // A current from the schematic has a field per detector.
          for (final (k, (b, high, low)) in [
            if (result.averageField case final average?) ...[
              (
                result.field!,
                l.radFieldHighOf(l.emcDetectorQuasiPeak),
                l.radFieldLowOf(l.emcDetectorQuasiPeak),
              ),
              (
                average,
                l.radFieldHighOf(l.emcDetectorAverage),
                l.radFieldLowOf(l.emcDetectorAverage),
              ),
            ] else if (result.field case final b?)
              (b, l.radFieldHigh, l.radFieldLow),
          ].indexed) ...[
            PlotSeries(
              label: high,
              color: color(_colors, k),
              decimate: curveSamples(b.f, b.high),
            ),
            PlotSeries(
              label: low,
              color: color(_colors, k).withValues(alpha: 0.35),
              decimate: curveSamples(b.f, b.low),
            ),
          ],
          for (final (k, (name, c)) in [
            for (final x in limits) ...[
              if (x.quasiPeak case final c?)
                (_limitLine(l, x.id, x.name, false), c),
              if (x.average case final c?)
                (_limitLine(l, x.id, x.name, true), c),
            ],
          ].indexed)
            PlotSeries(
              label: name,
              color: color(_limitColors, k),
              dashed: true,
              decimate: limitSamples(c),
            ),
        ],
      ],
      xStart: log(f.first),
      xEnd: log(math.max(f.last, f.first * 1.01)),
      xFormat: (x) => formatSi(math.pow(10, x).toDouble(), 'Hz', digits: 3),
      yFormat: view == RadiatedView.field ? formatField : formatCurrentLevel,
      xTicks: logTicks,
      showStatus: false,
      autofocus: false,
    );
  }
}

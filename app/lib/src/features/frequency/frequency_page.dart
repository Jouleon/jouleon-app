// The Bode view: frequency response, impedances and loop gain of the circuit in the schematic editor
// (jouleon/jouleon#427). Rust calculates (`frequency_analyse`); this page asks and draws.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../encyclopedia/encyclopedia.dart';
import '../encyclopedia/book_button.dart';
import '../../../l10n/l10n.dart';
import '../../layout.dart';
import '../../messages.dart';
import '../../rust/frequency.dart';
import '../../rust/schematic.dart';
import '../../shell/app_view.dart';
import '../../units.dart';
import '../../widgets/empty_state.dart';
import '../results/results_view.dart' show RunProgressText;
import '../schematic/schematic_api.dart';
import '../schematic/schematic_controller.dart';
import '../schematic/schematic_fields.dart';
import 'bode_plot.dart';
import 'frequency_controller.dart';

/// Names of [quantity] in the language of [l].
String frequencyQuantityName(AppLocalizations l, FrequencyQuantityDto q) =>
    switch (q) {
      FrequencyQuantityDto.response => l.frequencyQuantityResponse,
      FrequencyQuantityDto.inputImpedance => l.frequencyQuantityInput,
      FrequencyQuantityDto.outputImpedance => l.frequencyQuantityOutput,
      FrequencyQuantityDto.loopGain => l.frequencyQuantityLoop,
    };

String _signalName(AppLocalizations l, SmallSignalDto s) => switch (s) {
  SmallSignalDto.source => l.frequencyInputSource,
  SmallSignalDto.duty => l.frequencyInputDuty,
  SmallSignalDto.phase => l.frequencyInputPhase,
  SmallSignalDto.frequency => l.frequencyInputFrequency,
};

/// Text of a note of the calculation.
String frequencyNoteText(AppLocalizations l, FrequencyNoteDto n) =>
    switch (n.kind) {
      'controller_ignored' => l.frequencyNoteController,
      'above_half_switching_frequency' => l.frequencyNoteAboveHalf(
        formatSi(0.5 * (n.value ?? 0), 'Hz', digits: 3),
      ),
      'not_settled' => l.frequencyNoteNotSettled(
        formatFixedDecimals(100 * (n.value ?? 0), 1),
      ),
      'slow_switch' => l.frequencyNoteSlowSwitch(
        formatSi(n.value ?? 0, 'Hz', digits: 3),
      ),
      _ => n.kind,
    };

class FrequencyPage extends ConsumerWidget {
  const FrequencyPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final doc = ref.watch(schematicProvider.select((s) => s.doc));
    final s = ref.watch(frequencyProvider);
    final ctl = ref.read(frequencyProvider.notifier);
    final theme = Theme.of(context);
    final r = s.result;
    return Scaffold(
      appBar: isCompact(context) || isInPane(context)
          ? null
          : AppBar(title: Text(l.navFrequency)),
      body: ListView(
        key: const Key('frequency.page'),
        padding: const EdgeInsets.all(16),
        children: [
          WithBook(Article.frequencyResponse, child: Text(l.frequencyIntro)),
          const SizedBox(height: 12),
          if (doc.symbols.isEmpty)
            EmptyState(
              key: const Key('frequency.noCircuit'),
              text: l.emcNoCircuit,
              actions: [
                FilledButton.tonalIcon(
                  onPressed: () =>
                      ViewHost.maybeOf(context)?.open(AppView.schematic),
                  icon: const Icon(Icons.schema_outlined),
                  label: Text(l.navSchematic),
                ),
              ],
            )
          else ...[
            _Settings(doc: doc, locked: s.running),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (s.running)
                  OutlinedButton.icon(
                    key: const Key('frequency.cancel'),
                    onPressed: ctl.cancel,
                    icon: const Icon(Icons.stop),
                    label: Text(l.switchingCancel),
                  )
                else
                  FilledButton.icon(
                    key: const Key('frequency.start'),
                    onPressed: () {
                      // The field being typed in hands over its value when it loses the focus, which
                      // the focus manager applies in a microtask.
                      FocusManager.instance.primaryFocus?.unfocus();
                      Future.microtask(ctl.start);
                    },
                    icon: const Icon(Icons.play_arrow),
                    label: Text(l.switchingStart),
                  ),
                if (r != null)
                  TextButton.icon(
                    key: const Key('frequency.csv'),
                    onPressed: () => _exportCsv(context, ref, r),
                    icon: const Icon(Icons.output),
                    label: Text(l.emcResponseCsv),
                  ),
              ],
            ),
          ],
          if (s.running) ...[
            const SizedBox(height: 12),
            const LinearProgressIndicator(),
            const SizedBox(height: 4),
            RunProgressText(progress: () => ctl.progress),
          ],
          if (s.error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                s.error!,
                key: const Key('frequency.error'),
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
          if (r != null) ...[
            const SizedBox(height: 16),
            if (s.inputs != ref.watch(frequencyInputsProvider))
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  l.switchingOutdated,
                  key: const Key('frequency.outdated'),
                  style: TextStyle(color: theme.colorScheme.tertiary),
                ),
              ),
            if (r.margins case final m?) ...[
              _Margins(margins: m),
              const SizedBox(height: 8),
            ],
            for (final n in r.notes)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '• ${frequencyNoteText(l, n)}',
                  key: Key('frequency.note.${n.kind}'),
                ),
              ),
            const SizedBox(height: 8),
            BodePlot(run: r),
            if (r.computeTimeS case final t?)
              Text(
                l.schematicRunComputeTime(formatSi(t, 's', digits: 3)),
                style: theme.textTheme.bodySmall,
              ),
          ],
        ],
      ),
    );
  }
}

/// What to calculate, and the frequencies.
class _Settings extends ConsumerWidget {
  const _Settings({required this.doc, required this.locked});

  final SchematicDto doc;
  final bool locked;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final small = Theme.of(context).textTheme.bodySmall;
    final stored = ref.watch(frequencySettingsProvider);
    final s = ref.watch(frequencyProvider.select((s) => s.draft)) ?? stored;
    final ctl = ref.read(frequencyProvider.notifier);
    final api = ref.read(schematicApiProvider);
    List<String> list(List<String> Function() f) {
      try {
        return f();
      } catch (_) {
        // A drawing with errors: the calculation names them.
        return const [];
      }
    }

    final signals = [
      for (final x in list(() => api.controllerSignals(doc)))
        if (!x.startsWith('t(')) x,
    ];
    final voltages = [
      for (final x in signals)
        if (x.startsWith('v(')) x,
    ];
    final gates = list(() => api.controllerGates(doc));
    final sources = [
      for (final x in doc.symbols)
        if (x.kind == SchematicSymbolKind.voltageSource ||
            (x.kind == SchematicSymbolKind.currentSource &&
                s.quantity == FrequencyQuantityDto.response))
          x.name,
    ];
    final loop = ref.watch(frequencyLoopOutputsProvider);
    final outputs = [for (final o in loop) o.name];
    final loopKind = loop
        .where((o) => o.name == s.loopOutput)
        .firstOrNull
        ?.kind
        .type;

    Widget box(double width, Widget child) =>
        SizedBox(width: width, child: child);
    Widget choice(
      String key,
      String label,
      String value,
      List<String> items,
      void Function(String) set,
    ) => box(
      240,
      DropdownButtonFormField<String>(
        key: ValueKey((key, value, items.length)),
        isExpanded: true,
        initialValue: value.isEmpty ? null : value,
        decoration: InputDecoration(isDense: true, labelText: label),
        items: [
          // A name that the drawing no longer has stays visible.
          for (final n in {...items, if (value.isNotEmpty) value})
            DropdownMenuItem(
              value: n,
              child: Text(n, key: Key('$key.$n')),
            ),
        ],
        onChanged: locked ? null : (v) => set(v!),
      ),
    );
    Widget chips(
      String key,
      String label,
      List<String> all,
      List<String> chosen,
      void Function(List<String>) set,
    ) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: small),
        const SizedBox(height: 4),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final n in {...all, ...chosen})
              FilterChip(
                key: Key('$key.$n'),
                label: Text(n),
                selected: chosen.contains(n),
                onSelected: locked
                    ? null
                    : (on) => set([
                        for (final x in chosen)
                          if (x != n) x,
                        if (on) n,
                      ]),
              ),
          ],
        ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        box(
          420,
          DropdownButtonFormField<FrequencyQuantityDto>(
            key: ValueKey(('frequency.quantity', s.quantity)),
            isExpanded: true,
            initialValue: s.quantity,
            decoration: InputDecoration(
              isDense: true,
              labelText: l.frequencyQuantity,
            ),
            items: [
              for (final q in FrequencyQuantityDto.values)
                DropdownMenuItem(
                  value: q,
                  child: Text(
                    frequencyQuantityName(l, q),
                    key: Key('frequency.quantity.${q.name}'),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: locked
                ? null
                : (q) => ctl.setSettings(s.with_(quantity: q)),
          ),
        ),
        const SizedBox(height: 4),
        Text(switch (s.quantity) {
          FrequencyQuantityDto.response => l.frequencyHintResponse,
          FrequencyQuantityDto.inputImpedance => l.frequencyHintInput,
          FrequencyQuantityDto.outputImpedance => l.frequencyHintOutput,
          FrequencyQuantityDto.loopGain => l.frequencyHintLoop,
        }, style: small),
        const SizedBox(height: 12),
        ...switch (s.quantity) {
          FrequencyQuantityDto.response => [
            Wrap(
              spacing: 12,
              runSpacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                box(
                  240,
                  DropdownButtonFormField<SmallSignalDto>(
                    key: ValueKey(('frequency.input', s.input)),
                    isExpanded: true,
                    initialValue: s.input,
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: l.frequencyInput,
                    ),
                    items: [
                      for (final x in SmallSignalDto.values)
                        DropdownMenuItem(
                          value: x,
                          child: Text(
                            _signalName(l, x),
                            key: Key('frequency.input.${x.name}'),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: locked
                        ? null
                        : (x) => ctl.setSettings(
                            s.with_(
                              input: x,
                              gates: s.gates.isEmpty ? gates : null,
                            ),
                          ),
                  ),
                ),
                if (s.input == SmallSignalDto.source)
                  choice(
                    'frequency.source',
                    l.frequencySource,
                    s.source,
                    sources,
                    (v) => ctl.setSettings(s.with_(source: v)),
                  ),
                if (s.input == SmallSignalDto.duty ||
                    s.input == SmallSignalDto.phase)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Checkbox(
                        key: const Key('frequency.periodStart'),
                        value: s.periodStart,
                        onChanged: locked
                            ? null
                            : (v) => ctl.setSettings(s.with_(periodStart: v)),
                      ),
                      Flexible(child: Text(l.frequencyPeriodStart)),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (s.input != SmallSignalDto.source) ...[
              chips(
                'frequency.gate',
                l.frequencyGates,
                gates,
                s.gates,
                (v) => ctl.setSettings(s.with_(gates: v)),
              ),
              const SizedBox(height: 12),
            ],
            chips(
              'frequency.output',
              l.frequencyOutputs,
              signals,
              s.outputs,
              (v) => ctl.setSettings(s.with_(outputs: v)),
            ),
          ],
          FrequencyQuantityDto.inputImpedance => [
            choice(
              'frequency.source',
              l.frequencySource,
              s.source,
              sources,
              (v) => ctl.setSettings(s.with_(source: v)),
            ),
          ],
          FrequencyQuantityDto.outputImpedance => [
            choice(
              'frequency.at',
              l.frequencyAt,
              s.at,
              voltages,
              (v) => ctl.setSettings(s.with_(at: v)),
            ),
          ],
          FrequencyQuantityDto.loopGain => [
            if (loop.isEmpty)
              Text(
                l.frequencyNoController,
                key: const Key('frequency.noController'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              )
            else
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  choice(
                    'frequency.loopOutput',
                    l.frequencyLoopOutput,
                    s.loopOutput,
                    outputs,
                    (v) => ctl.setSettings(s.with_(loopOutput: v)),
                  ),
                  box(
                    200,
                    SiField(
                      key: const Key('frequency.amplitude'),
                      label: l.frequencyAmplitude,
                      unit: loopKind == 'frequency' ? 'Hz' : '',
                      value: s.amplitude,
                      onCommit: (v) => ctl.setSettings(s.with_(amplitude: v)),
                    ),
                  ),
                  box(
                    240,
                    SiField(
                      key: const Key('frequency.tSettle'),
                      label: l.frequencySettle,
                      hint: l.frequencySettleAuto,
                      unit: 's',
                      value: s.tSettle,
                      optional: true,
                      onCommit: (v) =>
                          ctl.setSettings(s.with_(tSettle: () => v)),
                    ),
                  ),
                ],
              ),
          ],
        },
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            box(
              150,
              SiField(
                key: const Key('frequency.fMin'),
                label: l.frequencyMin,
                unit: 'Hz',
                value: s.fMin,
                onCommit: (v) => ctl.setSettings(s.with_(fMin: v)),
              ),
            ),
            box(
              150,
              SiField(
                key: const Key('frequency.fMax'),
                label: l.frequencyMax,
                unit: 'Hz',
                value: s.fMax,
                onCommit: (v) => ctl.setSettings(s.with_(fMax: v)),
              ),
            ),
            box(
              150,
              SiField(
                key: const Key('frequency.points'),
                label: l.frequencyPoints,
                unit: '',
                value: s.points.toDouble(),
                onCommit: (v) {
                  if (v == null) return;
                  // Rust names the range.
                  ctl.setSettings(s.with_(points: v.round().clamp(0, 1000000)));
                },
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Crossover and margins of a loop gain.
class _Margins extends StatelessWidget {
  const _Margins({required this.margins});

  final LoopMarginsDto margins;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final m = margins;
    String f(double? x) => x == null ? '–' : formatSi(x, 'Hz', digits: 3);
    final rows = [
      (l.frequencyCrossover, f(m.fCrossover)),
      (
        l.frequencyPhaseMargin,
        m.phaseMargin == null ? '–' : formatDegrees(m.phaseMargin!),
      ),
      (
        l.frequencyGainMargin,
        m.gainMargin == null
            ? '–'
            : l.frequencyGainMarginAt(
                formatDecibel(m.gainMargin!),
                f(m.fGainMargin),
              ),
      ),
      (l.frequencySensitivity, formatFixedDecimals(m.mS, 2)),
    ];
    return Wrap(
      key: const Key('frequency.margins'),
      spacing: 24,
      runSpacing: 8,
      children: [
        for (final (name, value) in rows)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, style: Theme.of(context).textTheme.bodySmall),
              Text(value, style: Theme.of(context).textTheme.titleMedium),
            ],
          ),
      ],
    );
  }
}

Future<void> _exportCsv(
  BuildContext context,
  WidgetRef ref,
  FrequencyRunDto r,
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
          '${title.isEmpty ? l.schematicDefaultFileName : title}-bode.csv',
    );
    if (path == null) return;
    await fs.write(path, r.csv);
    message = l.emcResponseCsvSaved(path);
  } catch (e) {
    message = localizedError(e);
  }
  messenger.showSnackBar(SnackBar(content: Text(message)));
}

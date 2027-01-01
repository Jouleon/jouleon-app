// Simulation of the drawn schematic: settings, the cancellable run in Rust
// (`schematic_simulate` on the bridge worker pool) and its results (probe waveforms in the
// shared plot, average power per element). Every number comes from Rust; no physics here.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../encyclopedia/encyclopedia.dart';
import '../encyclopedia/book_button.dart';
import '../../error_log.dart';
import '../../messages.dart';
import '../../platform_android.dart';
import '../../rust/api.dart';
import '../../rust/passive_loss.dart';
import '../../rust/schematic.dart';
import '../../units.dart';
import '../../widgets/field_width.dart';
import '../project/project_controller.dart';
import '../results/results_providers.dart';
import '../results/results_view.dart' show RunProgressText;
import '../results/waveform_panel.dart';
import 'circuit_controller.dart';
import 'controller_panel.dart';
import 'heating_time_hint.dart';
import 'schematic_api.dart';
import 'schematic_controller.dart';
import 'schematic_fields.dart';
import 'schematic_model.dart';
import 'schematic_project.dart';
import 'schematic_texts.dart';
import '../../../l10n/l10n.dart';

enum SchematicRunPhase { idle, running, done, cancelled, failed }

/// Settings and the last run of the editor.
class SchematicRunState {
  const SchematicRunState({
    this.phase = SchematicRunPhase.idle,
    this.settings = const SchematicSimDto(
      analysis: SchematicAnalysis.transient,
      tStop: 1e-3,
      hMax: 1e-6,
      dcStart: false,
    ),
    this.result,
    this.waveforms,
    this.error,
    this.project,
    this.runDoc,
    this.tAmbient = SchematicApi.defaultTAmbient,
  });

  final SchematicRunPhase phase;

  /// Ambient temperature in °C for a drawn thermal network of a schematic without a project.
  final double tAmbient;

  /// The schematic of the last started run, `null` before the first run. The run panel
  /// compares it with the editor's document to say that the results are out of date.
  final SchematicDto? runDoc;

  /// Device losses and thermal data of a project run (`project_circuit_simulate`); `null`
  /// for a run of the editor's schematic.
  final CircuitProjectExtras? project;

  /// The analysis settings as set by the user: a `period` of `null` means the first gate's
  /// period from Rust (`schematic_default_period`).
  final SchematicSimDto settings;

  SchematicAnalysis get analysis => settings.analysis;

  /// Transient end time in s.
  double get tStop => settings.tStop;

  /// Largest time step in s.
  double get hMax => settings.hMax;

  /// Period in s; `null`: automatic.
  double? get period => settings.period;

  /// Transient from the DC operating point.
  bool get dcStart => settings.dcStart;

  /// Controller of the transient (`SchematicSimDto.controllerJson`); `null`: open loop.
  String? get controllerJson => settings.controllerJson;

  /// Settings of the EMC view (`SchematicSimDto.emcJson`); `null`: the defaults.
  String? get emcJson => settings.emcJson;

  /// Settings of the Bode view (`SchematicSimDto.frequencyJson`); `null`: none.
  String? get frequencyJson => settings.frequencyJson;

  /// Data for the losses of passive parts (`SchematicSimDto.passivesJson`); `null`: none.
  String? get passivesJson => settings.passivesJson;

  final SchematicRunDto? result;
  final WaveformSource? waveforms;
  final String? error;

  /// Same run outcome, settings from [s] (the analysis of a project's own circuit).
  SchematicRunState withSettings(SchematicSimDto s) => SchematicRunState(
    phase: phase,
    settings: s,
    result: result,
    waveforms: waveforms,
    error: error,
    project: project,
    runDoc: runDoc,
    tAmbient: tAmbient,
  );

  /// Same state with another ambient temperature in °C.
  SchematicRunState withTAmbient(double t) => SchematicRunState(
    phase: phase,
    settings: settings,
    result: result,
    waveforms: waveforms,
    error: error,
    project: project,
    runDoc: runDoc,
    tAmbient: t,
  );

  SchematicRunState copyWith({
    SchematicAnalysis? analysis,
    double? tStop,
    double? hMax,
    double? period,
    bool clearPeriod = false,
    bool? dcStart,
  }) => withSettings(
    settings.copyWith(
      analysis: analysis,
      tStop: tStop,
      hMax: hMax,
      period: clearPeriod || period != null ? () => period : null,
      dcStart: dcStart,
    ),
  );

  /// Same settings, other run outcome. [runDoc]: the schematic of a newly started run (kept
  /// from this state if `null`).
  SchematicRunState withRun({
    required SchematicRunPhase phase,
    SchematicRunDto? result,
    WaveformSource? waveforms,
    String? error,
    CircuitProjectExtras? project,
    SchematicDto? runDoc,
  }) => SchematicRunState(
    phase: phase,
    settings: settings,
    result: result,
    waveforms: waveforms,
    error: error,
    project: project,
    runDoc: runDoc ?? this.runDoc,
    tAmbient: tAmbient,
  );

  /// Same settings, no run result (the editor's document was replaced).
  SchematicRunState cleared() =>
      SchematicRunState(settings: settings, tAmbient: tAmbient);
}

/// The parts of a project run beyond the schematic run: device losses, junction and
/// heat-sink temperatures (all from Rust).
class CircuitProjectExtras {
  const CircuitProjectExtras({
    required this.devices,
    required this.pSourcesW,
    required this.tAmbient,
    required this.tSink,
    required this.thermalIterations,
    this.warnings = const [],
    this.passives = const [],
    this.pPassivesOutsideW = 0,
    this.thermalNodes = const [],
  });

  final List<CircuitDeviceDto> devices;

  /// Losses of the passive parts.
  final List<PassiveLossDto> passives;

  /// Temperatures of the thermal network drawn in the schematic.
  final List<ThermalNodeDto> thermalNodes;

  /// Part of these losses in W that the circuit does not hold, so that [pSourcesW] lacks it.
  final double pPassivesOutsideW;

  /// Power delivered by the sources in W.
  final double pSourcesW;

  /// Ambient temperature in °C of the coupling; `null` without coupling.
  final double? tAmbient;

  /// Heat-sink temperature in °C; `null` without a shared heat sink.
  final double? tSink;
  final int thermalIterations;

  /// Model validity warnings of the run, Rust's English text (e.g. T_j above T_j,max).
  final List<String> warnings;
}

/// Run of the schematic editor's document; cleared when another document is loaded into the
/// editor.
final schematicRunProvider =
    NotifierProvider<SchematicRunController, SchematicRunState>(
      () => SchematicRunController(followsEditor: true),
    );

/// Run of the open project's own circuit (results pane of the project page), separate from
/// the editor's run so that both keep their results.
final projectCircuitRunProvider =
    NotifierProvider<SchematicRunController, SchematicRunState>(
      SchematicRunController.new,
    );

/// Whether the schematic editor shows its results large (canvas small).
final schematicResultsLargeProvider =
    NotifierProvider<SchematicResultsLarge, bool>(SchematicResultsLarge.new);

class SchematicResultsLarge extends Notifier<bool> {
  /// The user chose the split (toolbar button); runs do not change it any more.
  bool _manual = false;

  @override
  bool build() => false;

  /// The toolbar button: switches between large and small results.
  void toggle() {
    _manual = true;
    state = !state;
  }

  /// A run finished: the results get the larger part of the page, so that the curves are
  /// not cut, unless the user chose the split.
  void enlargeAfterRun() {
    if (!_manual) state = true;
  }
}

class SchematicRunController extends Notifier<SchematicRunState> {
  SchematicRunController({this.followsEditor = false});

  /// `true` for the editor's run: its result is dropped when the editor loads another
  /// document (`SchematicState.documentId` changes).
  final bool followsEditor;

  RunControl? _control;

  /// Waveforms of the last run, freed on the next run and on dispose.
  WaveformSource? _waveforms;
  int _token = 0;

  @override
  SchematicRunState build() {
    ref.onDispose(() {
      _token++;
      _control?.cancel();
      _waveforms?.dispose();
    });
    if (followsEditor) {
      ref.listen(schematicProvider.select((s) => s.documentId), (_, _) {
        clear();
        // The controller belongs to the drawing that was replaced: its signals and switches
        // are not those of the new one. A linked project brings its own.
        if (state.controllerJson != null) {
          state = state.withSettings(withController(state.settings, null));
        }
        // So do the names in the settings of its frequency response.
        if (state.frequencyJson != null) {
          state = state.withSettings(withFrequency(state.settings, null));
        }
        // So does the start temperature, which has no field in the editor.
        if (state.settings.junctionOverTime != null) {
          state = state.withSettings(
            state.settings.copyWith(junctionOverTime: () => null),
          );
        }
        // So do the loss data of its parts, the nets of its filter and its cables.
        if (state.passivesJson != null) {
          state = state.withSettings(withPassives(state.settings, null));
        }
        final emc = withoutDrawing(state.emcJson);
        if (emc != state.emcJson) {
          state = state.withSettings(withEmc(state.settings, emc));
        }
      });
    }
    return const SchematicRunState();
  }

  /// Drops the run result (a running run is cancelled); the settings stay.
  void clear() {
    if (state.phase == SchematicRunPhase.idle && state.result == null) return;
    _token++;
    _control?.cancel();
    _waveforms?.dispose();
    _waveforms = null;
    state = state.cleared();
  }

  void set(SchematicRunState s) => state = s;

  /// Latest progress of the running simulation.
  RunProgress? get progress =>
      state.phase == SchematicRunPhase.running ? _control?.progress : null;

  /// The period used by the run of [doc] (default: the editor's document): the setting,
  /// else the first gate's period from Rust.
  double? effectivePeriod([SchematicDto? doc]) {
    final p = state.period;
    if (p != null) return p;
    try {
      return ref
          .read(schematicApiProvider)
          .defaultPeriod(doc ?? ref.read(schematicProvider).doc);
    } catch (_) {
      return null;
    }
  }

  /// Runs the editor's schematic with the current settings.
  Future<void> start() => startWith(ref.read(schematicProvider).doc);

  /// Runs [doc] with [settings] (stored as this run's settings) or the current settings.
  Future<void> startWith(SchematicDto doc, [SchematicSimDto? using]) async {
    if (state.phase == SchematicRunPhase.running) return;
    if (using != null) state = state.withSettings(using);
    final token = ++_token;
    _waveforms?.dispose();
    _waveforms = null;
    final control = RunControl();
    _control = control;
    final settings = state.settings.copyWith(
      period: () => effectivePeriod(doc),
    );
    state = state.withRun(phase: SchematicRunPhase.running, runDoc: doc);
    try {
      final r = await BackgroundRuns.guard(
        ref
            .read(schematicApiProvider)
            .simulate(
              doc,
              settings,
              control,
              // A linked project has its own ambient temperature.
              tAmbient: ref.read(schematicLinkedProvider)
                  ? ref.read(projectProvider).project.thermal.tAmbient
                  : state.tAmbient,
            ),
      );
      if (token != _token) {
        r.waveforms.dispose();
        return;
      }
      state = state.withRun(
        phase: SchematicRunPhase.done,
        result: r,
        waveforms: _waveforms = RustWaveformSource(r.waveforms),
      );
    } catch (e, st) {
      if (token != _token) return;
      ErrorReporter.instance.reportFfi(e, st, 'simulate schematic');
      state = state.withRun(
        phase: SchematicRunPhase.failed,
        error: localizedError(e),
      );
    } finally {
      if (_control == control) _control = null;
      control.dispose();
    }
  }

  /// Runs the own circuit of the project [file] with its library parts and thermal setup
  /// (`project_circuit_simulate`); the analysis settings are the project's (an empty period
  /// becomes the first gate's period, as in the editor).
  Future<void> startProject(ProjectFileDto file) async {
    final c = file.project.study.circuit;
    if (c == null || state.phase == SchematicRunPhase.running) return;
    state = state.withSettings(c.analysis);
    final token = ++_token;
    _waveforms?.dispose();
    _waveforms = null;
    final control = RunControl();
    _control = control;
    final run = ProjectFileDto(
      project: ProjectDto(
        name: file.project.name,
        parts: file.project.parts,
        thermal: file.project.thermal,
        study: StudyDto(
          topology: Topology.circuit,
          circuit: CircuitStudyDto(
            schematic: c.schematic,
            analysis: c.analysis.copyWith(
              period: () => effectivePeriod(c.schematic),
            ),
            junctionTemperature: c.junctionTemperature,
          ),
        ),
        componentsJson: file.project.componentsJson,
        loadProfile: file.project.loadProfile,
        optimizer: file.project.optimizer,
        transformer: file.project.transformer,
        sweep: file.project.sweep,
      ),
      simulation: file.simulation,
    );
    state = state.withRun(
      phase: SchematicRunPhase.running,
      runDoc: c.schematic,
    );
    try {
      final r = await BackgroundRuns.guard(
        projectCircuitSimulate(file: run, control: control),
      );
      if (token != _token) {
        r.run.waveforms.dispose();
        return;
      }
      state = state.withRun(
        phase: SchematicRunPhase.done,
        result: r.run,
        waveforms: _waveforms = RustWaveformSource(r.run.waveforms),
        project: CircuitProjectExtras(
          devices: r.devices,
          pSourcesW: r.pSourcesW,
          tAmbient: r.tAmbient,
          tSink: r.tSink,
          thermalIterations: r.thermalIterations,
          warnings: r.warnings,
          passives: r.passives,
          pPassivesOutsideW: r.pPassivesOutsideW,
          thermalNodes: r.thermalNodes,
        ),
      );
    } catch (e, st) {
      if (token != _token) return;
      ErrorReporter.instance.reportFfi(e, st, 'simulate circuit');
      state = state.withRun(
        phase: SchematicRunPhase.failed,
        error: localizedError(e),
      );
    } finally {
      if (_control == control) _control = null;
      control.dispose();
    }
  }

  void cancel() {
    if (state.phase != SchematicRunPhase.running) return;
    _token++;
    _control?.cancel();
    state = state.withRun(phase: SchematicRunPhase.cancelled);
  }
}

/// The button "Simulate": first the number field that is being typed in hands over its value,
/// which it does when it loses the focus (the focus manager applies that in a microtask).
void _simulateByButton(WidgetRef ref) {
  FocusManager.instance.primaryFocus?.unfocus();
  scheduleMicrotask(() {
    if (ref.context.mounted) simulateSchematic(ref);
  });
}

/// "Simulate" of the editor (button and F5): shows every check in full, also the missing
/// connections that are quiet while drawing, and runs the schematic if it has no error.
void simulateSchematic(WidgetRef ref) {
  if (ref.read(schematicProvider.notifier).revealChecks()) return;
  ref.read(schematicRunProvider.notifier).start();
}

/// Settings row, start/cancel and the results of the last run.
class SchematicRunPanel extends ConsumerWidget {
  const SchematicRunPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final st = ref.watch(schematicRunProvider);
    final ctl = ref.read(schematicRunProvider.notifier);
    // The errors block the run; they are named once the user pressed "Simulate".
    final blocked = ref.watch(
      schematicProvider.select((s) => s.hasErrors && s.checksShown),
    );
    final doc = ref.watch(schematicProvider.select((s) => s.doc));
    final running = st.phase == SchematicRunPhase.running;
    final runDoc = st.runDoc;
    final outdated =
        st.phase == SchematicRunPhase.done &&
        runDoc != null &&
        !sameDoc(runDoc, doc);
    final transient = st.analysis == SchematicAnalysis.transient;
    final defaultPeriod = st.period == null ? ctl.effectivePeriod() : null;
    final linked = ref.watch(schematicLinkedProvider);
    final thermal = ref.read(schematicApiProvider).thermalUse(doc);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            // Bounded so that it fits a phone (touch layout) too.
            SizedBox(
              width: 300,
              child: DropdownButton<SchematicAnalysis>(
                key: const Key('schematic.run.analysis'),
                isExpanded: true,
                value: st.analysis,
                onChanged: running
                    ? null
                    : (a) => ctl.set(st.copyWith(analysis: a)),
                items: [
                  for (final a in SchematicAnalysis.values)
                    DropdownMenuItem(
                      value: a,
                      child: Text(
                        analysisName(a),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
              ),
            ),
            if (transient)
              SizedBox(
                width: 130,
                child: SiField(
                  key: const Key('schematic.run.tStop'),
                  label: context.l10n.schematicRunStopTime,
                  unit: 's',
                  value: st.tStop,
                  onCommit: (v) => ctl.set(st.copyWith(tStop: v)),
                ),
              ),
            SizedBox(
              width: 130,
              child: SiField(
                key: const Key('schematic.run.hMax'),
                label: context.l10n.schematicRunMaxStep,
                unit: 's',
                value: st.hMax,
                onCommit: (v) => ctl.set(st.copyWith(hMax: v)),
              ),
            ),
            SizedBox(
              width: fieldWidthForLabel(
                context,
                transient
                    ? context.l10n.schematicRunAveragingPeriod
                    : context.l10n.schematicRunPeriod,
                min: 150,
              ),
              child: SiField(
                key: const Key('schematic.run.period'),
                label: transient
                    ? context.l10n.schematicRunAveragingPeriod
                    : context.l10n.schematicRunPeriod,
                unit: 's',
                value: st.period,
                hint: defaultPeriod == null
                    ? context.l10n.schematicRunPeriodNone
                    : context.l10n.schematicRunPeriodAuto(
                        formatSi(defaultPeriod, 's'),
                      ),
                optional: true,
                onCommit: (v) => ctl.set(
                  v == null
                      ? st.copyWith(clearPeriod: true)
                      : st.copyWith(period: v),
                ),
              ),
            ),
            if (transient)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Checkbox(
                    key: const Key('schematic.run.dcStart'),
                    value: st.dcStart,
                    onChanged: (v) => ctl.set(st.copyWith(dcStart: v ?? false)),
                  ),
                  // Wraps in a narrow tab.
                  Flexible(child: Text(context.l10n.schematicRunDcStart)),
                ],
              ),
            if (thermal == ThermalNetworkUse.alone && !linked)
              SizedBox(
                width: 170,
                child: SiField(
                  key: const Key('schematic.run.tAmbient'),
                  label: context.l10n.projectThermalTAmbientLabel,
                  unit: '°C',
                  value: st.tAmbient,
                  onCommit: (v) {
                    if (v != null) ctl.set(st.withTAmbient(v));
                  },
                ),
              ),
            if (running)
              OutlinedButton.icon(
                key: const Key('schematic.run.cancel'),
                onPressed: ctl.cancel,
                icon: const Icon(Icons.stop),
                label: Text(context.l10n.schematicRunCancelButton),
              )
            else
              FilledButton.icon(
                key: const Key('schematic.run.start'),
                onPressed: () => _simulateByButton(ref),
                icon: const Icon(Icons.play_arrow),
                label: Text(context.l10n.schematicRunStartButton),
              ),
          ],
        ),
        if (!running)
          HeatingTimeHint(
            schematic: doc,
            settings: st.settings,
            onEndTime: (t) => ctl.set(st.copyWith(tStop: t)),
          ),
        const SizedBox(height: 8),
        ControllerSection(
          schematic: doc,
          settings: st.settings,
          locked: running,
          hint: linked ? null : context.l10n.schematicControllerDrawingOnly,
          onChanged: (v) => ctl.set(st.withSettings(v)),
        ),
        if (blocked)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              context.l10n.schematicRunBlockedByErrors,
              key: const Key('schematic.run.blocked'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (running) ...[
          const SizedBox(height: 8),
          const LinearProgressIndicator(),
          RunProgressText(progress: () => ctl.progress),
        ],
        if (st.phase == SchematicRunPhase.cancelled)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(context.l10n.schematicRunCancelled),
          ),
        if (st.phase == SchematicRunPhase.failed)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              st.error ?? '',
              key: const Key('schematic.run.error'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (outdated)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              children: [
                Icon(
                  Icons.info_outline,
                  size: 18,
                  color: Theme.of(context).colorScheme.tertiary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    context.l10n.schematicRunOutdated,
                    key: const Key('schematic.run.outdated'),
                  ),
                ),
              ],
            ),
          ),
        if (st.phase == SchematicRunPhase.done &&
            st.result != null &&
            st.waveforms != null)
          SchematicRunResults(result: st.result!, source: st.waveforms!),
      ],
    );
  }
}

/// Results of one run: probe waveforms in the shared plot and the average power per element.
class SchematicRunResults extends StatelessWidget {
  const SchematicRunResults({
    super.key,
    required this.result,
    required this.source,
  });

  final SchematicRunDto result;
  final WaveformSource source;

  @override
  Widget build(BuildContext context) {
    final probes = [
      for (final p in result.probes)
        if (p.signal != null) p.signal!,
    ];
    // A thermal network alone: all its temperatures.
    final signals = source.signals;
    final thermalAlone =
        signals.isNotEmpty &&
        signals.every((s) => s.kind == SignalKind.temperature);
    if (probes.isEmpty && thermalAlone) {
      probes.addAll([for (var i = 0; i < signals.length; i++) i]);
    }
    final residual = result.residual;
    final computeTime = result.computeTimeS;
    return Column(
      key: const Key('schematic.results'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        CalculationSteps([
          if (thermalAlone) ...[
            Article.thermalNetwork,
            Article.temperatureCourse,
          ] else ...[
            residual == null ? Article.transient : Article.steadyState,
            Article.solverEvents,
            Article.kernelCircuit,
          ],
        ]),
        Text(
          [
            if (result.steps > BigInt.zero)
              context.l10n.schematicRunSteps(result.steps.toString()),
            if (residual != null)
              context.l10n.schematicRunResidual(formatScientific(residual)),
            if (computeTime != null)
              context.l10n.schematicRunComputeTime(
                formatSi(computeTime, 's', digits: 3),
              ),
            if (result.probes.isNotEmpty)
              context.l10n.schematicRunProbes(
                result.probes.map((p) => p.name).join(', '),
              ),
          ].join(' · '),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        WaveformPanel(
          key: ValueKey(result),
          source: source,
          initialSelection: probes.isEmpty ? null : probes,
        ),
        if (result.thyristors.isNotEmpty) ...[
          const SizedBox(height: 12),
          _HoldOffTimes(times: result.thyristors),
        ],
        if (result.elementPower.isNotEmpty) ...[
          const SizedBox(height: 12),
          WithBook(
            Article.solverAccuracy,
            child: Text(
              context.l10n.schematicRunPowerTitle(
                formatSi(result.windowStart, 's'),
                formatSi(result.windowEnd, 's'),
              ),
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              key: const Key('schematic.power'),
              columns: [
                DataColumn(label: Text(context.l10n.schematicRunColumnElement)),
                DataColumn(label: Text(context.l10n.schematicRunColumnKind)),
                DataColumn(
                  label: Text(context.l10n.schematicRunColumnPower),
                  numeric: true,
                ),
              ],
              rows: [
                for (final e in result.elementPower)
                  DataRow(
                    cells: [
                      DataCell(Text(e.element)),
                      DataCell(Text(e.kind == null ? '' : kindName(e.kind!))),
                      DataCell(
                        Text(
                          formatSi(e.pW, 'W'),
                          key: Key('schematic.power.${e.element}'),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ],
        if (result.warnings.isNotEmpty) ...[
          const SizedBox(height: 8),
          for (final w in result.warnings)
            Text(context.l10n.schematicRunNote(localizedDiagnostic(w.message))),
        ],
      ],
    );
  }
}

/// Hold-off times of the thyristors: how long each one has after the end of its current before it has
/// to block again, against its turn-off time.
class _HoldOffTimes extends StatelessWidget {
  const _HoldOffTimes({required this.times});

  final List<ThyristorHoldOffDto> times;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    String time(double t) => formatSi(t, 's', digits: 3);
    return Column(
      key: const Key('schematic.holdOff'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        WithBook(
          Article.thyristor,
          child: Text(
            l.schematicHoldOffTitle,
            style: theme.textTheme.titleSmall,
          ),
        ),
        for (final t in times)
          Text(
            switch (t.holdOff) {
              null => l.schematicHoldOffNone(t.name),
              final h when t.violations > 0 => l.schematicHoldOffShort(
                t.name,
                time(h),
                time(t.tQ),
              ),
              final h when t.tQ > 0 => l.schematicHoldOffOk(
                t.name,
                time(h),
                time(t.tQ),
              ),
              final h => l.schematicHoldOffOnly(t.name, time(h)),
            },
            key: Key('schematic.holdOff.${t.name}'),
            style: t.violations > 0
                ? TextStyle(color: theme.colorScheme.error)
                : null,
          ),
      ],
    );
  }
}

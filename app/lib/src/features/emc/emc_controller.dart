// State of the EMC view: the settings, which are stored with the circuit
// (`SchematicSimDto.emcJson`), the last calculation and a measured curve to compare with. The
// circuit is the one of the schematic editor. Every level comes from Rust (jouleon-ffi `emc`); no
// physics here.
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../error_log.dart';
import '../../file_limits.dart';
import '../../messages.dart';
import '../../platform_android.dart';
import '../../rust/api.dart';
import '../../rust/detail.dart';
import '../../rust/emc.dart';
import '../../rust/radiated.dart';
import '../../rust/schematic.dart';
import '../project/project_controller.dart';
import '../schematic/circuit_controller.dart' show withEmc, withPassives;
import '../schematic/schematic_controller.dart';
import '../schematic/schematic_project.dart';
import '../schematic/schematic_run.dart';
import '../switching/detailed_devices.dart';
import '../switching/switching_controller.dart';
import 'emission_chart.dart' show EmissionDetector;

/// A picked text file.
typedef EmcFile = ({String name, String text});

/// Text of a file of a measuring receiver: UTF-8, else Latin-1, in which older ones write "µ".
String decodeMeasurement(List<int> bytes) {
  checkFileSize(bytes.length);
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return latin1.decode(bytes);
  }
}

/// Asks for a table (CSV); `null` if cancelled. Replaced in widget tests.
final emcFilePickerProvider = Provider<Future<EmcFile?> Function()>(
  (ref) => () async {
    final f = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'CSV',
          extensions: ['csv', 'txt', 'dat', 'tsv'],
          mimeTypes: ['text/*'],
        ),
      ],
    );
    if (f == null) return null;
    checkFileSize(await f.length());
    return (name: f.name, text: decodeMeasurement(await f.readAsBytes()));
  },
);

/// The settings of the circuit in the editor.
final emcSettingsProvider = Provider<EmcSettingsDto>(
  (ref) => emcSettingsFromJson(
    json: ref.watch(schematicRunProvider.select((s) => s.emcJson)),
  ),
);

/// The built-in limits.
final emcBuiltinLimitsProvider = Provider<List<EmissionLimitDto>>(
  (ref) => emissionLimitsBuiltin(),
);

/// The limits to compare with, the built-in ones first.
final emcLimitsProvider = Provider<List<EmissionLimitDto>>((ref) {
  final s = ref.watch(emcSettingsProvider);
  return [
    for (final l in ref.watch(emcBuiltinLimitsProvider))
      if (s.limits.contains(l.id)) l,
    ...s.ownLimits,
  ];
});

/// The IGBTs with values for real edges.
final emcIgbtsProvider = Provider<List<EmcIgbtDto>>(
  (ref) => emissionIgbtsBuiltin(),
);

/// Ambient temperature in °C of the calculation: that of the project whose circuit the editor
/// shows, else 25 °C.
final emcAmbientProvider = Provider<double>(
  (ref) => ref.watch(schematicLinkedProvider)
      ? ref.watch(projectProvider.select((s) => s.project.thermal.tAmbient))
      : 25,
);

/// The editor shows a released version of a project, which takes no changes.
final emcReadOnlyProvider = Provider<bool>(
  (ref) =>
      ref.watch(schematicLinkedProvider) &&
      ref.watch(projectProvider.select((s) => s.readOnly)),
);

/// What the EMC view calculates.
enum EmcTask { emission, response, design, tradeOff }

/// The last calculation, the measured curve and what the chart shows.
class EmcState {
  const EmcState({
    this.task,
    this.error,
    this.result,
    this.inputs,
    this.before,
    this.response,
    this.proposal,
    this.tradeOff,
    this.design,
    this.measurement,
    this.measurementName = '',
    this.traces = const {EmissionTrace.line1, EmissionTrace.line2},
    this.detector = EmissionDetector.peak,
  });

  /// The running calculation.
  final EmcTask? task;

  bool get running => task != null;

  /// Why the last action failed.
  final String? error;
  final EmissionResultDto? result;

  /// What [result] was calculated from ([emcInputs]).
  final Object? inputs;

  /// The calculation without the filter that the assistant has drawn, to compare with [result].
  /// It goes when the circuit or the settings change and are calculated again.
  final EmissionResultDto? before;

  /// Frequency response of the marked filter; its inputs are [responseInputs].
  final EmcOutcome<FilterResponseDto>? response;

  /// The last design of the filter assistant, not yet in the drawing.
  final EmcOutcome<FilterProposalDto>? proposal;

  /// Levels and losses over gate resistance and frequency.
  final EmcOutcome<List<TradeOffPointDto>>? tradeOff;

  /// Input of the filter assistant; `null`: the starting values of Rust.
  final FilterDesignDto? design;

  /// Curves of a measured file and its name. They stay on this device and are not stored.
  final EmissionMeasurementDto? measurement;
  final String measurementName;

  /// The calculated curves in the chart.
  final Set<EmissionTrace> traces;

  /// The detector of their levels.
  final EmissionDetector detector;

  /// [result], unless it is out of date for the circuit and settings [now] ([emcInputs]).
  EmissionResultDto? current(Object now) => inputs == now ? result : null;

  /// What a frequency response of the filter depends on: the circuit and settings [now] and the
  /// operating point of their calculation.
  Object responseInputs(Object now) {
    final r = current(now);
    return (now, r?.supplyV, r?.supplyP);
  }

  EmcState copyWith({
    EmcTask? Function()? task,
    String? Function()? error,
    EmissionResultDto? Function()? before,
    EmcOutcome<FilterResponseDto>? Function()? response,
    EmcOutcome<FilterProposalDto>? Function()? proposal,
    EmcOutcome<List<TradeOffPointDto>>? Function()? tradeOff,
    FilterDesignDto? design,
    ({EmissionResultDto result, Object inputs})? Function()? result,
    ({EmissionMeasurementDto curves, String name})? Function()? measurement,
    Set<EmissionTrace>? traces,
    EmissionDetector? detector,
  }) {
    final r = result?.call();
    final m = measurement?.call();
    return EmcState(
      task: task == null ? this.task : task(),
      before: before == null ? this.before : before(),
      response: response == null ? this.response : response(),
      proposal: proposal == null ? this.proposal : proposal(),
      tradeOff: tradeOff == null ? this.tradeOff : tradeOff(),
      design: design ?? this.design,
      error: error == null ? this.error : error(),
      result: result == null ? this.result : r?.result,
      inputs: result == null ? inputs : r?.inputs,
      measurement: measurement == null ? this.measurement : m?.curves,
      measurementName: measurement == null ? measurementName : m?.name ?? '',
      traces: traces ?? this.traces,
      detector: detector ?? this.detector,
    );
  }
}

/// A result and what it was calculated from ([emcInputs]).
typedef EmcOutcome<T> = ({T value, Object inputs});

/// The settings [emcJson] without the estimate of the radiated emission. The last answer is kept,
/// because a build of the page asks again and a measured current can be long.
String? _conducted(String? emcJson) {
  if (_lastConducted case (final of, final answer)? when of == emcJson) {
    return answer;
  }
  final answer = radiatedSettingsKeep(emcJson: emcJson);
  _lastConducted = (emcJson, answer);
  return answer;
}

(String?, String?)? _lastConducted;

/// Everything the calculation depends on, to compare: a different one now means that the result is
/// out of date.
/// The estimate of the radiated emission does not count: it has a calculation of its own.
Object emcInputs(SchematicDto doc, SchematicSimDto settings, double tAmbient) =>
    (
      doc,
      _conducted(settings.emcJson),
      settings.controllerJson,
      settings.passivesJson,
      tAmbient,
    );

final emcProvider = NotifierProvider<EmcController, EmcState>(
  EmcController.new,
);

class EmcController extends Notifier<EmcState> {
  RunControl? _control;
  FieldControl? _count;
  int _token = 0;

  @override
  EmcState build() {
    ref.onDispose(() {
      _token++;
      _control?.cancel();
      _count?.cancel();
    });
    // Another drawing: nothing of the last one applies.
    ref.listen(schematicProvider.select((s) => s.documentId), (_, _) {
      cancel();
      state = EmcState(
        traces: state.traces,
        detector: state.detector,
        design: state.design,
      );
    });
    return const EmcState();
  }

  void setTraces(Set<EmissionTrace> traces) =>
      state = state.copyWith(traces: traces);

  void setDetector(EmissionDetector detector) =>
      state = state.copyWith(detector: detector);

  void _failed(Object e, StackTrace st, String action) {
    ErrorReporter.instance.reportFfi(e, st, action);
    state = state.copyWith(error: () => localizedError(e));
  }

  /// Stores [settings] with the circuit; a value out of range is shown and changes nothing.
  void setSettings(EmcSettingsDto settings) {
    final run = ref.read(schematicRunProvider);
    try {
      final json = emcSettingsToJson(settings: settings, base: run.emcJson);
      final next = withEmc(run.settings, json);
      ref.read(schematicRunProvider.notifier).set(run.withSettings(next));
      // The schematic editor does the same while it is open.
      ref
          .read(schematicProjectLinkProvider)
          .syncEditorToProject(settings: next);
      state = state.copyWith(error: () => null);
    } catch (e, st) {
      _failed(e, st, 'EMC settings');
    }
  }

  /// Stores the data [json] for the losses of passive parts with the circuit.
  void setPassives(String? json) {
    final run = ref.read(schematicRunProvider);
    final next = withPassives(run.settings, json);
    ref.read(schematicRunProvider.notifier).set(run.withSettings(next));
    ref.read(schematicProjectLinkProvider).syncEditorToProject(settings: next);
  }

  /// Real edges with the MOSFET and the gate drive of the view "Switching edge" and, if the circuit
  /// has IGBTs, the first built-in one, or ideal switches.
  void setRealEdges(bool real) {
    final s = ref.read(emcSettingsProvider);
    if (real == (s.edges != null)) return;
    EmcEdgesDto? edges;
    if (real) {
      final kinds = {
        for (final x in ref.read(schematicProvider).doc.symbols) x.kind,
      };
      final igbt = kinds.contains(SchematicSymbolKind.igbt);
      final from = ref.read(switchingProvider);
      final device = ref
          .read(switchingProvider.notifier)
          .device(ref.read(detailedDeviceChoicesProvider));
      final mosfet = !igbt || kinds.contains(SchematicSymbolKind.mosfet);
      if (mosfet && device == null) return;
      edges = EmcEdgesDto(
        tDead: from.tDead,
        tJ: from.tJ,
        lStray: from.lStray,
        drive: from.drive,
        device: mosfet ? device : null,
        ownDevices: const [],
        igbt: igbt ? ref.read(emcIgbtsProvider).firstOrNull : null,
        ownIgbts: const [],
      );
    }
    setSettings(s.with_(edges: () => edges));
  }

  /// Puts an artificial network with [l] (H, per line) behind the DC source [source] of the
  /// drawing; the editor can undo it.
  void insertNetwork(String? source, double l) {
    try {
      final doc = emissionInsertNetwork(
        schematic: ref.read(schematicProvider).doc,
        source: source,
        l: l,
      );
      ref.read(schematicProvider.notifier).commit(doc);
      ref.read(schematicProjectLinkProvider).syncEditorToProject(doc: doc);
      state = state.copyWith(error: () => null);
    } catch (e, st) {
      _failed(e, st, 'insert artificial network');
    }
  }

  /// Lets the user pick a table and reads it with [read]. [askUnit] is asked for the factor to Hz
  /// if the file does not name the unit of the frequency. `null` if cancelled.
  Future<T?> _read<T>(
    Future<double?> Function() askUnit,
    T Function(EmcFile file, double? unit) read,
  ) async {
    final file = await ref.read(emcFilePickerProvider)();
    if (file == null) return null;
    try {
      return read(file, null);
    } catch (e) {
      if (!'$e'.contains('does not name the unit of the frequency')) rethrow;
      final unit = await askUnit();
      return unit == null ? null : read(file, unit);
    }
  }

  /// Shows a measured curve of a file next to the calculated ones.
  Future<void> loadMeasurement(Future<double?> Function() askUnit) async {
    try {
      final m = await _read(
        askUnit,
        (file, unit) => (
          curves: emissionReadMeasurement(text: file.text, fUnit: unit),
          name: file.name,
        ),
      );
      if (m == null) return;
      state = state.copyWith(measurement: () => m, error: () => null);
    } catch (e, st) {
      _failed(e, st, 'read measurement');
    }
  }

  void removeMeasurement() => state = state.copyWith(measurement: () => null);

  /// Adds an own limit from a table; one of the same name is replaced.
  Future<void> loadLimit(Future<double?> Function() askUnit) async {
    try {
      final l = await _read(askUnit, (file, unit) {
        final dot = file.name.lastIndexOf('.');
        return emissionLimitFromCsv(
          text: file.text,
          name: dot > 0 ? file.name.substring(0, dot) : file.name,
          fUnit: unit,
        );
      });
      if (l == null) return;
      final s = ref.read(emcSettingsProvider);
      setSettings(
        s.with_(
          ownLimits: [
            for (final o in s.ownLimits)
              if (o.id != l.id) o,
            l,
          ],
        ),
      );
    } catch (e, st) {
      _failed(e, st, 'read limit');
    }
  }

  /// The circuit in the editor with its settings.
  ({SchematicDto doc, SchematicSimDto settings, double tAmbient}) get _case => (
    doc: ref.read(schematicProvider).doc,
    settings: ref.read(schematicRunProvider).settings,
    tAmbient: ref.read(emcAmbientProvider),
  );

  /// Runs [calculate] as [task]; [done] gets its result, [failed] clears the old one: old curves next
  /// to an error would look like the result of the new settings.
  Future<void> _run<T>(
    EmcTask task,
    String action,
    Future<T> Function() calculate, {
    required EmcState Function(EmcState s, T r) done,
    required EmcState Function(EmcState s) failed,
  }) async {
    if (state.running) return;
    final token = ++_token;
    state = state.copyWith(task: () => task, error: () => null);
    try {
      final r = await BackgroundRuns.guard(calculate());
      if (token != _token) return;
      state = done(state.copyWith(task: () => null), r);
    } catch (e, st) {
      if (token != _token) return;
      state = failed(state.copyWith(task: () => null));
      _failed(e, st, action);
    }
  }

  Future<T> _controlled<T>(Future<T> Function(RunControl control) f) async {
    final control = _control = RunControl();
    try {
      return await f(control);
    } finally {
      if (_control == control) _control = null;
      control.dispose();
    }
  }

  /// Calculates the emission of the circuit in the editor.
  Future<void> start() {
    final (:doc, :settings, :tAmbient) = _case;
    final inputs = emcInputs(doc, settings, tAmbient);
    // The calculation without the filter was for the circuit before the change.
    final same = state.inputs == inputs;
    return _run(
      EmcTask.emission,
      'conducted emission',
      () => _controlled(
        (control) => emissionAnalyse(
          schematic: doc,
          settings: settings,
          tAmbient: tAmbient,
          control: control,
        ),
      ),
      done: (s, r) => s.copyWith(
        result: () => (result: r, inputs: inputs),
        before: same ? null : () => null,
      ),
      failed: (s) => s.copyWith(result: () => null, before: () => null),
    );
  }

  /// Frequency response of the marked filter; the stability margin is for the operating point of the
  /// last calculation, if that is not out of date.
  Future<void> filterResponse() {
    final (:doc, :settings, :tAmbient) = _case;
    final now = emcInputs(doc, settings, tAmbient);
    final at = state.current(now);
    final inputs = state.responseInputs(now);
    return _run(
      EmcTask.response,
      'filter response',
      () => emissionFilterResponse(
        schematic: doc,
        settings: settings,
        supplyV: at?.supplyV,
        supplyP: at?.supplyP,
      ),
      done: (s, r) => s.copyWith(response: () => (value: r, inputs: inputs)),
      failed: (s) => s.copyWith(response: () => null),
    );
  }

  void setDesign(FilterDesignDto design) =>
      state = state.copyWith(design: design);

  /// Designs a filter with [EmcState.design]; [adoptFilter] draws it.
  Future<void> designFilter() {
    final (:doc, :settings, :tAmbient) = _case;
    final design = state.design ?? emissionFilterDesignNew();
    return _run(
      EmcTask.design,
      'design filter',
      () => _controlled(
        (control) => emissionFilterDesign(
          schematic: doc,
          settings: settings,
          design: design,
          tAmbient: tAmbient,
          control: control,
        ),
      ),
      done: (s, r) => s.copyWith(
        proposal: () => (value: r, inputs: emcInputs(doc, settings, tAmbient)),
      ),
      failed: (s) => s.copyWith(proposal: () => null),
    );
  }

  void dropProposal() => state = state.copyWith(proposal: () => null);

  /// Draws the filter of [EmcState.proposal]; its calculation becomes the shown one, next to the one
  /// without a filter.
  void adoptFilter() {
    final p = state.proposal?.value;
    if (p == null) return;
    // The other settings may have changed since the design.
    final present = _case.settings;
    final settings = withEmc(
      present,
      radiatedSettingsKeep(emcJson: p.settings.emcJson, from: present.emcJson),
    );
    _adopt(p.schematic, settings);
    final inputs = emcInputs(
      p.schematic,
      settings,
      ref.read(emcAmbientProvider),
    );
    state = state.copyWith(
      proposal: () => null,
      before: () => p.before,
      result: () => (result: p.after, inputs: inputs),
      response: () => (
        value: p.response,
        // Its operating point is that without the filter, almost the same.
        inputs: (inputs, p.after.supplyV, p.after.supplyP),
      ),
      error: () => null,
    );
  }

  void removeBefore() => state = state.copyWith(before: () => null);

  /// Marks the nets [line1] and [line2] as the converter side of the filter. A list of its parts
  /// stays as long as the schematic has all of them.
  void setFilter(String line1, String line2) {
    final s = ref.read(emcSettingsProvider);
    final names = {
      for (final x in ref.read(schematicProvider).doc.symbols) x.name,
    };
    final parts = s.filter?.parts ?? const <String>[];
    setSettings(
      s.with_(
        filter: () => EmcFilterDto(
          line1: line1,
          line2: line2,
          parts: parts.every(names.contains) ? parts : const [],
        ),
      ),
    );
  }

  /// Calculates levels and losses for all gate resistances [rGOn] (Ω) and frequencies [fSw] (Hz).
  Future<void> compareLosses(List<double> rGOn, List<double> fSw) {
    final (:doc, :settings, :tAmbient) = _case;
    return _run(
      EmcTask.tradeOff,
      'emission against losses',
      () async {
        final control = _count = FieldControl();
        try {
          return await emissionTradeOff(
            schematic: doc,
            settings: settings,
            values: TradeOffSettingsDto(
              rGOn: Float64List.fromList(rGOn),
              fSw: Float64List.fromList(fSw),
            ),
            tAmbient: tAmbient,
            control: control,
          );
        } finally {
          if (_count == control) _count = null;
          control.dispose();
        }
      },
      done: (s, r) => s.copyWith(
        tradeOff: () => (value: r, inputs: emcInputs(doc, settings, tAmbient)),
      ),
      failed: (s) => s.copyWith(tradeOff: () => null),
    );
  }

  /// Puts the gate resistances and the frequency of [point] into the circuit.
  void adoptPoint(TradeOffPointDto point) {
    final (:doc, :settings, tAmbient: _) = _case;
    try {
      final c = emissionApplyTradeOff(
        schematic: doc,
        settings: settings,
        point: point,
      );
      _adopt(c.schematic, c.settings);
      state = state.copyWith(error: () => null);
    } catch (e, st) {
      _failed(e, st, 'apply values');
    }
  }

  /// Shows [doc] with [settings] in the editor and in the project linked to it. The editor can undo
  /// the drawing.
  void _adopt(SchematicDto doc, SchematicSimDto settings) {
    final run = ref.read(schematicRunProvider);
    // The project first: one undo step there for both.
    ref
        .read(schematicProjectLinkProvider)
        .syncEditorToProject(doc: doc, settings: settings);
    ref.read(schematicProvider.notifier).commit(doc);
    ref.read(schematicRunProvider.notifier).set(run.withSettings(settings));
  }

  RunProgress? get progress => state.running ? _control?.progress : null;

  /// Finished and all points of [compareLosses].
  (int, int)? get points {
    final p = _count?.progress;
    return p == null ? null : (p.step.toInt(), p.steps.toInt());
  }

  /// Drops the running calculation.
  void cancel() {
    if (!state.running) return;
    _token++;
    _control?.cancel();
    _count?.cancel();
    state = state.copyWith(task: () => null);
  }
}

extension EmcSettingsCopy on EmcSettingsDto {
  EmcSettingsDto with_({
    List<String>? limits,
    List<EmissionLimitDto>? ownLimits,
    EmcEdgesDto? Function()? edges,
    int? settlePeriods,
    EmcFilterDto? Function()? filter,
  }) => EmcSettingsDto(
    limits: limits ?? this.limits,
    ownLimits: ownLimits ?? this.ownLimits,
    edges: edges == null ? this.edges : edges(),
    settlePeriods: settlePeriods ?? this.settlePeriods,
    filter: filter == null ? this.filter : filter(),
  );
}

extension EmcEdgesCopy on EmcEdgesDto {
  EmcEdgesDto with_({
    double? tDead,
    double? tJ,
    double? lStray,
    GateDriveDto? drive,
    DetailedDeviceDto? device,
    List<String>? ownDevices,
    EmcIgbtDto? igbt,
    List<String>? ownIgbts,
    double? Function()? rTh,
  }) => EmcEdgesDto(
    tDead: tDead ?? this.tDead,
    tJ: tJ ?? this.tJ,
    lStray: lStray ?? this.lStray,
    drive: drive ?? this.drive,
    device: device ?? this.device,
    ownDevices: ownDevices ?? this.ownDevices,
    igbt: igbt ?? this.igbt,
    ownIgbts: ownIgbts ?? this.ownIgbts,
    rTh: rTh == null ? this.rTh : rTh(),
  );
}

extension FilterDesignCopy on FilterDesignDto {
  FilterDesignDto with_({
    double? reserve,
    int? Function()? stages,
    bool? byLeakage,
    double? leakageI,
    double? leakageV,
    double? leakageF,
    double? cYMax,
    double? cX,
    double? leakageRatio,
    String? material,
    double? rChoke,
    double? cPar,
    double? qSelf,
    double? esrX,
    double? eslX,
    double? esrY,
    double? eslY,
    bool? damping,
  }) => FilterDesignDto(
    reserve: reserve ?? this.reserve,
    stages: stages == null ? this.stages : stages(),
    byLeakage: byLeakage ?? this.byLeakage,
    leakageI: leakageI ?? this.leakageI,
    leakageV: leakageV ?? this.leakageV,
    leakageF: leakageF ?? this.leakageF,
    cYMax: cYMax ?? this.cYMax,
    cX: cX ?? this.cX,
    leakageRatio: leakageRatio ?? this.leakageRatio,
    material: material ?? this.material,
    rChoke: rChoke ?? this.rChoke,
    cPar: cPar ?? this.cPar,
    qSelf: qSelf ?? this.qSelf,
    esrX: esrX ?? this.esrX,
    eslX: eslX ?? this.eslX,
    esrY: esrY ?? this.esrY,
    eslY: eslY ?? this.eslY,
    damping: damping ?? this.damping,
  );
}

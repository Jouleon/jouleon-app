// State of the Bode view (jouleon/jouleon#427): the settings, which are stored with the circuit
// (`SchematicSimDto.frequencyJson`), and the last calculation. The circuit is the one of the schematic
// editor. Every value comes from Rust (jouleon-ffi `frequency`); no physics here.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../error_log.dart';
import '../../messages.dart';
import '../../platform_android.dart';
import '../../rust/api.dart';
import '../../rust/frequency.dart';
import '../project/project_controller.dart';
import '../schematic/circuit_controller.dart';
import '../schematic/schematic_controller.dart';
import '../schematic/schematic_project.dart';
import '../schematic/schematic_run.dart';

/// The settings of the circuit in the editor, starting ones if it has none.
final frequencySettingsProvider = Provider<FrequencySettingsDto>((ref) {
  final doc = ref.watch(schematicProvider.select((s) => s.doc));
  final settings = ref.watch(schematicRunProvider.select((s) => s.settings));
  try {
    return frequencySettingsFromJson(schematic: doc, settings: settings);
  } catch (_) {
    // Settings that Rust does not take, e.g. of a file edited by hand.
    return frequencySettingsFromJson(
      schematic: doc,
      settings: withFrequency(settings, null),
    );
  }
});

/// The outputs of the controller that take a test signal; empty without a controller that is on.
final frequencyLoopOutputsProvider = Provider<List<ControllerOutput>>((ref) {
  final json = ref.watch(schematicRunProvider.select((s) => s.controllerJson));
  if (json == null) return const [];
  try {
    final c = CircuitController.parse(json);
    return [
      if (c.enabled)
        for (final o in c.outputs)
          if (o.kind.type != 'state') o,
    ];
  } catch (_) {
    return const [];
  }
});

/// The open project if the editor shows its circuit: the library parts and the cooling count.
final _frequencyProjectProvider = Provider<ProjectDto?>(
  (ref) => ref.watch(schematicLinkedProvider)
      ? ref.watch(projectProvider.select((s) => s.project))
      : null,
);

/// What a calculation now would depend on, to compare: a different one means that the result is out of
/// date.
final frequencyInputsProvider = Provider<Object>((ref) {
  final doc = ref.watch(schematicProvider.select((s) => s.doc));
  final s = ref.watch(schematicRunProvider.select((s) => s.settings));
  final p = ref.watch(_frequencyProjectProvider);
  return (
    doc,
    (s.analysis, s.tStop, s.hMax, s.period, s.dcStart),
    (s.controllerJson, s.frequencyJson),
    (p?.parts, p?.thermal, p?.componentsJson),
    p?.study.circuit?.junctionTemperature,
  );
});

/// The last calculation.
class FrequencyState {
  const FrequencyState({
    this.running = false,
    this.error,
    this.draft,
    this.result,
    this.inputs,
  });

  final bool running;

  /// Why the last action failed.
  final String? error;

  /// Settings with a value that Rust refused: shown, with [error], but neither stored nor calculated.
  final FrequencySettingsDto? draft;
  final FrequencyRunDto? result;

  /// What [result] was calculated from ([frequencyInputsProvider]).
  final Object? inputs;
}

final frequencyProvider = NotifierProvider<FrequencyController, FrequencyState>(
  FrequencyController.new,
);

class FrequencyController extends Notifier<FrequencyState> {
  RunControl? _control;
  int _token = 0;

  @override
  FrequencyState build() {
    ref.onDispose(() {
      _token++;
      _control?.cancel();
    });
    // Another drawing: the last result does not apply.
    ref.listen(schematicProvider.select((s) => s.documentId), (_, _) {
      cancel();
      state = const FrequencyState();
    });
    // Other stored settings, e.g. from the assistant: the draft is out of date.
    ref.listen(schematicRunProvider.select((s) => s.settings.frequencyJson), (
      _,
      _,
    ) {
      if (state.draft != null) {
        state = FrequencyState(result: state.result, inputs: state.inputs);
      }
    });
    return const FrequencyState();
  }

  /// With a [draft] the last result stays.
  void _failed(Object e, StackTrace st, {FrequencySettingsDto? draft}) {
    final keep = draft != null;
    ErrorReporter.instance.reportFfi(e, st, 'frequency response');
    state = FrequencyState(
      error: localizedError(e),
      draft: draft,
      result: keep ? state.result : null,
      inputs: keep ? state.inputs : null,
    );
  }

  /// Stores [settings] with the circuit. With a value out of range they stay a draft until the next change
  /// makes them valid, e.g. a range that moves upwards: first its start, then its end.
  void setSettings(FrequencySettingsDto settings) {
    final run = ref.read(schematicRunProvider);
    try {
      final next = withFrequency(
        run.settings,
        frequencySettingsToJson(settings: settings),
      );
      ref.read(schematicRunProvider.notifier).set(run.withSettings(next));
      // The schematic editor does the same while it is open.
      ref
          .read(schematicProjectLinkProvider)
          .syncEditorToProject(settings: next);
      if (state.error != null) {
        state = FrequencyState(result: state.result, inputs: state.inputs);
      }
    } catch (e, st) {
      _failed(e, st, draft: settings);
    }
  }

  /// Calculates the frequency response of the circuit in the editor.
  Future<void> start() async {
    // With a draft the message says what is wrong.
    if (state.running || state.draft != null) return;
    final token = ++_token;
    final inputs = ref.read(frequencyInputsProvider);
    final control = _control = RunControl();
    state = FrequencyState(
      running: true,
      result: state.result,
      inputs: state.inputs,
    );
    try {
      final settings = withFrequency(
        ref.read(schematicRunProvider).settings,
        frequencySettingsToJson(settings: ref.read(frequencySettingsProvider)),
      );
      final r = await BackgroundRuns.guard(
        frequencyAnalyse(
          schematic: ref.read(schematicProvider).doc,
          settings: settings,
          project: ref.read(_frequencyProjectProvider),
          control: control,
        ),
      );
      if (token != _token) return;
      state = FrequencyState(result: r, inputs: inputs);
    } catch (e, st) {
      if (token == _token) _failed(e, st);
    } finally {
      if (_control == control) _control = null;
      control.dispose();
    }
  }

  RunProgress? get progress => state.running ? _control?.progress : null;

  /// Drops the running calculation.
  void cancel() {
    if (!state.running) return;
    _token++;
    _control?.cancel();
    state = FrequencyState(result: state.result, inputs: state.inputs);
  }
}

extension FrequencySettingsCopy on FrequencySettingsDto {
  FrequencySettingsDto with_({
    double? fMin,
    double? fMax,
    int? points,
    FrequencyQuantityDto? quantity,
    SmallSignalDto? input,
    String? source,
    List<String>? gates,
    bool? periodStart,
    List<String>? outputs,
    String? at,
    String? loopOutput,
    double? amplitude,
    double? Function()? tSettle,
  }) => FrequencySettingsDto(
    fMin: fMin ?? this.fMin,
    fMax: fMax ?? this.fMax,
    points: points ?? this.points,
    quantity: quantity ?? this.quantity,
    input: input ?? this.input,
    source: source ?? this.source,
    gates: gates ?? this.gates,
    periodStart: periodStart ?? this.periodStart,
    outputs: outputs ?? this.outputs,
    at: at ?? this.at,
    loopOutput: loopOutput ?? this.loopOutput,
    amplitude: amplitude ?? this.amplitude,
    tSettle: tSettle == null ? this.tSettle : tSettle(),
  );
}

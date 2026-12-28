// State of the estimate of the radiated emission on the EMC view. Its settings are a part of those of
// the circuit (`SchematicSimDto.emcJson`); every level comes from Rust (jouleon-ffi `radiated`), no
// physics here.
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../error_log.dart';
import '../../messages.dart';
import '../../platform_android.dart';
import '../../rust/api.dart' show RunControl, RunProgress;
import '../../rust/radiated.dart';
import '../../rust/schematic.dart' show SchematicDto, SchematicSimDto;
import '../schematic/circuit_controller.dart' show withEmc;
import '../schematic/schematic_controller.dart';
import '../schematic/schematic_project.dart';
import '../schematic/schematic_run.dart';
import 'emc_controller.dart' show EmcFile, emcFilePickerProvider, emcInputs;

/// Most cables and loops (`jouleon_io::emc::MAX_SOURCES`).
const maxRadiatedSources = 8;

/// The estimate of the radiated emission in [emcJson], as text to compare; `null`: none. The last answer
/// is kept: every change of the run asks again, and a measured current can be long.
String? radiatedPart(String? emcJson) {
  if (emcJson == null || !emcJson.contains('"radiated"')) return null;
  if (_lastPart case (final of, final answer)? when of == emcJson) {
    return answer;
  }
  final part = (jsonDecode(emcJson) as Map<String, dynamic>)['radiated'];
  final answer = part == null ? null : jsonEncode(part);
  _lastPart = (emcJson, answer);
  return answer;
}

(String, String?)? _lastPart;

/// What an estimate with [settings] depends on: with a current from the schematic also the circuit [doc].
Object? radiatedInputs(SchematicDto doc, SchematicSimDto settings) {
  final part = radiatedPart(settings.emcJson);
  return part != null && part.contains('"circuit":')
      ? (part, emcInputs(doc, settings, 0))
      : part;
}

/// The settings of the circuit in the editor.
final radiatedSettingsProvider = Provider<RadiatedSettingsDto>(
  (ref) => radiatedSettingsFromJson(
    emcJson: ref.watch(schematicRunProvider.select((s) => s.emcJson)),
  ),
);

/// The built-in limits.
final radiatedBuiltinLimitsProvider = Provider<List<RadiatedLimitDto>>(
  (ref) => radiatedLimitsBuiltin(),
);

/// What the diagram shows.
enum RadiatedView { allowed, current, field }

/// The last estimate and what is shown of it.
class RadiatedState {
  const RadiatedState({
    this.running = false,
    this.circuit = false,
    this.error,
    this.result,
    this.inputs,
    this.setup = 0,
    this.source,
    this.view = RadiatedView.allowed,
  });

  final bool running;

  /// The last calculation needs the circuit: it takes long, has a progress and can be stopped.
  final bool circuit;

  /// Why the last action failed.
  final String? error;
  final RadiatedResultDto? result;

  /// What [result] was calculated from ([radiatedInputs]).
  final Object? inputs;

  /// Index of the shown antenna setup.
  final int setup;

  /// Name of the shown source; `null`: the first one.
  final String? source;
  final RadiatedView view;

  RadiatedState copyWith({
    bool? running,
    bool? circuit,
    String? Function()? error,
    ({RadiatedResultDto result, Object? inputs})? Function()? result,
    int? setup,
    String? source,
    RadiatedView? view,
  }) {
    final r = result?.call();
    return RadiatedState(
      running: running ?? this.running,
      circuit: circuit ?? this.circuit,
      error: error == null ? this.error : error(),
      result: result == null ? this.result : r?.result,
      inputs: result == null ? inputs : r?.inputs,
      setup: setup ?? this.setup,
      source: source ?? this.source,
      view: view ?? this.view,
    );
  }
}

final radiatedProvider = NotifierProvider<RadiatedController, RadiatedState>(
  RadiatedController.new,
);

/// What a dialog has to add to a file: the factor of its frequencies to Hz or the transfer impedance of
/// the current probe in dBΩ. `null`: cancelled.
typedef AskNumber = Future<double?> Function();

class RadiatedController extends Notifier<RadiatedState> {
  int _token = 0;
  RunControl? _control;

  /// Counts the drawings: a dialog that was opened for another one changes nothing.
  int _drawing = 0;

  @override
  RadiatedState build() {
    ref.onDispose(() {
      _token++;
      _drawing++;
      _control?.cancel();
    });
    // Another drawing: nothing of the last one applies.
    ref.listen(schematicProvider.select((s) => s.documentId), (_, _) {
      _token++;
      _drawing++;
      _control?.cancel();
      state = RadiatedState(setup: state.setup);
    });
    return const RadiatedState();
  }

  void _failed(Object e, StackTrace st, String action) {
    ErrorReporter.instance.reportFfi(e, st, action);
    state = state.copyWith(error: () => localizedError(e));
  }

  /// Stores [settings] with the circuit; a value out of range is shown and changes nothing.
  void setSettings(RadiatedSettingsDto settings) {
    final run = ref.read(schematicRunProvider);
    try {
      final json = radiatedSettingsToJson(
        settings: settings,
        emcJson: run.emcJson,
      );
      final next = withEmc(run.settings, json);
      ref.read(schematicRunProvider.notifier).set(run.withSettings(next));
      ref
          .read(schematicProjectLinkProvider)
          .syncEditorToProject(settings: next);
      state = state.copyWith(error: () => null);
    } catch (e, st) {
      _failed(e, st, 'radiated emission settings');
    }
  }

  /// Adds a cable or a loop with the name [prefix] and a number.
  void addSource(RadiatedKind kind, String prefix) {
    final s = ref.read(radiatedSettingsProvider);
    final names = {for (final x in s.sources) x.name};
    var n = 1;
    while (names.contains('$prefix $n')) {
      n++;
    }
    setSettings(
      s.with_(
        sources: [
          ...s.sources,
          RadiatedSourceDto(
            name: '$prefix $n',
            kind: kind,
            // The cable of UN R10 and CISPR 25 at the bench; a loop of 10 cm².
            size: kind == RadiatedKind.cable ? 1.5 : 1e-3,
            route: RadiatedRoute.unknown,
            farEnd: RadiatedFarEnd.unknown,
          ),
        ],
      ),
    );
  }

  /// Replaces the source [index] by [source], or removes it.
  void setSource(int index, RadiatedSourceDto? source) {
    final s = ref.read(radiatedSettingsProvider);
    setSettings(
      s.with_(
        sources: [
          for (final (k, x) in s.sources.indexed)
            if (k != index) x else ?source,
        ],
      ),
    );
  }

  /// Reads a file with [read]; [askUnit] and [askProbe] give what it does not name.
  Future<T?> _read<T>(
    T Function(EmcFile file, double? unit, double? probe) read, {
    required AskNumber askUnit,
    AskNumber? askProbe,
  }) async {
    final file = await ref.read(emcFilePickerProvider)();
    if (file == null) return null;
    double? unit, probe;
    while (true) {
      try {
        return read(file, unit, probe);
      } catch (e) {
        if (unit == null &&
            '$e'.contains('does not name the unit of the frequency')) {
          unit = await askUnit();
          if (unit == null) return null;
        } else if (probe == null &&
            askProbe != null &&
            '$e'.contains(
              'enter the transfer impedance of the current probe',
            )) {
          probe = await askProbe();
          if (probe == null) return null;
        } else {
          rethrow;
        }
      }
    }
  }

  /// Gives the source [index] the current of a file. With several columns [choose] picks one of their
  /// names, by index.
  Future<void> loadCurrent(
    int index, {
    required AskNumber askUnit,
    required AskNumber askProbe,
    required Future<int?> Function(List<String> names) choose,
  }) async {
    final name = ref.read(radiatedSettingsProvider).sources[index].name;
    final drawing = _drawing;
    try {
      final currents = await _read(
        (file, unit, probe) =>
            radiatedCurrentsFromCsv(text: file.text, fUnit: unit, probe: probe),
        askUnit: askUnit,
        askProbe: askProbe,
      );
      if (currents == null || currents.isEmpty) return;
      final k = currents.length == 1
          ? 0
          : await choose([for (final c in currents) c.name]);
      if (k == null || drawing != _drawing) return;
      // The list may have changed while a dialog was open.
      final sources = ref.read(radiatedSettingsProvider).sources;
      final at = sources.indexWhere((s) => s.name == name);
      if (at < 0) return;
      final read = currents[k];
      setSource(
        at,
        sources[at].with_(
          current: () => RadiatedCurrentDto(
            name: '',
            detector: read.detector,
            f: read.f,
            level: read.level,
          ),
          circuit: () => null,
        ),
      );
    } catch (e, st) {
      _failed(e, st, 'read current');
    }
  }

  /// Adds an own limit for the distance [setup] from a table; one of the same name and distance is
  /// replaced.
  Future<void> loadLimit(
    RadiatedSetupDto setup, {
    required AskNumber askUnit,
  }) async {
    final drawing = _drawing;
    try {
      final l = await _read((file, unit, _) {
        final dot = file.name.lastIndexOf('.');
        return radiatedLimitFromTable(
          text: file.text,
          name: dot > 0 ? file.name.substring(0, dot) : file.name,
          at: setup,
          fUnit: unit,
        );
      }, askUnit: askUnit);
      if (l == null || drawing != _drawing) return;
      final s = ref.read(radiatedSettingsProvider);
      setSettings(
        s.with_(
          ownLimits: [
            for (final o in s.ownLimits)
              if (o.id != l.id || o.setup != l.setup) o,
            l,
          ],
        ),
      );
    } catch (e, st) {
      _failed(e, st, 'read limit');
    }
  }

  void removeOwnLimit(RadiatedLimitDto limit) {
    final s = ref.read(radiatedSettingsProvider);
    setSettings(
      s.with_(
        ownLimits: [
          for (final o in s.ownLimits)
            if (o != limit) o,
        ],
      ),
    );
  }

  void setLimit(String id, bool on) {
    final s = ref.read(radiatedSettingsProvider);
    setSettings(
      s.with_(
        limits: [
          for (final x in s.limits)
            if (x != id) x,
          if (on) id,
        ],
      ),
    );
  }

  void showSetup(int index) => state = state.copyWith(setup: index);
  void showSource(String name) => state = state.copyWith(source: name);
  void showView(RadiatedView view) => state = state.copyWith(view: view);

  /// Calculates the estimate.
  Future<void> start() async {
    if (state.running) return;
    final settings = ref.read(schematicRunProvider).settings;
    if (settings.emcJson == null) return;
    final doc = ref.read(schematicProvider).doc;
    final inputs = radiatedInputs(doc, settings);
    final token = ++_token;
    final control = _control = RunControl();
    state = state.copyWith(
      running: true,
      circuit: ref
          .read(radiatedSettingsProvider)
          .sources
          .any((s) => s.circuit != null),
      error: () => null,
    );
    try {
      final r = await BackgroundRuns.guard(
        radiatedAnalyse(schematic: doc, settings: settings, control: control),
      );
      if (token != _token) return;
      state = state.copyWith(
        running: false,
        result: () => (result: r, inputs: inputs),
      );
    } catch (e, st) {
      if (token != _token) return;
      state = state.copyWith(running: false, result: () => null);
      _failed(e, st, 'radiated emission');
    } finally {
      if (_control == control) _control = null;
      control.dispose();
    }
  }

  /// Progress of the calculation of the circuit.
  RunProgress? get progress => state.running ? _control?.progress : null;

  /// Drops the running calculation.
  void cancel() {
    if (!state.running) return;
    _token++;
    _control?.cancel();
    state = state.copyWith(running: false);
  }
}

extension RadiatedSettingsCopy on RadiatedSettingsDto {
  RadiatedSettingsDto with_({
    List<RadiatedSourceDto>? sources,
    List<String>? limits,
    List<RadiatedLimitDto>? ownLimits,
  }) => RadiatedSettingsDto(
    sources: sources ?? this.sources,
    setups: setups,
    limits: limits ?? this.limits,
    ownLimits: ownLimits ?? this.ownLimits,
  );
}

extension RadiatedSourceCopy on RadiatedSourceDto {
  RadiatedSourceDto with_({
    String? name,
    double? size,
    double? Function()? height,
    RadiatedRoute? route,
    RadiatedFarEnd? farEnd,
    RadiatedCurrentDto? Function()? current,
    RadiatedCircuitDto? Function()? circuit,
  }) => RadiatedSourceDto(
    name: name ?? this.name,
    kind: kind,
    size: size ?? this.size,
    height: height == null ? this.height : height(),
    route: route ?? this.route,
    farEnd: farEnd ?? this.farEnd,
    current: current == null ? this.current : current(),
    circuit: circuit == null ? this.circuit : circuit(),
  );
}

// State of the EMC view: the settings, which are stored with the circuit
// (`SchematicSimDto.emcJson`), the last calculation and a measured curve to compare with. The
// circuit is the one of the schematic editor. Every level comes from Rust (jouleon-ffi `emc`); no
// physics here.
import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../error_log.dart';
import '../../file_limits.dart';
import '../../messages.dart';
import '../../platform_android.dart';
import '../../rust/api.dart';
import '../../rust/detail.dart';
import '../../rust/emc.dart';
import '../../rust/schematic.dart';
import '../schematic/circuit_controller.dart' show withEmc;
import '../schematic/schematic_controller.dart';
import '../schematic/schematic_project.dart';
import '../schematic/schematic_run.dart';
import '../switching/detailed_devices.dart';
import '../switching/switching_controller.dart';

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

/// The last calculation, the measured curve and what the chart shows.
class EmcState {
  const EmcState({
    this.running = false,
    this.error,
    this.result,
    this.inputs,
    this.measurement,
    this.measurementName = '',
    this.traces = const {EmissionTrace.line1, EmissionTrace.line2},
  });

  final bool running;

  /// Why the last action failed.
  final String? error;
  final EmissionResultDto? result;

  /// What [result] was calculated from ([emcInputs]).
  final Object? inputs;

  /// Curves of a measured file and its name. They stay on this device and are not stored.
  final EmissionMeasurementDto? measurement;
  final String measurementName;

  /// The calculated curves in the chart.
  final Set<EmissionTrace> traces;

  EmcState copyWith({
    bool? running,
    String? Function()? error,
    ({EmissionResultDto result, Object inputs})? Function()? result,
    ({EmissionMeasurementDto curves, String name})? Function()? measurement,
    Set<EmissionTrace>? traces,
  }) {
    final r = result?.call();
    final m = measurement?.call();
    return EmcState(
      running: running ?? this.running,
      error: error == null ? this.error : error(),
      result: result == null ? this.result : r?.result,
      inputs: result == null ? inputs : r?.inputs,
      measurement: measurement == null ? this.measurement : m?.curves,
      measurementName: measurement == null ? measurementName : m?.name ?? '',
      traces: traces ?? this.traces,
    );
  }
}

/// Everything the calculation depends on, to compare: a different one now means that the result is
/// out of date.
Object emcInputs(SchematicDto doc, SchematicSimDto settings) =>
    (doc, settings.emcJson, settings.controllerJson);

final emcProvider = NotifierProvider<EmcController, EmcState>(
  EmcController.new,
);

class EmcController extends Notifier<EmcState> {
  RunControl? _control;
  int _token = 0;

  @override
  EmcState build() {
    ref.onDispose(() {
      _token++;
      _control?.cancel();
    });
    // Another drawing: nothing of the last one applies.
    ref.listen(schematicProvider.select((s) => s.documentId), (_, _) {
      cancel();
      state = EmcState(traces: state.traces);
    });
    return const EmcState();
  }

  void setTraces(Set<EmissionTrace> traces) =>
      state = state.copyWith(traces: traces);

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

  /// Real edges with the MOSFET and the gate drive of the view "Switching edge", or ideal
  /// switches.
  void setRealEdges(bool real) {
    final s = ref.read(emcSettingsProvider);
    if (real == (s.edges != null)) return;
    EmcEdgesDto? edges;
    if (real) {
      final from = ref.read(switchingProvider);
      final device = ref
          .read(switchingProvider.notifier)
          .device(ref.read(detailedDeviceChoicesProvider));
      if (device == null) return;
      edges = EmcEdgesDto(
        tDead: from.tDead,
        tJ: from.tJ,
        lStray: from.lStray,
        drive: from.drive,
        device: device,
        ownDevices: const [],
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

  /// Calculates the emission of the circuit in the editor.
  Future<void> start() async {
    if (state.running) return;
    final doc = ref.read(schematicProvider).doc;
    final settings = ref.read(schematicRunProvider).settings;
    final token = ++_token;
    final control = _control = RunControl();
    state = state.copyWith(running: true, error: () => null);
    try {
      final r = await BackgroundRuns.guard(
        emissionAnalyse(schematic: doc, settings: settings, control: control),
      );
      if (token != _token) return;
      state = state.copyWith(
        running: false,
        result: () => (result: r, inputs: emcInputs(doc, settings)),
      );
    } catch (e, st) {
      if (token != _token) return;
      // The old curves next to an error would look like the result of the new settings.
      state = state.copyWith(running: false, result: () => null);
      _failed(e, st, 'conducted emission');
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
    state = state.copyWith(running: false);
  }
}

extension EmcSettingsCopy on EmcSettingsDto {
  EmcSettingsDto with_({
    List<String>? limits,
    List<EmissionLimitDto>? ownLimits,
    EmcEdgesDto? Function()? edges,
    int? settlePeriods,
  }) => EmcSettingsDto(
    limits: limits ?? this.limits,
    ownLimits: ownLimits ?? this.ownLimits,
    edges: edges == null ? this.edges : edges(),
    settlePeriods: settlePeriods ?? this.settlePeriods,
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
  }) => EmcEdgesDto(
    tDead: tDead ?? this.tDead,
    tJ: tJ ?? this.tJ,
    lStray: lStray ?? this.lStray,
    drive: drive ?? this.drive,
    device: device ?? this.device,
    ownDevices: ownDevices ?? this.ownDevices,
  );
}

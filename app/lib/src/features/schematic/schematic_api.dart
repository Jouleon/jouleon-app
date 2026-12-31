// Bridge calls of the schematic editor (jouleon-ffi `schematic` module) and its file access.
//
// Pin positions, parameter lists, default symbols, validation, file formats and the
// simulation all come from Rust; Dart only caches the pin positions per symbol placement.
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../file_limits.dart';
import '../../platform_android.dart';
import '../../save_file.dart';
import '../../rust/api.dart';
import '../../rust/schematic.dart';
import '../../../l10n/l10n.dart';

/// The Rust calls of the editor.
class SchematicApi {
  SchematicApi();

  final Map<(SchematicSymbolKind, int, int, int, bool), List<GridPointDto>>
  _pins = {};
  final Map<SchematicSymbolKind, List<SchematicPinDto>> _offsets = {};
  final Map<(SchematicSymbolKind, SourceWaveformKind?), List<SchematicParamDef>>
  _defs = {};
  List<SchematicSymbolKind>? _kinds;

  /// Absolute pin positions of [s] in grid units, in terminal order
  /// (`schematic_symbol_pins`).
  List<GridPointDto> pins(SchematicSymbolDto s) => _pins.putIfAbsent(
    (s.kind, s.x, s.y, s.rotation, s.mirror),
    () => schematicSymbolPins(
      kind: s.kind,
      x: s.x,
      y: s.y,
      rotation: s.rotation,
      mirror: s.mirror,
    ),
  );

  /// Pin offsets of [kind] at rotation 0 (`schematic_pin_offsets`), for drawing the leads.
  List<SchematicPinDto> pinOffsets(SchematicSymbolKind kind) =>
      _offsets.putIfAbsent(kind, () => schematicPinOffsets(kind: kind));

  /// Editable parameters of [kind] (for a source with [waveform]).
  List<SchematicParamDef> paramDefs(
    SchematicSymbolKind kind,
    SourceWaveformKind? waveform,
  ) => _defs.putIfAbsent((
    kind,
    waveform,
  ), () => schematicParamDefs(kind: kind, waveform: waveform));

  /// Parameters of [symbol] that a sweep can change, each with its SI unit (empty for a
  /// dimensionless one).
  List<(String, String)> sweepParameters(SchematicSymbolDto symbol) {
    final units = schematicSweepUnits(symbol: symbol);
    return [
      for (final (i, key) in schematicSweepParameters(symbol: symbol).indexed)
        (key, units[i]),
    ];
  }

  /// Every symbol kind in palette order.
  List<SchematicSymbolKind> get kinds => _kinds ??= schematicSymbolKinds();

  /// New symbol with default values and a free name.
  SchematicSymbolDto newSymbol(
    SchematicSymbolKind kind,
    int x,
    int y,
    List<String> taken,
  ) => schematicNewSymbol(kind: kind, x: x, y: y, takenNames: taken);

  /// [s] with the source time function [w].
  SchematicSymbolDto withWaveform(SchematicSymbolDto s, SourceWaveformKind w) =>
      schematicSymbolWithWaveform(symbol: s, waveform: w);

  List<SchematicDiagnosticDto> validate(SchematicDto d) =>
      schematicValidate(schematic: d);

  /// Net index of every wire, pin and junction (`schematic_nets`).
  SchematicNetsDto nets(SchematicDto d) => schematicNets(schematic: d);

  SchematicDto fromJson(String json) => schematicFromJson(json: json);
  String toJson(SchematicDto d) => schematicToJson(schematic: d);
  SchematicDto fromSpice(String text) => schematicFromSpice(text: text);
  String toSpice(SchematicDto d) => schematicToSpice(schematic: d);
  double? defaultPeriod(SchematicDto d) => schematicDefaultPeriod(schematic: d);

  /// Keys of the ready-made controllers.
  late final List<String> controllerTemplates = schematicControllerTemplates();

  /// The ready-made controller [template], connected to [d], as `controllerJson`.
  String newController(SchematicDto d, String template) =>
      schematicNewController(schematic: d, template: template);

  /// The first fault of a controller; `null` if it can run.
  ControllerIssueDto? checkController(SchematicDto d, String json) =>
      schematicControllerCheck(schematic: d, controllerJson: json);

  /// Signals a controller can measure, switches it can set.
  List<String> controllerSignals(SchematicDto d) =>
      schematicControllerSignals(schematic: d);
  List<String> controllerGates(SchematicDto d) =>
      schematicControllerGates(schematic: d);

  /// Starts a simulation; [control] cancels it and reports progress. [tAmbient] in °C counts for a
  /// thermal network without semiconductor.
  Future<SchematicRunDto> simulate(
    SchematicDto d,
    SchematicSimDto settings,
    RunControl control, {
    double tAmbient = defaultTAmbient,
  }) => schematicSimulate(
    schematic: d,
    settings: settings,
    tAmbient: tAmbient,
    control: control,
  );

  /// Ambient temperature in °C of a schematic without a project.
  static const double defaultTAmbient = 25;

  /// What heats the thermal network of [d].
  ThermalNetworkUse thermalUse(SchematicDto d) =>
      schematicThermalUse(schematic: d);

  /// End time in s after which a thermal network without semiconductor has reached its steady state;
  /// `null` for another schematic.
  double? heatingEndTime(SchematicDto d) =>
      schematicHeatingEndTime(schematic: d);
}

final schematicApiProvider = Provider<SchematicApi>((ref) => SchematicApi());

/// Kind of file of the editor's dialogs.
enum SchematicFileKind { schematic, spice, csv }

/// Type filter of the file dialogs for [kind].
XTypeGroup schematicFileTypeGroup(SchematicFileKind kind) => switch (kind) {
  SchematicFileKind.schematic => XTypeGroup(
    label: currentL10n.schematicFileTypeSchematic,
    extensions: const ['jsch.json', 'json'],
  ),
  SchematicFileKind.spice => XTypeGroup(
    label: currentL10n.schematicFileTypeSpice,
    extensions: const ['cir', 'net', 'sp', 'spice', 'txt'],
  ),
  SchematicFileKind.csv => const XTypeGroup(label: 'CSV', extensions: ['csv']),
};

/// Open/save dialogs and file contents of the schematic editor. Tests inject a fake.
abstract class SchematicFileSystem {
  /// Asks for a file of [kind] to open; `null` if cancelled.
  Future<String?> pickOpen(SchematicFileKind kind);

  /// Asks where to save a file of [kind]; `null` if cancelled.
  Future<String?> pickSave(
    SchematicFileKind kind, {
    required String suggestedName,
  });

  Future<String> read(String path);
  Future<void> write(String path, String contents);
}

/// Native dialogs (`file_selector`) and the local file system.
class LocalSchematicFileSystem implements SchematicFileSystem {
  const LocalSchematicFileSystem();

  @override
  Future<String?> pickOpen(SchematicFileKind kind) async => Platform.isAndroid
      ? AndroidPlatform.openDocument()
      : (await openFile(acceptedTypeGroups: [schematicFileTypeGroup(kind)]))
            ?.path;

  @override
  Future<String?> pickSave(
    SchematicFileKind kind, {
    required String suggestedName,
  }) async => Platform.isAndroid
      ? AndroidPlatform.createDocument(
          suggestedName,
          'application/octet-stream',
        )
      : (await getSaveLocation(
          suggestedName: suggestedName,
          acceptedTypeGroups: [schematicFileTypeGroup(kind)],
        ))?.path;

  @override
  Future<String> read(String path) => readTextFileLimited(path);

  @override
  Future<void> write(String path, String contents) =>
      writeTextFile(path, contents);
}

final schematicFileSystemProvider = Provider<SchematicFileSystem>(
  (ref) => const LocalSchematicFileSystem(),
);

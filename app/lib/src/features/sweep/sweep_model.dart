// Unified sweep (#286): the sweep targets of a project (parameter registry), editing helpers
// of the project's `sweep` section and the run controller shared by the project page, the
// optimizer page, the own-circuit page and the plot tab.
//
// No physics here: every point is computed in Rust (`project_sweep_grid_controlled`, the
// project sweep of `jouleon-io`); this file only builds the request and keeps the result.
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../rust/api.dart';
import '../../rust/optimizer.dart';
import '../../rust/params.dart';
import '../../rust/schematic.dart';
import '../../units.dart';
import '../project/circuit_parts.dart'
    show circuitSweepTargets, sweepTargetLabel;
import '../project/project_controller.dart';
import '../results/results_format.dart';
import '../results/results_providers.dart';
import '../schematic/schematic_api.dart';
import '../studies/study_run.dart';
import '../studies/study_widgets.dart';
import '../../../l10n/l10n.dart';

/// Largest number of axes of a sweep.
const maxSweepAxes = 3;

/// Largest number of grid points the panel starts (the whole grid).
const maxSweepGridPoints = 20000;

/// Where a [SweepPanel] sits; decides the default axes and whether the optimizer's objective
/// and constraints are added to the outputs.
enum SweepPanelKind { project, optimizer, circuit }

/// One thing a sweep axis can change: a project parameter (template studies) or an
/// own-circuit key `symbol.key` (empty symbol: `t_ambient` / `t_j`).
class SweepTargetOption {
  const SweepTargetOption({
    this.parameter,
    this.symbol = '',
    this.key = '',
    required this.label,
    required this.unit,
    this.isInteger = false,
  });

  final ProjectParameterDto? parameter;
  final String symbol;
  final String key;

  /// Display name for the picker and the axis label.
  final String label;

  /// SI unit (`°C` for temperatures, empty if dimensionless).
  final String unit;

  /// `true` for an integer parameter (turns).
  final bool isInteger;

  /// Identity of the target (picker value).
  String get id =>
      parameter != null ? 'p:${parameter!.name}' : 'c:$symbol.$key';

  bool matches(SweepAxisDto a) => parameter != null
      ? a.parameter == parameter
      : a.parameter == null && a.symbol == symbol && a.key == key;

  /// Formats [v] in the target's unit.
  String format(double v) {
    if (isInteger) return v.round().toString();
    if (unit == '°C') return formatCelsius(v);
    return formatSiAny(v, unit);
  }

  /// Axis label with unit.
  String get axisLabel => unit.isEmpty ? label : '$label [$unit]';
}

/// The sweep targets of [file]: the symbol parameters of an own circuit (with the project-level
/// temperatures first), otherwise every project parameter the study has.
List<SweepTargetOption> sweepTargetsFor(ProjectFileDto file, SchematicApi api) {
  final c = file.project.study.circuit;
  if (c != null) {
    return [
      for (final (t, unit) in circuitSweepTargets(api, c))
        SweepTargetOption(
          symbol: t.symbol,
          key: t.parameter,
          label: sweepTargetLabel(t),
          unit: unit,
        ),
    ];
  }
  List<ParameterInfo> infos;
  try {
    infos = projectParameters(file: file);
  } catch (_) {
    infos = const [];
  }
  return [
    for (final i in infos)
      if (i.available)
        SweepTargetOption(
          parameter: i.parameter,
          label: parameterLabel(i.parameter),
          unit: parameterUnit(i),
          isInteger: i.isInteger,
        ),
  ];
}

/// The option of axis [a] among [targets]; a placeholder when the project has no such target.
SweepTargetOption targetOf(SweepAxisDto a, List<SweepTargetOption> targets) {
  for (final t in targets) {
    if (t.matches(a)) return t;
  }
  return SweepTargetOption(
    parameter: a.parameter,
    symbol: a.symbol,
    key: a.key,
    label: a.parameter != null
        ? parameterLabel(a.parameter!)
        : sweepTargetLabel((symbol: a.symbol, parameter: a.key)),
    unit: '',
  );
}

/// A grid axis of [t] from [lower] to [upper] with [points] values.
SweepAxisDto gridAxis(
  SweepTargetOption t,
  double lower,
  double upper,
  int points, {
  SpacingDto spacing = SpacingDto.linear,
}) => SweepAxisDto(
  parameter: t.parameter,
  symbol: t.symbol,
  key: t.key,
  lower: lower,
  upper: upper,
  points: points,
  spacing: spacing,
);

/// Copy of [a] with the given fields replaced.
SweepAxisDto editAxis(
  SweepAxisDto a, {
  SweepTargetOption? target,
  Float64List? Function()? values,
  double? lower,
  double? upper,
  int? points,
  SpacingDto? spacing,
}) => SweepAxisDto(
  parameter: target != null ? target.parameter : a.parameter,
  symbol: target != null ? target.symbol : a.symbol,
  key: target != null ? target.key : a.key,
  values: values != null ? values() : a.values,
  lower: lower ?? a.lower,
  upper: upper ?? a.upper,
  points: points ?? a.points,
  spacing: spacing ?? a.spacing,
);

/// Values of an axis as the user sees them (explicit list, or the grid's end points only).
int axisCount(SweepAxisDto a) => a.values?.length ?? a.points;

/// Suggested range of [t] around the project's current value.
(double, double) defaultTargetRange(ProjectDto project, SweepTargetOption t) {
  if (t.parameter case final p?) {
    for (final o
        in project.optimizer?.parameters ?? const <OptimizerParameterDto>[]) {
      if (o.parameter == p) return (o.lower, o.upper);
    }
    if (sweepParamOf(p) case final s?) return defaultSweepRange(project, s);
    return (1, 2);
  }
  if (t.symbol.isEmpty) return (25, 85);
  final c = project.study.circuit;
  for (final s in c?.schematic.symbols ?? const <SchematicSymbolDto>[]) {
    if (s.name != t.symbol) continue;
    for (final q in s.params) {
      if (q.key == t.key && q.value != 0) return (0.5 * q.value, 2 * q.value);
    }
  }
  return (0, 1);
}

/// A new axis of [t] with the default range and [points] values.
SweepAxisDto defaultAxis(
  ProjectDto project,
  SweepTargetOption t, {
  int points = 11,
}) {
  final (lo, hi) = defaultTargetRange(project, t);
  return gridAxis(t, lo, hi, points);
}

/// The axes of the optimizer parameters (at most 3) of [project] with [points] values each.
List<SweepAxisDto> optimizerAxes(ProjectDto project, {int points = 11}) => [
  for (final p
      in (project.optimizer?.parameters ?? const <OptimizerParameterDto>[])
          .take(maxSweepAxes))
    SweepAxisDto(
      parameter: p.parameter,
      symbol: '',
      key: '',
      lower: p.lower,
      upper: p.upper,
      points: points,
      spacing: SpacingDto.linear,
    ),
];

/// Whether two sweeps have the same axes (outputs are a display choice).
bool sameAxes(ProjectSweepDto a, ProjectSweepDto b) {
  if (a.axes.length != b.axes.length) return false;
  for (var k = 0; k < a.axes.length; k++) {
    final x = a.axes[k], y = b.axes[k];
    if (x.parameter != y.parameter ||
        x.symbol != y.symbol ||
        x.key != y.key ||
        x.lower != y.lower ||
        x.upper != y.upper ||
        x.points != y.points ||
        x.spacing != y.spacing ||
        !_sameList(x.values, y.values)) {
      return false;
    }
  }
  return true;
}

bool _sameList(Float64List? a, Float64List? b) {
  if (a == null || b == null) return a == b;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

// ---------------------------------------------------------------------------------------------
// Outputs
// ---------------------------------------------------------------------------------------------

/// Display name of the output [key] (`loss:<device>` → `Verlust <device>`); [device] turns
/// the device id of a per-device output into its readable name (default: the id).
String sweepOutputLabel(String key, {String Function(String id)? device}) {
  final l = currentL10n;
  final name = device ?? (String id) => id;
  if (key.startsWith('loss:')) {
    return l.sweepOutputDeviceLoss(name(key.substring(5)));
  }
  if (key.startsWith('t_j:')) {
    return l.sweepOutputDeviceTj(name(key.substring(4)));
  }
  if (key.startsWith('constraint:')) {
    return l.sweepOutputConstraint(key.substring(11));
  }
  return switch (key) {
    'total_loss' => l.sweepOutputTotalLoss,
    'efficiency' => l.sweepOutputEfficiency,
    'p_out' => l.sweepOutputPOut,
    'p_sources' => l.sweepOutputPSources,
    't_j_max' => l.sweepOutputTjMax,
    't_sink' => l.sweepOutputTSink,
    'objective' => l.sweepOutputObjective,
    _ => key,
  };
}

/// Formats a value of an output with [unit].
String formatSweepValue(double v, String unit) => switch (unit) {
  '°C' => formatCelsius(v),
  '1' => formatSiAny(v, ''),
  _ => formatSiAny(v, unit),
};

/// The outputs shown when the user selected none: the optimizer's objective, else the total
/// loss, else the first output.
List<String> defaultOutputs(ProjectSweepOutput out) {
  final keys = [for (final o in out.outputs) o.key];
  for (final k in ['objective', 'total_loss']) {
    if (keys.contains(k)) return [k];
  }
  return keys.isEmpty ? const [] : [keys.first];
}

/// The result of a one-axis own-circuit sweep in the per-device form of the PDF report
/// (`loss:<device>` as the device's loss, `t_j:<device>`, `p_sources`); `null` for any other
/// sweep. Only regroups the Rust values; the loss is not split into its components here.
CircuitSweepRunDto? circuitSweepRunOf(
  ProjectSweepOutput out,
  ProjectSweepDto sweep,
) {
  if (sweep.axes.length != 1 || out.axisValues.length != 1) return null;
  final a = sweep.axes.single;
  if (a.parameter != null) return null;
  final keys = [for (final o in out.outputs) o.key];
  final devices = [
    for (final k in keys)
      if (k.startsWith('loss:')) k.substring(5),
  ];
  final pSources = keys.indexOf('p_sources');
  return CircuitSweepRunDto(
    symbol: a.symbol,
    parameter: a.key,
    points: [
      for (final p in out.points)
        CircuitSweepPointDto(
          value: p.x[0],
          error: p.error,
          devices: p.error != null
              ? const []
              : [
                  for (final (i, d) in devices.indexed)
                    CircuitDeviceDto(
                      name: d,
                      symbol: i,
                      part_: '',
                      libraryId: '',
                      conductionW:
                          p.values[keys.indexOf('loss:$d')] ?? double.nan,
                      switchingW: 0,
                      reverseRecoveryW: 0,
                      recovery: RecoveryPlace.ownValue,
                      tJ: switch (keys.indexOf('t_j:$d')) {
                        < 0 => double.nan,
                        final k => p.values[k] ?? double.nan,
                      },
                    ),
                ],
          elementPower: const [],
          pSourcesW: pSources < 0 ? 0 : (p.values[pSources] ?? 0),
        ),
    ],
  );
}

// ---------------------------------------------------------------------------------------------
// Run
// ---------------------------------------------------------------------------------------------

/// Bridge calls of the sweep; tests may override them.
class SweepApi {
  const SweepApi();

  Future<ProjectSweepOutput> run(
    ProjectFileDto file,
    ProjectSweepDto sweep,
    OptimizerSettingsDto? optimizer,
    FieldControl control,
  ) => projectSweepGridControlled(
    file: file,
    sweep: sweep,
    optimizer: optimizer,
    control: control,
  );

  /// `null` when [sweep] fits the project, else the message.
  String? check(ProjectFileDto file, ProjectSweepDto sweep) =>
      projectSweepCheck(file: file, sweep: sweep);
}

final sweepApiProvider = Provider<SweepApi>((ref) => const SweepApi());

/// A finished sweep: what ran, on which project, and the result.
typedef ProjectSweepResult = ({
  ProjectDto project,
  ProjectSweepDto sweep,
  ProjectSweepOutput out,
});

/// The last sweep of the app (project page, optimizer, own circuit and plot tab show it).
final projectSweepRunProvider =
    NotifierProvider<ProjectSweepController, StudyRun<ProjectSweepResult>>(
      ProjectSweepController.new,
    );

class ProjectSweepController extends Notifier<StudyRun<ProjectSweepResult>> {
  @override
  StudyRun<ProjectSweepResult> build() => const StudyRun();

  /// Runs the project's sweep; from the optimizer page with its objective and constraints.
  Future<void> run(SweepPanelKind kind) {
    final st = ref.read(projectProvider);
    final sweep = st.project.sweep;
    if (sweep == null) return Future.value();
    final optimizer = kind == SweepPanelKind.optimizer
        ? st.project.optimizer
        : null;
    final api = ref.read(sweepApiProvider);
    _rememberForReport(st.file, sweep);
    return runStudy<ProjectSweepResult>(
      call: (c) async => (
        project: st.project,
        sweep: sweep,
        out: await api.run(st.file, sweep, optimizer, c),
      ),
      emit: (v) => state = v,
      isCurrent: (c) => identical(state.control, c),
      previous: state.result,
    );
  }

  void cancel() => state.control?.cancel();

  /// The PDF report shows a 1-D linear sweep of a template project with its full loss balance
  /// (`project_sweep`); record such a sweep for it.
  void _rememberForReport(ProjectFileDto file, ProjectSweepDto sweep) {
    final project = file.project;
    if (sweep.axes.length != 1) return;
    final a = sweep.axes.single;
    final param = a.parameter == null ? null : sweepParamOf(a.parameter!);
    if (param == null ||
        a.values != null ||
        a.spacing != SpacingDto.linear ||
        a.points < 2 ||
        !(a.lower < a.upper)) {
      return;
    }
    final available = sweepParamsFor(project.study.topology)
        .any((p) => p.param == param);
    if (!available) return;
    ref.read(lastSweepRequestProvider.notifier).set((
      project: project,
      param: param,
      from: a.lower,
      to: a.upper,
      n: a.points,
      esr: file.simulation.esr,
    ));
  }
}

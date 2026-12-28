// State of the plot screen: which run it shows, the selected and computed signals, the
// measurement cursors and the notes. Kept in Riverpod, so it survives switching screens. Every
// number shown comes from Rust (see plot_data_source.dart); no physics here.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../rust/api.dart';
import '../field2d/transient_tab.dart' show transientProvider;
import '../project/project_controller.dart' show projectProvider;
import '../results/simulation_run.dart';
import '../schematic/schematic_run.dart'
    show SchematicRunPhase, projectCircuitRunProvider, schematicRunProvider;
import '../sweep/sweep_model.dart'
    show ProjectSweepResult, projectSweepRunProvider;
import 'plot_data_source.dart';

/// Number of samples of the demo waveform (acceptance criterion of P0-APP-02).
const demoSampleCount = 100000;

/// Synthetic demo waveform held in Rust (x in s, y in V); see `Waveform.demo` in jouleon-ffi.
final demoWaveformProvider = Provider<Waveform>((ref) {
  final w = Waveform.demo(n: demoSampleCount);
  ref.onDispose(w.dispose);
  return w;
});

/// Where the plot screen takes its signals from.
enum PlotSourceKind {
  /// The last calculation of the open project (switching / shooting mode or own circuit).
  project,

  /// The last run of the schematic editor.
  schematic,

  /// The last transient run of the 2D field screen.
  field,

  /// The synthetic demo signal (100 000 samples).
  demo,

  /// The last parameter sweep (project, optimizer or own-circuit page; #286): no waveforms,
  /// the page shows the sweep's line plot or heatmap instead.
  sweep,
}

/// Availability of a [PlotSourceKind].
enum PlotSourcePhase {
  /// Signals are there ([PlotSourceStatus.data]).
  ready,

  /// The run is being calculated.
  running,

  /// Nothing calculated yet.
  none,

  /// The project is in the analytic mode, which has no waveforms.
  analytic,

  /// The run failed ([PlotSourceStatus.error]).
  failed,

  /// A finished sweep is there ([PlotSourceStatus.sweep]); it has no waveforms.
  sweep,
}

/// What a [PlotSourceKind] offers right now.
class PlotSourceStatus {
  const PlotSourceStatus(this.phase, {this.data, this.error, this.sweep});

  final PlotSourcePhase phase;

  /// The signals, when [phase] is [PlotSourcePhase.ready].
  final PlotDataSource? data;

  /// Error text of a failed run.
  final String? error;

  /// The finished sweep, when [phase] is [PlotSourcePhase.sweep].
  final ProjectSweepResult? sweep;
}

PlotSourceStatus _fromWaveforms(Object? w) => w is PlotDataSource
    ? PlotSourceStatus(PlotSourcePhase.ready, data: w)
    : const PlotSourceStatus(PlotSourcePhase.none);

/// Status of every source; watching the project source keeps the project's run alive (it is
/// the same run the results pane shows, not a second one).
final plotSourceStatusProvider = Provider.autoDispose
    .family<PlotSourceStatus, PlotSourceKind>((ref, kind) {
      switch (kind) {
        case PlotSourceKind.project:
          final calc = ref.watch(projectProvider.select((s) => s.calculated));
          if (calc == null) return const PlotSourceStatus(PlotSourcePhase.none);
          if (calc.project.study.topology == Topology.circuit) {
            final st = ref.watch(projectCircuitRunProvider);
            return switch (st.phase) {
              SchematicRunPhase.running => const PlotSourceStatus(
                PlotSourcePhase.running,
              ),
              SchematicRunPhase.failed => PlotSourceStatus(
                PlotSourcePhase.failed,
                error: st.error,
              ),
              SchematicRunPhase.done => _fromWaveforms(st.waveforms),
              _ => const PlotSourceStatus(PlotSourcePhase.none),
            };
          }
          if (calc.simulation.mode == SimulationModeDto.analytic) {
            return const PlotSourceStatus(PlotSourcePhase.analytic);
          }
          final s = ref.watch(simulationRunProvider(calc));
          return switch (s.phase) {
            RunPhase.running => const PlotSourceStatus(PlotSourcePhase.running),
            RunPhase.failed => PlotSourceStatus(
              PlotSourcePhase.failed,
              error: s.error,
            ),
            RunPhase.done => _fromWaveforms(s.waveforms),
            RunPhase.cancelled => const PlotSourceStatus(PlotSourcePhase.none),
          };
        case PlotSourceKind.schematic:
          final st = ref.watch(schematicRunProvider);
          return switch (st.phase) {
            SchematicRunPhase.running => const PlotSourceStatus(
              PlotSourcePhase.running,
            ),
            SchematicRunPhase.failed => PlotSourceStatus(
              PlotSourcePhase.failed,
              error: st.error,
            ),
            SchematicRunPhase.done => _fromWaveforms(st.waveforms),
            _ => const PlotSourceStatus(PlotSourcePhase.none),
          };
        case PlotSourceKind.field:
          final st = ref.watch(transientProvider);
          if (st.busy) return const PlotSourceStatus(PlotSourcePhase.running);
          if (st.error != null) {
            return PlotSourceStatus(PlotSourcePhase.failed, error: st.error);
          }
          return _fromWaveforms(st.result?.source);
        case PlotSourceKind.sweep:
          final st = ref.watch(projectSweepRunProvider);
          if (st.running) {
            return const PlotSourceStatus(PlotSourcePhase.running);
          }
          if (st.result case final r?) {
            return PlotSourceStatus(PlotSourcePhase.sweep, sweep: r);
          }
          if (st.error != null) {
            return PlotSourceStatus(PlotSourcePhase.failed, error: st.error);
          }
          return const PlotSourceStatus(PlotSourcePhase.none);
        case PlotSourceKind.demo:
          return PlotSourceStatus(
            PlotSourcePhase.ready,
            data: DemoPlotSource(ref.watch(demoWaveformProvider)),
          );
      }
    });

/// Whether [status] has something to show: signals or a finished sweep.
bool plotSourceHasData(PlotSourceStatus? status) =>
    status != null &&
    (status.phase == PlotSourcePhase.ready ||
        status.phase == PlotSourcePhase.sweep);

/// The plot sources in the order of their last run, the most recent first, and a counter of
/// the runs ([version]); the plot page picks the newest source with data from it.
typedef PlotSourceRecencyState = ({List<PlotSourceKind> order, int version});

/// Order of the last runs of the plot sources. Created by the app shell at start, so it sees
/// every run: a project calculation, a finished run of the schematic editor or the own
/// circuit, a transient field run and a sweep. The plot page adds a source whose signals
/// appear while it is shown (e.g. a project run in the switching mode that finishes later).
final plotSourceRecencyProvider =
    NotifierProvider<PlotSourceRecency, PlotSourceRecencyState>(
      PlotSourceRecency.new,
    );

class PlotSourceRecency extends Notifier<PlotSourceRecencyState> {
  @override
  PlotSourceRecencyState build() {
    ref.listen(
      projectProvider.select((s) => s.calculation),
      (_, _) => touch(PlotSourceKind.project),
    );
    ref.listen(projectCircuitRunProvider.select((s) => s.phase), (_, p) {
      if (p == SchematicRunPhase.done) touch(PlotSourceKind.project);
    });
    ref.listen(schematicRunProvider.select((s) => s.phase), (_, p) {
      if (p == SchematicRunPhase.done) touch(PlotSourceKind.schematic);
    });
    ref.listen(transientProvider.select((s) => s.result), (_, r) {
      if (r != null) touch(PlotSourceKind.field);
    });
    ref.listen(projectSweepRunProvider.select((s) => s.result), (_, r) {
      if (r != null) touch(PlotSourceKind.sweep);
    });
    return (order: const [], version: 0);
  }

  /// [kind] has just been calculated: it moves to the front.
  void touch(PlotSourceKind kind) => state = (
    order: [kind, ...state.order.where((k) => k != kind)],
    version: state.version + 1,
  );
}

/// A signal computed from an expression over the source's signals.
class PlotExpression {
  const PlotExpression({
    required this.id,
    required this.expr,
    required this.label,
  });

  /// Stable id (selection key `expr:<id>`).
  final int id;

  /// The expression, e.g. `V(out) - V(out_n)`.
  final String expr;

  /// Legend label; the expression itself if the user gave no name.
  final String label;

  /// Selection key of this signal.
  String get key => 'expr:$id';
}

/// A note pinned to a point of the plot: [x] in s, [y] in [unit] (the plot pane it sits in).
class PlotNote {
  const PlotNote({
    required this.id,
    required this.x,
    required this.y,
    required this.unit,
    required this.text,
  });

  final int id;
  final double x, y;
  final String unit, text;

  PlotNote copyWith({String? text}) =>
      PlotNote(id: id, x: x, y: y, unit: unit, text: text ?? this.text);
}

/// What a click (tap) on the plot does.
enum PlotTool {
  /// Click places cursor A; right click, Shift + click or a long press places cursor B.
  cursorA,

  /// Click or tap places cursor B (touch screens have no right click).
  cursorB,

  /// A click pins a note at that point.
  note,

  /// A click opens the closest switching edge in the view of the switching edge.
  edge,
}

/// What the plot screen shows of the signals.
enum PlotMode {
  /// The curves over the time.
  time,

  /// Harmonics and distortion of the shown signals.
  spectrum,

  /// Power, power factor and harmonic currents of chosen phases.
  power,
}

/// Signals of a phase by selection key, `null` until chosen; `reverse` counts the current in the
/// other direction.
typedef PowerPhase = ({String? v, String? i, bool reverse});

const PowerPhase emptyPhase = (v: null, i: null, reverse: false);

/// Settings of the view [PlotMode.power].
class PowerSettings {
  const PowerSettings({
    this.phases = const [emptyPhase],
    this.limit,
    this.rSce,
  });

  final List<PowerPhase> phases;

  /// Id of the limit to compare with.
  final String? limit;

  /// Short-circuit ratio of the point of connection, dimensionless.
  final double? rSce;

  PowerSettings copyWith({
    List<PowerPhase>? phases,
    String? Function()? limit,
    double? Function()? rSce,
  }) => PowerSettings(
    phases: phases ?? this.phases,
    limit: limit != null ? limit() : this.limit,
    rSce: rSce != null ? rSce() : this.rSce,
  );
}

/// Settings of the plot screen.
class PlotSettings {
  const PlotSettings({
    this.source = PlotSourceKind.project,
    this.selected,
    this.expressions = const [],
    this.cursorA,
    this.cursorB,
    this.tool = PlotTool.cursorA,
    this.notes = const [],
    this.notesText = '',
    this.nextId = 1,
    this.mode = PlotMode.time,
    this.fundamental,
    this.orders = 40,
    this.decibel = false,
    this.power = const PowerSettings(),
  });

  final PlotSourceKind source;

  /// Selection keys of the shown signals: a signal name (`V(out)`) or `expr:<id>`; `null`
  /// until the user picks, then the default signal of the source is shown.
  final List<String>? selected;

  final List<PlotExpression> expressions;

  /// Measurement cursors in s; `null` when not placed.
  final double? cursorA, cursorB;

  final PlotTool tool;

  /// Notes pinned to points of the plot.
  final List<PlotNote> notes;

  /// Free-text notes of the plot.
  final String notesText;

  /// Next id for an expression or a note.
  final int nextId;

  final PlotMode mode;

  /// Fundamental frequency in Hz that the user has entered for the spectrum and the power (`f1`
  /// `null`: the evaluated range is one period); `null`: the suggestion of the circuit.
  final ({double? f1})? fundamental;

  /// Highest order of the spectrum.
  final int orders;

  /// Spectrum in dB.
  final bool decibel;
  final PowerSettings power;

  PlotSettings copyWith({
    PlotSourceKind? source,
    List<String>? Function()? selected,
    List<PlotExpression>? expressions,
    double? Function()? cursorA,
    double? Function()? cursorB,
    PlotTool? tool,
    List<PlotNote>? notes,
    String? notesText,
    int? nextId,
    PlotMode? mode,
    ({double? f1})? Function()? fundamental,
    int? orders,
    bool? decibel,
    PowerSettings? power,
  }) => PlotSettings(
    source: source ?? this.source,
    selected: selected != null ? selected() : this.selected,
    expressions: expressions ?? this.expressions,
    cursorA: cursorA != null ? cursorA() : this.cursorA,
    cursorB: cursorB != null ? cursorB() : this.cursorB,
    tool: tool ?? this.tool,
    notes: notes ?? this.notes,
    notesText: notesText ?? this.notesText,
    nextId: nextId ?? this.nextId,
    mode: mode ?? this.mode,
    fundamental: fundamental != null ? fundamental() : this.fundamental,
    orders: orders ?? this.orders,
    decibel: decibel ?? this.decibel,
    power: power ?? this.power,
  );
}

/// Signal shown first: the inductor current `I(L)` if there is one, else the first signal.
String? defaultPlotSignal(List<SignalInfo> signals) {
  if (signals.isEmpty) return null;
  return signals
      .firstWhere((s) => s.name == 'I(L)', orElse: () => signals.first)
      .name;
}

class PlotController extends Notifier<PlotSettings> {
  @override
  PlotSettings build() => const PlotSettings();

  /// [PlotSourceRecencyState.version] the plot page has last acted on.
  int _seenRuns = 0;

  /// Notes that the plot page has seen the runs up to [version]; `true` if there were new
  /// ones since the last call.
  bool markRunsSeen(int version) {
    final fresh = version != _seenRuns;
    _seenRuns = version;
    return fresh;
  }

  /// Shows [kind]; the signal selection, the cursors, the fundamental and the phases start fresh, computed signals and
  /// notes stay.
  void setSource(PlotSourceKind kind) {
    if (kind == state.source) return;
    state = state.copyWith(
      source: kind,
      selected: () => null,
      cursorA: () => null,
      cursorB: () => null,
      fundamental: () => null,
      power: state.power.copyWith(phases: const [emptyPhase]),
    );
  }

  void setMode(PlotMode mode) => state = state.copyWith(mode: mode);

  /// Sets the fundamental frequency (Hz); `null`: the evaluated range is one period.
  void setFundamental(double? f1) =>
      state = state.copyWith(fundamental: () => (f1: f1));

  void setOrders(int orders) => state = state.copyWith(orders: orders);

  void setDecibel(bool on) => state = state.copyWith(decibel: on);

  void setPower(PowerSettings power) => state = state.copyWith(power: power);

  /// Shows or hides the signal with selection [key]; [current] is the selection shown now
  /// (with the source's default filled in).
  void toggle(String key, List<String> current) {
    final next = current.contains(key)
        ? ([...current]..remove(key))
        : [...current, key];
    state = state.copyWith(selected: () => next);
  }

  /// Shows exactly [signals] of the project's last run ([data]): names of signals (upper and
  /// lower case count the same) or expressions. Throws the Rust error text for one that is
  /// neither; nothing changes then.
  void showSignals(PlotDataSource data, List<String> signals) {
    String plain(String s) => s.replaceAll(' ', '').toLowerCase();
    final keys = <String>[];
    var expressions = state.expressions;
    var nextId = state.nextId;
    for (final s in signals) {
      final name = data.signals
          .map((x) => x.name)
          .where((n) => plain(n) == plain(s))
          .firstOrNull;
      var key = name;
      if (key == null) {
        final expr = s.trim();
        var e = expressions.where((e) => e.expr == expr).firstOrNull;
        if (e == null) {
          data.computeSignal(expr);
          e = PlotExpression(id: nextId++, expr: expr, label: expr);
          expressions = [...expressions, e];
        }
        key = e.key;
      }
      if (!keys.contains(key)) keys.add(key);
    }
    setSource(PlotSourceKind.project);
    state = state.copyWith(
      expressions: expressions,
      nextId: nextId,
      selected: () => keys,
    );
  }

  /// Adds the computed signal [expr] (legend [label], or the expression if empty) and shows
  /// it. Returns its selection key.
  String addExpression(String expr, String label, List<String> current) {
    final e = PlotExpression(
      id: state.nextId,
      expr: expr.trim(),
      label: label.trim().isEmpty ? expr.trim() : label.trim(),
    );
    state = state.copyWith(
      expressions: [...state.expressions, e],
      selected: () => [...current, e.key],
      nextId: state.nextId + 1,
    );
    return e.key;
  }

  /// Removes the computed signal [id].
  void removeExpression(int id) {
    final key = 'expr:$id';
    state = state.copyWith(
      expressions: [
        for (final e in state.expressions)
          if (e.id != id) e,
      ],
      selected: () => state.selected?.where((k) => k != key).toList(),
    );
  }

  /// Places cursor [which] at [x] (s), or removes it for `null`.
  void setCursor(bool which, double? x) => state = which
      ? state.copyWith(cursorA: () => x)
      : state.copyWith(cursorB: () => x);

  void clearCursors() =>
      state = state.copyWith(cursorA: () => null, cursorB: () => null);

  void setTool(PlotTool tool) => state = state.copyWith(tool: tool);

  /// Pins the note [text] at ([x] s, [y] in [unit]).
  void addNote(double x, double y, String unit, String text) {
    state = state.copyWith(
      notes: [
        ...state.notes,
        PlotNote(id: state.nextId, x: x, y: y, unit: unit, text: text),
      ],
      nextId: state.nextId + 1,
    );
  }

  void editNote(int id, String text) => state = state.copyWith(
    notes: [
      for (final n in state.notes) n.id == id ? n.copyWith(text: text) : n,
    ],
  );

  void removeNote(int id) => state = state.copyWith(
    notes: [
      for (final n in state.notes)
        if (n.id != id) n,
    ],
  );

  void setNotesText(String text) => state = state.copyWith(notesText: text);
}

/// The plot screen's settings.
final plotControllerProvider = NotifierProvider<PlotController, PlotSettings>(
  PlotController.new,
);

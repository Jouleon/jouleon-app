// What the conversation of the assistant layout shows (v3.3.0, jouleon/jouleon#379): the opened
// projects, the results of every calculation and the questions to the assistant, in the order
// they happened. The entries are written by the app from what it did, never from the text of
// the model. The numbers are copies of what Rust returned; nothing is calculated here.
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/assistant/assistant_controller.dart';
import '../features/project/project_controller.dart';
import '../features/results/results_providers.dart';
import '../features/results/simulation_run.dart';
import '../features/schematic/schematic_run.dart';
import '../features/start/start_panel.dart' show startVisibleProvider;
import '../messages.dart';
import '../rust/api.dart';

/// One entry of the conversation.
@immutable
sealed class ConversationEntry {
  const ConversationEntry();
}

/// A project was opened or created.
class ProjectEntry extends ConversationEntry {
  const ProjectEntry({required this.name, required this.isNew});

  final String name;

  /// Not saved to a file yet (new project or example).
  final bool isNew;
}

/// Question [index] of the assistant's chat ([AssistantState.turns]).
class QuestionEntry extends ConversationEntry {
  const QuestionEntry(this.index);

  final int index;
}

/// State of the calculation behind a [ResultEntry].
enum ResultPhase {
  running,
  done,
  failed,
  cancelled,

  /// Another calculation or project came before this one was finished.
  replaced,
}

/// The device with the highest junction temperature of a result.
typedef HottestDevice = ({String name, double tJ, double? tJMax});

/// A calculation and its main numbers.
class ResultEntry extends ConversationEntry {
  const ResultEntry({
    required this.id,
    required this.name,
    this.phase = ResultPhase.running,
    this.totalW,
    this.efficiency,
    this.hottest,
    this.warnings = 0,
    this.error,
  });

  final int id;

  /// Project name at the time of the calculation.
  final String name;
  final ResultPhase phase;

  /// Total loss in W; `null` for an own circuit, whose core result has no total.
  final double? totalW;

  /// Efficiency, dimensionless (0 … 1); `null` where the core does not define it.
  final double? efficiency;
  final HottestDevice? hottest;

  /// Number of model warnings.
  final int warnings;

  /// Error text of a failed calculation.
  final String? error;

  ResultEntry _as(ResultPhase phase, {String? error}) =>
      ResultEntry(id: id, name: name, phase: phase, error: error);

  ResultEntry _done({
    double? totalW,
    double? efficiency,
    HottestDevice? hottest,
    required int warnings,
  }) => ResultEntry(
    id: id,
    name: name,
    phase: ResultPhase.done,
    totalW: totalW,
    efficiency: efficiency,
    hottest: hottest,
    warnings: warnings,
  );
}

final conversationProvider =
    NotifierProvider<Conversation, List<ConversationEntry>>(Conversation.new);

class Conversation extends Notifier<List<ConversationEntry>> {
  /// Entries kept; the oldest go first.
  static const maxEntries = 200;

  int _seq = 0;

  /// Keeps the calculation of the last [ResultEntry] alive and copies its numbers; without it
  /// a run would stop when the results tab is closed.
  ProviderSubscription<Object?>? _run;
  ProjectFileDto? _file;

  @override
  List<ConversationEntry> build() {
    ref.listen(projectProvider.select((s) => (s.generation, s.path)), (a, b) {
      // "Save as", or the same file read again after a sync.
      if (a == null || a.$1 == b.$1) return;
      _leaveRun();
      if (a.$2 == b.$2 && b.$2 != null) return;
      _add(_project());
    });
    ref.listen(projectProvider.select((s) => s.calculation), (_, n) {
      if (n > 0) _calculated();
    });
    ref.listen(assistantProvider.select((s) => s.turns.length), (a, b) {
      if (b < (a ?? 0)) {
        state = [
          for (final e in state)
            if (e is! QuestionEntry) e,
        ];
      }
      for (var i = b < (a ?? 0) ? 0 : (a ?? 0); i < b; i++) {
        _add(QuestionEntry(i));
      }
    });
    // The layout was switched on while a project was open.
    final known = !ref.read(startVisibleProvider);
    if (known && ref.read(projectProvider).calculated != null) {
      Future.microtask(() {
        if (ref.mounted && _file == null) _calculated();
      });
    }
    return [
      if (known) _project(),
      for (var i = 0; i < ref.read(assistantProvider).turns.length; i++)
        QuestionEntry(i),
    ];
  }

  ProjectEntry _project() {
    final s = ref.read(projectProvider);
    return ProjectEntry(name: s.project.name, isNew: s.path == null);
  }

  void _add(ConversationEntry e) {
    final all = [...state, e];
    state = all.length > maxEntries
        ? all.sublist(all.length - maxEntries)
        : all;
  }

  /// Removes all entries; the questions go with the assistant's own chat.
  void clear() => state = const [];

  void _update(int id, ResultEntry Function(ResultEntry e) f) => state = [
    for (final e in state) e is ResultEntry && e.id == id ? f(e) : e,
  ];

  /// Stops following the last calculation; one still running is not finished any more.
  void _leaveRun() {
    _run?.close();
    _run = null;
    final last = state.whereType<ResultEntry>().lastOrNull;
    if (last != null && last.phase == ResultPhase.running) {
      _update(last.id, (e) => e._as(ResultPhase.replaced));
    }
  }

  /// "Calculate" was pressed: an entry that follows the calculation of the results view.
  void _calculated() {
    final file = ref.read(projectProvider).calculated;
    if (file == null) return;
    final again = file == _file;
    _leaveRun();
    _file = file;
    final id = ++_seq;
    _add(ResultEntry(id: id, name: file.project.name));
    if (file.project.study.circuit != null) {
      final ctl = ref.read(projectCircuitRunProvider.notifier)..cancel();
      ctl.startProject(file);
      _run = ref.listen<SchematicRunState>(
        projectCircuitRunProvider,
        (_, s) => _circuit(id, s),
        fireImmediately: true,
      );
    } else if (file.simulation.mode == SimulationModeDto.analytic) {
      final p = lossBalanceProvider(file.project);
      if (again) ref.invalidate(p);
      _run = ref.listen<AsyncValue<LossBalance>>(
        p,
        (_, v) => _analytic(id, v),
        fireImmediately: true,
      );
    } else {
      final p = simulationRunProvider(file);
      if (again) ref.invalidate(p);
      _run = ref.listen<SimulationRunState>(
        p,
        (_, s) => _simulation(id, s),
        fireImmediately: true,
      );
    }
  }

  void _analytic(int id, AsyncValue<LossBalance> v) {
    if (v.isLoading) return;
    if (v.hasError) {
      _update(
        id,
        (e) => e._as(ResultPhase.failed, error: localizedError(v.error!)),
      );
    } else if (v.value case final b?) {
      _balance(id, b);
    }
  }

  void _simulation(int id, SimulationRunState s) {
    switch (s.phase) {
      case RunPhase.running:
        _update(id, (e) => e._as(ResultPhase.running));
      case RunPhase.done:
        if (s.run case final r?) _balance(id, r.balance);
      case RunPhase.cancelled:
        _update(id, (e) => e._as(ResultPhase.cancelled));
      case RunPhase.failed:
        _update(id, (e) => e._as(ResultPhase.failed, error: s.error));
    }
  }

  void _balance(int id, LossBalance b) => _update(
    id,
    (e) => e._done(
      totalW: b.totalW,
      efficiency: b.efficiency,
      hottest: _hottest([
        for (final d in b.devices) (name: d.role, tJ: d.tJ, tJMax: d.tJMax),
      ]),
      warnings: b.warnings.length,
    ),
  );

  void _circuit(int id, SchematicRunState s) {
    switch (s.phase) {
      case SchematicRunPhase.running:
        _update(id, (e) => e._as(ResultPhase.running));
      case SchematicRunPhase.done:
        _update(
          id,
          (e) => e._done(
            hottest: _hottest([
              for (final d in s.project?.devices ?? const [])
                (name: d.name, tJ: d.tJ, tJMax: d.tJMax),
            ]),
            warnings:
                (s.project?.warnings.length ?? 0) +
                (s.result?.warnings.length ?? 0),
          ),
        );
      case SchematicRunPhase.failed:
        _update(id, (e) => e._as(ResultPhase.failed, error: s.error));
      case SchematicRunPhase.cancelled:
        _update(id, (e) => e._as(ResultPhase.cancelled));
      case SchematicRunPhase.idle:
    }
  }

  static HottestDevice? _hottest(List<HottestDevice> devices) {
    HottestDevice? max;
    for (final d in devices) {
      if (max == null || d.tJ > max.tJ) max = d;
    }
    return max;
  }
}

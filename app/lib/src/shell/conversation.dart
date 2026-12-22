// What the conversation of the assistant layout shows (v3.3.0, jouleon/jouleon#379): the opened
// projects, the results of every calculation, the questions to the assistant, typed commands
// and changes of the project, in the order they happened. The entries are written by the app
// from what it did, never from the text of the model. The numbers are copies of what Rust
// returned; nothing is calculated here. The conversation is saved on this device
// (`conversation_store.dart`), one per project unless the user starts a new one.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/assistant/assistant_controller.dart';
import '../features/project/project_controller.dart';
import '../features/results/results_providers.dart';
import '../features/results/simulation_run.dart';
import '../features/schematic/schematic_run.dart';
import '../features/settings/layout_settings.dart';
import '../features/start/start_panel.dart' show startVisibleProvider;
import '../messages.dart';
import '../rust/api.dart';
import '../rust/app_actions.dart';
import 'app_action_host.dart';
import 'app_actions.dart' show circuitResultForAssistant, resultForAssistant;
import 'conversation_store.dart';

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

/// The answer to question [index]. While the assistant works it is the last entry, so that the
/// cards of its actions stand between question and answer.
class AnswerEntry extends ConversationEntry {
  const AnswerEntry(this.index);

  final int index;
}

/// A command that the user typed, and why it did not work.
class CommandEntry extends ConversationEntry {
  const CommandEntry({required this.id, required this.text, this.note});

  final int id;
  final String text;

  /// What the user has to know about it (an error); `null` if it did what it says.
  final String? note;
}

/// State of a [ChangeEntry].
enum ChangePhase {
  /// The user has to decide.
  pending,
  applied,
  discarded,

  /// Applied and taken back.
  undone,
}

/// A change of the open project by the assistant or a command: the card that asks for it and
/// then the receipt.
class ChangeEntry extends ConversationEntry {
  const ChangeEntry({
    required this.id,
    required this.changes,
    required this.byAssistant,
    required this.phase,
  });

  final int id;
  final List<AppChangeDto> changes;
  final bool byAssistant;
  final ChangePhase phase;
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
    this.data,
    this.stored = false,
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

  /// The numbers for the assistant (result of `app_calculate`), while the app runs.
  final Map<String, Object?>? data;

  /// Read from a saved conversation: the results tab does not show this calculation any more.
  final bool stored;

  ResultEntry _as(ResultPhase phase, {String? error}) =>
      ResultEntry(id: id, name: name, phase: phase, error: error);

  ResultEntry _done({
    double? totalW,
    double? efficiency,
    HottestDevice? hottest,
    required int warnings,
    required Map<String, Object?> data,
  }) => ResultEntry(
    id: id,
    name: name,
    phase: ResultPhase.done,
    totalW: totalW,
    efficiency: efficiency,
    hottest: hottest,
    warnings: warnings,
    data: data,
  );
}

final conversationProvider =
    NotifierProvider<Conversation, List<ConversationEntry>>(Conversation.new);

class Conversation extends Notifier<List<ConversationEntry>> {
  /// Entries kept; the oldest go first.
  static const maxEntries = 200;

  int _seq = 0;

  /// Id of the saved conversation; `null` until there is something to keep.
  String? _id;

  /// Project file this conversation belongs to; `null`: none, or not saved yet.
  String? _project;

  /// Questions that have their entries.
  int _questions = 0;

  /// The saving of the current changes is on its way.
  bool _saving = false;

  final _waiting = <int, Completer<ResultEntry>>{};

  /// Keeps the calculation of the last [ResultEntry] alive and copies its numbers; without it
  /// a run would stop when the results tab is closed.
  ProviderSubscription<Object?>? _run;
  ProjectFileDto? _file;

  @override
  List<ConversationEntry> build() {
    ref.listen(projectProvider.select((s) => (s.generation, s.path)), (a, b) {
      if (a == null || a.$1 == b.$1) {
        // "Save as": the conversation goes along.
        _project = b.$2;
        _save();
        return;
      }
      _leaveRun();
      // The same file read again after a sync.
      if (a.$2 == b.$2 && b.$2 != null) return;
      _projectOpened(b.$2);
    });
    ref.listen(projectProvider.select((s) => s.calculation), (_, n) {
      if (n > 0) _calculated();
    });
    ref.listen(assistantProvider.select((s) => s.turns.length), (_, n) {
      if (n < _questions) {
        _questions = 0;
        _set([
          for (final e in state)
            if (e is! QuestionEntry && e is! AnswerEntry) e,
        ]);
      }
      while (_questions < n) {
        final i = _questions++;
        _set([...state, QuestionEntry(i), AnswerEntry(i)]);
      }
    });
    ref.listen(assistantProvider.select((s) => s.busy), (_, busy) {
      if (!busy) _save();
    });
    // The shown conversation was deleted: it starts anew.
    ref.listen(savedConversationsProvider, (before, now) {
      bool here(SavedConversation c) => c.id == _id;
      if ((before ?? const []).any(here) && !now.any(here)) startNew();
    });
    // The layout was switched on while a project was open.
    final known = !ref.read(startVisibleProvider);
    if (known && ref.read(projectProvider).calculated != null) {
      Future.microtask(() {
        if (ref.mounted && _file == null) _calculated();
      });
    }
    _project = known ? ref.read(projectProvider).path : null;
    _questions = ref.read(assistantProvider).turns.length;
    return [
      if (known) _projectEntry(),
      for (var i = 0; i < _questions; i++) ...[
        QuestionEntry(i),
        AnswerEntry(i),
      ],
    ];
  }

  ProjectEntry _projectEntry() {
    final s = ref.read(projectProvider);
    return ProjectEntry(name: s.project.name, isNew: s.path == null);
  }

  void _set(List<ConversationEntry> all) {
    state = all.length > maxEntries
        ? all.sublist(all.length - maxEntries)
        : all;
    _save();
  }

  /// Adds [e] at the end, but before the answer that is being written.
  void _add(ConversationEntry e) {
    final last = state.lastOrNull;
    final writing = last is AnswerEntry && ref.read(assistantProvider).busy
        ? last
        : null;
    _set([
      ...writing == null ? state : state.take(state.length - 1),
      e,
      ?writing,
    ]);
  }

  /// Another project was opened. By hand it brings its own conversation: the last one with that
  /// file, or a new one. An action of the assistant or a command, and a question asked before
  /// there was a project, continue in the conversation at hand.
  void _projectOpened(String? path) {
    final stay =
        ref.read(appActionHostProvider.notifier).acting ||
        ref.read(assistantProvider).busy ||
        !state.any((e) => e is ProjectEntry);
    if (!stay) {
      final own = path == null
          ? null
          : ref
                .read(savedConversationsProvider)
                .where((c) => c.project == path)
                .firstOrNull;
      if (own == null) {
        startNew();
      } else if (own.id != _id) {
        _load(own);
      }
    }
    _project = path;
    final entry = _projectEntry();
    final last = state.lastOrNull;
    if (last is ProjectEntry && last.name == entry.name) return;
    _add(entry);
  }

  /// "New conversation": empties this one; what was said stays in the saved conversations.
  void startNew() {
    _leaveRun();
    _saveNow();
    _id = null;
    _questions = 0;
    ref.read(assistantProvider.notifier).setTurns(const []);
    state = const [];
  }

  /// Id of the shown conversation in [savedConversationsProvider].
  String? get id => _id;

  /// Shows the saved conversation [c].
  void show(SavedConversation c) {
    if (c.id == _id) return;
    _leaveRun();
    _load(c);
  }

  void _load(SavedConversation c) {
    _saveNow();
    final (turns, entries) = conversationFromJson(c.entries, () => ++_seq);
    _id = c.id;
    _project = c.project;
    // Before the turns arrive: they have their entries already.
    _questions = turns.length;
    ref.read(assistantProvider.notifier).setTurns(turns);
    state = entries;
  }

  /// Saves the conversation once the current changes are done.
  void _save() {
    if (_saving) return;
    _saving = true;
    Future.microtask(() {
      if (ref.mounted) _saveNow();
    });
  }

  /// Saves what [_save] still has to, if there is more in the conversation than opened
  /// projects.
  void _saveNow() {
    if (!_saving) return;
    _saving = false;
    if (state.every((e) => e is ProjectEntry) ||
        ref.read(layoutProvider) != AppLayout.assistant) {
      return;
    }
    final turns = ref.read(assistantProvider).turns;
    final id = _id ??= newConversationId(DateTime.now());
    ref
        .read(savedConversationsProvider.notifier)
        .put(
          SavedConversation(
            id: id,
            title: conversationTitle(state, turns),
            project: _project,
            updated: DateTime.now(),
            entries: conversationToJson(state, turns),
          ),
        );
  }

  /// Adds a typed command; returns its id for [commandNote].
  int addCommand(String text, {String? note}) {
    final id = ++_seq;
    _add(CommandEntry(id: id, text: text, note: note));
    return id;
  }

  /// Tells the user [note] about the command [id].
  void commandNote(int id, String note) => _set([
    for (final e in state)
      e is CommandEntry && e.id == id
          ? CommandEntry(id: id, text: e.text, note: note)
          : e,
  ]);

  /// Adds a change of the project; returns its id for [changePhase].
  int addChange(
    List<AppChangeDto> changes, {
    required bool byAssistant,
    required ChangePhase phase,
  }) {
    final id = ++_seq;
    _add(
      ChangeEntry(
        id: id,
        changes: changes,
        byAssistant: byAssistant,
        phase: phase,
      ),
    );
    return id;
  }

  /// Sets the state of the change [id]; [changes] replaces its values.
  void changePhase(int id, ChangePhase phase, {List<AppChangeDto>? changes}) =>
      _set([
        for (final e in state)
          e is ChangeEntry && e.id == id
              ? ChangeEntry(
                  id: id,
                  changes: changes ?? e.changes,
                  byAssistant: e.byAssistant,
                  phase: phase,
                )
              : e,
      ]);

  /// The last calculation when it has ended, however it ended; `null` if there is none.
  Future<ResultEntry?> lastResult() async {
    final last = state.whereType<ResultEntry>().lastOrNull;
    if (last == null || last.phase != ResultPhase.running) return last;
    return (_waiting[last.id] ??= Completer()).future;
  }

  void _update(int id, ResultEntry Function(ResultEntry e) f) {
    ResultEntry? now;
    _set([
      for (final e in state) e is ResultEntry && e.id == id ? now = f(e) : e,
    ]);
    if (now != null && now.phase != ResultPhase.running) {
      _waiting.remove(id)?.complete(now);
    }
  }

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
      data: resultForAssistant(b),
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
            data: circuitResultForAssistant(s.project),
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

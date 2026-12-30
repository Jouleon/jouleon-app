// App actions (v3.4.0, jouleon/jouleon#380, #381): what the assistant and typed commands do in
// the app. Rust defines the actions, reads the commands and applies the changes; this
// controller runs one action, asks the user where that is needed, writes the receipt into the
// conversation and answers with what happened. There is no action that deletes or overwrites a
// file, publishes something or touches settings, consent or keys.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../features/assistant/assistant_controller.dart';
import '../features/plot/plot_controller.dart';
import '../features/project/project_controller.dart';
import '../features/project/project_io.dart';
import '../features/project/template_registry.dart';
import '../features/schematic/schematic_project.dart';
import '../features/schematic/schematic_run.dart' show CircuitProjectExtras;
import '../features/start/start_panel.dart';
import '../messages.dart';
import '../rust/api.dart';
import '../rust/app_actions.dart';
import 'app_action_host.dart';
import 'app_view.dart';
import 'conversation.dart';
import 'side_tabs.dart';

/// Why an action did not run: [toString] for the model, [user] for a typed command.
class AppActionException implements Exception {
  const AppActionException(this.model, this.user);

  final String model;
  final String user;

  @override
  String toString() => model;
}

/// Names that the app shows for views, templates, examples and the parameters of the open
/// project, with the keys they stand for in a command.
final commandNamesProvider = Provider<List<AppNameDto>>((ref) {
  final topology = ref.watch(
    projectProvider.select((s) => s.project.study.topology),
  );
  final l = currentL10n;
  return [
    for (final v in ref.watch(availableViewsProvider))
      AppNameDto(name: appViewLabel(l, v), key: v.name),
    for (final t in templateRegistryEntries)
      AppNameDto(name: templateText(t.labelKey), key: t.key),
    for (final e in exampleProjects) AppNameDto(name: e.title(l), key: e.id),
    for (final p in templateInfoOf(topology)?.parameters ?? const [])
      AppNameDto(name: templateText(p.labelKey), key: p.key),
    AppNameDto(name: l.studiesParamAmbientTemperature, key: 't_ambient'),
  ];
});

/// The result of a calculation as the assistant gets it (`app_calculate`); the keys are those
/// of `jouleon_ai::app_actions::run_result`.
Map<String, Object?> resultForAssistant(LossBalance b) => {
  'total_loss_w': b.totalW,
  'efficiency': b.efficiency,
  'devices': [
    for (final d in b.devices)
      {'part': d.id, 'loss_w': d.totalW, 't_j_c': d.tJ, 't_j_max_c': d.tJMax},
  ],
  if (b.inductor case final i?) ...{
    'inductor_loss_w': i.totalW,
    't_winding_c': i.tWinding,
  },
  if (b.capacitor case final c?) ...{
    'capacitor_i_rms_a': c.iRms,
    if (c.esrW > 0) 'capacitor_loss_w': c.esrW,
  },
  't_sink_c': ?b.tSink,
  'warnings': b.warnings,
};

/// The same for an own circuit, whose core result has no total.
Map<String, Object?> circuitResultForAssistant(CircuitProjectExtras? r) => {
  if (r != null) ...{
    'source_power_w': r.pSourcesW,
    'devices': [
      for (final d in r.devices)
        {
          'part': d.name,
          'conduction_loss_w': d.conductionW,
          'switching_loss_w': d.switchingW,
          'reverse_recovery_loss_w': d.reverseRecoveryW,
          if (d.recovery != RecoveryPlace.ownValue)
            'reverse_recovery_counted': d.recovery.name,
          't_j_c': d.tJ,
          't_j_max_c': d.tJMax,
        },
    ],
    if (r.passives.isNotEmpty)
      'passive_parts': [
        for (final p in r.passives)
          {
            'part': p.symbol,
            'winding_loss_w': p.windingW,
            'core_loss_w': p.coreW,
            'esr_loss_w': p.esrW,
            'temperature_c': ?p.t,
            'saturates': p.saturates,
          },
      ],
    't_sink_c': ?r.tSink,
    'warnings': r.warnings,
  },
};

final appActionsProvider = NotifierProvider<AppActions, bool>(AppActions.new);

/// Runs the actions. The state says whether they are available: only while the conversation is
/// there to show their cards.
class AppActions extends Notifier<bool> {
  int _running = 0;

  /// Answers of the user that running actions wait for, by the id of the change.
  final _decisions = <int, Completer<bool>>{};

  /// Completes when the user stops the assistant.
  Completer<void>? _stopped;

  /// The changes made by actions in the open project, the last one at the end: the entry of
  /// the conversation, its undo step and the project text right after it.
  final _applied = <({int id, int step, String? json})>[];

  @override
  bool build() {
    // Another project: nothing of the old one can be applied or taken back any more.
    ref.listen(projectProvider.select((s) => s.generation), (_, _) {
      _applied.clear();
      _discardAll();
    });
    return false;
  }

  void setAvailable(bool on) {
    if (!ref.mounted || state == on) return;
    if (!on) stop();
    state = on;
    ref
        .read(appActionHostProvider.notifier)
        .set(on ? AppActionHost(run: run, stop: stop) : null);
  }

  ProjectController get _project => ref.read(projectProvider.notifier);
  Conversation get _chat => ref.read(conversationProvider.notifier);

  /// Runs [a] for the assistant.
  Future<AppActionReplyDto> run(AppActionDto a) async {
    String? result;
    String? error;
    try {
      result = jsonEncode(await _run(a, byAssistant: true));
    } catch (e) {
      error = e is AppActionException ? e.model : errorText(e);
    }
    return AppActionReplyDto(
      resultJson: result ?? '',
      error: error,
      projectJson: ref.read(assistantProjectProvider)?.json,
    );
  }

  AppCommandDto? _parse(String text) => appParseCommand(
    text: text,
    file: ref.read(projectProvider).file,
    names: ref.read(commandNamesProvider),
    language: activeLanguageCode,
  );

  /// Whether the line [text] shows a view that this app does not have.
  bool opensMissingView(String text) {
    final a = _parse(text)?.action;
    if (a == null || a.kind != AppActionKindDto.openView) return false;
    final view = AppView.fromName(a.view);
    return view != null && !ref.read(availableViewsProvider).contains(view);
  }

  /// Whether the typed line [text] is a command, also one that cannot run.
  bool isCommand(String text) => _parse(text) != null;

  /// Runs the typed line [text] if it is a command.
  Future<void> command(String text) async {
    final c = _parse(text);
    if (c == null) return;
    ref.read(startVisibleProvider.notifier).hide();
    final id = _chat.addCommand(text.trim(), note: c.error);
    final action = c.action;
    if (action == null) return;
    try {
      final r = await _run(action, byAssistant: false);
      final l = currentL10n;
      final note = switch (r) {
        {'status': 'discarded'} => l.shellCommandCancelled,
        {'status': 'applied', 'changes': []} => l.shellCommandSameValue,
        {'calculation_error': final String e} => e,
        _ => null,
      };
      if (note != null) _chat.commandNote(id, note);
    } catch (e) {
      _chat.commandNote(
        id,
        e is AppActionException ? e.user : localizedError(e),
      );
    }
  }

  /// The user's answer to the change card [id].
  void decide(int id, {required bool apply}) =>
      _decisions.remove(id)?.complete(apply);

  /// The user stopped the assistant: open cards count as discarded, and nobody waits for a
  /// running calculation any more.
  void stop() {
    _discardAll();
    _stopped?.complete();
    _stopped = null;
  }

  void _discardAll() {
    final open = [..._decisions.values];
    _decisions.clear();
    for (final d in open) {
      d.complete(false);
    }
  }

  Future<Map<String, Object?>> _run(
    AppActionDto a, {
    required bool byAssistant,
  }) async {
    final slot = ref.read(appActionHostProvider.notifier);
    _running++;
    slot.acting = true;
    try {
      return switch (a.kind) {
        AppActionKindDto.openView => _openView(a.view),
        AppActionKindDto.calculate => await _calculate(),
        AppActionKindDto.plot => _plot(a.signals),
        AppActionKindDto.newProject => await _newProject(a),
        AppActionKindDto.openExample => await _openExample(a.example),
        AppActionKindDto.openRecent => await _openRecent(a.recent),
        AppActionKindDto.changeProject => await _change(
          a.values,
          byAssistant: byAssistant,
        ),
        AppActionKindDto.undo => await _undo(),
      };
    } finally {
      _running--;
      slot.acting = _running > 0;
    }
  }

  Map<String, Object?> _openView(String name) {
    final view = AppView.fromName(name);
    if (view == null) {
      throw AppActionException('there is no view "$name"', name);
    }
    if (!ref.read(availableViewsProvider).contains(view)) {
      final l = currentL10n;
      throw AppActionException(
        'the view "$name" is not in this version of the app',
        l.webDemoNoView(appViewLabel(l, view)),
      );
    }
    ref.read(sideTabsProvider.notifier).open(view);
    return {'opened': name};
  }

  /// Runs the project in its own mode, as "Calculate" does, and waits for the numbers.
  Future<Map<String, Object?>> _calculate() async {
    final s = ref.read(projectProvider);
    if (!s.canCalculate) {
      final missing = [...s.fieldErrors, ...s.missingInputs].join(', ');
      throw AppActionException(
        s.validationError ?? 'inputs missing or not a number: $missing',
        s.validationError ?? currentL10n.shellCalculateInputs(missing),
      );
    }
    ref.read(startVisibleProvider.notifier).hide();
    _project.calculate();
    return _result();
  }

  Future<Map<String, Object?>> _result() async {
    final stopped = (_stopped ??= Completer()).future;
    final r = await Future.any([_chat.lastResult(), stopped.then((_) => null)]);
    final l = currentL10n;
    if (r == null) {
      throw AppActionException('stopped by the user', l.shellResultCancelled);
    }
    return switch (r.phase) {
      ResultPhase.done => r.data ?? const {},
      ResultPhase.failed => throw AppActionException(
        r.error ?? 'the calculation failed',
        r.error ?? '',
      ),
      ResultPhase.cancelled => throw AppActionException(
        'cancelled by the user',
        l.shellResultCancelled,
      ),
      _ => throw AppActionException(
        'another calculation or project came first',
        l.shellResultReplaced,
      ),
    };
  }

  /// [out] with the result of the calculation that [run] starts, or why there is none. What
  /// was done before stays done.
  Future<Map<String, Object?>> _with(
    Map<String, Object?> out,
    Future<Map<String, Object?>> Function() run,
  ) async {
    try {
      return {...out, 'result': await run()};
    } catch (e) {
      return {...out, 'calculation_error': '$e'};
    }
  }

  Map<String, Object?> _plot(List<String> signals) {
    final l = currentL10n;
    final status = ref.read(plotSourceStatusProvider(PlotSourceKind.project));
    final data = status.data;
    if (data == null) {
      throw switch (status.phase) {
        PlotSourcePhase.analytic => AppActionException(
          'the analytic mode has no waveforms; set mode to switching or '
          'shooting and calculate first',
          l.shellPlotAnalytic,
        ),
        _ => AppActionException(
          'there is no finished run with waveforms; calculate first',
          l.shellPlotNoRun,
        ),
      };
    }
    try {
      ref.read(plotControllerProvider.notifier)
        // The plot page keeps this choice when it opens.
        ..markRunsSeen(ref.read(plotSourceRecencyProvider).version)
        ..showSignals(data, signals);
    } catch (e) {
      final known = data.signals.map((s) => s.name).join(', ');
      throw AppActionException(
        '$e; the signals are $known',
        '${localizedError(e)}\n${l.shellPlotSignals(known)}',
      );
    }
    ref.read(sideTabsProvider.notifier).open(AppView.plot);
    return {'plotted': signals};
  }

  /// Whether the open project may be replaced (asks about unsaved changes).
  Future<bool> _mayReplace() async =>
      await ref.read(projectActionsProvider).confirmDiscard?.call() ?? true;

  /// [a] with the name of its template if it has values but no name: the default name of a
  /// template ("Buck 48→12 V, 20 A") tells its default values.
  static AppActionDto _named(AppActionDto a) {
    final template = templateRegistryEntries
        .where((t) => t.key == a.template)
        .firstOrNull;
    if (template == null || a.name != null || a.values.isEmpty) return a;
    return AppActionDto(
      kind: a.kind,
      view: a.view,
      signals: a.signals,
      template: a.template,
      netlist: a.netlist,
      name: templateText(template.labelKey),
      values: a.values,
      example: a.example,
      recent: a.recent,
    );
  }

  Future<Map<String, Object?>> _newProject(AppActionDto a) async {
    final o = appNewProjectFile(
      action: _named(a),
      userLibraryJson: ref.read(userLibraryJsonProvider),
    );
    if (!await _mayReplace()) return const {'status': 'discarded'};
    _project.newFromFile(o.file);
    ref.read(startVisibleProvider.notifier).hide();
    if (appCalculatesAtOnce(file: o.file) &&
        ref.read(projectProvider).canCalculate) {
      _project.calculate();
    }
    return _opened();
  }

  Future<Map<String, Object?>> _openExample(String id) async {
    final example = exampleById(id);
    if (example == null) {
      throw AppActionException(
        'there is no example "$id"; the examples are '
        '${exampleProjects.map((e) => e.id).join(', ')}',
        currentL10n.shellNoExample(id),
      );
    }
    return _open(() async {
      await ref.read(projectActionsProvider).openExample?.call(example);
      return null;
    });
  }

  Future<Map<String, Object?>> _openRecent(int index) async {
    final recent = await ref.read(recentFilesProvider.future);
    if (index >= recent.length) {
      throw AppActionException(
        'there are ${recent.length} recent projects',
        currentL10n.shellNoRecent(recent.length),
      );
    }
    return _open(
      () async =>
          ref.read(projectActionsProvider).openPath?.call(recent[index]),
    );
  }

  /// Opens a project with [open], which asks about unsaved changes and tells the user why a
  /// file cannot be read.
  Future<Map<String, Object?>> _open(Future<Object?> Function() open) async {
    final before = ref.read(projectProvider).generation;
    if (await open() == false) {
      throw AppActionException(
        'the file could not be opened',
        currentL10n.shellOpenFailed,
      );
    }
    return ref.read(projectProvider).generation == before
        ? const {'status': 'discarded'}
        : _opened();
  }

  /// Name and inputs of the project that was just opened, with its results if they are
  /// calculated at once.
  Future<Map<String, Object?>> _opened() async {
    final s = ref.read(projectProvider);
    final out = (jsonDecode(appProjectInputs(file: s.file)) as Map)
        .cast<String, Object?>();
    return s.calculated == null ? out : _with(out, _result);
  }

  Future<Map<String, Object?>> _change(
    List<AppEditDto> values, {
    required bool byAssistant,
  }) async {
    final s = ref.read(projectProvider);
    final l = currentL10n;
    if (s.readOnly) {
      if (!byAssistant) {
        throw AppActionException('read-only', l.projectReadOnlyEdit);
      }
      return const {
        'status': 'refused',
        'reason': 'a released version is read-only',
      };
    }
    AppEditOutcomeDto outcome() => appApplyEdits(
      file: ref.read(projectProvider).file,
      values: values,
      userLibraryJson: ref.read(userLibraryJsonProvider),
    );
    var o = outcome();
    if (o.changes.isEmpty) return const {'status': 'applied', 'changes': []};
    final ask =
        byAssistant && !ref.read(assistantProvider).settings.applyDirectly;
    int? card;
    final tabs = ref.read(sideTabsProvider.notifier);
    if (ask) {
      final id = card = _chat.addChange(
        o.changes,
        byAssistant: byAssistant,
        phase: ChangePhase.pending,
      );
      tabs
        ..popUp(AppView.project, background: true)
        // The question must be seen, also where the tabs cover the conversation.
        ..showChat(true);
      final yes = await (_decisions[id] = Completer()).future;
      if (!yes) {
        _chat.changePhase(id, ChangePhase.discarded);
        return const {'status': 'discarded', 'reason': 'by the user'};
      }
      // The user may have edited the project in the meantime.
      try {
        o = outcome();
      } catch (_) {
        _chat.changePhase(id, ChangePhase.discarded);
        rethrow;
      }
    }
    final before = _project.lastStep;
    _project
      ..applyFile(o.file, ownStep: true)
      ..clearFieldErrors('')
      ..refreshForm();
    ref.read(schematicProjectLinkProvider).syncProjectToEditor();
    // The receipt comes after the change.
    final int id;
    if (card == null) {
      id = _chat.addChange(
        o.changes,
        byAssistant: byAssistant,
        phase: ChangePhase.applied,
      );
      tabs.popUp(AppView.project, background: true);
    } else {
      id = card;
      _chat.changePhase(id, ChangePhase.applied, changes: o.changes);
    }
    final step = _project.lastStep;
    if (step != null && step != before) {
      _applied.add((id: id, step: step, json: _project.currentJson));
    }
    return _with({
      'status': 'applied',
      'changes': [for (final c in o.changes) c.modelText],
    }, _calculate);
  }

  /// Whether [undo] takes back the change [id] now: it is the last one, the project is still as
  /// the change left it, and no edit by hand lies between (also one that was typed back).
  bool canUndo(int id) {
    final last = _applied.lastOrNull;
    return last != null &&
        last.id == id &&
        last.step == _project.lastStep &&
        last.json == _project.currentJson;
  }

  /// "Take back" on the card of a change.
  void undoChange(int id) {
    if (canUndo(id)) unawaited(_undo());
  }

  /// Takes back the last change and calculates again, as the change itself did: the results
  /// would else be those of the values that are gone.
  Future<Map<String, Object?>> _undo() async {
    final l = currentL10n;
    final last = _applied.lastOrNull;
    if (last == null) {
      throw AppActionException(
        'there is no change to take back',
        l.shellUndoNothing,
      );
    }
    if (!canUndo(last.id)) {
      throw AppActionException(
        'the user has edited the project since the last change; they can undo '
        'their own edits with Ctrl+Z',
        l.shellUndoEdited,
      );
    }
    final before = ref.read(projectProvider).file;
    _project.undo();
    ref.read(schematicProjectLinkProvider).syncProjectToEditor();
    _applied.removeLast();
    _chat.changePhase(last.id, ChangePhase.undone);
    return _with({
      'undone': [
        for (final c in appChangedParameters(
          before: before,
          after: ref.read(projectProvider).file,
        ))
          c.modelText,
      ],
    }, _calculate);
  }
}

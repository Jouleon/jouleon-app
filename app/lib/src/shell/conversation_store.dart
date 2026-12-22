// Saved conversations (v3.4.0, jouleon/jouleon#382): one JSON file per conversation in the
// folder `conversations` of Jouleon's data folder on this device. They are never part of a
// project file or a Git workspace, because they can hold things that a team should not get.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../features/assistant/assistant_controller.dart';
import '../features/assistant/assistant_settings.dart' show jouleonDataDir;
import '../rust/app_actions.dart';
import 'conversation.dart';

/// Version of the stored form; files of a newer one are left alone.
const _version = 1;

/// One conversation as it is stored.
@immutable
class SavedConversation {
  const SavedConversation({
    required this.id,
    required this.title,
    required this.updated,
    required this.entries,
    this.project,
  });

  /// File name without extension ([newConversationId]).
  final String id;

  /// First question or command, else the project name.
  final String title;

  /// Project file it belongs to; `null` for a project that was never saved.
  final String? project;
  final DateTime updated;

  /// [conversationToJson].
  final List<Object?> entries;

  Map<String, Object?> toJson() => {
    'version': _version,
    'id': id,
    'title': title,
    'project': ?project,
    'updated': updated.toUtc().toIso8601String(),
    'entries': entries,
  };

  /// `null` for content that is no conversation of this version.
  static SavedConversation? fromJson(Object? json) => switch (json) {
    {
      'version': _version,
      'id': final String id,
      'title': final String title,
      'updated': final String updated,
      'entries': final List<Object?> entries,
    }
        when _idForm.hasMatch(id) =>
      SavedConversation(
        id: id,
        title: title,
        project: json['project'] is String ? json['project'] as String : null,
        updated: DateTime.tryParse(updated)?.toLocal() ?? DateTime(2000),
        entries: entries,
      ),
    _ => null,
  };

  static final _idForm = RegExp(r'^[0-9a-z-]+$');
}

/// A new id: the time in ms and a random part.
String newConversationId(DateTime now) =>
    '${now.millisecondsSinceEpoch}-'
    '${Random().nextInt(1 << 32).toRadixString(16).padLeft(8, '0')}';

/// Longest stored result of one tool call in characters.
const maxStoredResult = 50000;

/// Title of a conversation.
String conversationTitle(
  List<ConversationEntry> entries,
  List<ChatTurn> turns,
) {
  for (final e in entries) {
    final text = switch (e) {
      QuestionEntry(:final index) => turns.elementAtOrNull(index)?.user,
      CommandEntry(:final text) => text,
      _ => null,
    };
    if (text != null) return text.replaceAll(RegExp(r'\s+'), ' ');
  }
  return entries.whereType<ProjectEntry>().firstOrNull?.name ??
      entries.whereType<ResultEntry>().firstOrNull?.name ??
      currentL10n.shellChatUntitled;
}

/// The conversation for [SavedConversation.entries]. The questions and answers hold their text,
/// a calculation its main numbers.
List<Object?> conversationToJson(
  List<ConversationEntry> entries,
  List<ChatTurn> turns,
) => [
  for (final e in entries)
    ?switch (e) {
      ProjectEntry() => {'type': 'project', 'name': e.name, 'new': e.isNew},
      QuestionEntry(:final index) => switch (turns.elementAtOrNull(index)) {
        null => null,
        final t => {'type': 'question', ...t.toJson(maxStoredResult)},
      },
      AnswerEntry() => {'type': 'answer'},
      CommandEntry() => {'type': 'command', 'text': e.text, 'note': ?e.note},
      ChangeEntry() => {
        'type': 'change',
        'phase': e.phase.name,
        'by_assistant': e.byAssistant,
        'changes': [
          for (final c in e.changes)
            {
              'parameter': c.parameter,
              'symbol': c.symbol,
              'unit': c.unit,
              'old': c.oldNumber ?? c.oldText,
              'new': c.newNumber ?? c.newText,
              'text': c.modelText,
            },
        ],
      },
      ResultEntry() => {
        'type': 'result',
        'name': e.name,
        'phase': e.phase.name,
        'total_w': ?e.totalW,
        'efficiency': ?e.efficiency,
        if (e.hottest case final h?)
          'hottest': {'name': h.name, 't_j': h.tJ, 't_j_max': ?h.tJMax},
        'warnings': e.warnings,
        'error': ?e.error,
      },
    },
];

/// Reads [conversationToJson]; [nextId] numbers the entries. What was still open when the app
/// ended counts as discarded or not finished; unknown entries are left out.
(List<ChatTurn>, List<ConversationEntry>) conversationFromJson(
  List<Object?> json,
  int Function() nextId,
) {
  final turns = <ChatTurn>[];
  final entries = <ConversationEntry>[];
  double? number(Object? x) => x is num ? x.toDouble() : null;
  String? string(Object? x) => x is String ? x : null;
  T? named<T extends Enum>(List<T> values, Object? name) =>
      values.where((v) => v.name == name).firstOrNull;
  var answered = 0;
  for (final e in json) {
    if (e is! Map) continue;
    switch (e['type']) {
      case 'project':
        entries.add(
          ProjectEntry(name: string(e['name']) ?? '', isNew: e['new'] == true),
        );
      case 'question':
        entries.add(QuestionEntry(turns.length));
        turns.add(ChatTurn.fromJson(e));
      case 'answer':
        if (answered < turns.length) entries.add(AnswerEntry(answered++));
      case 'command':
        entries.add(
          CommandEntry(
            id: nextId(),
            text: string(e['text']) ?? '',
            note: string(e['note']),
          ),
        );
      case 'change':
        final phase = named(ChangePhase.values, e['phase']);
        final changes = e['changes'];
        entries.add(
          ChangeEntry(
            id: nextId(),
            byAssistant: e['by_assistant'] == true,
            phase: phase == null || phase == ChangePhase.pending
                ? ChangePhase.discarded
                : phase,
            changes: [
              if (changes is List)
                for (final c in changes)
                  if (c is Map)
                    AppChangeDto(
                      parameter: string(c['parameter']) ?? '',
                      symbol: string(c['symbol']) ?? '',
                      unit: string(c['unit']) ?? '',
                      oldNumber: number(c['old']),
                      oldText: string(c['old']),
                      newNumber: number(c['new']),
                      newText: string(c['new']),
                      modelText: string(c['text']) ?? '',
                    ),
            ],
          ),
        );
      case 'result':
        final phase = named(ResultPhase.values, e['phase']);
        final hot = e['hottest'];
        final tJ = hot is Map ? number(hot['t_j']) : null;
        final warnings = e['warnings'];
        entries.add(
          ResultEntry(
            id: nextId(),
            name: string(e['name']) ?? '',
            phase: phase == null || phase == ResultPhase.running
                ? ResultPhase.replaced
                : phase,
            totalW: number(e['total_w']),
            efficiency: number(e['efficiency']),
            hottest: tJ == null
                ? null
                : (
                    name: string((hot as Map)['name']) ?? '',
                    tJ: tJ,
                    tJMax: number(hot['t_j_max']),
                  ),
            warnings: warnings is int ? warnings : 0,
            error: string(e['error']),
            stored: true,
          ),
        );
    }
  }
  return (turns, entries);
}

/// Persistent conversations; replaced by a fake in widget tests.
abstract interface class ConversationStore {
  /// All readable conversations, in any order.
  Future<List<SavedConversation>> load();

  Future<void> save(SavedConversation c);

  Future<void> delete(String id);
}

/// Stores each conversation as `conversations/<id>.json` in [jouleonDataDir]. Does nothing
/// under `flutter test`, so tests never read or change the developer's own conversations.
class JsonConversationStore implements ConversationStore {
  const JsonConversationStore([this._folder]);

  /// Folder to use instead of the one in [jouleonDataDir].
  final Directory? _folder;

  Directory? get _dir {
    if (_folder != null) return _folder;
    if (kIsWeb || Platform.environment.containsKey('FLUTTER_TEST')) return null;
    final base = jouleonDataDir();
    return base == null
        ? null
        : Directory('${base.path}${Platform.pathSeparator}conversations');
  }

  File? _file(String id) {
    final dir = _dir;
    return dir == null
        ? null
        : File('${dir.path}${Platform.pathSeparator}$id.json');
  }

  @override
  Future<List<SavedConversation>> load() async {
    final dir = _dir;
    if (dir == null || !await dir.exists()) return const [];
    final out = <SavedConversation>[];
    try {
      await for (final f in dir.list()) {
        if (f is! File || !f.path.endsWith('.json')) continue;
        try {
          final c = SavedConversation.fromJson(
            jsonDecode(await f.readAsString()),
          );
          if (c != null) out.add(c);
        } catch (_) {
          // One broken file must not hide the others.
        }
      }
    } catch (_) {
      // An unreadable folder: no conversations.
    }
    return out;
  }

  /// The access in progress: writes of one file must not overlap, and a delete comes last.
  static Future<void> _last = Future.value();

  static Future<void> _next(Future<void> Function() f) =>
      _last = _last.then((_) async {
        try {
          await f();
        } catch (_) {
          // Never fail a message because the conversation could not be written.
        }
      });

  @override
  Future<void> save(SavedConversation c) => _next(() async {
    final f = _file(c.id);
    if (f == null) return;
    if (!await f.parent.exists()) {
      await f.parent.create(recursive: true);
      // For this user only, like the assistant's settings (best effort).
      if (Platform.isLinux || Platform.isMacOS) {
        await Process.run('chmod', ['700', f.parent.path]);
      }
    }
    // First beside it, so that a crash leaves the old file whole.
    final part = File('${f.path}.part');
    await part.writeAsString(jsonEncode(c.toJson()), flush: true);
    await part.rename(f.path);
  });

  @override
  Future<void> delete(String id) => _next(() async {
    final f = _file(id);
    if (f != null && await f.exists()) await f.delete();
  });
}

final conversationStoreProvider = Provider<ConversationStore>(
  (ref) => const JsonConversationStore(),
);

/// The saved conversations, the last used one first.
final savedConversationsProvider =
    NotifierProvider<SavedConversations, List<SavedConversation>>(
      SavedConversations.new,
    );

class SavedConversations extends Notifier<List<SavedConversation>> {
  /// Conversations kept; the ones unused for longest go first.
  static const max = 100;

  /// Deleted before the stored ones were read.
  final _deleted = <String>{};

  ConversationStore get _store => ref.read(conversationStoreProvider);

  @override
  List<SavedConversation> build() {
    Future.microtask(() async {
      final stored = await _store.load();
      if (!ref.mounted) return;
      final known = {..._deleted, for (final c in state) c.id};
      _set([
        ...state,
        for (final c in stored)
          if (!known.contains(c.id)) c,
      ]);
    });
    return const [];
  }

  void _set(List<SavedConversation> all) {
    all.sort((a, b) => b.updated.compareTo(a.updated));
    for (final c in all.skip(max)) {
      _store.delete(c.id);
    }
    state = all.take(max).toList();
  }

  /// Adds or replaces [c].
  void put(SavedConversation c) {
    if (_deleted.contains(c.id)) return;
    _set([
      c,
      for (final o in state)
        if (o.id != c.id) o,
    ]);
    _store.save(c);
  }

  /// Deletes the conversation [id] for good.
  void delete(String id) {
    _deleted.add(id);
    state = [
      for (final c in state)
        if (c.id != id) c,
    ];
    _store.delete(id);
  }

  void deleteAll() {
    for (final c in [...state]) {
      delete(c.id);
    }
  }
}

// Fakes of the assistant bridge for widget tests (no Rust): a connection whose events the
// test pushes, a settings store in memory, a model downloader without network.
import 'dart:async';

import 'package:jouleon/src/features/assistant/assistant_service.dart';
import 'package:jouleon/src/features/assistant/assistant_settings.dart';
import 'package:jouleon/src/features/assistant/model_download.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/app_actions.dart';

AssistantEventDto ev(
  AssistantEventKind kind, {
  String text = '',
  String id = '',
  String name = '',
  String json = '',
  bool toolError = false,
  List<UnverifiedNumberDto> unverified = const [],
}) => AssistantEventDto(
  kind: kind,
  text: text,
  toolCallId: id,
  toolName: name,
  json: json,
  toolError: toolError,
  unverifiedNumbers: unverified,
);

class FakeConnection implements AssistantConnection {
  FakeConnection({this.isLocal = true, this.backendName = 'local: fake'});

  @override
  final bool isLocal;

  @override
  final String backendName;

  final sent = <String>[];
  StreamController<AssistantEventDto>? controller;
  int cancels = 0;
  int resets = 0;
  bool disposed = false;

  /// Pushes [e]; a final event closes the stream like Rust does.
  void push(AssistantEventDto e) {
    controller!.add(e);
    if (e.kind == AssistantEventKind.answer ||
        e.kind == AssistantEventKind.error ||
        e.kind == AssistantEventKind.cancelled) {
      controller!.close();
    }
  }

  @override
  Stream<AssistantEventDto> send(String text) {
    sent.add(text);
    controller = StreamController<AssistantEventDto>();
    return controller!.stream;
  }

  @override
  void cancel() => cancels++;

  @override
  Future<void> reset() async => resets++;

  /// Every `setProject` call, in order (`null`: no project).
  final projects = <String?>[];

  @override
  Future<void> setProject(String? json) async => projects.add(json);

  /// Every `restore` call, in order.
  final restored = <List<AssistantPastTurnDto>>[];

  @override
  Future<void> restore(List<AssistantPastTurnDto> turns) async =>
      restored.add(turns);

  /// Runs an app action like a tool call of the model; `null` until the app offers them.
  Future<AppActionReplyDto> Function(AppActionDto action)? app;

  @override
  Future<void> setAppHost(
    Future<AppActionReplyDto> Function(AppActionDto action) run,
  ) async => app = run;

  @override
  void dispose() => disposed = true;
}

/// An app action with only the fields that [kind] needs.
AppActionDto action(
  AppActionKindDto kind, {
  String view = '',
  List<String> signals = const [],
  String? template,
  String? name,
  Map<String, Object> values = const {},
  String example = '',
  int recent = 0,
}) => AppActionDto(
  kind: kind,
  view: view,
  signals: signals,
  template: template,
  name: name,
  values: [
    for (final MapEntry(:key, :value) in values.entries)
      AppEditDto(
        parameter: key,
        number: value is num ? value.toDouble() : null,
        text: value is String ? value : null,
      ),
  ],
  example: example,
  recent: recent,
);

class FakeAssistantService implements AssistantService {
  FakeAssistantService({
    FakeConnection? connection,
    this.failWith,
    List<RecommendedModelDto>? models,
  }) : connection = connection ?? FakeConnection(),
       models = models ?? const [];

  FakeConnection connection;
  Object? failWith;
  final List<RecommendedModelDto> models;
  final connected = <AssistantSettings>[];

  /// Completes the next connect; `null`: connect at once.
  Completer<void>? gate;

  @override
  Future<AssistantConnection> connect(AssistantSettings settings) async {
    connected.add(settings);
    if (gate != null) await gate!.future;
    if (failWith != null) throw failWith!;
    return connection;
  }

  @override
  List<ExamplePromptDto> examplePrompts() => const [
    ExamplePromptDto(
      id: 'buck-losses',
      language: 'en',
      prompt: 'What are the losses of a 48 V to 12 V buck?',
    ),
    ExamplePromptDto(
      id: 'b6-losses',
      language: 'de',
      prompt: 'Wie hoch sind die Verluste des B6-Wechselrichters?',
    ),
  ];

  @override
  List<RecommendedModelDto> recommendedModels() => models;
}

class FakeSettingsStore implements AssistantSettingsStore {
  FakeSettingsStore([this.stored]);

  AssistantSettings? stored;
  final saved = <AssistantSettings>[];

  @override
  Future<AssistantSettings?> load() async => stored;

  @override
  Future<void> save(AssistantSettings settings) async {
    saved.add(settings);
    stored = settings;
  }
}

class FakeDownloader implements ModelDownloader {
  final requests = <String>[];
  void Function(int, int?, bool)? progress;
  final done = Completer<String>();

  @override
  Future<String?> existing(RecommendedModelDto m) async => null;

  @override
  Future<String> download(
    RecommendedModelDto m, {
    required void Function(int received, int? total, bool verifying) onProgress,
    required Completer<void> cancel,
  }) {
    requests.add(m.id);
    progress = onProgress;
    return done.future;
  }
}

RecommendedModelDto model({
  required String id,
  String? sha256,
  int? size,
  List<ModelFilePartDto> extraParts = const [],
}) => RecommendedModelDto(
  id: id,
  name: 'Model $id',
  fileName: '$id.gguf',
  url: 'https://example.invalid/$id.gguf',
  sha256: sha256,
  sizeBytes: size == null ? null : BigInt.from(size),
  licence: 'Apache-2.0',
  minRamBytes: BigInt.from(4 << 30),
  extraParts: extraParts,
  totalSizeBytes: size == null
      ? null
      : BigInt.from(
          size + extraParts.fold<int>(0, (a, p) => a + p.sizeBytes.toInt()),
        ),
);

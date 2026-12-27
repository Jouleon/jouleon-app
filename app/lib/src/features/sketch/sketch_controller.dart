// State of the sketch import: the photo, the draft the user edits, and what Rust makes of it.
//
// Every change of the draft goes to `sketch_review` (jouleon-ffi): it follows the wires in the
// photo and answers with nets, values, open questions, the schematic and the converters it
// matches. Nothing is decided here; an answer of the user is an entry of the draft.
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../error_log.dart';
import '../../messages.dart';
import '../../platform.dart';
import '../../rust/api.dart';
import '../../rust/schematic.dart';
import '../../rust/sketch.dart';
import '../assistant/assistant_controller.dart';
import '../assistant/assistant_settings.dart';
import '../assistant/claude_code.dart';
import '../schematic/schematic_api.dart';
import 'sketch_model.dart';
import 'sketch_photo.dart';

/// The Rust calls of the import. Tests may replace the reading.
class SketchApi {
  const SketchApi();

  Future<SketchImage> image(ui.Image photo) async => SketchImage.newInstance(
    width: photo.width,
    height: photo.height,
    rgba: await photoPixels(photo),
  );

  Future<SketchReviewDto> review(
    SketchImage image,
    SketchDraftDto draft,
    String title,
  ) => sketchReview(image: image, draft: draft, title: title);

  /// Finds the parts on this device; the photo goes nowhere.
  Future<SketchDraftDto> findParts(SketchImage image) =>
      sketchFindParts(image: image);

  /// Shows the photo to the user's cloud model ([AssistantSettings.cloudAllowed]). [onCancel]
  /// gets what ends work outside of Rust.
  Future<SketchDraftDto> read(
    SketchImage image,
    AssistantSettings s,
    RunControl control, {
    required ClaudeCodeClient Function() claudeCode,
    required void Function(void Function() cancel) onCancel,
  }) async {
    if (s.cloudAccess == CloudAccess.subscription && isDesktopPlatform) {
      final client = claudeCode();
      onCancel(client.cancel);
      final status = await client.checkStatus(s.claudeCodePath);
      if (!status.ready) throw SketchMessage(status.message(currentL10n));
      final exe = status.executable!;
      return sketchReadClaudeCode(
        image: image,
        model: s.cloudModel,
        cloudConsent: s.cloudAllowed,
        control: control,
        generate: (request, png) => client.generate(
          executable: exe,
          model: s.cloudModel,
          request: request,
          png: png,
        ),
      );
    }
    return sketchReadCloud(
      image: image,
      config: AssistantConfigDto(
        backend: AssistantBackendKind.cloud,
        nCtx: s.nCtx,
        nThreads: s.nThreads,
        cloudApiKey: s.apiKey,
        cloudModel: s.cloudModel,
        language: activeLanguageCode,
        cloudConsent: s.cloudAllowed,
      ),
      control: control,
    );
  }
}

/// Its own client: ending a reading does not end a turn of the assistant.
final _claudeCodeProvider = Provider<ClaudeCodeClient>(
  (ref) => ClaudeCodeClient(),
);

final sketchApiProvider = Provider<SketchApi>((ref) => const SketchApi());

/// What a tap or a drag in the photo does.
enum SketchTool {
  /// Selects, moves and resizes boxes; elsewhere it moves the photo.
  select,

  /// Places a part: a tap for a box of the usual size, a drag for its exact size.
  part,

  /// Covers writing with a box, so that it is not taken for a wire.
  text,

  /// Connects two pins, one tap each.
  connect,

  /// Cuts the photo to the dragged box (only before there are parts).
  crop,
}

/// The state of the import.
class SketchState {
  const SketchState({
    this.photo,
    this.image,
    this.draft,
    this.title = '',
    this.review,
    this.reviewed,
    this.tool = SketchTool.select,
    this.addKind = SchematicSymbolKind.resistor,
    this.selectedPart,
    this.selectedText,
    this.connectFrom,
    this.loading = false,
    this.reviewing = false,
    this.reading = false,
    this.cloud = false,
    this.error,
    this.canUndo = false,
    this.canRedo = false,
  });

  /// The photo as shown; `null` before one was chosen.
  final ui.Image? photo;

  /// The photo in Rust.
  final SketchImage? image;

  /// The draft; `null` without a photo.
  final SketchDraftDto? draft;

  /// Name of the schematic.
  final String title;

  /// The last answer of Rust; it may be older than [draft] while [reviewing].
  final SketchReviewDto? review;

  /// The draft that [review] answers.
  final SketchDraftDto? reviewed;

  final SketchTool tool;

  /// Kind of the next part of [SketchTool.part].
  final SchematicSymbolKind addKind;

  /// Index of the selected part in the draft.
  final int? selectedPart;

  /// Index of the selected cover of writing.
  final int? selectedText;

  /// First pin of [SketchTool.connect].
  final SketchPinDto? connectFrom;

  /// A photo is being decoded.
  final bool loading;
  final bool reviewing;

  /// The parts are being found, by the cloud model or on this device.
  final bool reading;

  /// While [reading]: it is the cloud model.
  final bool cloud;

  /// Last error, in the language of the app.
  final String? error;
  final bool canUndo;
  final bool canRedo;

  bool get hasParts => draft?.parts.isNotEmpty ?? false;

  /// What the last answer says about part [index] of the draft; `null` if there is no such
  /// part or the answer does not know it yet.
  SketchPartViewDto? viewAt(int index) {
    final part = index < 0 ? null : draft?.parts.elementAtOrNull(index);
    final seen = reviewed?.parts;
    if (part == null || seen == null) return null;
    var i = seen.indexWhere((p) => p.name == part.name && p.area == part.area);
    // Just renamed: known by its place. Just moved: known by its name, if only one has it.
    if (i < 0 && seen.elementAtOrNull(index)?.area == part.area) i = index;
    if (i < 0 && seen.where((p) => p.name == part.name).length == 1) {
      i = seen.indexWhere((p) => p.name == part.name);
    }
    return i < 0 ? null : review?.parts.elementAtOrNull(i);
  }

  /// Questions to answer before the circuit is taken over.
  int get questions =>
      review?.issues
          .where((i) => i.level == SketchIssueLevel.question)
          .length ??
      0;

  SketchState copyWith({
    ui.Image? photo,
    SketchImage? image,
    SketchDraftDto? draft,
    String? title,
    SketchReviewDto? Function()? review,
    SketchDraftDto? reviewed,
    SketchTool? tool,
    SchematicSymbolKind? addKind,
    int? Function()? selectedPart,
    int? Function()? selectedText,
    SketchPinDto? Function()? connectFrom,
    bool? loading,
    bool? reviewing,
    bool? reading,
    bool? cloud,
    String? Function()? error,
    bool? canUndo,
    bool? canRedo,
  }) => SketchState(
    photo: photo ?? this.photo,
    image: image ?? this.image,
    draft: draft ?? this.draft,
    title: title ?? this.title,
    review: review != null ? review() : this.review,
    reviewed: reviewed ?? this.reviewed,
    tool: tool ?? this.tool,
    addKind: addKind ?? this.addKind,
    selectedPart: selectedPart != null ? selectedPart() : this.selectedPart,
    selectedText: selectedText != null ? selectedText() : this.selectedText,
    connectFrom: connectFrom != null ? connectFrom() : this.connectFrom,
    loading: loading ?? this.loading,
    reviewing: reviewing ?? this.reviewing,
    reading: reading ?? this.reading,
    cloud: cloud ?? this.cloud,
    error: error != null ? error() : this.error,
    canUndo: canUndo ?? this.canUndo,
    canRedo: canRedo ?? this.canRedo,
  );
}

typedef _Step = ({ui.Image photo, SketchImage image, SketchDraftDto draft});

final sketchProvider =
    NotifierProvider.autoDispose<SketchController, SketchState>(
      SketchController.new,
    );

class SketchController extends Notifier<SketchState> {
  final _undo = <_Step>[];
  final _redo = <_Step>[];
  static const _maxUndo = 100;

  /// Photos that undo keeps (each turn or cut is a new one).
  static const _maxPhotos = 8;

  /// Number of the last change; the answer to an older one is dropped.
  var _seq = 0;

  /// A field shows a text that is no number; the draft still has the old value.
  bool invalidInput = false;

  /// Ends when Rust has answered for the last draft; `null` while nothing is asked.
  Future<void>? _asking;

  /// The running reading and what ends it outside of Rust.
  RunControl? _control;
  void Function()? _cancelOutside;

  SketchApi get _api => ref.read(sketchApiProvider);

  @override
  SketchState build() {
    ref.onDispose(_stopReading);
    return SketchState(title: currentL10n.sketchDefaultTitle);
  }

  void _fail(Object e, StackTrace st, String where) {
    // Already in the language of the app, and nothing for the log.
    if (e is SketchMessage) {
      if (ref.mounted) state = state.copyWith(error: () => e.text);
      return;
    }
    ErrorReporter.instance.reportFfi(e, st, where);
    if (ref.mounted) state = state.copyWith(error: () => localizedError(e));
  }

  void clearError() => state = state.copyWith(error: () => null);

  // --- Photo.

  /// Asks for a photo ([camera]: takes one) and starts over with it.
  Future<void> choosePhoto({bool camera = false}) async {
    final source = ref.read(sketchPhotoSourceProvider);
    try {
      final bytes = await (camera ? source.takePhoto() : source.pick());
      if (bytes != null && ref.mounted) await openPhoto(bytes);
    } catch (e, st) {
      _fail(e, st, 'choose photo');
    }
  }

  /// Starts over with the picture file [bytes].
  Future<void> openPhoto(Uint8List bytes) async {
    _stopReading();
    state = state.copyWith(loading: true, reading: false, error: () => null);
    try {
      final ui.Image photo;
      try {
        photo = await decodePhoto(bytes);
      } on SketchMessage {
        rethrow;
      } catch (_) {
        throw SketchMessage(currentL10n.sketchPhotoUnreadableError);
      }
      await _setPhoto(photo);
    } catch (e, st) {
      _fail(e, st, 'read photo');
    } finally {
      if (ref.mounted) state = state.copyWith(loading: false);
    }
  }

  /// A photo that the camera app took while Android had ended Jouleon.
  Future<void> recoverPhoto() async {
    try {
      final bytes = await ref.read(sketchPhotoSourceProvider).lostPhoto();
      if (bytes != null && ref.mounted && state.photo == null) {
        await openPhoto(bytes);
      }
    } catch (e, st) {
      _fail(e, st, 'recover photo');
    }
  }

  Future<void> _setPhoto(
    ui.Image photo, {
    bool undoable = false,
    List<SketchRectDto> texts = const [],
  }) async {
    final image = await _api.image(photo);
    if (!ref.mounted) return;
    if (undoable) {
      _remember();
      while ({for (final s in _undo) s.photo}.length > _maxPhotos) {
        _undo.removeAt(0);
      }
    } else {
      _undo.clear();
      _redo.clear();
    }
    _seq++;
    state = SketchState(
      photo: photo,
      image: image,
      draft: SketchDraftDto(
        width: photo.width,
        height: photo.height,
        parts: const [],
        texts: texts,
        crossings: const [],
        joins: const [],
        accepted: const [],
        readNets: const [],
      ),
      title: state.title,
      addKind: state.addKind,
      loading: state.loading,
      canUndo: _undo.isNotEmpty,
    );
  }

  /// Turns the photo by 90° clockwise; only before there are parts.
  Future<void> rotatePhoto() => _change(
    (p) => redrawPhoto(p, quarterTurns: 1),
    (r, p) => ui.Rect.fromLTRB(
      p.height - r.bottom,
      r.left,
      p.height - r.top,
      r.right,
    ),
  );

  /// Shortest side in px that a photo can be cut to.
  static const minCrop = 32.0;

  /// Cuts the photo to [box] (px); only before there are parts. A box beside the photo or one
  /// smaller than [minCrop] is a slip of the hand and changes nothing.
  Future<void> cropPhoto(ui.Rect box) async {
    final photo = state.photo;
    if (photo == null) return;
    final size = ui.Rect.fromLTWH(
      0,
      0,
      photo.width.toDouble(),
      photo.height.toDouble(),
    );
    final part = box.intersect(size);
    if (part.width < minCrop || part.height < minCrop) return;
    final corner = ui.Offset(
      part.left.floorToDouble(),
      part.top.floorToDouble(),
    );
    await _change(
      (p) => redrawPhoto(p, crop: part),
      (r, _) => r.intersect(part).shift(-corner),
    );
  }

  /// Replaces the photo by [f] of it; [place] tells where a box of the old photo is in the new
  /// one (empty: outside).
  Future<void> _change(
    Future<ui.Image> Function(ui.Image) f,
    ui.Rect Function(ui.Rect r, ui.Image old) place,
  ) async {
    final photo = state.photo;
    if (photo == null || state.hasParts || state.loading || state.reading) {
      return;
    }
    state = state.copyWith(loading: true);
    try {
      final texts = [
        for (final t in state.draft!.texts)
          if (place(t.rect, photo) case final r when !r.isEmpty) r.dto,
      ];
      await _setPhoto(await f(photo), undoable: true, texts: texts);
    } catch (e, st) {
      _fail(e, st, 'change photo');
    } finally {
      if (ref.mounted) state = state.copyWith(loading: false);
    }
  }

  // --- Finding the parts.

  /// Finds the parts on this device; they replace those of the draft (undo brings them back).
  /// Without any the draft stays as it is and the user is told.
  Future<void> findParts() => _read(
    (image, _) => _api.findParts(image),
    cloud: false,
    failed: currentL10n.sketchFindFailedError,
  );

  /// Lets the cloud model of the assistant settings read the photo; its parts replace those of
  /// the draft (undo brings them back). The caller has the user's consent for this photo.
  Future<void> read() => _read(
    (image, control) => _api.read(
      image,
      ref.read(assistantProvider).settings,
      control,
      claudeCode: () => ref.read(_claudeCodeProvider),
      onCancel: (f) => _cancelOutside = f,
    ),
    cloud: true,
    failed: currentL10n.sketchReadFailedError,
  );

  Future<void> _read(
    Future<SketchDraftDto> Function(SketchImage image, RunControl control)
    find, {
    required bool cloud,
    required String Function(String reason) failed,
  }) async {
    final image = state.image;
    if (image == null || state.reading || state.loading) return;
    final control = _control = RunControl();
    state = state.copyWith(reading: true, cloud: cloud, error: () => null);
    try {
      final d = await find(image, control);
      if (!ref.mounted || _control != control) return;
      if (d.parts.isEmpty) throw SketchMessage(currentL10n.sketchNothingFound);
      _commit(d, selectedPart: null);
    } catch (e, st) {
      // Cancelled by the user: nothing to report.
      if (ref.mounted && _control == control) {
        // The search on the device needs no network and no account: its failure is a fault of ours.
        if (!cloud && e is! SketchMessage) {
          ErrorReporter.instance.reportFfi(e, st, 'find parts');
        }
        _fail(
          e is SketchMessage
              ? e
              : SketchMessage(
                  failed(
                    errorText(e).replaceFirst(RegExp('^backend error: '), ''),
                  ),
                ),
          st,
          'read sketch',
        );
      }
    } finally {
      if (ref.mounted && _control == control) {
        _control = null;
        _cancelOutside = null;
        state = state.copyWith(reading: false);
      }
    }
  }

  /// Ends the running reading. A search on the device runs to its end (about a second), but its
  /// result is dropped.
  void cancelReading() {
    _stopReading();
    state = state.copyWith(reading: false);
  }

  void _stopReading() {
    _control?.cancel();
    _cancelOutside?.call();
    _control = null;
    _cancelOutside = null;
  }

  // --- Tools and selection.

  void setTool(SketchTool tool, {SchematicSymbolKind? kind}) => state = state
      .copyWith(tool: tool, addKind: kind, connectFrom: () => null);

  void setTitle(String title) {
    if (title == state.title) return;
    state = state.copyWith(title: title);
    if (state.hasParts) _reviewNow();
  }

  void selectPart(int? index) => state = state.copyWith(
    selectedPart: () => index,
    selectedText: () => null,
  );

  void selectText(int? index) => state = state.copyWith(
    selectedText: () => index,
    selectedPart: () => null,
  );

  // --- Editing the draft.

  _Step? get _now => switch (state) {
    SketchState(:final photo?, :final image?, :final draft?) => (
      photo: photo,
      image: image,
      draft: draft,
    ),
    _ => null,
  };

  void _remember() {
    final now = _now;
    if (now == null) return;
    _undo.add(now);
    if (_undo.length > _maxUndo) _undo.removeAt(0);
    _redo.clear();
  }

  /// Makes [d] the draft, undoable, and asks Rust about it.
  void _commit(SketchDraftDto d, {required int? selectedPart}) {
    _remember();
    state = state.copyWith(
      draft: d,
      selectedPart: () => selectedPart,
      selectedText: () => null,
      connectFrom: () => null,
      canUndo: true,
      canRedo: false,
    );
    _reviewNow();
  }

  void _edit(SketchDraftDto Function(SketchDraftDto d) f) {
    final d = state.draft;
    if (d != null && !state.reading) {
      _commit(f(d), selectedPart: state.selectedPart);
    }
  }

  void undo() => _step(_undo, _redo);
  void redo() => _step(_redo, _undo);

  void _step(List<_Step> from, List<_Step> to) {
    final now = _now;
    if (from.isEmpty || now == null || state.reading || state.loading) return;
    to.add(now);
    final s = from.removeLast();
    state = state.copyWith(
      photo: s.photo,
      image: s.image,
      draft: s.draft,
      selectedPart: () => null,
      selectedText: () => null,
      connectFrom: () => null,
      canUndo: _undo.isNotEmpty,
      canRedo: _redo.isNotEmpty,
    );
    _reviewNow();
  }

  /// Asks Rust about the draft. While an answer is on its way, further changes only mark that
  /// one more is needed, so that quick edits do not queue up.
  void _reviewNow() {
    _seq++;
    if (!state.hasParts) {
      state = state.copyWith(review: () => null, reviewing: false);
      return;
    }
    state = state.copyWith(reviewing: true);
    _asking ??= _ask();
  }

  /// Waits until the answer fits the draft.
  Future<void> settled() => _asking ?? Future.value();

  Future<void> _ask() async {
    try {
      while (ref.mounted && state.reviewing) {
        final seq = _seq;
        final draft = state.draft!;
        SketchReviewDto? r;
        try {
          r = await _api.review(state.image!, draft, state.title);
          if (!ref.mounted || seq != _seq) continue;
        } catch (e, st) {
          if (!ref.mounted || seq != _seq) continue;
          _fail(e, st, 'review sketch');
        }
        state = state.copyWith(
          review: () => r,
          reviewed: draft,
          reviewing: false,
        );
      }
    } finally {
      _asking = null;
    }
  }

  /// Side of a part box that is only tapped, px: like the parts there are, else a twelfth of the
  /// photo.
  double get usualSide {
    final d = state.draft!;
    final sides = [
      for (final p in d.parts)
        if (p.kind != SchematicSymbolKind.ground &&
            p.kind != SchematicSymbolKind.netLabel)
          math.max(p.area.rect.width, p.area.rect.height),
    ]..sort();
    return sides.isEmpty
        ? math.max(d.width, d.height) / 12
        : sides[sides.length ~/ 2];
  }

  ui.Rect _inPhoto(ui.Rect r) {
    final d = state.draft!;
    return ui.Rect.fromLTRB(
      r.left.clamp(0, d.width.toDouble()),
      r.top.clamp(0, d.height.toDouble()),
      r.right.clamp(0, d.width.toDouble()),
      r.bottom.clamp(0, d.height.toDouble()),
    );
  }

  /// [to] for a box that was [from]: moved out of the photo it stops at the edge, resized it is
  /// cut there.
  ui.Rect _changed(ui.Rect from, ui.Rect to) {
    final moved =
        (from.width - to.width).abs() < 0.5 &&
        (from.height - to.height).abs() < 0.5;
    if (!moved) return _inPhoto(to);
    final d = state.draft!;
    return _inPhoto(
      ui.Rect.fromLTWH(
        to.left.clamp(0, math.max(0, d.width - to.width)),
        to.top.clamp(0, math.max(0, d.height - to.height)),
        to.width,
        to.height,
      ),
    );
  }

  /// Adds a part of [SketchState.addKind] with box [area] (px) and selects it.
  void addPart(ui.Rect area) {
    final d = state.draft;
    if (d == null || state.reading) return;
    final name = ref.read(schematicApiProvider).newSymbol(state.addKind, 0, 0, [
      for (final p in d.parts) p.name,
    ]).name;
    final part = SketchPartDto(
      name: name,
      kind: state.addKind,
      area: _inPhoto(area).dto,
      dotsReversed: const [],
    );
    _commit(
      d.copyWith(parts: [...d.parts, part]),
      selectedPart: d.parts.length,
    );
  }

  /// Covers writing in [area] (px).
  void addText(ui.Rect area) =>
      _edit((d) => d.copyWith(texts: [...d.texts, _inPhoto(area).dto]));

  /// Replaces part [index]; what the user accepted about the old kind or value is asked again.
  void setPart(int index, SketchPartDto part) => _edit((d) {
    final old = d.parts[index];
    final changed = d.withPart(index, part);
    return part.kind != old.kind
        ? changed.withoutAnswers(old.name)
        : part.text != old.text || part.value != old.value
        ? changed.withoutAnswers(old.name, code: 'value_')
        : changed;
  });

  /// Moves or resizes the box of part [index].
  void setPartArea(int index, ui.Rect area) => _edit((d) {
    final p = d.parts[index];
    return d.withPart(index, p.copyWith(area: _changed(p.area.rect, area).dto));
  });

  void setTextArea(int index, ui.Rect area) {
    _edit(
      (d) => d.copyWith(
        texts: [...d.texts]..[index] = _changed(d.texts[index].rect, area).dto,
      ),
    );
    selectText(index);
  }

  /// Renames part [index]. An empty name is ignored; a taken one becomes a question.
  void renamePart(int index, String name) {
    final n = name.trim();
    if (n.isEmpty || state.draft?.parts[index].name == n) return;
    _edit((d) => d.renamed(index, n));
  }

  /// Deletes the selected part or cover.
  void deleteSelection() {
    final d = state.draft;
    if (d == null || state.reading) return;
    if (state.selectedPart case final i?) {
      _commit(d.withoutPart(i), selectedPart: null);
    } else if (state.selectedText case final i?) {
      _commit(d.copyWith(texts: [...d.texts]..removeAt(i)), selectedPart: null);
    }
  }

  // --- Answers to questions.

  void accept(SketchIssueDto issue) =>
      _edit((d) => d.copyWith(accepted: [...d.accepted, issue.key]));

  void decideCrossing(SketchPointDto at, {required bool connected}) => _edit(
    (d) => d.copyWith(
      crossings: [
        ...d.crossings,
        SketchCrossingDto(at: at, connected: connected),
      ],
    ),
  );

  void join(SketchPinDto a, SketchPinDto b) => _edit(
    (d) => d.copyWith(
      joins: [
        ...d.joins,
        SketchJoinDto(a: a, b: b),
      ],
    ),
  );

  void removeJoin(SketchJoinDto j) =>
      _edit((d) => d.copyWith(joins: [...d.joins]..remove(j)));

  void setGround(SketchPinDto? pin) =>
      _edit((d) => d.copyWith(ground: () => pin));

  /// A tap on [pin] with [SketchTool.connect].
  void connectPin(SketchPinDto pin) {
    final from = state.connectFrom;
    if (from == null || from == pin) {
      state = state.copyWith(connectFrom: () => from == null ? pin : null);
    } else {
      join(from, pin);
    }
  }
}

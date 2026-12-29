// Editor state of the schematic page: the document (bridge DTOs), selection, tool, wire in
// progress, undo/redo history, clipboard and the diagnostics from Rust.
//
// Every edit is a new immutable document pushed on the undo stack. Pin positions, new symbols
// and validation come from Rust through [SchematicApi]; no pin geometry and no physics here.
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../error_log.dart';
import '../../messages.dart';
import '../../rust/schematic.dart';
import 'schematic_api.dart';
import 'schematic_model.dart';

/// What a click on the canvas does.
enum SchematicTool {
  /// Select and move.
  select,

  /// Place a symbol of [SchematicState.placeKind].
  place,

  /// Draw an orthogonal wire.
  wire,

  /// Place a junction dot.
  junction,
}

/// Immutable editor state.
class SchematicState {
  const SchematicState({
    required this.doc,
    this.selection = const Selection(),
    this.tool = SchematicTool.select,
    this.placeKind,
    this.ghostRotation = 0,
    this.ghostMirror = false,
    this.wireDraft = const [],
    this.cursor,
    this.diagnostics = const [],
    this.path,
    this.dirty = false,
    this.canUndo = false,
    this.canRedo = false,
    this.message,
    this.linkedGeneration,
    this.nets,
    this.highlightNet,
    this.documentId = 0,
    this.checksShown = false,
    this.canPaste = false,
  });

  /// The schematic.
  final SchematicDto doc;
  final Selection selection;
  final SchematicTool tool;

  /// Kind placed by [SchematicTool.place].
  final SchematicSymbolKind? placeKind;

  /// Rotation (degrees) and mirror of the symbol about to be placed.
  final int ghostRotation;
  final bool ghostMirror;

  /// Points of the wire being drawn (empty when none).
  final List<GridPointDto> wireDraft;

  /// Grid point under the pointer, `null` outside the canvas.
  final GridPointDto? cursor;

  /// Errors and warnings of the document (Rust `schematic_validate`).
  final List<SchematicDiagnosticDto> diagnostics;

  /// File the document was opened from or saved to.
  final String? path;

  /// Unsaved changes.
  final bool dirty;
  final bool canUndo;
  final bool canRedo;

  /// Last status or error text for the status line.
  final String? message;

  /// `ProjectState.generation` of the project whose own circuit this document is (edits go
  /// into that project), `null` for a free document. See `schematicLinkedProvider`.
  final int? linkedGeneration;

  /// Nets of [doc] (Rust `schematic_nets`) while a net is highlighted, else `null`.
  final SchematicNetsDto? nets;

  /// Index into [nets] of the highlighted net (a click on a wire), `null` for none.
  final int? highlightNet;

  /// Counts the documents loaded into the editor ([SchematicController.load],
  /// [SchematicController.newDocument]); edits keep it. The editor's run result belongs to
  /// one document id and is cleared when another document is loaded.
  final int documentId;

  /// The user asked to simulate: every diagnostic is shown in full, also the connections
  /// that are still missing ([isOpenConnectionDiagnostic]). Off while the user draws, so an
  /// unfinished drawing is not covered in red; stays on until no error is left or another
  /// document is loaded.
  final bool checksShown;

  /// Something was copied, so [SchematicController.paste] inserts it.
  final bool canPaste;

  /// Whether [d] is shown quietly: a missing connection while the user is still drawing.
  bool isQuiet(SchematicDiagnosticDto d) =>
      !checksShown && isOpenConnectionDiagnostic(d.message);

  /// The diagnostics shown in full (list, red and orange marks): all of them once the user
  /// simulated, else all but the missing connections.
  List<SchematicDiagnosticDto> get shownDiagnostics => checksShown
      ? diagnostics
      : [
          for (final d in diagnostics)
            if (!isOpenConnectionDiagnostic(d.message)) d,
        ];

  /// Number of missing connections shown quietly (0 once the user simulated).
  int get quietCount => diagnostics.where(isQuiet).length;

  /// `true` if wire [i] is on the highlighted net.
  bool wireHighlighted(int i) {
    final n = nets, h = highlightNet;
    return n != null && h != null && i < n.wires.length && n.wires[i] == h;
  }

  /// `true` if pin [pin] of symbol [symbol] is on the highlighted net.
  bool pinHighlighted(int symbol, int pin) {
    final n = nets, h = highlightNet;
    if (n == null || h == null || symbol >= n.symbolPins.length) return false;
    final pins = n.symbolPins[symbol].pins;
    return pin < pins.length && pins[pin] == h;
  }

  /// `true` if junction [i] is on the highlighted net.
  bool junctionHighlighted(int i) {
    final n = nets, h = highlightNet;
    return n != null &&
        h != null &&
        i < n.junctions.length &&
        n.junctions[i] == h;
  }

  /// Diagnostics at symbol [i] that are shown in full ([shownDiagnostics]).
  Iterable<SchematicDiagnosticDto> diagnosticsAt(int i) =>
      diagnostics.where((d) => d.symbol == i && !isQuiet(d));

  bool get hasErrors =>
      diagnostics.any((d) => d.severity == SchematicSeverity.error);

  SchematicState copyWith({
    SchematicDto? doc,
    Selection? selection,
    SchematicTool? tool,
    SchematicSymbolKind? placeKind,
    int? ghostRotation,
    bool? ghostMirror,
    List<GridPointDto>? wireDraft,
    GridPointDto? cursor,
    bool clearCursor = false,
    List<SchematicDiagnosticDto>? diagnostics,
    String? path,
    bool? dirty,
    bool? canUndo,
    bool? canRedo,
    String? message,
    bool clearMessage = false,
    int? linkedGeneration,
    bool unlink = false,
    SchematicNetsDto? nets,
    int? highlightNet,
    bool clearHighlight = false,
    bool? checksShown,
    bool? canPaste,
  }) => SchematicState(
    doc: doc ?? this.doc,
    selection: selection ?? this.selection,
    tool: tool ?? this.tool,
    placeKind: placeKind ?? this.placeKind,
    ghostRotation: ghostRotation ?? this.ghostRotation,
    ghostMirror: ghostMirror ?? this.ghostMirror,
    wireDraft: wireDraft ?? this.wireDraft,
    cursor: clearCursor ? null : (cursor ?? this.cursor),
    diagnostics: diagnostics ?? this.diagnostics,
    path: path ?? this.path,
    dirty: dirty ?? this.dirty,
    canUndo: canUndo ?? this.canUndo,
    canRedo: canRedo ?? this.canRedo,
    message: clearMessage ? null : (message ?? this.message),
    linkedGeneration: unlink
        ? null
        : (linkedGeneration ?? this.linkedGeneration),
    nets: clearHighlight ? null : (nets ?? this.nets),
    highlightNet: clearHighlight ? null : (highlightNet ?? this.highlightNet),
    documentId: documentId,
    checksShown: checksShown ?? this.checksShown,
    canPaste: canPaste ?? this.canPaste,
  );
}

/// Copied symbols and wires (positions as in the document).
typedef SchematicClipboard = ({
  List<SchematicSymbolDto> symbols,
  List<SchematicWireDto> wires,
  List<GridPointDto> junctions,
});

final schematicProvider = NotifierProvider<SchematicController, SchematicState>(
  SchematicController.new,
);

class SchematicController extends Notifier<SchematicState> {
  final List<SchematicDto> _undo = [];
  final List<SchematicDto> _redo = [];
  SchematicClipboard? _clipboard;
  int _pasteCount = 0;

  /// Largest number of undo steps kept.
  static const maxUndo = 200;

  SchematicApi get api => ref.read(schematicApiProvider);

  @override
  SchematicState build() => const SchematicState(
    doc: SchematicDto(title: '', symbols: [], wires: [], junctions: []),
  );

  // -------------------------------------------------------------------------------------------
  // Document and history

  List<SchematicDiagnosticDto> _validate(SchematicDto d) {
    try {
      return api.validate(d);
    } catch (e, st) {
      ErrorReporter.instance.reportFfi(e, st, 'check schematic');
      return const [];
    }
  }

  /// Replaces the document by [doc] as one undoable edit.
  void commit(SchematicDto doc, {Selection? selection}) {
    if (sameDoc(doc, state.doc)) {
      if (selection != null) state = state.copyWith(selection: selection);
      return;
    }
    _undo.add(state.doc);
    if (_undo.length > maxUndo) _undo.removeAt(0);
    _redo.clear();
    final diagnostics = _validate(doc);
    state = state.copyWith(
      doc: doc,
      selection: selection ?? _clampSelection(state.selection, doc),
      diagnostics: diagnostics,
      checksShown: state.checksShown && _hasErrors(diagnostics),
      dirty: true,
      canUndo: true,
      canRedo: false,
      clearMessage: true,
      clearHighlight: true,
    );
  }

  static bool _hasErrors(List<SchematicDiagnosticDto> d) =>
      d.any((x) => x.severity == SchematicSeverity.error);

  /// "Simulate": shows every diagnostic in full, also the missing connections. Returns
  /// `true` if the document has errors (the run is blocked).
  bool revealChecks() {
    if (!state.checksShown) state = state.copyWith(checksShown: true);
    return state.hasErrors;
  }

  Selection _clampSelection(Selection s, SchematicDto d) => Selection(
    symbols: s.symbols.where((i) => i < d.symbols.length).toSet(),
    wires: s.wires.where((i) => i < d.wires.length).toSet(),
    junctions: s.junctions.where((i) => i < d.junctions.length).toSet(),
  );

  /// Starts a new, empty document (history cleared).
  void newDocument() => load(
    const SchematicDto(title: '', symbols: [], wires: [], junctions: []),
    path: null,
  );

  /// Shows [doc] (opened from [path]); clears the history. [linkedGeneration]: the document
  /// is the own circuit of the project of that generation (`null`: a free document).
  void load(
    SchematicDto doc, {
    String? path,
    bool dirty = false,
    int? linkedGeneration,
  }) {
    _undo.clear();
    _redo.clear();
    state = SchematicState(
      doc: doc,
      diagnostics: _validate(doc),
      path: path,
      dirty: dirty,
      linkedGeneration: linkedGeneration,
      documentId: state.documentId + 1,
      canPaste: _clipboard != null,
    );
  }

  /// Makes the document the own circuit of the project of [generation].
  void linkTo(int generation) =>
      state = state.copyWith(linkedGeneration: generation, dirty: false);

  /// Marks the document as saved to [path].
  void markSaved(String path) =>
      state = state.copyWith(path: path, dirty: false);

  void setMessage(String? m) => state = m == null
      ? state.copyWith(clearMessage: true)
      : state.copyWith(message: m);

  void undo() {
    if (_undo.isEmpty) return;
    _redo.add(state.doc);
    final d = _undo.removeLast();
    final diagnostics = _validate(d);
    state = state.copyWith(
      doc: d,
      selection: const Selection(),
      diagnostics: diagnostics,
      checksShown: state.checksShown && _hasErrors(diagnostics),
      dirty: true,
      canUndo: _undo.isNotEmpty,
      canRedo: true,
      wireDraft: const [],
      clearHighlight: true,
    );
  }

  void redo() {
    if (_redo.isEmpty) return;
    _undo.add(state.doc);
    final d = _redo.removeLast();
    final diagnostics = _validate(d);
    state = state.copyWith(
      doc: d,
      selection: const Selection(),
      diagnostics: diagnostics,
      checksShown: state.checksShown && _hasErrors(diagnostics),
      dirty: true,
      canUndo: true,
      canRedo: _redo.isNotEmpty,
      wireDraft: const [],
      clearHighlight: true,
    );
  }

  void setTitle(String title) => commit(state.doc.copyWith(title: title));

  // -------------------------------------------------------------------------------------------
  // Tools

  void setTool(SchematicTool tool) => state = state.copyWith(
    tool: tool,
    wireDraft: const [],
    clearHighlight: true,
  );

  /// Places symbols of [kind] on the next clicks.
  void startPlace(SchematicSymbolKind kind) => state = SchematicState(
    doc: state.doc,
    selection: const Selection(),
    tool: SchematicTool.place,
    placeKind: kind,
    cursor: state.cursor,
    diagnostics: state.diagnostics,
    path: state.path,
    dirty: state.dirty,
    canUndo: state.canUndo,
    canRedo: state.canRedo,
    linkedGeneration: state.linkedGeneration,
    documentId: state.documentId,
    checksShown: state.checksShown,
    canPaste: state.canPaste,
  );

  /// Pointer moved to grid point [p] (`null`: left the canvas).
  void hover(GridPointDto? p) {
    if (p == state.cursor) return;
    state = p == null
        ? state.copyWith(clearCursor: true)
        : state.copyWith(cursor: p);
  }

  /// Esc: ends the wire in progress (kept if it has a segment), else leaves the tool, else
  /// clears the selection and the net highlight.
  void escape() {
    if (state.wireDraft.isNotEmpty) {
      finishWire();
      return;
    }
    if (state.tool != SchematicTool.select) {
      setTool(SchematicTool.select);
      return;
    }
    state = state.copyWith(selection: const Selection(), clearHighlight: true);
  }

  /// Click at grid point [p] ([fx], [fy]: exact position in grid units, for hit tests).
  void click(GridPointDto p, double fx, double fy, {bool add = false}) {
    switch (state.tool) {
      case SchematicTool.place:
        _place(p);
      case SchematicTool.wire:
        _wireClick(p);
      case SchematicTool.junction:
        if (!state.doc.junctions.contains(p)) {
          commit(state.doc.copyWith(junctions: [...state.doc.junctions, p]));
        }
      case SchematicTool.select:
        final hit = hitTest(fx, fy);
        if (add) {
          state = state.copyWith(
            selection: state.selection.toggled(hit),
            clearHighlight: true,
          );
        } else {
          state = state.copyWith(selection: hit, clearHighlight: true);
          if (hit.symbols.isEmpty &&
              hit.junctions.isEmpty &&
              hit.wires.length == 1) {
            highlightNetOfWire(hit.wires.single);
          }
        }
    }
  }

  /// Highlights the net of wire [i] (nets from Rust `schematic_nets`); Esc clears it.
  void highlightNetOfWire(int i) {
    final SchematicNetsDto nets;
    try {
      nets = api.nets(state.doc);
    } catch (e, st) {
      ErrorReporter.instance.reportFfi(e, st, 'schematic nets');
      return;
    }
    if (i < 0 || i >= nets.wires.length) return;
    state = state.copyWith(nets: nets, highlightNet: nets.wires[i]);
  }

  /// Double click: ends the wire in progress.
  void doubleClick() {
    if (state.tool == SchematicTool.wire) finishWire();
  }

  void _place(GridPointDto p) {
    final kind = state.placeKind;
    if (kind == null) return;
    final taken = [for (final s in state.doc.symbols) s.name];
    var s = api.newSymbol(kind, p.x, p.y, taken);
    s = s.copyWith(rotation: state.ghostRotation, mirror: state.ghostMirror);
    final symbols = [...state.doc.symbols, s];
    commit(
      state.doc.copyWith(symbols: symbols),
      selection: Selection(symbols: {symbols.length - 1}),
    );
  }

  /// Every pin position of the document.
  Set<GridPointDto> pinPoints() => {
    for (final s in state.doc.symbols) ...api.pins(s),
  };

  void _wireClick(GridPointDto p) {
    final draft = state.wireDraft;
    if (draft.isEmpty) {
      state = state.copyWith(wireDraft: [p]);
      return;
    }
    final pts = simplifyPolyline([
      ...draft,
      ...orthogonalRoute(draft.last, p).skip(1),
    ]);
    state = state.copyWith(wireDraft: pts);
    // Ends on a pin or on another wire: the wire is complete.
    final onPin = pinPoints().contains(p);
    final onWire = state.doc.wires.any((w) => w.contains(p));
    if (pts.length >= 2 && (onPin || onWire)) finishWire();
  }

  /// Commits the wire in progress if it has at least one segment.
  void finishWire() {
    final pts = simplifyPolyline(state.wireDraft);
    state = state.copyWith(wireDraft: const []);
    if (pts.length < 2) return;
    final wires = [...state.doc.wires, SchematicWireDto(points: pts)];
    commit(state.doc.copyWith(wires: wires), selection: const Selection());
  }

  // -------------------------------------------------------------------------------------------
  // Hit tests and selection

  /// Box of symbol [s] in grid units: its pins and position, grown by 0.8.
  ({double l, double t, double r, double b}) symbolBox(SchematicSymbolDto s) {
    var l = s.x.toDouble(), r = l, t = s.y.toDouble(), b = t;
    for (final p in api.pins(s)) {
      l = math.min(l, p.x.toDouble());
      r = math.max(r, p.x.toDouble());
      t = math.min(t, p.y.toDouble());
      b = math.max(b, p.y.toDouble());
    }
    const g = 0.8;
    return (l: l - g, t: t - g, r: r + g, b: b + g);
  }

  /// What lies at ([fx], [fy]) grid units: the topmost symbol, else a junction, else a wire.
  Selection hitTest(double fx, double fy) {
    final d = state.doc;
    for (var i = d.symbols.length - 1; i >= 0; i--) {
      final b = symbolBox(d.symbols[i]);
      if (fx >= b.l && fx <= b.r && fy >= b.t && fy <= b.b) {
        return Selection(symbols: {i});
      }
    }
    for (var i = 0; i < d.junctions.length; i++) {
      final j = d.junctions[i];
      if ((j.x - fx).abs() <= 0.4 && (j.y - fy).abs() <= 0.4) {
        return Selection(junctions: {i});
      }
    }
    for (var i = d.wires.length - 1; i >= 0; i--) {
      if (d.wires[i].distanceTo(fx, fy) <= 0.4) return Selection(wires: {i});
    }
    return const Selection();
  }

  /// Selects everything inside the rectangle (grid units); adds to the selection with [add].
  void selectRect(
    double x0,
    double y0,
    double x1,
    double y1, {
    bool add = false,
  }) {
    final l = math.min(x0, x1), r = math.max(x0, x1);
    final t = math.min(y0, y1), b = math.max(y0, y1);
    bool inside(num x, num y) => x >= l && x <= r && y >= t && y <= b;
    final d = state.doc;
    final s = Selection(
      symbols: {
        for (var i = 0; i < d.symbols.length; i++)
          if (inside(d.symbols[i].x, d.symbols[i].y)) i,
      },
      wires: {
        for (var i = 0; i < d.wires.length; i++)
          if (d.wires[i].points.every((p) => inside(p.x, p.y))) i,
      },
      junctions: {
        for (var i = 0; i < d.junctions.length; i++)
          if (inside(d.junctions[i].x, d.junctions[i].y)) i,
      },
    );
    state = state.copyWith(selection: add ? state.selection.union(s) : s);
  }

  void select(Selection s) => state = state.copyWith(selection: s);

  void selectAll() {
    final d = state.doc;
    select(
      Selection(
        symbols: {for (var i = 0; i < d.symbols.length; i++) i},
        wires: {for (var i = 0; i < d.wires.length; i++) i},
        junctions: {for (var i = 0; i < d.junctions.length; i++) i},
      ),
    );
  }

  // -------------------------------------------------------------------------------------------
  // Edits of the selection

  /// Moves the selection by [delta] grid units as one undo step, with rubber-banding:
  /// selected wires move rigidly; an unselected wire follows at every end that touches a
  /// moved pin, a selected junction or a selected wire (its ends or a segment, a T-joint).
  /// A wire with both ends moved moves rigidly; a wire with one end moved stretches, with a
  /// corner inserted to stay orthogonal.
  void moveSelection(GridPointDto delta) {
    final sel = state.selection;
    if (sel.isEmpty || (delta.x == 0 && delta.y == 0)) return;
    final d = state.doc;
    final moved = <GridPointDto>{
      for (final i in sel.symbols) ...api.pins(d.symbols[i]),
      for (final i in sel.junctions) d.junctions[i],
    };
    final movedWires = [for (final i in sel.wires) d.wires[i]];
    bool follows(GridPointDto p) =>
        moved.contains(p) || movedWires.any((w) => w.contains(p));
    final wires = <SchematicWireDto>[];
    for (var i = 0; i < d.wires.length; i++) {
      final w = d.wires[i];
      if (sel.wires.contains(i)) {
        wires.add(w.moved(delta));
        continue;
      }
      if (w.points.length < 2) {
        wires.add(w);
        continue;
      }
      final first = follows(w.points.first), last = follows(w.points.last);
      wires.add(
        first && last
            ? w.moved(delta)
            : stretchWire(w, delta, first: first, last: last),
      );
    }
    commit(
      d.copyWith(
        symbols: [
          for (var i = 0; i < d.symbols.length; i++)
            sel.symbols.contains(i) ? d.symbols[i].moved(delta) : d.symbols[i],
        ],
        wires: wires,
        junctions: [
          for (var i = 0; i < d.junctions.length; i++)
            sel.junctions.contains(i) ? d.junctions[i] + delta : d.junctions[i],
        ],
      ),
      selection: sel,
    );
  }

  /// R: rotates the selected symbols (or the symbol about to be placed) 90° clockwise.
  void rotate() {
    if (state.tool == SchematicTool.place) {
      state = state.copyWith(ghostRotation: (state.ghostRotation + 90) % 360);
      return;
    }
    _mapSelected((s) => s.rotated());
  }

  /// M: mirrors the selected symbols (or the symbol about to be placed).
  void mirror() {
    if (state.tool == SchematicTool.place) {
      state = state.copyWith(ghostMirror: !state.ghostMirror);
      return;
    }
    _mapSelected((s) => s.mirrored());
  }

  void _mapSelected(SchematicSymbolDto Function(SchematicSymbolDto) f) {
    final sel = state.selection.symbols;
    if (sel.isEmpty) return;
    final d = state.doc;
    commit(
      d.copyWith(
        symbols: [
          for (var i = 0; i < d.symbols.length; i++)
            sel.contains(i) ? f(d.symbols[i]) : d.symbols[i],
        ],
      ),
      selection: state.selection,
    );
  }

  /// Delete: removes the selection.
  void deleteSelection() {
    final sel = state.selection;
    if (sel.isEmpty) return;
    final d = state.doc;
    commit(
      d.copyWith(
        symbols: [
          for (var i = 0; i < d.symbols.length; i++)
            if (!sel.symbols.contains(i)) d.symbols[i],
        ],
        wires: [
          for (var i = 0; i < d.wires.length; i++)
            if (!sel.wires.contains(i)) d.wires[i],
        ],
        junctions: [
          for (var i = 0; i < d.junctions.length; i++)
            if (!sel.junctions.contains(i)) d.junctions[i],
        ],
      ),
      selection: const Selection(),
    );
  }

  /// Ctrl+C: copies the selection.
  void copy() {
    final sel = state.selection;
    if (sel.isEmpty) return;
    final d = state.doc;
    _clipboard = (
      symbols: [for (final i in sel.symbols.toList()..sort()) d.symbols[i]],
      wires: [for (final i in sel.wires.toList()..sort()) d.wires[i]],
      junctions: [
        for (final i in sel.junctions.toList()..sort()) d.junctions[i],
      ],
    );
    _pasteCount = 0;
    state = state.copyWith(canPaste: true);
  }

  /// Ctrl+X: copies and deletes the selection.
  void cut() {
    copy();
    deleteSelection();
  }

  /// `true` if [paste] has something to insert (also [SchematicState.canPaste]).
  bool get canPaste => _clipboard != null;

  /// Ctrl+V: inserts the clipboard shifted by 2 grid units per paste; element symbols get
  /// free names from Rust.
  void paste() {
    final c = _clipboard;
    if (c == null) return;
    _pasteCount++;
    final delta = gp(2 * _pasteCount, 2 * _pasteCount);
    final d = state.doc;
    final taken = [for (final s in d.symbols) s.name];
    // A library part belongs to one symbol: a copy of a symbol whose part is still in use
    // becomes the ideal element again (cut and paste keeps it).
    final usedParts = {
      for (final s in d.symbols)
        if (s.part_.isNotEmpty) s.part_,
    };
    final symbols = <SchematicSymbolDto>[];
    final renamed = <(String, String)>[];
    for (final s in c.symbols) {
      var name = s.name;
      if (name.isNotEmpty && taken.contains(name)) {
        name = api.newSymbol(s.kind, 0, 0, taken).name;
      }
      if (name.isNotEmpty) taken.add(name);
      if (name != s.name) renamed.add((s.name, name));
      final part = usedParts.contains(s.part_) ? '' : s.part_;
      if (part.isNotEmpty) usedParts.add(part);
      symbols.add(s.moved(delta).copyWith(name: name, part: part));
    }
    // A copied semiconductor with a new name heats the copy of its thermal network.
    for (var i = 0; i < symbols.length; i++) {
      final device = symbols[i].device;
      for (final (old, name) in renamed) {
        if (device != old && device != '$old.diode') continue;
        symbols[i] = _renamedDevice(symbols[i], old, name);
        break;
      }
    }
    final n0 = d.symbols.length, w0 = d.wires.length, j0 = d.junctions.length;
    commit(
      d.copyWith(
        symbols: [...d.symbols, ...symbols],
        wires: [...d.wires, for (final w in c.wires) w.moved(delta)],
        junctions: [...d.junctions, for (final j in c.junctions) j + delta],
      ),
      selection: Selection(
        symbols: {for (var i = 0; i < symbols.length; i++) n0 + i},
        wires: {for (var i = 0; i < c.wires.length; i++) w0 + i},
        junctions: {for (var i = 0; i < c.junctions.length; i++) j0 + i},
      ),
    );
  }

  /// Replaces symbol [i] (property panel).
  void updateSymbol(int i, SchematicSymbolDto s) {
    final d = state.doc;
    if (i < 0 || i >= d.symbols.length) return;
    final old = d.symbols[i].name;
    commit(
      d.copyWith(
        symbols: [
          for (var k = 0; k < d.symbols.length; k++)
            k == i ? s : _renamedDevice(d.symbols[k], old, s.name),
        ],
      ),
      selection: state.selection,
    );
  }

  /// [s] after the part [old] got the name [name]: its place in the thermal network follows.
  static SchematicSymbolDto _renamedDevice(
    SchematicSymbolDto s,
    String old,
    String name,
  ) {
    final device = s.device;
    if (device == null || old.isEmpty || old == name) return s;
    if (device == old) return s.copyWith(device: () => name);
    if (device == '$old.diode') return s.copyWith(device: () => '$name.diode');
    return s;
  }

  /// Sets the time function of source [i].
  void setWaveform(int i, SourceWaveformKind w) {
    try {
      updateSymbol(i, api.withWaveform(state.doc.symbols[i], w));
    } catch (e) {
      setMessage(localizedError(e));
    }
  }
}

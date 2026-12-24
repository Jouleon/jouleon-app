// Interactive canvas of the schematic editor: pointer and keyboard input mapped onto
// [SchematicController] calls, plus the view (pan and zoom). Drawing in [SchematicPainter].
//
// Mouse: left click acts with the current tool (select, place, wire, junction); in the select
// tool a left drag moves the selection or, from empty space, draws a selection rectangle
// (Shift adds). Right or middle drag pans, the wheel zooms around the pointer.
//
// Touch (Android, touch screens): a tap acts like a left click (a double tap ends a wire); in
// the select tool one finger on a part drags it, one finger elsewhere pans; in the other tools
// one finger pans. Two fingers pinch to zoom and pan together.
//
// A right click (mouse) or a long press (finger) selects what lies there, unless it is
// selected already, and opens the context menu of the page ([SchematicCanvas.onContextMenu]).
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../rust/schematic.dart';
import 'schematic_api.dart';
import 'schematic_controller.dart';
import 'schematic_model.dart';
import 'schematic_painter.dart';

class SchematicCanvas extends ConsumerStatefulWidget {
  const SchematicCanvas({
    super.key,
    this.readOnly = false,
    this.onKey,
    this.onContextMenu,
  });

  /// Pan and zoom only (mobile view).
  final bool readOnly;

  /// Extra key handling of the page (file shortcuts); returns `true` if handled.
  final bool Function(KeyEvent event)? onKey;

  /// Opens the context menu at [globalPosition] (right click, long press); the selection is
  /// already what the menu acts on.
  final void Function(Offset globalPosition)? onContextMenu;

  @override
  ConsumerState<SchematicCanvas> createState() => SchematicCanvasState();
}

class SchematicCanvasState extends ConsumerState<SchematicCanvas> {
  SchematicView view = const SchematicView();
  final focusNode = FocusNode(debugLabel: 'SchematicCanvas');

  // Pointer state.
  Offset? _down;
  int _buttons = 0;
  bool _dragging = false;
  bool _moveMode = false;
  Offset? _last;
  GridPointDto? _dragDelta;
  Rect? _rubber;
  Duration? _lastClick;
  Offset _lastClickPos = Offset.zero;

  /// Touch pointers on the canvas: id → last local position.
  final _touches = <int, Offset>{};

  /// Pinch in progress: the last centroid and finger distance.
  Offset? _pinchCentre;
  double _pinchDistance = 0;

  /// Whether the current single pointer is a finger.
  bool _touch = false;

  /// Long press of a finger: opens the context menu, the lift then does not click.
  Timer? _longPress;
  bool _longPressed = false;

  static const _dragSlop = 4.0;

  /// A finger wobbles more than a mouse before it means to drag.
  static const _touchSlop = 10.0;

  @override
  void initState() {
    super.initState();
    // The editor canvas is built whenever the editor becomes visible (tab switch, "Open
    // free schematic editor", the plan view of the touch layout): the part keys and
    // shortcuts work at once, without a click into the drawing first (#347).
    if (!widget.readOnly) focusSoon();
  }

  @override
  void dispose() {
    _longPress?.cancel();
    focusNode.dispose();
    super.dispose();
  }

  /// Gives the canvas the keyboard focus after this frame (part keys, W, Ctrl+Z, …).
  /// Does nothing while the canvas is hidden (a page of the shell's [IndexedStack] that
  /// is not shown), while a dialog or menu is open, or while a text field (e.g. of the
  /// property panel) has the focus. [onlyIfLost]: only if no node has the focus any more
  /// (a click outside a text field leaves it on the enclosing scope).
  void focusSoon({bool onlyIfLost = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || focusNode.hasFocus) return;
      if (!Visibility.of(context)) return;
      if (ModalRoute.of(context)?.isCurrent == false) return;
      final primary = FocusManager.instance.primaryFocus;
      if (onlyIfLost && primary != null && primary is! FocusScopeNode) return;
      if (_isTextField(primary)) return;
      focusNode.requestFocus();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  static bool _isTextField(FocusNode? node) {
    final c = node?.context;
    if (c == null) return false;
    return c.widget is EditableText ||
        c.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  SchematicController get _ctl => ref.read(schematicProvider.notifier);

  /// Local (canvas) position of grid point [p], for tests and tooltips.
  Offset gridToLocal(GridPointDto p) => view.toScreen(p.x, p.y);

  /// Smallest box (grid units) around every symbol, pin, wire and junction; `null` if nothing
  /// is drawn.
  ({int l, int t, int r, int b})? _bounds() {
    final st = ref.read(schematicProvider);
    final pts = <GridPointDto>[
      for (final s in st.doc.symbols) ...[s.position, ..._ctl.api.pins(s)],
      for (final w in st.doc.wires) ...w.points,
      ...st.doc.junctions,
    ];
    if (pts.isEmpty) return null;
    var l = pts.first.x, r = l, t = pts.first.y, b = t;
    for (final p in pts) {
      l = math.min(l, p.x);
      r = math.max(r, p.x);
      t = math.min(t, p.y);
      b = math.max(b, p.y);
    }
    return (l: l, t: t, r: r, b: b);
  }

  /// After this frame: fits a drawing that reaches beyond the canvas, so that an opened project
  /// or example is seen whole. A drawing that is in view keeps its place.
  void _fitIfCutSoon() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted) return;
    final size = context.size;
    final box = _bounds();
    if (size == null || size.isEmpty || box == null) return;
    final a = view.toScreen(box.l, box.t), b = view.toScreen(box.r, box.b);
    if (a.dx < 0 || a.dy < 0 || b.dx > size.width || b.dy > size.height) {
      fit(size);
    }
  });

  /// Size of the last layout.
  Size? _size;

  /// The canvas got another size (window, split, a phone that shows the tab for the first time):
  /// a fitted view follows it, and an untouched one is fitted if the drawing is cut. A view the
  /// user zoomed or moved stays.
  void _onLayout(Size size) {
    final old = _size;
    if (size == old) return;
    _size = size;
    // A line more or less above the canvas ("unsaved" in the banner after the first edit) must
    // not rescale the drawing under the user's hand while it is still in view.
    final slight =
        old != null &&
        size.width == old.width &&
        (size.height - old.height).abs() < 48;
    if (isFitted && !slight) {
      _fitSoon();
    } else if (isFitted || identical(view, const SchematicView())) {
      _fitIfCutSoon();
    }
  }

  void _fitSoon() => WidgetsBinding.instance.addPostFrameCallback((_) {
    final size = mounted ? context.size : null;
    if (size != null && !size.isEmpty) fit(size);
  });

  /// Fits the whole drawing into a canvas of [size].
  void fit(Size size) {
    final box = _bounds();
    if (box == null) {
      setState(() => view = const SchematicView());
      return;
    }
    final (:l, :t, :r, :b) = box;
    final w = (r - l + 4).toDouble(), h = (b - t + 4).toDouble();
    // Names and values stand right of the symbols in a fixed text size.
    final width = size.width - math.min(_labelRoom, size.width * 0.15);
    final scale = math.min(width / w, size.height / h).clamp(4.0, 60.0);
    final origin = Offset(
      width / 2 - (l + r) / 2 * scale,
      size.height / 2 - (t + b) / 2 * scale,
    );
    setState(
      () => view = _fitted = SchematicView(origin: origin, scale: scale),
    );
  }

  /// Room (px) that [fit] keeps free for the texts of the rightmost symbols.
  static const _labelRoom = 64.0;

  SchematicView? _fitted;

  /// Whether the view is still the one of the last [fit] (not zoomed or moved since).
  bool get isFitted => identical(view, _fitted);

  void _zoom(double factor, Offset at) {
    final scale = (view.scale * factor).clamp(4.0, 80.0);
    final f = scale / view.scale;
    setState(
      () => view = SchematicView(
        origin: at - (at - view.origin) * f,
        scale: scale,
      ),
    );
  }

  /// Selects what lies at [local] (keeps the selection if it is part of it) and opens the
  /// context menu at [global].
  void _contextMenu(Offset local, Offset global) {
    final open = widget.onContextMenu;
    if (open == null || widget.readOnly) return;
    final st = ref.read(schematicProvider);
    if (st.tool == SchematicTool.select) {
      final (fx, fy) = view.toGrid(local);
      final hit = _ctl.hitTest(fx, fy);
      final inSel =
          hit.symbols.every(st.selection.symbols.contains) &&
          hit.wires.every(st.selection.wires.contains) &&
          hit.junctions.every(st.selection.junctions.contains);
      if (!hit.isEmpty && !inSel) _ctl.select(hit);
    }
    open(global);
  }

  void _onDown(PointerDownEvent e) {
    focusNode.requestFocus();
    _longPress?.cancel();
    _longPressed = false;
    if (e.kind == PointerDeviceKind.touch) {
      _touches[e.pointer] = e.localPosition;
      if (_touches.length >= 2) {
        _startPinch();
        return;
      }
      if (!widget.readOnly && widget.onContextMenu != null) {
        final local = e.localPosition, global = e.position;
        _longPress = Timer(kLongPressTimeout, () {
          if (!mounted || _dragging || _down == null) return;
          _longPressed = true;
          _contextMenu(local, global);
        });
      }
    }
    _touch = e.kind == PointerDeviceKind.touch;
    _down = e.localPosition;
    _last = e.localPosition;
    _buttons = e.buttons;
    _dragging = false;
    _moveMode = false;
    if (widget.readOnly || e.buttons != kPrimaryButton) return;
    final st = ref.read(schematicProvider);
    if (st.tool == SchematicTool.select) {
      final (fx, fy) = view.toGrid(e.localPosition);
      final hit = _ctl.hitTest(fx, fy);
      if (!hit.isEmpty) {
        final shift = HardwareKeyboard.instance.isShiftPressed;
        final inSel =
            hit.symbols.every(st.selection.symbols.contains) &&
            hit.wires.every(st.selection.wires.contains) &&
            hit.junctions.every(st.selection.junctions.contains);
        if (!inSel && !shift) _ctl.select(hit);
        _moveMode = true;
      }
    }
  }

  void _onMove(PointerMoveEvent e) {
    if (_touches.containsKey(e.pointer)) {
      _touches[e.pointer] = e.localPosition;
      if (_pinchCentre != null) {
        _pinch();
        return;
      }
    }
    final down = _down;
    if (down == null) return;
    final slop = _touch ? _touchSlop : _dragSlop;
    if (!_dragging && (e.localPosition - down).distance > slop) {
      _dragging = true;
      _longPress?.cancel();
    }
    if (_longPressed) return;
    if (_touch && !_dragging) return;
    // A finger pans unless it drags a part in the select tool.
    final fingerPan =
        _touch &&
        !(_moveMode &&
            ref.read(schematicProvider).tool == SchematicTool.select);
    final pan = widget.readOnly || _buttons != kPrimaryButton || fingerPan;
    if (pan) {
      final d = e.localPosition - (_last ?? e.localPosition);
      setState(
        () => view = SchematicView(origin: view.origin + d, scale: view.scale),
      );
      _last = e.localPosition;
      return;
    }
    _last = e.localPosition;
    if (!_dragging ||
        ref.read(schematicProvider).tool != SchematicTool.select) {
      _ctl.hover(view.snap(e.localPosition));
      return;
    }
    if (_moveMode) {
      final a = view.snap(down), b = view.snap(e.localPosition);
      setState(() => _dragDelta = b - a);
    } else {
      setState(() => _rubber = Rect.fromPoints(down, e.localPosition));
    }
  }

  void _onUp(PointerUpEvent e) {
    _touches.remove(e.pointer);
    if (_pinchCentre != null) {
      // The pinch ends when the last finger lifts; no click.
      if (_touches.isEmpty) _pinchCentre = null;
      return;
    }
    _longPress?.cancel();
    final down = _down;
    _down = null;
    if (down == null) return;
    if (_longPressed) {
      _longPressed = false;
      return;
    }
    // A right click that did not pan opens the context menu.
    if (_buttons == kSecondaryButton && !_dragging) {
      _contextMenu(e.localPosition, e.position);
      return;
    }
    if (widget.readOnly || _buttons != kPrimaryButton) return;
    // A finger that panned does not click.
    if (_touch &&
        _dragging &&
        !(_moveMode &&
            ref.read(schematicProvider).tool == SchematicTool.select)) {
      return;
    }
    final shift = HardwareKeyboard.instance.isShiftPressed;
    if (_dragging && ref.read(schematicProvider).tool == SchematicTool.select) {
      if (_moveMode) {
        final d = _dragDelta;
        setState(() => _dragDelta = null);
        if (d != null) _ctl.moveSelection(d);
      } else {
        final (x0, y0) = view.toGrid(down);
        final (x1, y1) = view.toGrid(e.localPosition);
        setState(() => _rubber = null);
        _ctl.selectRect(x0, y0, x1, y1, add: shift);
      }
      return;
    }
    // Double click from the event time stamps (not the wall clock, so tests with a fake
    // clock behave like a user).
    final last = _lastClick;
    final double =
        last != null &&
        e.timeStamp - last < const Duration(milliseconds: 350) &&
        (e.localPosition - _lastClickPos).distance < 6;
    _lastClick = e.timeStamp;
    _lastClickPos = e.localPosition;
    final p = view.snap(e.localPosition);
    final (fx, fy) = view.toGrid(e.localPosition);
    if (double && ref.read(schematicProvider).tool == SchematicTool.wire) {
      _ctl.doubleClick();
      return;
    }
    _ctl.click(p, fx, fy, add: shift);
  }

  void _onCancel(PointerCancelEvent e) {
    _longPress?.cancel();
    _touches.remove(e.pointer);
    if (_touches.isEmpty) _pinchCentre = null;
    _down = null;
    if (_dragDelta != null || _rubber != null) {
      setState(() {
        _dragDelta = null;
        _rubber = null;
      });
    }
  }

  (Offset, double) _touchGeometry() {
    final pts = _touches.values.toList();
    var c = Offset.zero;
    for (final p in pts) {
      c += p;
    }
    c = c / pts.length.toDouble();
    var d = 0.0;
    for (final p in pts) {
      d += (p - c).distance;
    }
    return (c, d / pts.length);
  }

  /// Second finger down: drop the single-finger action and start pinching.
  void _startPinch() {
    _longPress?.cancel();
    _down = null;
    _dragging = false;
    _moveMode = false;
    final (c, d) = _touchGeometry();
    _pinchCentre = c;
    _pinchDistance = d;
    setState(() {
      _dragDelta = null;
      _rubber = null;
    });
  }

  void _pinch() {
    final (c, d) = _touchGeometry();
    final prev = _pinchCentre!;
    final f = _pinchDistance > 1 && d > 1 ? d / _pinchDistance : 1.0;
    final scale = (view.scale * f).clamp(4.0, 80.0);
    final k = scale / view.scale;
    setState(
      () => view = SchematicView(
        origin: c - (prev - view.origin) * k,
        scale: scale,
      ),
    );
    _pinchCentre = c;
    _pinchDistance = d;
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (widget.onKey?.call(e) ?? false) return KeyEventResult.handled;
    final ctrl =
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed;
    final shift = HardwareKeyboard.instance.isShiftPressed;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.equal ||
        k == LogicalKeyboardKey.add ||
        k == LogicalKeyboardKey.numpadAdd) {
      _zoom(1.25, context.size!.center(Offset.zero));
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.minus ||
        k == LogicalKeyboardKey.numpadSubtract) {
      _zoom(0.8, context.size!.center(Offset.zero));
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.keyF && !ctrl) {
      fit(context.size!);
      return KeyEventResult.handled;
    }
    if (widget.readOnly) return KeyEventResult.ignored;
    final c = _ctl;
    final step = shift ? 5 : 1;
    final arrows = {
      LogicalKeyboardKey.arrowLeft: gp(-step, 0),
      LogicalKeyboardKey.arrowRight: gp(step, 0),
      LogicalKeyboardKey.arrowUp: gp(0, -step),
      LogicalKeyboardKey.arrowDown: gp(0, step),
    };
    if (arrows.containsKey(k)) {
      c.moveSelection(arrows[k]!);
      return KeyEventResult.handled;
    }
    if (ctrl) {
      if (k == LogicalKeyboardKey.keyZ) {
        shift ? c.redo() : c.undo();
      } else if (k == LogicalKeyboardKey.keyY) {
        c.redo();
      } else if (k == LogicalKeyboardKey.keyC) {
        c.copy();
      } else if (k == LogicalKeyboardKey.keyX) {
        c.cut();
      } else if (k == LogicalKeyboardKey.keyV) {
        c.paste();
      } else if (k == LogicalKeyboardKey.keyA) {
        c.selectAll();
      } else {
        return KeyEventResult.ignored;
      }
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.keyR) {
      c.rotate();
    } else if (k == LogicalKeyboardKey.keyM) {
      c.mirror();
    } else if (k == LogicalKeyboardKey.delete ||
        k == LogicalKeyboardKey.backspace) {
      c.deleteSelection();
    } else if (k == LogicalKeyboardKey.escape) {
      c.escape();
    } else if (k == LogicalKeyboardKey.keyW) {
      c.setTool(SchematicTool.wire);
    } else if (k == LogicalKeyboardKey.keyJ) {
      c.setTool(SchematicTool.junction);
    } else if (k == LogicalKeyboardKey.keyS) {
      c.setTool(SchematicTool.select);
    } else if (k == LogicalKeyboardKey.enter) {
      c.finishWire();
    } else {
      final place = placeShortcuts[k];
      if (place == null) return KeyEventResult.ignored;
      c.startPlace(place);
    }
    return KeyEventResult.handled;
  }

  /// Single-key placing shortcuts (shown in the palette).
  static final placeShortcuts = <LogicalKeyboardKey, SchematicSymbolKind>{
    LogicalKeyboardKey.digit1: SchematicSymbolKind.resistor,
    LogicalKeyboardKey.digit2: SchematicSymbolKind.capacitor,
    LogicalKeyboardKey.digit3: SchematicSymbolKind.inductor,
    LogicalKeyboardKey.digit4: SchematicSymbolKind.voltageSource,
    LogicalKeyboardKey.digit5: SchematicSymbolKind.currentSource,
    LogicalKeyboardKey.digit6: SchematicSymbolKind.mosfet,
    LogicalKeyboardKey.digit7: SchematicSymbolKind.diode,
    LogicalKeyboardKey.keyG: SchematicSymbolKind.ground,
    LogicalKeyboardKey.keyL: SchematicSymbolKind.netLabel,
    LogicalKeyboardKey.keyP: SchematicSymbolKind.probe,
  };

  /// Whether [doc] has nothing drawn: no part, wire or junction.
  static bool _isEmpty(SchematicDto doc) =>
      doc.symbols.isEmpty && doc.wires.isEmpty && doc.junctions.isEmpty;

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(schematicProvider);
    if (!widget.readOnly) {
      // Another drawing was loaded, e.g. the circuit of a project just opened.
      ref.listen(schematicProvider.select((s) => s.documentId), (_, _) {
        _fitIfCutSoon();
      });
    }
    final api = ref.watch(schematicApiProvider);
    final colors = SchematicColors.of(Theme.of(context).colorScheme);
    final cursor = switch (st.tool) {
      SchematicTool.select => SystemMouseCursors.basic,
      _ => SystemMouseCursors.precise,
    };
    final canvas = Focus(
      focusNode: focusNode,
      onKeyEvent: _onKey,
      child: MouseRegion(
        cursor: cursor,
        onHover: widget.readOnly
            ? null
            : (e) => _ctl.hover(view.snap(e.localPosition)),
        onExit: widget.readOnly ? null : (_) => _ctl.hover(null),
        child: Listener(
          onPointerDown: _onDown,
          onPointerMove: _onMove,
          onPointerUp: _onUp,
          onPointerCancel: _onCancel,
          onPointerSignal: (e) {
            if (e is PointerScrollEvent) {
              _zoom(
                math.pow(0.998, e.scrollDelta.dy).toDouble(),
                e.localPosition,
              );
            }
          },
          child: ClipRect(
            child: Stack(
              fit: StackFit.expand,
              children: [
                CustomPaint(
                  key: const Key('schematic.paint'),
                  painter: SchematicPainter(
                    state: st,
                    api: api,
                    view: view,
                    colors: colors,
                    dragDelta: _dragDelta,
                    rubberBand: _rubber,
                    readOnly: widget.readOnly,
                  ),
                  size: Size.infinite,
                ),
                // An empty drawing says how to start; gone with the first element.
                if (!widget.readOnly && _isEmpty(st.doc))
                  IgnorePointer(
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 420),
                          child: Text(
                            context.l10n.schematicEmptyHint,
                            key: const Key('schematic.emptyHint'),
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodyLarge
                                ?.copyWith(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                                ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    return LayoutBuilder(
      builder: (_, constraints) {
        _onLayout(constraints.biggest);
        return canvas;
      },
    );
  }
}

/// The key that starts placing [kind] (`1`, `G`), `null` if it has none.
String? placeShortcutLabel(SchematicSymbolKind kind) {
  for (final e in SchematicCanvasState.placeShortcuts.entries) {
    if (e.value == kind) return e.key.keyLabel.toUpperCase();
  }
  return null;
}

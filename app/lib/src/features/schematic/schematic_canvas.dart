// Interactive canvas of the schematic editor: pointer and keyboard input mapped onto
// [SchematicController] calls, plus the view (pan and zoom). Drawing in [SchematicPainter].
//
// Mouse: left click acts with the current tool (select, place, wire, junction); in the select
// tool a left drag moves the selection or, from empty space, draws a selection rectangle
// (Shift adds). Right or middle drag pans, the wheel zooms around the pointer.
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../rust/schematic.dart';
import 'schematic_api.dart';
import 'schematic_controller.dart';
import 'schematic_model.dart';
import 'schematic_painter.dart';

class SchematicCanvas extends ConsumerStatefulWidget {
  const SchematicCanvas({super.key, this.readOnly = false, this.onKey});

  /// Pan and zoom only (mobile view).
  final bool readOnly;

  /// Extra key handling of the page (file shortcuts); returns `true` if handled.
  final bool Function(KeyEvent event)? onKey;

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

  static const _dragSlop = 4.0;

  @override
  void dispose() {
    focusNode.dispose();
    super.dispose();
  }

  SchematicController get _ctl => ref.read(schematicProvider.notifier);

  /// Local (canvas) position of grid point [p], for tests and tooltips.
  Offset gridToLocal(GridPointDto p) => view.toScreen(p.x, p.y);

  /// Fits the whole drawing into a canvas of [size].
  void fit(Size size) {
    final st = ref.read(schematicProvider);
    final pts = <GridPointDto>[
      for (final s in st.doc.symbols) ...[s.position, ..._ctl.api.pins(s)],
      for (final w in st.doc.wires) ...w.points,
      ...st.doc.junctions,
    ];
    if (pts.isEmpty) {
      setState(() => view = const SchematicView());
      return;
    }
    var l = pts.first.x, r = l, t = pts.first.y, b = t;
    for (final p in pts) {
      l = math.min(l, p.x);
      r = math.max(r, p.x);
      t = math.min(t, p.y);
      b = math.max(b, p.y);
    }
    final w = (r - l + 4).toDouble(), h = (b - t + 4).toDouble();
    final scale = math.min(size.width / w, size.height / h).clamp(4.0, 60.0);
    final origin = Offset(
      size.width / 2 - (l + r) / 2 * scale,
      size.height / 2 - (t + b) / 2 * scale,
    );
    setState(() => view = SchematicView(origin: origin, scale: scale));
  }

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

  void _onDown(PointerDownEvent e) {
    focusNode.requestFocus();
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
    final down = _down;
    if (down == null) return;
    if (!_dragging && (e.localPosition - down).distance > _dragSlop) {
      _dragging = true;
    }
    final pan = widget.readOnly || _buttons != kPrimaryButton;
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
    final down = _down;
    _down = null;
    if (down == null) return;
    if (widget.readOnly || _buttons != kPrimaryButton) return;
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
      final place = _placeKeys[k];
      if (place == null) return KeyEventResult.ignored;
      c.startPlace(place);
    }
    return KeyEventResult.handled;
  }

  /// Single-key placing shortcuts.
  static final _placeKeys = {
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

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(schematicProvider);
    final api = ref.watch(schematicApiProvider);
    final colors = SchematicColors.of(Theme.of(context).colorScheme);
    final cursor = switch (st.tool) {
      SchematicTool.select => SystemMouseCursors.basic,
      _ => SystemMouseCursors.precise,
    };
    return Focus(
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
          onPointerSignal: (e) {
            if (e is PointerScrollEvent) {
              _zoom(
                math.pow(0.998, e.scrollDelta.dy).toDouble(),
                e.localPosition,
              );
            }
          },
          child: ClipRect(
            child: CustomPaint(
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
          ),
        ),
      ),
    );
  }
}

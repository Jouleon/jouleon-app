// The photo of the sketch import with what was found in it: part boxes with names, wires in the
// colour of their net, pins, covers of writing and places with a question. Input only maps to
// calls of [SketchController].
//
// Mouse: the wheel zooms, a right or middle drag moves the photo; with the select tool a drag on
// a box moves it, on a corner resizes it, elsewhere moves the photo. Touch: two fingers zoom and
// move, one finger does what the tool says; only the selected box is moved by a finger.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../rust/schematic.dart';
import '../../rust/sketch.dart';
import 'sketch_controller.dart';
import 'sketch_model.dart';

/// Colours of the nets, taken in turn; readable on paper in light and dark mode.
const _netColors = [
  Color(0xff1565c0),
  Color(0xffc62828),
  Color(0xff2e7d32),
  Color(0xff8e24aa),
  Color(0xffef6c00),
  Color(0xff00838f),
  Color(0xffad1457),
  Color(0xff5d4037),
];

/// Colour of net [index] of the review.
Color netColor(int index) => _netColors[index % _netColors.length];

class SketchCanvas extends ConsumerStatefulWidget {
  const SketchCanvas({super.key});

  @override
  ConsumerState<SketchCanvas> createState() => SketchCanvasState();
}

/// What a drag changes: the photo's place, a new box, or a box that exists.
enum _Drag { pan, draw, move, resize }

class SketchCanvasState extends ConsumerState<SketchCanvas> {
  final focusNode = FocusNode(debugLabel: 'SketchCanvas');

  /// Screen place of the photo's upper left corner and logical px per px of the photo.
  Offset _origin = Offset.zero;
  double _scale = 0;
  ui.Image? _fitted;
  Size _size = Size.zero;

  final _touches = <int, Offset>{};
  int? _pointer;
  Offset _down = Offset.zero;
  Offset _last = Offset.zero;
  bool _dragging = false;
  bool _touch = false;

  /// The press is a finger or the first mouse button; the others only move the photo.
  bool _primary = false;
  _Drag? _drag;

  /// Fixed corner of a box that is resized, photo px.
  Offset _anchor = Offset.zero;

  /// Box being drawn or changed, photo px.
  Rect? _box;

  /// The changed box is a cover of writing (else a part).
  bool _onText = false;

  static const _handle = 14.0;

  SketchController get _ctl => ref.read(sketchProvider.notifier);
  SketchState get _st => ref.read(sketchProvider);

  Offset toPhoto(Offset screen) => (screen - _origin) / _scale;
  Offset toScreen(Offset photo) => _origin + photo * _scale;
  Rect _screenRect(Rect r) =>
      Rect.fromPoints(toScreen(r.topLeft), toScreen(r.bottomRight));

  @override
  void dispose() {
    focusNode.dispose();
    super.dispose();
  }

  void _fit(ui.Image photo) {
    final k = math.min(_size.width / photo.width, _size.height / photo.height);
    _scale = math.max(k * 0.98, 1e-3);
    _origin = Offset(
      (_size.width - photo.width * _scale) / 2,
      (_size.height - photo.height * _scale) / 2,
    );
    _fitted = photo;
  }

  /// Shows the whole photo.
  void fit() {
    final photo = _st.photo;
    if (photo != null) setState(() => _fit(photo));
  }

  /// Moves the photo so that [at] (photo px) is in the middle, if it is not in view.
  void reveal(Offset at) {
    final p = toScreen(at);
    if ((Offset.zero & _size).deflate(24).contains(p)) return;
    setState(() => _origin += _size.center(Offset.zero) - p);
  }

  void _zoom(Offset focal, double factor) {
    final photo = _st.photo;
    if (photo == null) return;
    final least = 0.2 * math.min(_size.width / photo.width, 1.0);
    final next = (_scale * factor)
        .clamp(math.max(least, 1e-3), 20.0)
        .toDouble();
    _origin = focal - (focal - _origin) * (next / _scale);
    _scale = next;
  }

  // --- Hit tests, screen px.

  Rect? _selectedBox() {
    final d = _st.draft;
    if (d == null) return null;
    _onText = _st.selectedText != null;
    return switch ((_st.selectedPart, _st.selectedText)) {
      (final i?, _) when i < d.parts.length => d.parts[i].area.rect,
      (_, final i?) when i < d.texts.length => d.texts[i].rect,
      _ => null,
    };
  }

  int? _hit(List<Rect> boxes, Offset p) {
    int? best;
    for (final (i, b) in boxes.indexed) {
      if (!_screenRect(b).inflate(6).contains(p)) continue;
      if (best == null ||
          b.width * b.height < boxes[best].width * boxes[best].height) {
        best = i;
      }
    }
    return best;
  }

  int? _hitPart(Offset p) =>
      _hit([for (final x in _st.draft!.parts) x.area.rect], p);

  // --- Input.

  void _start(Offset p, {required bool pan}) {
    _drag = _Drag.pan;
    if (pan || _st.reading) return;
    final box = _selectedBox();
    if (box != null && _st.tool != SketchTool.crop) {
      final s = _screenRect(box);
      final reach = _touch ? 2 * _handle : _handle;
      for (final (corner, opposite) in [
        (s.topLeft, box.bottomRight),
        (s.topRight, box.bottomLeft),
        (s.bottomLeft, box.topRight),
        (s.bottomRight, box.topLeft),
      ]) {
        // Inside a small box the middle still moves it.
        final near = math.min(reach, math.max(s.shortestSide / 3, 6));
        final d = (corner - p).distance;
        if (d <= (s.contains(p) ? near : reach)) {
          _anchor = opposite;
          _box = box;
          _drag = _Drag.resize;
          return;
        }
      }
      if (s.contains(p)) {
        _box = box;
        _drag = _Drag.move;
        return;
      }
    }
    switch (_st.tool) {
      case SketchTool.part || SketchTool.text || SketchTool.crop:
        _drag = _Drag.draw;
      case SketchTool.select when !_touch:
        final i = _hitPart(p);
        if (i != null) {
          _ctl.selectPart(i);
          _onText = false;
          _box = _st.draft!.parts[i].area.rect;
          _drag = _Drag.move;
        }
      case _:
        break;
    }
  }

  void _pointerDown(PointerDownEvent e) {
    focusNode.requestFocus();
    if (_st.draft == null || _scale == 0) return;
    final p = e.localPosition;
    _touch = e.kind == PointerDeviceKind.touch;
    if (_touch) _touches[e.pointer] = p;
    if (_touches.length > 1) {
      // A second finger: no longer a tap or a box.
      setState(_endDrag);
      return;
    }
    _pointer = e.pointer;
    _down = _last = p;
    _dragging = false;
    _primary = _touch || e.buttons == kPrimaryButton;
    _start(p, pan: !_primary);
  }

  void _pointerMove(PointerMoveEvent e) {
    final p = e.localPosition;
    if (_touches.length > 1 && _touches.containsKey(e.pointer)) {
      final before = _touches.values.toList();
      _touches[e.pointer] = p;
      final after = _touches.values.toList();
      final (a, b) = ((before[0] + before[1]) / 2, (after[0] + after[1]) / 2);
      final (da, db) = (
        (before[0] - before[1]).distance,
        (after[0] - after[1]).distance,
      );
      setState(() {
        _origin += b - a;
        if (da > 1 && db > 1) _zoom(b, db / da);
      });
      return;
    }
    if (e.pointer != _pointer) return;
    if (!_dragging && (p - _down).distance < (_touch ? 10 : 4)) return;
    final delta = p - (_dragging ? _last : _down);
    setState(() {
      switch (_drag) {
        case _Drag.pan:
          _origin += delta;
        case _Drag.draw:
          _box = Rect.fromPoints(toPhoto(_down), toPhoto(p));
        case _Drag.move:
          _box = _box!.shift(delta / _scale);
        case _Drag.resize:
          _box = Rect.fromPoints(_anchor, toPhoto(p));
        case null:
          break;
      }
    });
    _dragging = true;
    _last = p;
  }

  void _pointerUp(PointerUpEvent e) {
    _touches.remove(e.pointer);
    if (e.pointer != _pointer) return;
    final (drag, box, dragged, onText) = (_drag, _box, _dragging, _onText);
    setState(_endDrag);
    if (_st.draft == null || _st.reading) return;
    if (!dragged) {
      if (_primary) _tap(_down);
      return;
    }
    if (box == null || drag == _Drag.pan) return;
    // A box of a few px is a slip of the hand.
    if (_screenRect(box).shortestSide < 8) return;
    if (drag == _Drag.draw) {
      switch (_st.tool) {
        case SketchTool.part:
          _ctl.addPart(box);
        case SketchTool.text:
          _ctl.addText(box);
        case SketchTool.crop:
          _ctl.cropPhoto(box);
        case _:
          break;
      }
    } else if (onText) {
      // Deleted during the drag: nothing to move.
      if (_st.selectedText case final i?) _ctl.setTextArea(i, box);
    } else if (_st.selectedPart case final i?) {
      _ctl.setPartArea(i, box);
    }
  }

  void _endDrag() {
    _pointer = null;
    _drag = null;
    _box = null;
    _dragging = false;
  }

  void _tap(Offset p) {
    final d = _st.draft!;
    final at = toPhoto(p);
    final inside =
        at.dx >= 0 && at.dy >= 0 && at.dx <= d.width && at.dy <= d.height;
    switch (_st.tool) {
      case SketchTool.part when inside:
        // On a part there is one already: select it.
        final i = _hitPart(p);
        if (i != null) return _ctl.selectPart(i);
        final small =
            _st.addKind == SchematicSymbolKind.ground ||
            _st.addKind == SchematicSymbolKind.netLabel;
        final side = _ctl.usualSide * (small ? 0.6 : 1);
        _ctl.addPart(Rect.fromCenter(center: at, width: side, height: side));
      case SketchTool.connect:
        final pin = _pinAt(p);
        if (pin != null) _ctl.connectPin(pin);
      case SketchTool.select || SketchTool.text:
        final i = _hitPart(p);
        if (i != null) return _ctl.selectPart(i);
        _ctl.selectText(_hit([for (final t in d.texts) t.rect], p));
      case _:
        break;
    }
  }

  SketchPinDto? _pinAt(Offset p) {
    final d = _st.draft;
    if (d == null) return null;
    SketchPinDto? best;
    var distance = _touch ? 32.0 : 20.0;
    for (final (i, part) in d.parts.indexed) {
      for (final q in _st.viewAt(i)?.pins ?? const <SketchPinViewDto>[]) {
        final x = (toScreen(q.at.offset) - p).distance;
        if (x < distance) {
          distance = x;
          best = SketchPinDto(part_: part.name, pin: q.name);
        }
      }
    }
    return best;
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final hw = HardwareKeyboard.instance;
    final ctrl = hw.isControlPressed || hw.isMetaPressed;
    switch (e.logicalKey) {
      case LogicalKeyboardKey.delete || LogicalKeyboardKey.backspace:
        _ctl.deleteSelection();
      case LogicalKeyboardKey.escape
          when _st.tool != SketchTool.select || _st.selectedPart != null:
        _ctl.selectPart(null);
        _ctl.setTool(SketchTool.select);
      case LogicalKeyboardKey.keyZ when ctrl && hw.isShiftPressed:
        _ctl.redo();
      case LogicalKeyboardKey.keyZ when ctrl:
        _ctl.undo();
      case LogicalKeyboardKey.keyY when ctrl:
        _ctl.redo();
      case _:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(sketchProvider);
    final photo = st.photo;
    final scheme = Theme.of(context).colorScheme;
    return Focus(
      focusNode: focusNode,
      onKeyEvent: _onKey,
      child: Semantics(
        label: context.l10n.sketchCanvasLabel,
        child: LayoutBuilder(
          builder: (context, box) {
            final size = box.biggest;
            if (photo != null && (_fitted != photo || _size != size)) {
              final first = _fitted != photo || _scale == 0;
              // A changed pane keeps the place that is in its middle.
              if (!first) _origin += (size - _size as Offset) / 2;
              _size = size;
              if (first) _fit(photo);
            }
            return Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: _pointerDown,
              onPointerMove: _pointerMove,
              onPointerUp: _pointerUp,
              onPointerCancel: (e) {
                _touches.remove(e.pointer);
                setState(_endDrag);
              },
              onPointerSignal: (e) {
                if (e is PointerScrollEvent && photo != null) {
                  setState(
                    () => _zoom(
                      e.localPosition,
                      math.exp(-e.scrollDelta.dy / 400),
                    ),
                  );
                }
              },
              onPointerPanZoomStart: (_) => _trackpad = 1,
              onPointerPanZoomUpdate: (e) => setState(() {
                _origin += e.localPanDelta;
                if (e.scale > 0) _zoom(e.localPosition, e.scale / _trackpad);
                _trackpad = e.scale;
              }),
              child: MouseRegion(
                cursor: switch (st.tool) {
                  SketchTool.select => MouseCursor.defer,
                  SketchTool.connect => SystemMouseCursors.click,
                  _ => SystemMouseCursors.precise,
                },
                child: ClipRect(
                  child: CustomPaint(
                    size: size,
                    painter: _SketchPainter(
                      state: st,
                      origin: _origin,
                      scale: _scale,
                      box: _box,
                      drawing: _drag == _Drag.draw,
                      onText: _onText,
                      scheme: scheme,
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  double _trackpad = 1;
}

class _SketchPainter extends CustomPainter {
  _SketchPainter({
    required this.state,
    required this.origin,
    required this.scale,
    required this.box,
    required this.drawing,
    required this.onText,
    required this.scheme,
  });

  final SketchState state;
  final Offset origin;
  final double scale;
  final Rect? box;
  final bool drawing;
  final bool onText;
  final ColorScheme scheme;

  Offset _at(Offset p) => origin + p * scale;
  Rect _rect(Rect r) => Rect.fromPoints(_at(r.topLeft), _at(r.bottomRight));

  @override
  void paint(Canvas canvas, Size size) {
    final photo = state.photo;
    if (photo == null) return;
    paintImage(
      canvas: canvas,
      rect: _rect(
        Rect.fromLTWH(0, 0, photo.width.toDouble(), photo.height.toDouble()),
      ),
      image: photo,
      fit: BoxFit.fill,
      filterQuality: FilterQuality.medium,
    );
    final draft = state.draft;
    if (draft == null) return;

    final review = state.review;
    if (review != null) {
      for (final (i, net) in review.nets.indexed) {
        final line = Paint()
          ..color = netColor(i).withValues(alpha: 0.55)
          ..strokeWidth = 5
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..style = PaintingStyle.stroke;
        for (final l in net.lines) {
          final path = Path();
          for (final (k, p) in l.points.indexed) {
            final q = _at(p.offset);
            k == 0 ? path.moveTo(q.dx, q.dy) : path.lineTo(q.dx, q.dy);
          }
          canvas.drawPath(path, line);
        }
      }
      // Connections of the user, dashed: no wire shows them.
      for (final j in draft.joins) {
        if ((_pin(j.a), _pin(j.b)) case (final a?, final b?)) {
          _dashed(canvas, a, b, scheme.primary);
        }
      }
    }

    for (final (i, t) in draft.texts.indexed) {
      final selected = i == state.selectedText;
      final r = _rect(selected && onText ? box ?? t.rect : t.rect);
      canvas
        ..drawRect(r, Paint()..color = Colors.grey.withValues(alpha: 0.35))
        ..drawRect(r, _stroke(selected ? scheme.primary : Colors.grey, 1.5));
      if (selected) _handles(canvas, r);
    }

    final asked = {
      for (final i in review?.issues ?? const <SketchIssueDto>[])
        if (i.level == SketchIssueLevel.question) ?i.part_,
    };
    for (final (i, p) in draft.parts.indexed) {
      final selected = i == state.selectedPart;
      final r = _rect(
        selected && !onText && !drawing ? box ?? p.area.rect : p.area.rect,
      );
      final color = asked.contains(p.name) || p.kind == null
          ? scheme.error
          : const Color(0xff1565c0);
      canvas
        ..drawRect(r, Paint()..color = color.withValues(alpha: 0.10))
        ..drawRect(r, _stroke(color, selected ? 3 : 1.5));
      if (selected) _handles(canvas, r);
      _label(canvas, p.name, r.topLeft, color);
    }

    if (review != null) {
      for (final (i, p) in draft.parts.indexed) {
        for (final q in state.viewAt(i)?.pins ?? const <SketchPinViewDto>[]) {
          final at = _at(q.at.offset);
          final net = q.net;
          final from = state.connectFrom;
          if (from != null && from.part_ == p.name && from.pin == q.name) {
            canvas.drawCircle(at, 11, _stroke(scheme.primary, 3));
          }
          canvas
            ..drawCircle(at, 5, Paint()..color = Colors.white)
            ..drawCircle(
              at,
              4,
              net == null
                  ? _stroke(scheme.error, 2)
                  : (Paint()..color = netColor(net)),
            );
        }
      }
      for (final i in review.issues) {
        if (i.level == SketchIssueLevel.info) continue;
        // Parts show their questions by the colour of the box.
        if (i.code case 'crossing' || 'gap' || 'open_pin') {
          if (i.at case final at?) {
            _question(
              canvas,
              _at(at.offset),
              i.level == SketchIssueLevel.question
                  ? scheme.error
                  : Colors.orange.shade800,
            );
          }
        }
      }
    }

    if (drawing && box != null) {
      canvas.drawRect(_rect(box!), _stroke(scheme.primary, 2));
    }
  }

  Offset? _pin(SketchPinDto p) {
    final i = state.draft!.parts.indexWhere((q) => q.name == p.part_);
    if (i < 0) return null;
    final pins = state.viewAt(i)?.pins;
    final at = pins?.where((q) => q.name == p.pin).firstOrNull?.at;
    return at == null ? null : _at(at.offset);
  }

  static Paint _stroke(Color c, double width) => Paint()
    ..color = c
    ..strokeWidth = width
    ..style = PaintingStyle.stroke;

  void _handles(Canvas canvas, Rect r) {
    for (final c in [r.topLeft, r.topRight, r.bottomLeft, r.bottomRight]) {
      final h = Rect.fromCenter(center: c, width: 10, height: 10);
      canvas
        ..drawRect(h, Paint()..color = Colors.white)
        ..drawRect(h, _stroke(scheme.primary, 2));
    }
  }

  void _dashed(Canvas canvas, Offset a, Offset b, Color c) {
    final length = (b - a).distance;
    if (length < 1) return;
    final step = (b - a) / length;
    final paint = _stroke(c, 3);
    for (var x = 0.0; x < length; x += 12) {
      canvas.drawLine(a + step * x, a + step * math.min(x + 7, length), paint);
    }
  }

  void _label(Canvas canvas, String text, Offset at, Color color) {
    final t = _text(text, 11);
    final place = at - Offset(0, t.height + 2);
    canvas.drawRect(
      place & Size(t.width + 6, t.height + 2),
      Paint()..color = color,
    );
    t.paint(canvas, place + const Offset(3, 1));
    t.dispose();
  }

  void _question(Canvas canvas, Offset at, Color color) {
    canvas
      ..drawCircle(at, 10, Paint()..color = color)
      ..drawCircle(at, 10, _stroke(Colors.white, 1.5));
    final t = _text('?', 14);
    t.paint(canvas, at - Offset(t.width / 2, t.height / 2));
    t.dispose();
  }

  static TextPainter _text(String s, double size) => TextPainter(
    text: TextSpan(
      text: s,
      style: TextStyle(
        color: Colors.white,
        fontSize: size,
        fontWeight: FontWeight.w600,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();

  @override
  bool shouldRepaint(_SketchPainter o) =>
      o.state != state ||
      o.origin != origin ||
      o.scale != scale ||
      o.box != box ||
      o.scheme != scheme;
}

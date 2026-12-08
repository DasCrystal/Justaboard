import 'dart:math';
import 'dart:ui';

/// Mouse report payload (after the report ID): buttons, dx, dy (i16 LE), wheel, pan (i8).
typedef MouseSink = void Function(List<int> payload);

abstract final class MouseButton {
  static const left = 1;
  static const right = 2;
  static const middle = 4;
}

/// Turns finger touches into relative mouse input:
///  - 1 finger drag: move; tap: left click; tap then drag: hold left button
///  - 2 fingers drag: scroll; tap: right click
///  - 3 fingers tap: middle click
class TouchpadMapper {
  TouchpadMapper(this._send);

  final MouseSink _send;

  static const tapMaxDuration = Duration(milliseconds: 220);
  static const tapSlop = 12.0;
  static const dragWindow = Duration(milliseconds: 250);
  static const scrollStep = 18.0;
  static const baseGain = 1.4;

  final Map<int, Offset> _points = {};
  Duration _gestureStart = Duration.zero;
  Duration _lastMoveTime = Duration.zero;
  Duration? _lastTapEnd;
  Offset? _lastTapPos;
  int _maxPointers = 0;
  double _travel = 0;
  bool _scrolled = false;
  bool _dragging = false;
  int _buttons = 0;

  Offset _moveRemainder = Offset.zero;
  Offset _scrollRemainder = Offset.zero;

  void down(int pointer, Offset position, Duration time) {
    if (_points.isEmpty) {
      _gestureStart = time;
      _lastMoveTime = time;
      _maxPointers = 0;
      _travel = 0;
      _scrolled = false;
      _moveRemainder = Offset.zero;
      _scrollRemainder = Offset.zero;
      final tapEnd = _lastTapEnd;
      if (tapEnd != null &&
          time - tapEnd < dragWindow &&
          (_lastTapPos! - position).distance < tapSlop * 4) {
        _dragging = true;
        _setButtons(MouseButton.left);
      }
      _lastTapEnd = null;
    }
    _points[pointer] = position;
    _maxPointers = max(_maxPointers, _points.length);
  }

  void move(int pointer, Offset position, Duration time) {
    final previous = _points[pointer];
    if (previous == null) return;
    _points[pointer] = position;
    final delta = position - previous;
    // Only the first pointer drives movement so multi-finger deltas aren't counted twice.
    if (pointer != _points.keys.first) return;
    _travel += delta.distance;

    if (_points.length >= 2) {
      _scroll(delta);
    } else if (!_scrolled && _maxPointers == 1) {
      final dt = max(1, (time - _lastMoveTime).inMicroseconds) / 1000.0;
      _lastMoveTime = time;
      final speed = delta.distance / dt; // logical px per ms
      final gain = baseGain * (1 + min(speed * 0.6, 2.0));
      _moveRemainder += delta * gain;
      final dx = _moveRemainder.dx.truncate();
      final dy = _moveRemainder.dy.truncate();
      _moveRemainder -= Offset(dx.toDouble(), dy.toDouble());
      if (dx != 0 || dy != 0) _emit(dx: dx, dy: dy);
    }
  }

  void up(int pointer, Offset position, Duration time) {
    if (_points.remove(pointer) == null) return;
    if (_points.isNotEmpty) return;

    final isTap = time - _gestureStart < tapMaxDuration && _travel < tapSlop && !_scrolled;
    if (_dragging) {
      _dragging = false;
      _setButtons(0);
      // A second short tap after a tap is a double click; the press above was the second click.
      return;
    }
    if (!isTap) return;
    final button = switch (_maxPointers) {
      1 => MouseButton.left,
      2 => MouseButton.right,
      _ => MouseButton.middle,
    };
    _setButtons(button);
    _setButtons(0);
    if (button == MouseButton.left) {
      _lastTapEnd = time;
      _lastTapPos = position;
    }
  }

  void cancel(int pointer) {
    _points.remove(pointer);
    if (_points.isEmpty) reset();
  }

  /// Releases any held button, e.g. when the surface closes.
  void reset() {
    _points.clear();
    _dragging = false;
    _lastTapEnd = null;
    if (_buttons != 0) _setButtons(0);
  }

  void _scroll(Offset delta) {
    _scrolled = true;
    _scrollRemainder += delta;
    // Natural scrolling: content follows the fingers.
    final wheel = (_scrollRemainder.dy / scrollStep).truncate();
    final pan = -(_scrollRemainder.dx / scrollStep).truncate();
    _scrollRemainder -= Offset(-pan * scrollStep, wheel * scrollStep);
    if (wheel != 0 || pan != 0) _emit(wheel: wheel, pan: pan);
  }

  void _setButtons(int buttons) {
    _buttons = buttons;
    _emit();
  }

  void _emit({int dx = 0, int dy = 0, int wheel = 0, int pan = 0}) {
    dx = dx.clamp(-32767, 32767);
    dy = dy.clamp(-32767, 32767);
    _send([
      _buttons,
      dx & 0xFF,
      (dx >> 8) & 0xFF,
      dy & 0xFF,
      (dy >> 8) & 0xFF,
      wheel.clamp(-127, 127) & 0xFF,
      pan.clamp(-127, 127) & 0xFF,
    ]);
  }
}

/// Keyboard report payload (after the report ID): modifiers, reserved, 6 keycodes.
typedef KeyboardSink = void Function(List<int> payload);

/// Holds panel keys while they are touched. Several can be held at once; the report is
/// their union, so releasing one doesn't release keys another still holds.
class KeyboardMapper {
  KeyboardMapper(this._send);

  final KeyboardSink _send;
  final Map<int, (int, int)> _held = {};

  void press(int pointer, int modifiers, int key) {
    _held[pointer] = (modifiers, key);
    _emit();
  }

  void release(int pointer) {
    if (_held.remove(pointer) != null) _emit();
  }

  /// Releases everything, e.g. when the surface closes.
  void reset() {
    if (_held.isEmpty) return;
    _held.clear();
    _emit();
  }

  void _emit() {
    var modifiers = 0;
    final keys = <int>{};
    for (final (m, k) in _held.values) {
      modifiers |= m;
      if (k != 0 && keys.length < 6) keys.add(k);
    }
    _send([modifiers, 0, ...keys, ...List.filled(6 - keys.length, 0)]);
  }
}

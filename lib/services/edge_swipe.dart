import 'dart:ui';

import 'input_mapper.dart';

/// Routes finger events on the input surface. A one-finger vertical swipe that starts and ends
/// in the edge zone calls [onSwipe] (it toggles the key panel); everything else goes to the
/// touchpad. A touch starting in the zone is held back until it's clearly a swipe or not, then
/// replayed with its original timestamps, so taps and drags there still work.
class EdgeSwipe {
  EdgeSwipe({
    required this.touchpad,
    required this.inZone,
    required this.onSwipe,
    required this.slop,
    required this.minDistance,
  });

  final TouchpadMapper touchpad;
  final bool Function(Offset position) inZone;
  final VoidCallback onSwipe;

  /// Movement (logical px) after which a touch in the zone is classified.
  final double slop;

  /// Vertical distance (logical px) a swipe must cover.
  final double minDistance;

  _State _state = _State.idle;
  final _active = <int>{};
  final _buffer = <_Event>[];
  int _pointer = 0;
  Offset _start = Offset.zero;

  void down(int pointer, Offset position, Duration time) {
    _active.add(pointer);
    switch (_state) {
      case _State.idle when inZone(position):
        _state = _State.pending;
        _pointer = pointer;
        _start = position;
        _buffer.add(_Event(_Kind.down, pointer, position, time));
      case _State.idle:
        _state = _State.forwarding;
        touchpad.down(pointer, position, time);
      case _State.pending:
        _flush();
        touchpad.down(pointer, position, time);
      case _State.swiping:
        break; // extra fingers during a swipe are ignored
      case _State.forwarding:
        touchpad.down(pointer, position, time);
    }
  }

  void move(int pointer, Offset position, Duration time) {
    switch (_state) {
      case _State.pending when pointer == _pointer:
        _buffer.add(_Event(_Kind.move, pointer, position, time));
        final d = position - _start;
        if (d.distance < slop) return;
        if (d.dy.abs() > d.dx.abs() * 1.5) {
          _state = _State.swiping;
          _buffer.clear();
        } else {
          _flush();
        }
      case _State.forwarding:
        touchpad.move(pointer, position, time);
      default:
    }
  }

  void up(int pointer, Offset position, Duration time) {
    _active.remove(pointer);
    switch (_state) {
      case _State.pending when pointer == _pointer:
        _buffer.add(_Event(_Kind.up, pointer, position, time));
        _flush();
      case _State.swiping when pointer == _pointer:
        if (inZone(position) && (position.dy - _start.dy).abs() >= minDistance) onSwipe();
      case _State.forwarding:
        touchpad.up(pointer, position, time);
      default:
    }
    if (_active.isEmpty) _state = _State.idle;
  }

  void cancel(int pointer) {
    _active.remove(pointer);
    switch (_state) {
      case _State.pending:
        _buffer.clear(); // the touchpad never saw it
      case _State.forwarding:
        touchpad.cancel(pointer);
      default:
    }
    if (_active.isEmpty) _state = _State.idle;
  }

  void _flush() {
    _state = _State.forwarding;
    for (final e in _buffer) {
      switch (e.kind) {
        case _Kind.down:
          touchpad.down(e.pointer, e.position, e.time);
        case _Kind.move:
          touchpad.move(e.pointer, e.position, e.time);
        case _Kind.up:
          touchpad.up(e.pointer, e.position, e.time);
      }
    }
    _buffer.clear();
  }
}

enum _State { idle, pending, swiping, forwarding }

enum _Kind { down, move, up }

class _Event {
  _Event(this.kind, this.pointer, this.position, this.time);

  final _Kind kind;
  final int pointer;
  final Offset position;
  final Duration time;
}

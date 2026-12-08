import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/edge_swipe.dart';
import '../services/hid_service.dart';
import '../services/input_mapper.dart';
import '../services/settings.dart';
import 'key_panel.dart';

/// Full-screen black surface. Stylus input is consumed natively (see PenInput.kt), so only
/// finger touches reach this widget; they drive the touchpad and the key panel. A vertical swipe
/// within 2 cm of the right edge opens or closes the panel.
class InputSurface extends StatefulWidget {
  const InputSurface({super.key});

  @override
  State<InputSurface> createState() => _InputSurfaceState();
}

class _InputSurfaceState extends State<InputSurface> {
  static const edgeZoneCm = 2.0;

  final _hid = HidService.instance;
  final _settings = Settings.instance;
  late final _touchpad = TouchpadMapper((payload) {
    if (_touchpadOn) _hid.sendReport(ReportId.mouse, payload);
  });
  late final _keyboard = KeyboardMapper((payload) => _hid.sendReport(ReportId.keyboard, payload));
  late final _edge = EdgeSwipe(
    touchpad: _touchpad,
    inZone: (p) => p.dx >= MediaQuery.sizeOf(context).width - edgeZoneCm * _pxPerCm,
    onSwipe: () => setState(() => _panelOpen = !_panelOpen),
    slop: 0.3 * _pxPerCm,
    minDistance: 1.2 * _pxPerCm,
  );

  bool _panelOpen = false;
  late bool _touchpadOn = _settings.config.touchpad;

  double get _pxPerCm => _hid.dpi / 2.54 / MediaQuery.devicePixelRatioOf(context);

  Issue? _lastIssue;
  Issue? _toast;
  Timer? _toastTimer;

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _hid.setSurface(true);
    _lastIssue = _hid.issues.firstOrNull;
    _hid.addListener(_onChange);
    _settings.addListener(_onSettings);
  }

  void _onSettings() {
    final on = _settings.config.touchpad;
    if (on == _touchpadOn) return;
    // Release anything held before reports stop.
    if (!on) _touchpad.reset();
    _touchpadOn = on;
  }

  @override
  void dispose() {
    _hid.removeListener(_onChange);
    _settings.removeListener(_onSettings);
    _toastTimer?.cancel();
    _touchpad.reset();
    _keyboard.reset();
    _hid.setSurface(false);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  void _onChange() {
    if (!_hid.connected) {
      Navigator.of(context).maybePop();
      return;
    }
    // Briefly show new problems at the edge; details are on the home screen.
    final latest = _hid.issues.firstOrNull;
    if (latest == null || latest == _lastIssue) return;
    _lastIssue = latest;
    setState(() => _toast = latest);
    _toastTimer?.cancel();
    _toastTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _toast = null);
    });
  }

  bool _isFinger(PointerEvent e) => e.kind == PointerDeviceKind.touch;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      // The panel is on top, so touches on its tiles never reach the touchpad.
      body: Stack(
        children: [
          Positioned.fill(
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (e) {
                if (_isFinger(e)) _edge.down(e.pointer, e.position, e.timeStamp);
              },
              onPointerMove: (e) {
                if (_isFinger(e)) _edge.move(e.pointer, e.position, e.timeStamp);
              },
              onPointerUp: (e) {
                if (_isFinger(e)) _edge.up(e.pointer, e.position, e.timeStamp);
              },
              onPointerCancel: (e) => _edge.cancel(e.pointer),
            ),
          ),
          Positioned(
            top: 12,
            left: 0,
            right: 0,
            child: IgnorePointer(
              child: AnimatedOpacity(
                opacity: _toast == null ? 0 : 1,
                duration: const Duration(milliseconds: 300),
                child: Center(
                  child: Text(
                    _toast?.title ?? '',
                    style: const TextStyle(color: Color(0xFF808080), fontSize: 13),
                  ),
                ),
              ),
            ),
          ),
          KeyPanel(keyboard: _keyboard, open: _panelOpen),
        ],
      ),
    );
  }
}

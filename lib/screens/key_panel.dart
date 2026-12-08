import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../services/hid_service.dart';
import '../services/input_mapper.dart';
import '../services/layout.dart';
import '../services/settings.dart';
import '../widgets/tile_face.dart';

/// Key panel sliding in from the right edge of the input surface. Its tiles come from the host's
/// desktop app. Only tiles and the profile chips take touches; the rest of the panel lets fingers
/// through to the touchpad, and pen input never reaches Flutter (see PenInput.kt).
///
/// Must be a direct child of a [Stack] that fills the screen.
class KeyPanel extends StatefulWidget {
  const KeyPanel({super.key, required this.keyboard, required this.open});

  final KeyboardMapper keyboard;
  final bool open;

  @override
  State<KeyPanel> createState() => _KeyPanelState();
}

/// Panel geometry for a screen, in logical px.
@visibleForTesting
class PanelGeometry {
  PanelGeometry(Size screen, double pxPerCm, Profile? profile, {required bool chips}) {
    final columns = profile?.columns ?? 4;
    final rows = max(profile?.rows ?? 1, 1);
    top = padding + (chips ? chipsHeight : 0);
    final fit = (screen.height - top - padding - (rows - 1) * gap) / rows;
    unit = max(min(maxUnitCm * pxPerCm, fit), 8);
    width = columns * unit + (columns - 1) * gap + 2 * padding;
    left = screen.width - width;
  }

  static const maxUnitCm = 1.5;
  static const gap = 6.0;
  static const padding = 12.0;
  static const chipsHeight = 44.0;

  late final double unit, width, left, top;

  /// Within the panel.
  Rect tile(Tile t) => Rect.fromLTWH(
        padding + t.x * (unit + gap),
        top + t.y * (unit + gap),
        t.w * unit + (t.w - 1) * gap,
        t.h * unit + (t.h - 1) * gap,
      );

  Rect get chips => Rect.fromLTWH(0, padding, width, chipsHeight - 8);
}

class _KeyPanelState extends State<KeyPanel> {
  static const _slide = Duration(milliseconds: 180);

  final _settings = Settings.instance;
  final _hid = HidService.instance;
  List<Rect> _sentExempt = const [];

  @override
  void initState() {
    super.initState();
    _settings.addListener(_onChange);
    _hid.addListener(_onChange);
  }

  @override
  void dispose() {
    _settings.removeListener(_onChange);
    _hid.removeListener(_onChange);
    super.dispose();
  }

  @override
  void didUpdateWidget(KeyPanel old) {
    super.didUpdateWidget(old);
    if (old.open && !widget.open) widget.keyboard.reset();
  }

  void _onChange() => setState(() {});

  /// Lets fingers use tiles and chips while the pen hovers.
  void _reportExempt(PanelGeometry g, Profile? profile, bool chips) {
    final rects = !widget.open
        ? const <Rect>[]
        : [
            if (chips) g.chips.shift(Offset(g.left, 0)),
            if (profile != null)
              for (final t in profile.tiles) g.tile(t).shift(Offset(g.left, 0)),
          ];
    if (listEquals(rects, _sentExempt)) return;
    _sentExempt = rects;
    _hid.setTouchExempt(rects, MediaQuery.devicePixelRatioOf(context));
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final pxPerCm = _hid.dpi / 2.54 / MediaQuery.devicePixelRatioOf(context);
    final profiles = _settings.config.profiles;
    final profile = _settings.profile;
    final chips = profiles.length > 1;
    final g = PanelGeometry(size, pxPerCm, profile, chips: chips);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _reportExempt(g, profile, chips);
    });

    return AnimatedPositioned(
      duration: _slide,
      curve: Curves.easeOutCubic,
      top: 0,
      bottom: 0,
      width: g.width,
      left: widget.open ? g.left : size.width,
      child: Stack(
        children: [
          // Decoration only: touches on empty panel space reach the touchpad underneath.
          const Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Color(0xE6101010),
                  border: Border(left: BorderSide(color: Color(0xFF262626))),
                ),
              ),
            ),
          ),
          if (chips)
            Positioned.fromRect(
              rect: g.chips,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: PanelGeometry.padding),
                children: [
                  for (var i = 0; i < profiles.length; i++)
                    _Chip(
                      label: profiles[i].name,
                      selected: i == _settings.selected,
                      onTap: () {
                        widget.keyboard.reset();
                        _settings.select(i);
                      },
                    ),
                ],
              ),
            ),
          if (profile != null)
            for (final t in profile.tiles)
              Positioned.fromRect(
                rect: g.tile(t),
                child: _KeyTile(tile: t, keyboard: widget.keyboard),
              ),
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? const Color(0xFF3A3A3A) : null,
            border: Border.all(color: const Color(0xFF3A3A3A)),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Text(label, style: TextStyle(color: selected ? Colors.white : const Color(0xFFA0A0A0))),
        ),
      ),
    );
  }
}

/// Held while touched. Raw pointer events, so a press is sent on touch-down without waiting for
/// the gesture arena.
class _KeyTile extends StatefulWidget {
  const _KeyTile({required this.tile, required this.keyboard});

  final Tile tile;
  final KeyboardMapper keyboard;

  @override
  State<_KeyTile> createState() => _KeyTileState();
}

class _KeyTileState extends State<_KeyTile> {
  final _pointers = <int>{};

  @override
  void dispose() {
    _pointers.forEach(widget.keyboard.release);
    super.dispose();
  }

  void _up(PointerEvent e) {
    if (!_pointers.remove(e.pointer)) return;
    widget.keyboard.release(e.pointer);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.tile;
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) {
        _pointers.add(e.pointer);
        widget.keyboard.press(e.pointer, t.modifiers, t.key);
        setState(() {});
      },
      onPointerUp: _up,
      onPointerCancel: _up,
      child: TileFace(tile: t, pressed: _pointers.isNotEmpty),
    );
  }
}

import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';

/// Panel configuration, edited in the desktop app and sent to the tablet over USB (CONFIG frames,
/// see host/). Both sides store the last version.

/// A key on the panel, placed on a grid of square units. Held for as long as it's touched;
/// [key] 0 means modifiers only.
class Tile {
  Tile({
    required this.x,
    required this.y,
    this.w = 1,
    this.h = 1,
    this.label = '',
    this.icon,
    this.modifiers = 0,
    this.key = 0,
  });

  static const maxSpan = 3;

  int x, y, w, h;
  String label;

  /// Code point in the MaterialIcons font.
  int? icon;
  int modifiers;
  int key;

  /// Icons are chosen at runtime, so builds need --no-tree-shake-icons.
  // ignore: non_const_argument_for_const_parameter
  IconData? get iconData => icon == null ? null : IconData(icon!, fontFamily: 'MaterialIcons');

  bool overlaps(Tile o) => x < o.x + o.w && o.x < x + w && y < o.y + o.h && o.y < y + h;

  Tile copy() => Tile(x: x, y: y, w: w, h: h, label: label, icon: icon, modifiers: modifiers, key: key);

  Map<String, Object?> toJson() => {
        'x': x, 'y': y, 'w': w, 'h': h,
        'label': label,
        if (icon != null) 'icon': icon,
        'mods': modifiers,
        'key': key,
      };

  factory Tile.fromJson(Map<String, dynamic> j) => Tile(
        x: j['x'] as int? ?? 0,
        y: j['y'] as int? ?? 0,
        w: (j['w'] as int? ?? 1).clamp(1, maxSpan),
        h: (j['h'] as int? ?? 1).clamp(1, maxSpan),
        label: j['label'] as String? ?? '',
        icon: j['icon'] as int?,
        modifiers: j['mods'] as int? ?? 0,
        key: j['key'] as int? ?? 0,
      );
}

class Profile {
  Profile(this.name, {this.columns = 4, List<Tile>? tiles}) : tiles = tiles ?? [];

  static const minColumns = 2;
  static const maxColumns = 6;

  String name;
  int columns;
  final List<Tile> tiles;

  int get rows => tiles.fold(0, (m, t) => max(m, t.y + t.h));

  /// Whether [t] lies on the grid without overlapping another tile. [t] itself may be in [tiles];
  /// [replacing] is a tile [t] would replace, e.g. the original of a moved copy.
  bool fits(Tile t, {Tile? replacing}) =>
      t.x >= 0 &&
      t.y >= 0 &&
      t.w >= 1 && t.w <= Tile.maxSpan &&
      t.h >= 1 && t.h <= Tile.maxSpan &&
      t.x + t.w <= columns &&
      !tiles.any((o) => !identical(o, t) && !identical(o, replacing) && o.overlaps(t));

  /// The first free spot for a [w]×[h] tile, row by row. [w] and [h] must be valid spans
  /// ([Tile.maxSpan], [columns]).
  (int, int) freeSpot(int w, int h) {
    if (w < 1 || h < 1 || w > min(Tile.maxSpan, columns) || h > Tile.maxSpan) {
      throw ArgumentError('no $w×$h tile fits $columns columns');
    }
    for (var y = 0;; y++) {
      for (var x = 0; x + w <= columns; x++) {
        if (fits(Tile(x: x, y: y, w: w, h: h))) return (x, y);
      }
    }
  }

  Tile add({int w = 1, int h = 1, String label = '', int? icon, int modifiers = 0, int key = 0}) {
    final (x, y) = freeSpot(w, h);
    final t = Tile(x: x, y: y, w: w, h: h, label: label, icon: icon, modifiers: modifiers, key: key);
    tiles.add(t);
    return t;
  }

  Profile copy() => Profile(name, columns: columns, tiles: [for (final t in tiles) t.copy()]);

  Map<String, Object?> toJson() => {
        'name': name,
        'columns': columns,
        'tiles': [for (final t in tiles) t.toJson()],
      };

  factory Profile.fromJson(Map<String, dynamic> j) {
    final p = Profile(
      j['name'] as String? ?? '',
      columns: (j['columns'] as int? ?? 4).clamp(minColumns, maxColumns),
    );
    // Tiles that don't fit (e.g. edited by hand) are dropped rather than overlapping.
    for (final raw in j['tiles'] as List? ?? const []) {
      final t = Tile.fromJson(Map<String, dynamic>.from(raw as Map));
      if (p.fits(t)) p.tiles.add(t);
    }
    return p;
  }
}

class PanelConfig {
  PanelConfig({this.touchpad = true, this.pen = true, this.performance = false, List<Profile>? profiles})
      : profiles = profiles ?? defaultProfiles();

  bool touchpad;
  bool pen;

  /// Performance: every pen sample is sent at once and the display runs at its highest refresh
  /// rate. Energy saving: samples are batched per frame and the refresh rate is lowest.
  bool performance;

  final List<Profile> profiles;

  PanelConfig copy() => PanelConfig(
        touchpad: touchpad,
        pen: pen,
        performance: performance,
        profiles: [for (final p in profiles) p.copy()],
      );

  Map<String, Object?> toJson() => {
        'touchpad': touchpad,
        'pen': pen,
        'performance': performance,
        'profiles': [for (final p in profiles) p.toJson()],
      };

  String encode() => jsonEncode(toJson());

  factory PanelConfig.fromJson(Map<String, dynamic> j) => PanelConfig(
        touchpad: j['touchpad'] as bool? ?? true,
        pen: j['pen'] as bool? ?? true,
        performance: j['performance'] as bool? ?? false,
        profiles: [
          for (final p in j['profiles'] as List? ?? const []) Profile.fromJson(Map<String, dynamic>.from(p as Map)),
        ],
      );

  /// Returns null for anything that isn't a config.
  static PanelConfig? decode(String json) {
    try {
      return PanelConfig.fromJson(Map<String, dynamic>.from(jsonDecode(json) as Map));
    } on Object {
      return null;
    }
  }
}

const _ctrl = 0x01, _shift = 0x02;

/// Starting profiles; users can edit or delete them like any other.
List<Profile> defaultProfiles() {
  final general = Profile('一般')
    ..add(w: 2, label: '復原', icon: Icons.undo.codePoint, modifiers: _ctrl, key: 0x1D)
    ..add(w: 2, label: '重做', icon: Icons.redo.codePoint, modifiers: _ctrl | _shift, key: 0x1D)
    ..add(label: '複製', icon: Icons.content_copy.codePoint, modifiers: _ctrl, key: 0x06)
    ..add(label: '貼上', icon: Icons.content_paste.codePoint, modifiers: _ctrl, key: 0x19)
    ..add(label: '儲存', icon: Icons.save.codePoint, modifiers: _ctrl, key: 0x16)
    ..add(label: 'Esc', key: 0x29);
  final krita = Profile('Krita')
    ..add(w: 2, label: '復原', icon: Icons.undo.codePoint, modifiers: _ctrl, key: 0x1D)
    ..add(w: 2, label: '重做', icon: Icons.redo.codePoint, modifiers: _ctrl | _shift, key: 0x1D)
    ..add(w: 2, label: '筆刷', icon: Icons.brush.codePoint, key: 0x05)
    ..add(w: 2, label: '橡皮擦', icon: Icons.auto_fix_normal.codePoint, key: 0x08)
    ..add(label: '縮小筆刷', icon: Icons.remove.codePoint, key: 0x2F)
    ..add(label: '放大筆刷', icon: Icons.add.codePoint, key: 0x30)
    ..add(label: '鏡像', icon: Icons.flip.codePoint, key: 0x10)
    ..add(label: '儲存', icon: Icons.save.codePoint, modifiers: _ctrl, key: 0x16)
    ..add(w: 3, label: '平移', icon: Icons.pan_tool.codePoint, key: 0x2C);
  final gimp = Profile('GIMP')
    ..add(w: 2, label: '復原', icon: Icons.undo.codePoint, modifiers: _ctrl, key: 0x1D)
    ..add(w: 2, label: '重做', icon: Icons.redo.codePoint, modifiers: _ctrl, key: 0x1C)
    ..add(w: 2, label: '筆刷', icon: Icons.brush.codePoint, key: 0x13)
    ..add(w: 2, label: '橡皮擦', icon: Icons.auto_fix_normal.codePoint, modifiers: _shift, key: 0x08)
    ..add(label: '縮小筆刷', icon: Icons.remove.codePoint, key: 0x2F)
    ..add(label: '放大筆刷', icon: Icons.add.codePoint, key: 0x30)
    ..add(label: '符合視窗', icon: Icons.zoom_out_map.codePoint, modifiers: _ctrl | _shift, key: 0x0D)
    ..add(label: '儲存', icon: Icons.save.codePoint, modifiers: _ctrl, key: 0x16)
    ..add(w: 3, label: '平移', icon: Icons.pan_tool.codePoint, key: 0x2C);
  return [general, krita, gimp];
}

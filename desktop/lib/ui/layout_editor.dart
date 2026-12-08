import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:justaboard/services/keys.dart';
import 'package:justaboard/services/layout.dart';
import 'package:justaboard/widgets/tile_face.dart';

import '../icons/icon_search.dart';
import '../services/app_state.dart';
import 'icon_picker.dart';
import 'shortcut_field.dart';

/// Full-window editor for one profile's tiles: drag a tile to move it, select it and drag the
/// handles on its edges to make each side 1-3 units. Tiles snap to the grid and never overlap.
class LayoutEditor extends StatefulWidget {
  const LayoutEditor({super.key, required this.state, required this.index, required this.icons});

  final AppState state;
  final int index;
  final Future<IconIndex> icons;

  @override
  State<LayoutEditor> createState() => _LayoutEditorState();
}

class _LayoutEditorState extends State<LayoutEditor> {
  static const unit = 88.0;
  static const gap = 8.0;
  static const step = unit + gap;

  late final Profile _profile = widget.state.config.profiles[widget.index].copy();
  Tile? _selected;

  /// A move in progress: where the tile would land, and whether it may.
  Tile? _ghost;
  bool _ghostFits = false;
  Offset _drag = Offset.zero;

  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    widget.state.config.profiles[widget.index] = _profile;
    await widget.state.changed();
    if (mounted) Navigator.of(context).pop();
  }

  void _add() {
    final t = _profile.add();
    setState(() => _selected = t);
  }

  void _delete(Tile t) => setState(() {
        _profile.tiles.remove(t);
        if (identical(_selected, t)) _selected = null;
      });

  void _setColumns(int columns) {
    final fits = _profile.tiles.every((t) => t.x + t.w <= columns);
    if (!fits) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('有動態磚超出欄數，請先移動')));
      return;
    }
    setState(() => _profile.columns = columns);
  }

  Rect _rect(Tile t) => Rect.fromLTWH(t.x * step, t.y * step, t.w * unit + (t.w - 1) * gap, t.h * unit + (t.h - 1) * gap);

  // Moving ----------------------------------------------------------------------------------

  void _moveStart(Tile t) => setState(() {
        _selected = t;
        _drag = Offset.zero;
        _ghost = t.copy();
        _ghostFits = true;
      });

  void _moveUpdate(Tile t, Offset delta) {
    _drag += delta;
    final g = t.copy()
      ..x = max(0, (t.x + _drag.dx / step).round())
      ..y = max(0, (t.y + _drag.dy / step).round());
    setState(() {
      _ghost = g;
      _ghostFits = _profile.fits(g, replacing: t);
    });
  }

  void _moveEnd(Tile t) => setState(() {
        final g = _ghost;
        if (g != null && _ghostFits) {
          t
            ..x = g.x
            ..y = g.y;
        }
        _ghost = null;
      });

  // Resizing: each handle moves one edge by whole units; a size that doesn't fit is skipped. --

  late Tile _resizeStart;
  Offset _resizeTotal = Offset.zero;

  void _resizeBegin(Tile t) {
    _resizeStart = t.copy();
    _resizeTotal = Offset.zero;
  }

  void _resizeUpdate(Tile t, _Edge edge, Offset delta) {
    _resizeTotal += delta;
    final s = _resizeStart;
    final d = ((edge.horizontal ? _resizeTotal.dx : _resizeTotal.dy) / step).round();
    final c = s.copy();
    switch (edge) {
      case _Edge.left:
        c.x = s.x + d;
        c.w = s.w - d;
      case _Edge.right:
        c.w = s.w + d;
      case _Edge.top:
        c.y = s.y + d;
        c.h = s.h - d;
      case _Edge.bottom:
        c.h = s.h + d;
    }
    if (!_profile.fits(c, replacing: t) || (c.x, c.y, c.w, c.h) == (t.x, t.y, t.w, t.h)) return;
    setState(() {
      t
        ..x = c.x
        ..y = c.y
        ..w = c.w
        ..h = c.h;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rows = max(_profile.rows + 2, 5);
    final width = _profile.columns * step - gap;
    final height = rows * step - gap;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.delete): () {
          if (_selected != null) _delete(_selected!);
        },
      },
      child: Focus(
        focusNode: _focus,
        autofocus: true,
        child: Scaffold(
          body: SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 16, 12),
                  child: Row(
                    children: [
                      TextButton.icon(onPressed: _save, icon: const Icon(Icons.arrow_back), label: const Text('儲存並返回')),
                      Expanded(child: Center(child: Text(_profile.name, style: theme.textTheme.titleMedium))),
                      const Text('欄數'),
                      const SizedBox(width: 8),
                      DropdownButton<int>(
                        value: _profile.columns,
                        underline: const SizedBox(),
                        items: [
                          for (var c = Profile.minColumns; c <= Profile.maxColumns; c++)
                            DropdownMenuItem(value: c, child: Text('$c')),
                        ],
                        onChanged: (v) => _setColumns(v!),
                      ),
                      const SizedBox(width: 16),
                      FilledButton.icon(onPressed: _add, icon: const Icon(Icons.add), label: const Text('新增動態磚')),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => setState(() => _selected = null),
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.all(48),
                            child: Center(
                              child: SizedBox(
                                width: width,
                                height: height,
                                child: Stack(
                                  clipBehavior: Clip.none,
                                  children: [
                                    for (var y = 0; y < rows; y++)
                                      for (var x = 0; x < _profile.columns; x++)
                                        Positioned(
                                          left: x * step,
                                          top: y * step,
                                          width: unit,
                                          height: unit,
                                          child: DecoratedBox(
                                            decoration: BoxDecoration(
                                              border: Border.all(color: theme.colorScheme.outlineVariant),
                                              borderRadius: BorderRadius.circular(6),
                                            ),
                                          ),
                                        ),
                                    for (final t in _profile.tiles) _tile(t),
                                    if (_ghost != null)
                                      Positioned.fromRect(
                                        rect: _rect(_ghost!),
                                        child: IgnorePointer(
                                          child: DecoratedBox(
                                            decoration: BoxDecoration(
                                              border: Border.all(
                                                color: _ghostFits ? theme.colorScheme.onSurface : theme.colorScheme.outline,
                                                width: 2,
                                              ),
                                              borderRadius: BorderRadius.circular(6),
                                            ),
                                            child: _ghostFits ? null : const Center(child: Icon(Icons.block)),
                                          ),
                                        ),
                                      ),
                                    if (_selected != null && _ghost == null) ..._handles(_selected!),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const VerticalDivider(width: 1),
                      SizedBox(
                        width: 320,
                        child: _selected == null
                            ? const SizedBox()
                            : _TileProperties(
                                key: ObjectKey(_selected),
                                tile: _selected!,
                                icons: widget.icons,
                                onChanged: () => setState(() {}),
                                onDelete: () => _delete(_selected!),
                              ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _tile(Tile t) {
    final selected = identical(t, _selected);
    return Positioned.fromRect(
      rect: _rect(t),
      child: GestureDetector(
        onTap: () => setState(() => _selected = t),
        onPanStart: (_) => _moveStart(t),
        onPanUpdate: (d) => _moveUpdate(t, d.delta),
        onPanEnd: (_) => _moveEnd(t),
        child: MouseRegion(
          cursor: SystemMouseCursors.move,
          child: Opacity(
            opacity: _ghost != null && selected ? 0.4 : 1,
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                border: selected ? Border.all(color: Theme.of(context).colorScheme.onSurface, width: 2) : null,
                borderRadius: BorderRadius.circular(6),
              ),
              child: TileFace(tile: t),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _handles(Tile t) {
    final r = _rect(t);
    const size = 14.0;
    Widget handle(_Edge edge, Offset center) {
      return Positioned(
        left: center.dx - size / 2,
        top: center.dy - size / 2,
        width: size,
        height: size,
        child: MouseRegion(
          cursor: edge.horizontal ? SystemMouseCursors.resizeLeftRight : SystemMouseCursors.resizeUpDown,
          child: GestureDetector(
            onPanStart: (_) => _resizeBegin(t),
            onPanUpdate: (d) => _resizeUpdate(t, edge, d.delta),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                border: Border.all(color: Theme.of(context).colorScheme.onSurface, width: 2),
                shape: BoxShape.circle,
              ),
            ),
          ),
        ),
      );
    }

    return [
      handle(_Edge.left, r.centerLeft),
      handle(_Edge.right, r.centerRight),
      handle(_Edge.top, r.topCenter),
      handle(_Edge.bottom, r.bottomCenter),
    ];
  }
}

enum _Edge {
  left(true),
  right(true),
  top(false),
  bottom(false);

  const _Edge(this.horizontal);

  final bool horizontal;
}

class _TileProperties extends StatefulWidget {
  const _TileProperties({
    super.key,
    required this.tile,
    required this.icons,
    required this.onChanged,
    required this.onDelete,
  });

  final Tile tile;
  final Future<IconIndex> icons;
  final VoidCallback onChanged;
  final VoidCallback onDelete;

  @override
  State<_TileProperties> createState() => _TilePropertiesState();
}

class _TilePropertiesState extends State<_TileProperties> {
  late final _label = TextEditingController(text: widget.tile.label);

  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  Future<void> _pickIcon() async {
    final index = await widget.icons;
    if (!mounted) return;
    final cp = await showIconPicker(context, index, current: widget.tile.icon);
    if (cp == null) return;
    widget.tile.icon = cp;
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.tile;
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        TextField(
          controller: _label,
          decoration: InputDecoration(labelText: '名稱', hintText: comboName(t.modifiers, t.key)),
          onChanged: (v) {
            t.label = v.trim();
            widget.onChanged();
          },
        ),
        const SizedBox(height: 24),
        Text('圖示', style: theme.textTheme.labelLarge),
        const SizedBox(height: 8),
        Row(
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                border: Border.all(color: theme.colorScheme.outlineVariant),
                borderRadius: BorderRadius.circular(8),
              ),
              child: t.iconData == null ? null : Icon(t.iconData, size: 32),
            ),
            const SizedBox(width: 12),
            OutlinedButton(onPressed: _pickIcon, child: const Text('選擇')),
            if (t.icon != null)
              IconButton(
                tooltip: '移除圖示',
                icon: const Icon(Icons.close),
                onPressed: () {
                  t.icon = null;
                  widget.onChanged();
                },
              ),
          ],
        ),
        const SizedBox(height: 24),
        Text('快速鍵', style: theme.textTheme.labelLarge),
        const SizedBox(height: 8),
        ShortcutField(
          modifiers: t.modifiers,
          usage: t.key,
          onChanged: (m, k) {
            t
              ..modifiers = m
              ..key = k;
            widget.onChanged();
          },
        ),
        const SizedBox(height: 24),
        Text('大小　${t.w} × ${t.h}', style: theme.textTheme.bodyMedium),
        const SizedBox(height: 32),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: widget.onDelete,
            icon: const Icon(Icons.delete_outline),
            label: const Text('刪除動態磚'),
          ),
        ),
      ],
    );
  }
}

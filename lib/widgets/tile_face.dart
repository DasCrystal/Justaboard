import 'dart:math';

import 'package:flutter/material.dart';

import '../services/keys.dart';
import '../services/layout.dart';

/// How a tile looks, shared with the desktop editor.
class TileFace extends StatelessWidget {
  const TileFace({super.key, required this.tile, this.pressed = false});

  final Tile tile;
  final bool pressed;

  @override
  Widget build(BuildContext context) {
    final icon = tile.iconData;
    final label = tile.label.isNotEmpty ? tile.label : comboName(tile.modifiers, tile.key);
    const fg = Color(0xFFD0D0D0);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: pressed ? const Color(0xFF4A4A4A) : const Color(0xFF202020),
        borderRadius: BorderRadius.circular(6),
      ),
      child: LayoutBuilder(
        builder: (context, c) {
          final side = min(c.maxWidth, c.maxHeight);
          final text = Text(
            label,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: fg, fontSize: max(10, min(14, side * 0.16))),
          );
          return Padding(
            padding: const EdgeInsets.all(4),
            child: icon == null
                ? Center(child: text)
                : Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(icon, color: fg, size: side * (label.isEmpty ? 0.5 : 0.38)),
                      if (label.isNotEmpty && side > 40) ...[const SizedBox(height: 2), text],
                    ],
                  ),
          );
        },
      ),
    );
  }
}

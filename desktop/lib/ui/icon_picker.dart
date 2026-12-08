import 'package:flutter/material.dart';

import '../icons/icon_search.dart';

/// Picks a Material icon; returns its code point. Searches in Chinese or English.
Future<int?> showIconPicker(BuildContext context, IconIndex index, {int? current}) =>
    showDialog<int>(context: context, builder: (_) => _IconPicker(index: index, current: current));

class _IconPicker extends StatefulWidget {
  const _IconPicker({required this.index, this.current});

  final IconIndex index;
  final int? current;

  @override
  State<_IconPicker> createState() => _IconPickerState();
}

class _IconPickerState extends State<_IconPicker> {
  late List<MaterialIcon> _results = widget.index.search('');
  IconStyle _style = IconStyle.regular;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Dialog(
      child: SizedBox(
        width: 760,
        height: 600,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      autofocus: true,
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        hintText: '搜尋圖示（中文或英文）',
                      ),
                      onChanged: (q) => setState(() => _results = widget.index.search(q)),
                    ),
                  ),
                  const SizedBox(width: 16),
                  SegmentedButton<IconStyle>(
                    showSelectedIcon: false,
                    segments: [
                      for (final s in IconStyle.values) ButtonSegment(value: s, label: Text(s.label)),
                    ],
                    selected: {_style},
                    onSelectionChanged: (s) => setState(() => _style = s.first),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text('${_results.length} 個圖示', style: theme.textTheme.bodySmall),
              const SizedBox(height: 8),
              Expanded(
                child: GridView.builder(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 64),
                  itemCount: _results.length,
                  itemBuilder: (context, i) {
                    final icon = _results[i];
                    final cp = icon.style(_style) != 0 ? icon.style(_style) : icon.regular;
                    return Tooltip(
                      message: '${widget.index.describe(icon)}\n${icon.name}',
                      waitDuration: const Duration(milliseconds: 400),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => Navigator.pop(context, cp),
                        child: Container(
                          decoration: cp == widget.current
                              ? BoxDecoration(
                                  border: Border.all(color: theme.colorScheme.onSurface, width: 2),
                                  borderRadius: BorderRadius.circular(8),
                                )
                              : null,
                          // ignore: non_const_argument_for_const_parameter
                          child: Icon(IconData(cp, fontFamily: 'MaterialIcons'), size: 28),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

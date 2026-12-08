import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:justaboard/services/keys.dart';

/// Records a key combination by pressing it. Pressing and releasing modifiers alone records
/// just the modifiers. Keys are stored as HID keyboard usages, which is what the tablet sends.
class ShortcutField extends StatefulWidget {
  const ShortcutField({super.key, required this.modifiers, required this.usage, required this.onChanged});

  final int modifiers;
  final int usage;
  final void Function(int modifiers, int usage) onChanged;

  @override
  State<ShortcutField> createState() => _ShortcutFieldState();
}

class _ShortcutFieldState extends State<ShortcutField> {
  final _focus = FocusNode();
  bool _recording = false;
  int _held = 0; // modifiers seen during this recording

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus && _recording) setState(() => _recording = false);
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  /// Modifier bit for a usage 0xE0-0xE7, as in the keyboard report.
  static int _modifierBit(int usage) => usage >= 0xE0 && usage <= 0xE7 ? 1 << (usage - 0xE0) : 0;

  /// Left and right modifiers are recorded as the left one, like the panel's modifier chips.
  static int _normalize(int mods) => (mods | (mods >> 4)) & 0x0F;

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (!_recording) return KeyEventResult.ignored;
    final hid = e.physicalKey.usbHidUsage;
    if (hid >> 16 != 0x07) return KeyEventResult.handled;
    final usage = hid & 0xFFFF;
    final bit = _modifierBit(usage);
    if (e is KeyDownEvent) {
      if (bit != 0) {
        setState(() => _held |= bit);
      } else if (usage >= 0x04 && usage <= maxKeyUsage) {
        _finish(_normalize(_currentModifiers()), usage);
      }
    } else if (e is KeyUpEvent && bit != 0 && _currentModifiers() == 0 && _held != 0) {
      _finish(_normalize(_held), 0);
    }
    return KeyEventResult.handled;
  }

  int _currentModifiers() {
    var mods = 0;
    for (final k in HardwareKeyboard.instance.physicalKeysPressed) {
      final hid = k.usbHidUsage;
      if (hid >> 16 == 0x07) mods |= _modifierBit(hid & 0xFFFF);
    }
    return mods;
  }

  void _finish(int mods, int usage) {
    setState(() => _recording = false);
    _focus.unfocus();
    widget.onChanged(mods, usage);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final set = widget.modifiers != 0 || widget.usage != 0;
    final text = _recording
        ? (_held == 0 ? '請按下按鍵組合…' : '${comboName(_normalize(_held), 0)}+…')
        : set
            ? comboName(widget.modifiers, widget.usage)
            : '未設定';
    return Focus(
      focusNode: _focus,
      onKeyEvent: _onKey,
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () {
                setState(() {
                  _recording = true;
                  _held = 0;
                });
                _focus.requestFocus();
              },
              child: Container(
                height: 48,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                alignment: Alignment.centerLeft,
                decoration: BoxDecoration(
                  border: Border.all(
                    color: _recording ? theme.colorScheme.onSurface : theme.colorScheme.outlineVariant,
                    width: _recording ? 2 : 1,
                  ),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  text,
                  style: TextStyle(color: set || _recording ? null : theme.colorScheme.onSurfaceVariant),
                ),
              ),
            ),
          ),
          if (set)
            IconButton(
              tooltip: '清除',
              icon: const Icon(Icons.close),
              onPressed: () => widget.onChanged(0, 0),
            ),
        ],
      ),
    );
  }
}

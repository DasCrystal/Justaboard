import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'hid_service.dart';
import 'layout.dart';

/// The panel configuration last received from the host's desktop app, and the profile chosen on
/// the tablet. The configuration itself is only edited on the host.
class Settings extends ChangeNotifier {
  Settings._() {
    _load();
    _configs = _hid.configs.listen(applyHostConfig);
  }

  static final instance = Settings._();

  final _hid = HidService.instance;
  late final StreamSubscription<String> _configs;

  PanelConfig config = PanelConfig();
  int _selected = 0;

  int get selected => _selected.clamp(0, config.profiles.length - 1);
  Profile? get profile => config.profiles.isEmpty ? null : config.profiles[selected];

  Future<void> _load() async {
    final stored = await _hid.loadConfig();
    if (stored != null) config = PanelConfig.decode(stored) ?? config;
    final local = await _hid.loadSettings();
    if (local != null) {
      try {
        _selected = (jsonDecode(local) as Map)['selected'] as int? ?? 0;
      } on Object catch (e) {
        debugPrint('settings: $e');
      }
    }
    _apply();
  }

  /// A config sent by the host. Native code has already stored it.
  @visibleForTesting
  void applyHostConfig(String json) {
    final c = PanelConfig.decode(json);
    if (c == null) return;
    config = c;
    _apply();
  }

  void _apply() {
    _hid.setPerformance(config.performance);
    _hid.setPenEnabled(config.pen);
    notifyListeners();
  }

  void select(int index) {
    _selected = index;
    notifyListeners();
    _hid.saveSettings(jsonEncode({'selected': selected}));
  }

  @override
  void dispose() {
    _configs.cancel();
    super.dispose();
  }
}

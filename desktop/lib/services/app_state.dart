import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:justaboard/services/layout.dart';

import 'engine.dart';
import 'paths.dart';

/// The panel configuration, stored per user and pushed to the tablet through the engine.
class AppState extends ChangeNotifier {
  AppState(this.engine);

  final Engine engine;
  PanelConfig config = PanelConfig();

  Future<void> load() async {
    try {
      final f = File(Paths.configFile);
      if (await f.exists()) config = PanelConfig.decode(await f.readAsString()) ?? config;
    } on FileSystemException catch (e) {
      debugPrint('config: $e');
    }
    engine.sendConfig(config.encode());
  }

  /// Saves and sends the configuration. Call after any change.
  Future<void> changed() async {
    notifyListeners();
    final json = config.encode();
    engine.sendConfig(json);
    try {
      await Directory(Paths.configDir).create(recursive: true);
      await File(Paths.configFile).writeAsString(json);
    } on FileSystemException catch (e) {
      debugPrint('config: $e');
    }
  }
}

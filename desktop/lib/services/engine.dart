import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'paths.dart';

enum DeviceState { none, waiting, connected }

/// The Go engine (host/) running as a child process while the app runs. It does the USB work and
/// replays the tablet's input; see host/engine.go for the protocol. It exits on its own when its
/// stdin closes, so it never outlives the app.
class Engine extends ChangeNotifier {
  Process? _process;
  String? _config;

  DeviceState state = DeviceState.none;
  String device = '';
  bool running = false;
  final logs = <String>[];

  Future<void> start() async {
    if (_process != null) return;
    try {
      final p = await Process.start(Paths.engine, ['-engine']);
      _process = p;
      running = true;
      p.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen(_onLine);
      p.stderr.transform(utf8.decoder).transform(const LineSplitter()).listen(_log);
      p.exitCode.then((code) {
        if (_process != p) return;
        _process = null;
        running = false;
        state = DeviceState.none;
        _log('engine exited ($code)');
      });
      if (_config != null) _send({'type': 'config', 'config': jsonDecode(_config!)});
    } on ProcessException catch (e) {
      _log('engine: ${e.message} (${Paths.engine})');
    }
    notifyListeners();
  }

  /// Closes stdin and waits briefly for the engine to release held input and exit.
  Future<void> stop() async {
    final p = _process;
    if (p == null) return;
    _process = null;
    await p.stdin.close().catchError((_) {});
    await p.exitCode.timeout(const Duration(seconds: 3), onTimeout: () {
      p.kill();
      return -1;
    });
    running = false;
    state = DeviceState.none;
    notifyListeners();
  }

  /// Sends the panel configuration; kept and resent if the engine restarts.
  void sendConfig(String json) {
    _config = json;
    _send({'type': 'config', 'config': jsonDecode(json)});
  }

  void _send(Map<String, Object?> msg) {
    try {
      _process?.stdin.writeln(jsonEncode(msg));
    } on Object catch (e) {
      _log('engine: $e');
    }
  }

  void _onLine(String line) {
    final Map<String, dynamic> msg;
    try {
      msg = Map<String, dynamic>.from(jsonDecode(line) as Map);
    } on Object {
      _log(line);
      return;
    }
    switch (msg['type']) {
      case 'state':
        state = DeviceState.values.asNameMap()[msg['state']] ?? DeviceState.none;
        device = msg['device'] as String? ?? '';
        notifyListeners();
      case 'log':
        _log(msg['message'] as String? ?? '');
    }
  }

  void _log(String line) {
    final t = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    logs.insert(0, '${two(t.hour)}:${two(t.minute)}:${two(t.second)}  $line');
    if (logs.length > 300) logs.removeLast();
    notifyListeners();
  }

  /// What the engine reports about the system setup (host/setup_*.go), or {} if it can't run.
  static Future<Map<String, bool>> check() async {
    try {
      final r = await Process.run(Paths.engine, ['-check']);
      return Map<String, bool>.from(jsonDecode(r.stdout as String) as Map);
    } on Object {
      return {};
    }
  }

  /// Asks for the input permission where the system has one (macOS).
  static Future<void> requestAccess() async {
    try {
      await Process.run(Paths.engine, ['-request-access']);
    } on Object {
      // Reported by the next check.
    }
  }
}

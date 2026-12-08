import 'dart:io';

import 'package:flutter/services.dart';

import 'linux_tray.dart';

/// Window and tray. The native runners (linux/, windows/, macos/) keep the window and, on Windows
/// and macOS, the tray icon; the Linux tray is a StatusNotifierItem in Dart (linux_tray.dart).
///
/// Closing the window hides it to the tray; quitting stops the engine and exits. Without a tray
/// (GNOME without the AppIndicator extension) closing the window quits.
class Shell {
  Shell({required this.onQuit});

  /// Stops the engine; the process exits afterwards.
  final Future<void> Function() onQuit;

  static const _channel = MethodChannel('justaboard/shell');
  LinuxTray? _linuxTray;
  bool _quitting = false;

  bool get hasTray => !Platform.isLinux || (_linuxTray?.registered ?? false);

  Future<void> init() async {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'closeRequested':
          if (hasTray) {
            await hide();
          } else {
            await quit();
          }
        case 'trayShow':
          await show();
        case 'trayQuit':
          await quit();
      }
    });
    if (Platform.isLinux) {
      _linuxTray = LinuxTray(onShow: show, onQuit: quit);
      await _linuxTray!.start();
    }
  }

  Future<void> show() => _channel.invokeMethod('show');

  Future<void> hide() => _channel.invokeMethod('hide');

  Future<void> quit() async {
    if (_quitting) return;
    _quitting = true;
    await onQuit();
    await _linuxTray?.close();
    await _channel.invokeMethod('exit');
  }
}

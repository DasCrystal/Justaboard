import 'dart:io';

/// Where things are on each system.
abstract final class Paths {
  static String get home => Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'] ?? '.';

  /// Per-user settings directory.
  static String get configDir {
    final env = Platform.environment;
    if (Platform.isWindows) return '${env['APPDATA']}\\Justaboard';
    if (Platform.isMacOS) return '$home/Library/Application Support/Justaboard';
    return '${env['XDG_CONFIG_HOME'] ?? '$home/.config'}/justaboard';
  }

  static String get configFile => '$configDir${Platform.pathSeparator}config.json';

  /// The directory of the Flutter executable: the bundle on Linux and Windows, Contents/MacOS
  /// on macOS.
  static String get appDir => File(Platform.resolvedExecutable).parent.path;

  /// The Go engine (host/). On Windows the single-file launcher is the engine and says where it
  /// is; JUSTABOARD_HOST overrides it during development.
  static String get engine {
    final env = Platform.environment;
    final override = env['JUSTABOARD_HOST'];
    if (override != null) return override;
    if (Platform.isWindows) return env['JUSTABOARD_EXE'] ?? '$appDir\\justaboard-host.exe';
    return '$appDir/justaboard-host';
  }

  /// The file the user downloaded and started: the AppImage, the single-file exe, or the .app.
  static String? get distributable {
    final env = Platform.environment;
    if (Platform.isLinux) return env['APPIMAGE'];
    if (Platform.isWindows) return env['JUSTABOARD_EXE'];
    if (Platform.isMacOS) {
      final contents = File(Platform.resolvedExecutable).parent.parent;
      final app = contents.parent;
      return app.path.endsWith('.app') ? app.path : null;
    }
    return null;
  }
}

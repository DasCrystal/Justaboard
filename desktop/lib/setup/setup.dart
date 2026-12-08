import 'dart:io';

import '../services/engine.dart';
import '../services/linux_tray.dart';
import '../services/paths.dart';

/// One system change the setup wizard makes or reverts. Changes stay when the app closes.
enum SetupState { done, needed, unavailable }

class StepStatus {
  const StepStatus(this.state, [this.note = '']);

  final SetupState state;
  final String note;
}

abstract class SetupStep {
  String get title;
  String get description;

  /// Optional steps don't block finishing the wizard.
  bool get optional => false;
  bool get canRevert => true;

  Future<StepStatus> check();
  Future<void> apply();
  Future<void> revert();
}

class SetupError implements Exception {
  SetupError(this.message);

  final String message;

  @override
  String toString() => message;
}

List<SetupStep> setupSteps() {
  if (Platform.isLinux) return [LinuxInstall(), UdevRule(), GnomeTray()];
  if (Platform.isWindows) return [WindowsInstall(), UsbDk()];
  if (Platform.isMacOS) return [MacInstall(), Accessibility()];
  return [];
}

Future<ProcessResult> _run(String exe, List<String> args) async {
  final r = await Process.run(exe, args);
  if (r.exitCode != 0) {
    throw SetupError('$exe: ${(r.stderr as String).trim().isEmpty ? 'exit ${r.exitCode}' : (r.stderr as String).trim()}');
  }
  return r;
}

Future<void> _delete(String path) async {
  final type = FileSystemEntity.typeSync(path);
  if (type == FileSystemEntityType.directory) {
    await Directory(path).delete(recursive: true);
  } else if (type != FileSystemEntityType.notFound) {
    await File(path).delete();
  }
}

// Linux ---------------------------------------------------------------------------------------

/// Copies the AppImage to ~/.local/bin and adds a menu entry.
class LinuxInstall extends SetupStep {
  @override
  String get title => '安裝到系統';
  @override
  String get description => '複製到 ~/.local/bin 並加入應用程式選單。';
  @override
  bool get optional => true;

  String get _bin => '${Paths.home}/.local/bin/Justaboard.AppImage';
  String get _desktop => '${Paths.home}/.local/share/applications/justaboard.desktop';
  String get _icon => '${Paths.home}/.local/share/icons/hicolor/256x256/apps/justaboard.png';

  @override
  Future<StepStatus> check() async {
    if (Paths.distributable == null) return const StepStatus(SetupState.unavailable, '僅適用於 AppImage');
    return File(_bin).existsSync() && File(_desktop).existsSync()
        ? const StepStatus(SetupState.done)
        : const StepStatus(SetupState.needed);
  }

  @override
  Future<void> apply() async {
    final src = Paths.distributable!;
    if (src != _bin) {
      await Directory(File(_bin).parent.path).create(recursive: true);
      await File(src).copy(_bin);
      await _run('chmod', ['755', _bin]);
    }
    await Directory(File(_icon).parent.path).create(recursive: true);
    final appDir = Platform.environment['APPDIR'];
    if (appDir != null && File('$appDir/justaboard.png').existsSync()) {
      await File('$appDir/justaboard.png').copy(_icon);
    }
    await Directory(File(_desktop).parent.path).create(recursive: true);
    await File(_desktop).writeAsString('''[Desktop Entry]
Type=Application
Name=Justaboard
Comment=Android 繪圖板、觸控板與快捷鍵
Exec="$_bin"
Icon=justaboard
Categories=Utility;
Terminal=false
''');
  }

  @override
  Future<void> revert() async {
    await _delete(_desktop);
    await _delete(_icon);
    await _delete(_bin); // a running AppImage keeps working after its file is gone
  }
}

/// Lets the logged-in user create the virtual HID device and use the tablet in accessory mode.
class UdevRule extends SetupStep {
  static const path = '/etc/udev/rules.d/70-justaboard.rules';
  static const rule = '''# Installed by Justaboard. Lets the logged-in user create HID devices (uhid) and use
# Android devices in accessory mode.
KERNEL=="uhid", SUBSYSTEM=="misc", TAG+="uaccess"
SUBSYSTEM=="usb", ATTR{idVendor}=="18d1", ATTR{idProduct}=="2d0[0-5]", TAG+="uaccess"
''';

  @override
  String get title => '裝置權限';
  @override
  String get description => '安裝 udev 規則，讓目前使用者可以建立虛擬輸入裝置並存取平板。需要管理員密碼。';

  @override
  Future<StepStatus> check() async {
    final installed = File(path).existsSync() && File(path).readAsStringSync() == rule;
    if (!installed) return const StepStatus(SetupState.needed);
    final uhid = (await Engine.check())['uhid'];
    return uhid == false
        ? const StepStatus(SetupState.needed, '規則已安裝，但 /dev/uhid 仍無法存取')
        : const StepStatus(SetupState.done);
  }

  Future<void> _root(String script, [List<String> args = const []]) =>
      _run('pkexec', ['/bin/sh', '-c', script, 'sh', ...args]);

  @override
  Future<void> apply() async {
    final tmp = await File('${Directory.systemTemp.path}/justaboard-$pid.rules').writeAsString(rule);
    try {
      await _root(
        'install -m 0644 "\$1" $path && udevadm control --reload && udevadm trigger --subsystem-match=misc --subsystem-match=usb',
        [tmp.path],
      );
    } finally {
      await tmp.delete();
    }
  }

  @override
  Future<void> revert() =>
      _root('rm -f $path && udevadm control --reload && udevadm trigger --subsystem-match=misc --subsystem-match=usb');
}

/// GNOME shows tray icons only with the AppIndicator extension.
class GnomeTray extends SetupStep {
  @override
  String get title => '系統匣圖示';
  @override
  String get description => 'GNOME 需要「AppIndicator and KStatusNotifierItem Support」擴充功能才能顯示系統匣圖示；沒有它時，關閉視窗會直接結束程式。';
  @override
  bool get optional => true;
  @override
  bool get canRevert => false;

  @override
  Future<StepStatus> check() async {
    if (await LinuxTray.available()) return const StepStatus(SetupState.done);
    final desktop = Platform.environment['XDG_CURRENT_DESKTOP'] ?? '';
    return desktop.toUpperCase().contains('GNOME')
        ? const StepStatus(SetupState.needed, '安裝擴充功能後需重新啟動本程式')
        : const StepStatus(SetupState.unavailable, '目前的桌面環境沒有系統匣');
  }

  @override
  Future<void> apply() async {
    await Process.run('xdg-open', ['https://extensions.gnome.org/extension/615/appindicator-support/']);
  }

  @override
  Future<void> revert() async {}
}

// Windows -------------------------------------------------------------------------------------

Future<void> _powershell(String script) => _run('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command', script]);

String _psQuote(String s) => "'${s.replaceAll("'", "''")}'";

/// Copies the exe to %LOCALAPPDATA%\Programs and adds a Start menu shortcut.
class WindowsInstall extends SetupStep {
  @override
  String get title => '安裝到系統';
  @override
  String get description => '複製到 %LOCALAPPDATA%\\Programs\\Justaboard 並加入開始功能表。';
  @override
  bool get optional => true;

  static String get _dir => '${Platform.environment['LOCALAPPDATA']}\\Programs\\Justaboard';
  static String get _exe => '$_dir\\Justaboard.exe';
  static String get _shortcut =>
      '${Platform.environment['APPDATA']}\\Microsoft\\Windows\\Start Menu\\Programs\\Justaboard.lnk';

  @override
  Future<StepStatus> check() async {
    if (Paths.distributable == null) return const StepStatus(SetupState.unavailable, '僅適用於單一執行檔版本');
    return File(_exe).existsSync() && File(_shortcut).existsSync()
        ? const StepStatus(SetupState.done)
        : const StepStatus(SetupState.needed);
  }

  @override
  Future<void> apply() async {
    final src = Paths.distributable!;
    await Directory(_dir).create(recursive: true);
    if (src.toLowerCase() != _exe.toLowerCase()) await File(src).copy(_exe);
    await _powershell('\$s = (New-Object -ComObject WScript.Shell).CreateShortcut(${_psQuote(_shortcut)}); '
        '\$s.TargetPath = ${_psQuote(_exe)}; \$s.Save()');
  }

  @override
  Future<void> revert() async {
    await _delete(_shortcut);
    // The running exe can't be deleted; remove it, and the unpacked app, once this app exits.
    final cache = '${Platform.environment['LOCALAPPDATA']}\\Justaboard\\app';
    await Process.start(
      'cmd.exe',
      ['/c', 'for /l %i in (1,1,60) do (rmdir /s /q "$_dir" 2>nul & rmdir /s /q "$cache" 2>nul & if not exist "$_dir" exit) & timeout /t 2 >nul'],
      mode: ProcessStartMode.detached,
    );
  }
}

/// UsbDk lets the engine use the tablet without replacing its driver.
class UsbDk extends SetupStep {
  @override
  String get title => 'USB 驅動（UsbDk）';
  @override
  String get description => '安裝 UsbDk 過濾驅動，讓本程式可以直接存取平板，不需要 ADB 或替換驅動。需要系統管理員權限。';

  String get _msi => '${Paths.appDir}\\UsbDk.msi';

  @override
  Future<StepStatus> check() async {
    if ((await Engine.check())['usbdk'] == true) return const StepStatus(SetupState.done);
    return File(_msi).existsSync()
        ? const StepStatus(SetupState.needed)
        : const StepStatus(SetupState.unavailable, '找不到 UsbDk.msi');
  }

  Future<void> _msiexec(String action) => _powershell(
        "\$p = Start-Process msiexec -Verb RunAs -Wait -PassThru -ArgumentList '$action', ${_psQuote('"$_msi"')}, '/qn', '/norestart'; "
        'exit \$p.ExitCode',
      );

  @override
  Future<void> apply() => _msiexec('/i');

  @override
  Future<void> revert() => _msiexec('/x');
}

// macOS ---------------------------------------------------------------------------------------

class MacInstall extends SetupStep {
  @override
  String get title => '安裝到「應用程式」';
  @override
  String get description => '複製到 /Applications。輔助使用權限綁定在程式的位置，請先完成這一步，再從「應用程式」開啟。';
  @override
  bool get optional => true;
  @override
  bool get canRevert => false;

  static const _target = '/Applications/Justaboard.app';

  @override
  Future<StepStatus> check() async {
    final app = Paths.distributable;
    if (app == null) return const StepStatus(SetupState.unavailable);
    if (app == _target) return const StepStatus(SetupState.done);
    return Directory(_target).existsSync()
        ? const StepStatus(SetupState.done, '已安裝；目前執行的是其他位置的副本')
        : const StepStatus(SetupState.needed);
  }

  @override
  Future<void> apply() async {
    await _run('ditto', [Paths.distributable!, _target]);
    await Process.run('open', [_target]);
  }

  @override
  Future<void> revert() async {}
}

/// Posting input events needs the Accessibility permission.
class Accessibility extends SetupStep {
  static const bundleId = 'com.justaboard.justaboardDesktop';

  @override
  String get title => '輔助使用權限';
  @override
  String get description => '允許本程式送出鍵盤、滑鼠與手寫筆輸入。系統設定開啟後，請開啟 Justaboard 的開關。';

  @override
  Future<StepStatus> check() async =>
      (await Engine.check())['accessibility'] == true ? const StepStatus(SetupState.done) : const StepStatus(SetupState.needed);

  @override
  Future<void> apply() async {
    await Engine.requestAccess();
    await Process.run('open', ['x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility']);
  }

  @override
  Future<void> revert() => _run('tccutil', ['reset', 'Accessibility', bundleId]);
}

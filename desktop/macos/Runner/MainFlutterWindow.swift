import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow, NSWindowDelegate {
  /// "justaboard/shell", see lib/services/shell.dart.
  var shell: FlutterMethodChannel?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    self.title = "Justaboard"

    RegisterGeneratedPlugins(registry: flutterViewController)

    let channel = FlutterMethodChannel(
      name: "justaboard/shell", binaryMessenger: flutterViewController.engine.binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "show": self?.showWindow()
      case "hide": self?.orderOut(nil)
      case "exit":
        result(nil)
        NSApp.terminate(nil)
        return
      default:
        result(FlutterMethodNotImplemented)
        return
      }
      result(nil)
    }
    shell = channel
    delegate = self

    super.awakeFromNib()
  }

  func showWindow() {
    makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }

  /// Closing asks Dart, which hides the window to the menu bar.
  func windowShouldClose(_ sender: NSWindow) -> Bool {
    shell?.invokeMethod("closeRequested", arguments: nil)
    return false
  }
}

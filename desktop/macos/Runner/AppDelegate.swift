import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  private var statusItem: NSStatusItem?

  private var window: MainFlutterWindow? { mainFlutterWindow as? MainFlutterWindow }

  /// The menu bar item: 顯示 and 結束. Quitting goes through Dart so the engine stops first; if
  /// the app ends any other way, the engine exits on its own when its stdin closes.
  override func applicationDidFinishLaunching(_ notification: Notification) {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let image = NSImage(systemSymbolName: "pencil.and.scribble", accessibilityDescription: "Justaboard")
    image?.isTemplate = true
    item.button?.image = image
    let menu = NSMenu()
    let show = NSMenuItem(title: "顯示", action: #selector(showFromMenu), keyEquivalent: "")
    let quit = NSMenuItem(title: "結束", action: #selector(quitFromMenu), keyEquivalent: "")
    show.target = self
    quit.target = self
    menu.addItem(show)
    menu.addItem(quit)
    item.menu = menu
    statusItem = item
    super.applicationDidFinishLaunching(notification)
  }

  @objc private func showFromMenu() { window?.shell?.invokeMethod("trayShow", arguments: nil) }

  @objc private func quitFromMenu() { window?.shell?.invokeMethod("trayQuit", arguments: nil) }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return false
  }

  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    window?.showWindow()
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}

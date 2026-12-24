import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  private var window: MainFlutterWindow? { mainFlutterWindow as? MainFlutterWindow }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    // With the menu bar item, and while the app searches for a way to
    // connect, it stays (MainFlutterWindow).
    guard let window = window else { return true }
    return window.statusItem == nil && !window.searching
  }

  override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    // Quit takes the tunnel down first while the menu bar item is there.
    if window?.shouldTerminate() == .terminateCancel {
      return .terminateCancel
    }
    return super.applicationShouldTerminate(sender)
  }

  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    // A click on the Dock icon shows the window a close hid.
    if !flag {
      window?.showFromTray()
    }
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}

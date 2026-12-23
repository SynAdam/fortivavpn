import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow, NSWindowDelegate {
  /// Whether the app is searching for a way to connect, with no tunnel up
  /// (channel fortiva/window, lib/services/search_notice.dart). A close
  /// then hides the window and the app stays in the Dock, so the search
  /// goes on. A click on the Dock icon shows it again (AppDelegate).
  private(set) var searching = false

  /// Whether such a close hid the window, and it was not shown since. The
  /// end of the search then quits the app, as the close would have.
  private var hiddenWhileSearching = false

  /// Held while the app searches, so App Nap does not hold back the
  /// search's timers while no window shows.
  private var searchActivity: NSObjectProtocol?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController

    // The app's layout is a phone's; the window is the Windows client's
    // size (windows/runner/main.cpp), and may grow but not shrink below it.
    self.title = "Fortiva VPN"
    self.setContentSize(NSSize(width: 420, height: 720))
    self.contentMinSize = NSSize(width: 360, height: 600)
    self.center()

    RegisterGeneratedPlugins(registry: flutterViewController)
    TunnelDaemon.attach(to: flutterViewController.engine.binaryMessenger)
    attachWindowChannel(to: flutterViewController.engine.binaryMessenger)
    self.delegate = self

    super.awakeFromNib()
  }

  /// Channel fortiva/window: "searchOn" and "searchOff", as the app's
  /// search starts to wait for its next try and as it ends. The Windows
  /// runner answers the same calls (windows/runner/flutter_window.cpp).
  private func attachWindowChannel(to messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "fortiva/window", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      switch call.method {
      case "searchOn":
        self.setSearching(true)
        result(nil)
      case "searchOff":
        self.setSearching(false)
        result(nil)
        // Only while the window is still out of sight: one shown again
        // that never became key keeps the app open too.
        let quit = self.hiddenWhileSearching && !self.isVisible
        self.hiddenWhileSearching = false
        if quit {
          // After the answer, so the engine does not end inside this call.
          DispatchQueue.main.async { NSApp.terminate(nil) }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func setSearching(_ on: Bool) {
    searching = on
    if on && searchActivity == nil {
      searchActivity = ProcessInfo.processInfo.beginActivity(
        options: .userInitiatedAllowingIdleSystemSleep,
        reason: "Searching for a way to connect")
    } else if !on, let activity = searchActivity {
      ProcessInfo.processInfo.endActivity(activity)
      searchActivity = nil
    }
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    guard searching else { return true }
    orderOut(nil)
    hiddenWhileSearching = true
    return false
  }

  func windowDidBecomeKey(_ notification: Notification) {
    // Shown again: the end of the search no longer quits the app.
    hiddenWhileSearching = false
  }
}

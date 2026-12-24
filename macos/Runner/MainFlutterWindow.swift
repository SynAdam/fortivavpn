import Cocoa
import FlutterMacOS
import UserNotifications

class MainFlutterWindow: NSWindow, NSWindowDelegate, UNUserNotificationCenterDelegate {
  /// Whether the app is searching for a way to connect, with no tunnel up
  /// (channel fortiva/window, lib/services/search_notice.dart). Without the
  /// menu bar item, a close then hides the window and the app stays in the
  /// Dock, so the search goes on. A click on the Dock icon shows it again
  /// (AppDelegate).
  private(set) var searching = false

  /// Whether such a close hid the window, and it was not shown since. The
  /// end of the search then quits the app, as the close would have.
  private var hiddenWhileSearching = false

  /// Held while the app searches, or while a tunnel is up or on its way
  /// (the tray state's "awake"), so App Nap does not hold back the app's
  /// timers while no window shows.
  private var awakeActivity: NSObjectProtocol?

  /// The menu bar item, from the app's first "tray" call
  /// (lib/services/desktop_window.dart). While it is there, closing the
  /// window hides it and the app runs on, with its tunnel (clients #583).
  private(set) var statusItem: NSStatusItem?

  /// Whether the tray state says a tunnel is up or a search runs.
  private var trayAwake = false

  /// Whether the window was closed into the menu bar and not shown since.
  private(set) var inTray = false

  /// The runner's channel, fortiva/window.
  private var windowChannel: FlutterMethodChannel?

  /// Whether Quit asked the app to take its tunnel down, and when the app
  /// may end anyway.
  private var quitAsked = false
  private var quitTimer: Timer?

  /// Set once the app may end: the app answered Quit, or did not in time.
  private var quitReady = false

  /// Set when the Mac logs out, restarts or shuts down. The app then ends
  /// at once, as before, and the daemon keeps the tunnel.
  private var poweringOff = false

  /// How long Quit waits for the app to take its tunnel down and send the
  /// session's end (DesktopTray.quit) before the app ends anyway.
  static let quitWait: TimeInterval = 12

  /// The one notice the app shows at a time (DesktopWindow.notify).
  static let noticeId = "fortiva.tray.notice"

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
    UNUserNotificationCenter.current().delegate = self
    NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main
    ) { [weak self] _ in
      self?.poweringOff = true
    }

    super.awakeFromNib()
  }

  /// Channel fortiva/window. The app calls "searchOn" and "searchOff", as
  /// its search starts to wait for its next try and as it ends; "tray",
  /// "trayGone", "notify" and "clearNotice" for the menu bar item
  /// (DesktopWindow). The Windows runner answers the same calls
  /// (windows/runner/flutter_window.cpp). This side calls "windowHidden",
  /// "windowShown", "trayStop", "quitAsked" and "noticeOpened".
  private func attachWindowChannel(to messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "fortiva/window", binaryMessenger: messenger)
    windowChannel = channel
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
        if quit && self.statusItem == nil {
          // After the answer, so the engine does not end inside this call.
          DispatchQueue.main.async { NSApp.terminate(nil) }
        }
      case "tray":
        if let state = call.arguments as? [String: Any], !self.quitReady {
          self.setTray(state)
        }
        result(nil)
      case "trayGone":
        self.removeStatusItem()
        result(nil)
      case "notify":
        let args = call.arguments as? [String: Any] ?? [:]
        self.notify(
          title: args["title"] as? String ?? "",
          body: args["body"] as? String ?? "",
          result: result)
      case "clearNotice":
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [Self.noticeId])
        center.removePendingNotificationRequests(withIdentifiers: [Self.noticeId])
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func tell(_ method: String) {
    windowChannel?.invokeMethod(method, arguments: nil)
  }

  private func setSearching(_ on: Bool) {
    searching = on
    syncAwake()
  }

  private func syncAwake() {
    let awake = searching || trayAwake
    if awake && awakeActivity == nil {
      awakeActivity = ProcessInfo.processInfo.beginActivity(
        options: .userInitiatedAllowingIdleSystemSleep,
        reason: "Watching the VPN connection")
    } else if !awake, let activity = awakeActivity {
      ProcessInfo.processInfo.endActivity(activity)
      awakeActivity = nil
    }
  }

  // MARK: The menu bar item

  private func setTray(_ state: [String: Any]) {
    let item = statusItem ?? NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    statusItem = item
    item.button?.image = Self.shield(filled: state["on"] as? Bool ?? false)
    item.button?.toolTip = state["tooltip"] as? String
    item.menu = Self.menu(state, target: self)
    trayAwake = state["awake"] as? Bool ?? false
    syncAwake()
  }

  private func removeStatusItem() {
    if let item = statusItem {
      NSStatusBar.system.removeStatusItem(item)
    }
    statusItem = nil
    trayAwake = false
    syncAwake()
  }

  /// The item's menu: the tunnel's state, which cannot be clicked, then
  /// Open, the stop line while there is something to stop, and Quit.
  static func menu(_ state: [String: Any], target: AnyObject) -> NSMenu {
    let menu = NSMenu()
    menu.autoenablesItems = false
    let status = NSMenuItem(title: state["status"] as? String ?? "", action: nil, keyEquivalent: "")
    status.isEnabled = false
    menu.addItem(status)
    menu.addItem(.separator())
    let open = NSMenuItem(
      title: state["open"] as? String ?? "",
      action: #selector(MainFlutterWindow.openFromMenu), keyEquivalent: "")
    open.target = target
    menu.addItem(open)
    if let stop = state["stop"] as? String, !stop.isEmpty {
      let item = NSMenuItem(
        title: stop, action: #selector(MainFlutterWindow.stopFromMenu), keyEquivalent: "")
      item.target = target
      menu.addItem(item)
    }
    menu.addItem(.separator())
    let quit = NSMenuItem(
      title: state["quit"] as? String ?? "",
      action: #selector(MainFlutterWindow.quitFromMenu), keyEquivalent: "")
    quit.target = target
    menu.addItem(quit)
    if state["rtl"] as? Bool == true {
      menu.userInterfaceLayoutDirection = .rightToLeft
    }
    return menu
  }

  /// A shield the size of the menu bar, filled while a tunnel is up and
  /// carries, drawn as an outline otherwise. A template, so macOS colours
  /// it for a light or a dark menu bar.
  static func shield(filled: Bool) -> NSImage {
    let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
      let w = rect.width
      let h = rect.height
      let path = NSBezierPath()
      path.move(to: NSPoint(x: w * 0.5, y: h * 0.94))
      path.line(to: NSPoint(x: w * 0.86, y: h * 0.80))
      path.line(to: NSPoint(x: w * 0.86, y: h * 0.50))
      path.curve(
        to: NSPoint(x: w * 0.5, y: h * 0.06),
        controlPoint1: NSPoint(x: w * 0.86, y: h * 0.26),
        controlPoint2: NSPoint(x: w * 0.68, y: h * 0.12))
      path.curve(
        to: NSPoint(x: w * 0.14, y: h * 0.50),
        controlPoint1: NSPoint(x: w * 0.32, y: h * 0.12),
        controlPoint2: NSPoint(x: w * 0.14, y: h * 0.26))
      path.line(to: NSPoint(x: w * 0.14, y: h * 0.80))
      path.close()
      NSColor.black.set()
      if filled {
        path.fill()
      } else {
        path.lineWidth = 1.5
        path.stroke()
      }
      return true
    }
    image.isTemplate = true
    return image
  }

  @objc func openFromMenu() {
    showFromTray()
  }

  @objc func stopFromMenu() {
    tell("trayStop")
  }

  @objc func quitFromMenu() {
    NSApp.terminate(nil)
  }

  /// Shows the window again: from the menu, the Dock icon, or a notice.
  func showFromTray() {
    NSApp.activate(ignoringOtherApps: true)
    makeKeyAndOrderFront(nil)
    if inTray {
      inTray = false
      tell("windowShown")
    }
  }

  // MARK: Quit

  /// What AppDelegate answers applicationShouldTerminate. With the menu
  /// bar item, the first Quit (the menu's, Cmd-Q or the Dock's) is turned
  /// down while the app takes its tunnel down and sends the session's end;
  /// then the app ends. A log out, a restart and a shut down end it at
  /// once, as before.
  func shouldTerminate() -> NSApplication.TerminateReply {
    if quitReady || poweringOff || statusItem == nil {
      return .terminateNow
    }
    askQuit()
    return .terminateCancel
  }

  private func askQuit() {
    if quitAsked { return }
    quitAsked = true
    quitTimer = Timer.scheduledTimer(withTimeInterval: Self.quitWait, repeats: false) {
      [weak self] _ in
      self?.endApp()
    }
    guard let channel = windowChannel else {
      endApp()
      return
    }
    // Any answer ends the app: done, an error, or nothing in Dart to ask.
    channel.invokeMethod("quitAsked", arguments: nil) { [weak self] _ in
      self?.endApp()
    }
  }

  private func endApp() {
    if quitReady { return }
    quitReady = true
    quitTimer?.invalidate()
    quitTimer = nil
    removeStatusItem()
    NSApp.terminate(nil)
  }

  // MARK: Notices

  private func notify(title: String, body: String, result: @escaping FlutterResult) {
    let center = UNUserNotificationCenter.current()
    // macOS asks the person once whether the app may post notifications.
    center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
      guard granted else {
        DispatchQueue.main.async { result(false) }
        return
      }
      let content = UNMutableNotificationContent()
      content.title = title
      content.body = body
      let request = UNNotificationRequest(identifier: Self.noticeId, content: content, trigger: nil)
      center.add(request) { error in
        DispatchQueue.main.async { result(error == nil) }
      }
    }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    // The app may still be the active one with its window closed.
    completionHandler([.banner, .list])
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    DispatchQueue.main.async {
      self.showFromTray()
      self.tell("noticeOpened")
      completionHandler()
    }
  }

  // MARK: The window

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if statusItem != nil {
      // The app runs on in the menu bar, with its tunnel.
      orderOut(nil)
      if !inTray {
        inTray = true
        tell("windowHidden")
      }
      return false
    }
    guard searching else { return true }
    orderOut(nil)
    hiddenWhileSearching = true
    return false
  }

  func windowDidBecomeKey(_ notification: Notification) {
    // Shown again: the end of the search no longer quits the app.
    hiddenWhileSearching = false
    if inTray {
      inTray = false
      tell("windowShown")
    }
  }
}

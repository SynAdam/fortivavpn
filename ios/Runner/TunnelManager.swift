// The app's side of the VPN configuration: it saves the connect payload,
// starts and stops the packet tunnel extension, and turns iOS's status
// changes into the lines of the status stream (design sections 2.7 and
// 2.8). Nothing here logs a link or an address.

import Flutter
import Foundation
import NetworkExtension

/// Turns NEVPNStatus changes into the lines the status stream carries
/// (`fortiva/tunnel/status`), in Android's words. Kept apart
/// from NetworkExtension so the tests can drive it.
struct StatusTracker {
    /// The person stopped the tunnel: the next "disconnected" has no reason.
    var userStop = false
    /// The app stops the tunnel to start it again for a new connect. That
    /// stop is not news.
    var restarting = false
    /// When the current start began (Unix ms), until it reaches connected.
    var startSince: Int64?
    /// The tunnel reached connected and has not gone down since.
    var connected = false
    /// The last line sent.
    private(set) var last: String?

    /// How much earlier than the app's own note of a start the extension's
    /// record of it may be dated. Both clocks are the phone's.
    static let recordSlackMs: Int64 = 10_000

    /// A start the app made, before iOS reports it.
    mutating func beginStart(now: Int64) {
        userStop = false
        connected = false
        startSince = now
    }

    /// The line for a new status, or nil when there is nothing to send.
    /// `record` is the extension's state.json, read when the tunnel went
    /// down.
    mutating func line(for status: NEVPNStatus, record: TunnelRecord?, now: Int64) -> String? {
        switch status {
        case .connecting:
            if startSince == nil { startSince = now }
            if connected { return nil }
            return emit("connecting")
        case .connected:
            connected = true
            startSince = nil
            userStop = false
            return emit("connected")
        case .reasserting:
            return nil
        case .disconnecting:
            if restarting { return nil }
            return emit("disconnecting")
        case .disconnected, .invalid:
            let wasUp = connected
            let since = startSince
            connected = false
            // The stop of a restart. The new start may already have begun,
            // so its time stays.
            if restarting {
                restarting = false
                return nil
            }
            startSince = nil
            if userStop {
                userStop = false
                return emit("disconnected")
            }
            if let since = since, !wasUp {
                return emit(Self.failedStart(record: record, since: since))
            }
            if wasUp {
                return emit(Self.drop(record: record))
            }
            return emit("disconnected")
        @unknown default:
            return nil
        }
    }

    /// The line when the app learns the status at launch, with the record of
    /// the last start. A record still "running" while iOS says the tunnel is
    /// down means iOS ended the extension without a stop, unless that record
    /// was already reported.
    mutating func initialLine(status: NEVPNStatus, record: TunnelRecord?, reportedStartId: Int64?) -> String {
        switch status {
        case .connected, .reasserting:
            connected = true
            return emit("connected") ?? "connected"
        case .connecting:
            startSince = record?.startId ?? 0
            return emit("connecting") ?? "connecting"
        case .disconnecting:
            return emit("disconnecting") ?? "disconnecting"
        default:
            if let record = record, record.state == TunnelRecord.State.running,
               record.startId != reportedStartId {
                return emit("disconnected:\(StopReason.killed)") ?? "disconnected"
            }
            return emit("disconnected") ?? "disconnected"
        }
    }

    /// The start id to keep as reported after the line at launch, or nil to
    /// keep none. Only a line sent while iOS says the tunnel is down reports
    /// how the record's tunnel ended. A tunnel that is up or on its way at
    /// launch has not ended yet: if iOS ends it later, for example while the
    /// app is closed, the next launch must still read disconnected:killed.
    static func reportedAtLaunch(status: NEVPNStatus, record: TunnelRecord?) -> Int64? {
        switch status {
        case .connected, .reasserting, .connecting, .disconnecting:
            return nil
        default:
            return record?.startId
        }
    }

    /// Why a start that never reached connected ended.
    static func failedStart(record: TunnelRecord?, since: Int64) -> String {
        guard let record = record, record.startId >= since - recordSlackMs else {
            return StartFailure.ended.line
        }
        switch record.state {
        case TunnelRecord.State.failed:
            if let step = record.step, let reason = record.reason {
                return StartFailure(step: step, reason: reason).line
            }
            return StartFailure.ended.line
        case TunnelRecord.State.stopped:
            return record.stopReason.map { "disconnected:\($0)" } ?? "disconnected"
        default:
            return StartFailure.ended.line
        }
    }

    /// Why a tunnel that was up went down.
    static func drop(record: TunnelRecord?) -> String {
        guard let record = record else { return "disconnected" }
        if record.state == TunnelRecord.State.stopped {
            return record.stopReason.map { "disconnected:\($0)" } ?? "disconnected"
        }
        // Up, then down with no stop written: iOS ended the extension, for
        // example for its memory.
        return "disconnected:\(StopReason.killed)"
    }

    /// The line, unless it repeats the last one. A failure always goes out.
    private mutating func emit(_ line: String) -> String? {
        if line == last && !line.hasPrefix("failed") { return nil }
        last = line
        return line
    }
}

/// The method channel's error codes for a failed connect (design section
/// 2.7). The message names the error's domain and code, never the link.
enum TunnelErrors {
    static let invalidArgument = "INVALID_ARGUMENT"
    static let importFailed = "IMPORT_FAILED"
    static let permissionDenied = "PERMISSION_DENIED"
    static let permissionBlocked = "PERMISSION_BLOCKED"
    static let exception = "EXCEPTION"

    /// The code for an error of NetworkExtension. Saving the configuration
    /// fails with configurationReadWriteFailed when the person refuses the
    /// Add VPN Configurations alert ("permission denied"); any other failure
    /// to write it means something on the phone forbids it, such as a
    /// profile. The device test records what each iOS version sends.
    static func code(for error: Error, saving: Bool) -> String {
        let ns = error as NSError
        if saving, ns.domain == NEVPNErrorDomain,
           ns.code == NEVPNError.Code.configurationReadWriteFailed.rawValue {
            return ns.localizedDescription.lowercased().contains("permission denied")
                ? permissionDenied : permissionBlocked
        }
        return exception
    }

    static func message(for error: Error) -> String {
        let ns = error as NSError
        return "[\(ns.domain)] code=\(ns.code)"
    }

    static func flutter(_ error: Error, saving: Bool) -> FlutterError {
        FlutterError(code: code(for: error, saving: saving), message: message(for: error), details: nil)
    }
}

/// What the channel asks of the VPN configuration. A protocol, so the tests
/// can stand in for NetworkExtension.
protocol TunnelControlling: AnyObject {
    /// Whether our tunnel is up or on its way.
    var isUp: Bool { get }
    func connect(_ payload: TunnelPayload, completion: @escaping (FlutterError?) -> Void)
    func disconnect(completion: @escaping () -> Void)
    func statusWord(completion: @escaping (String) -> Void)
    /// Whether the person has allowed this app's VPN: a configuration of
    /// ours that is saved and switched on, iOS's form of Android's consent.
    func vpnPermission(completion: @escaping (Bool) -> Void)
    func setBlockAdult(_ on: Bool, completion: @escaping () -> Void)
    /// After the account is deleted: stops our tunnel if it is up, then
    /// saves our configuration without the payload, so it no longer holds
    /// the link. Nil when that is done or there is no configuration of ours.
    func forgetPayload(completion: @escaping (FlutterError?) -> Void)
    /// One call to the extension's core, or nil when it is not running or
    /// did not answer in time.
    func send(_ method: String, _ params: [String: Any]?, timeout: TimeInterval, completion: @escaping (CoreAnswer?) -> Void)
}

/// The VPN configuration of this app (NETunnelProviderManager). Every
/// method is called on the main thread and calls back on it.
final class TunnelManager: TunnelControlling {
    static let shared = TunnelManager()

    /// Receives each line of the status stream, on the main thread.
    var onLine: ((String) -> Void)?
    /// The last line, for a listener that comes later.
    private(set) var lastLine: String?

    private var manager: NETunnelProviderManager?
    private var tracker = StatusTracker()
    private var status: NEVPNStatus = .invalid
    /// Moved on by every connect and disconnect, so a status read begun
    /// before one is not sent after it.
    private var generation = 0
    private var awaitingPermission = false
    private var started = false

    private static let reportedKey = "fortiva_reported_start_id"

    var isUp: Bool { [.connected, .connecting, .reasserting].contains(status) }

    /// Starts watching our configuration's status. Called once at launch.
    func start() {
        guard !started else { return }
        started = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(statusChanged(_:)), name: .NEVPNStatusDidChange, object: nil
        )
        let generation = self.generation
        loadOurs { [weak self] ours, _ in
            guard let self = self else { return }
            if self.manager == nil { self.manager = ours }
            let status = ours?.connection.status ?? .invalid
            self.status = status
            // A connect or disconnect since owns the status.
            guard generation == self.generation else { return }
            let record = TunnelRecordStore.read()
            let reported = UserDefaults.standard.object(forKey: Self.reportedKey) as? Int64
            let line = self.tracker.initialLine(status: status, record: record, reportedStartId: reported)
            if let startId = StatusTracker.reportedAtLaunch(status: status, record: record) {
                self.markReported(startId)
            }
            self.send(line)
        }
    }

    @objc private func statusChanged(_ note: Notification) {
        guard let connection = note.object as? NEVPNConnection, Self.isOurs(connection.manager) else { return }
        if Thread.isMainThread {
            apply(connection.status)
        } else {
            DispatchQueue.main.async { [weak self] in self?.apply(connection.status) }
        }
    }

    /// Sends the line for a new status of our configuration, if it has one.
    private func apply(_ status: NEVPNStatus) {
        self.status = status
        let down = status == .disconnected || status == .invalid
        let record = down ? TunnelRecordStore.read() : nil
        if let line = tracker.line(for: status, record: record, now: TunnelRecord.nowMs()) {
            if let record = record { markReported(record.startId) }
            send(line)
        }
    }

    // MARK: - connect and disconnect

    func connect(_ payload: TunnelPayload, completion: @escaping (FlutterError?) -> Void) {
        generation += 1
        loadOurs { [weak self] existing, error in
            guard let self = self else { return }
            if let error = error {
                return completion(TunnelErrors.flutter(error, saving: false))
            }
            self.waitForStop(existing) {
                // Another app's VPN was enabled since ours: a start nobody
                // tapped for does not take its place.
                if let ours = existing, !ours.isEnabled, !payload.takeSlot {
                    self.send("failed:slot_taken")
                    return completion(nil)
                }
                let ours = existing ?? NETunnelProviderManager()
                let first = existing == nil
                Self.configure(ours, payload)
                if first {
                    // Saving a configuration that does not exist yet shows
                    // the Add VPN Configurations alert.
                    self.awaitingPermission = true
                    self.send("awaiting_permission")
                }
                ours.saveToPreferences { error in
                    DispatchQueue.main.async {
                        self.awaitingPermission = false
                        if let error = error {
                            return completion(TunnelErrors.flutter(error, saving: true))
                        }
                        // A configuration saved for the first time must be
                        // loaded again before it starts.
                        ours.loadFromPreferences { error in
                            DispatchQueue.main.async {
                                if let error = error {
                                    return completion(TunnelErrors.flutter(error, saving: false))
                                }
                                self.manager = ours
                                self.tracker.beginStart(now: TunnelRecord.nowMs())
                                do {
                                    guard let session = ours.connection as? NETunnelProviderSession else {
                                        throw NEVPNError(.configurationInvalid)
                                    }
                                    try session.startTunnel(options: nil)
                                    completion(nil)
                                } catch {
                                    self.tracker.startSince = nil
                                    completion(TunnelErrors.flutter(error, saving: false))
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// Lets a stop in progress finish, and stops a tunnel that is up. The
    /// stop for a restart before a new start is not sent on the stream; any
    /// other stop goes out as the app's own, with no reason.
    private func waitForStop(_ ours: NETunnelProviderManager?, restart: Bool = true,
                             then next: @escaping () -> Void) {
        guard let connection = ours?.connection else { return next() }
        switch connection.status {
        case .connected, .connecting, .reasserting:
            if restart { tracker.restarting = true } else { tracker.userStop = true }
            connection.stopVPNTunnel()
        case .disconnecting:
            break
        default:
            return next()
        }
        let deadline = Date().addingTimeInterval(8)
        func check() {
            let status = connection.status
            if status == .disconnected || status == .invalid || Date() > deadline {
                self.status = status
                if restart {
                    // The tracker clears `restarting` when the stop's own
                    // status change arrives. Should none arrive, it is
                    // cleared here.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                        self?.tracker.restarting = false
                    }
                }
                return next()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: check)
        }
        check()
    }

    func disconnect(completion: @escaping () -> Void) {
        generation += 1
        tracker.userStop = true
        loadOurs { ours, _ in
            ours?.connection.stopVPNTunnel()
            completion()
        }
    }

    /// "connected" only while iOS says so; "awaiting_permission" while the
    /// alert is open; otherwise "disconnected". Read from iOS each time.
    func statusWord(completion: @escaping (String) -> Void) {
        loadOurs { [weak self] ours, _ in
            guard let self = self else { return }
            if ours?.connection.status == .connected { return completion("connected") }
            completion(self.awaitingPermission ? "awaiting_permission" : "disconnected")
        }
    }

    func vpnPermission(completion: @escaping (Bool) -> Void) {
        loadOurs { ours, _ in completion(ours?.isEnabled ?? false) }
    }

    /// Keeps the setting in the stored payload, so a start without the app
    /// uses it. A tunnel that is up keeps what it started with.
    func setBlockAdult(_ on: Bool, completion: @escaping () -> Void) {
        loadOurs { ours, _ in
            guard let ours = ours,
                  let config = ours.protocolConfiguration as? NETunnelProviderProtocol,
                  let payload = TunnelPayload(providerConfiguration: config.providerConfiguration) else {
                return completion()
            }
            config.providerConfiguration = payload.settingBlockAdult(on).providerConfiguration
            ours.protocolConfiguration = config
            ours.saveToPreferences { _ in DispatchQueue.main.async(execute: completion) }
        }
    }

    // MARK: - After the account is deleted

    /// The configuration stays, switched on or off as it was, so the next
    /// connect saves over it without the Add VPN Configurations alert. A
    /// start from Settings then finds no payload and fails (bad_profile).
    func forgetPayload(completion: @escaping (FlutterError?) -> Void) {
        generation += 1
        loadOurs { [weak self] ours, error in
            guard let self = self else { return completion(nil) }
            if let error = error {
                return completion(TunnelErrors.flutter(error, saving: false))
            }
            guard let ours = ours else { return completion(nil) }
            let wasUp = [.connected, .connecting, .reasserting, .disconnecting].contains(ours.connection.status)
            self.waitForStop(ours, restart: false) {
                // The stop's line goes out before the answer, so the app
                // hears that the tunnel is down while the deletion runs.
                if wasUp { self.apply(ours.connection.status) }
                self.manager = ours
                guard Self.removePayload(from: ours) else { return completion(nil) }
                ours.saveToPreferences { error in
                    DispatchQueue.main.async {
                        completion(error.map { TunnelErrors.flutter($0, saving: false) })
                    }
                }
            }
        }
    }

    /// Takes the payload out of a configuration of ours and keeps the rest:
    /// the extension it starts, the name Settings shows and whether it is
    /// switched on. Answers whether there was anything to take out.
    @discardableResult
    static func removePayload(from manager: NETunnelProviderManager) -> Bool {
        guard let config = manager.protocolConfiguration as? NETunnelProviderProtocol,
              let stored = config.providerConfiguration, !stored.isEmpty else {
            return false
        }
        config.providerConfiguration = nil
        manager.protocolConfiguration = config
        return true
    }

    // MARK: - Messages to the extension

    func send(_ method: String, _ params: [String: Any]?, timeout: TimeInterval, completion: @escaping (CoreAnswer?) -> Void) {
        let deliver: (NETunnelProviderManager?) -> Void = { ours in
            guard let session = ours?.connection as? NETunnelProviderSession,
                  [.connected, .connecting, .reasserting].contains(session.status) else {
                return completion(nil)
            }
            var request: [String: Any] = ["v": FortivaCoreBridge.protocolVersion, "method": method]
            if let params = params { request["params"] = params }
            guard let data = try? JSONSerialization.data(withJSONObject: request) else { return completion(nil) }
            let lock = NSLock()
            var answered = false
            let finish: (CoreAnswer?) -> Void = { answer in
                lock.lock()
                let first = !answered
                answered = true
                lock.unlock()
                if first { DispatchQueue.main.async { completion(answer) } }
            }
            do {
                try session.sendProviderMessage(data) { response in
                    finish(response.map { CoreAnswer(json: $0) })
                }
            } catch {
                return finish(nil)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { finish(nil) }
        }
        if let manager = manager { deliver(manager) } else { loadOurs { ours, _ in deliver(ours) } }
    }

    // MARK: - Helpers

    private func send(_ line: String) {
        lastLine = line
        onLine?(line)
    }

    private func markReported(_ startId: Int64) {
        UserDefaults.standard.set(startId, forKey: Self.reportedKey)
    }

    /// Our configuration, or nil when none is saved. Calls back on main.
    private func loadOurs(_ done: @escaping (NETunnelProviderManager?, Error?) -> Void) {
        NETunnelProviderManager.loadAllFromPreferences { managers, error in
            let ours = managers?.first { Self.isOurs($0) }
            DispatchQueue.main.async { done(ours, error) }
        }
    }

    private static func isOurs(_ manager: NEVPNManager?) -> Bool {
        (manager?.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier
            == TunnelIds.extensionBundleId
    }

    /// The configuration for a connect: our extension, the payload, and a
    /// name in Settings. The server address is a word, not the door's
    /// address, because Settings shows it.
    static func configure(_ manager: NETunnelProviderManager, _ payload: TunnelPayload) {
        let config = (manager.protocolConfiguration as? NETunnelProviderProtocol) ?? NETunnelProviderProtocol()
        config.providerBundleIdentifier = TunnelIds.extensionBundleId
        config.serverAddress = "Fortiva"
        config.providerConfiguration = payload.providerConfiguration
        config.disconnectOnSleep = false
        manager.protocolConfiguration = config
        manager.localizedDescription = "Fortiva VPN"
        manager.isEnabled = true
    }
}

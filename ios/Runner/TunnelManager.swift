// The app's side of the VPN configuration: it saves the connect payload,
// starts and stops the packet tunnel extension, and turns iOS's status
// changes into the lines of the status stream (design sections 2.7 and
// 2.8). Nothing here logs a link or an address.

import Flutter
import Foundation
import NetworkExtension
import os.log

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

    /// Whether `status` ends a tunnel that was up without the person or a
    /// restart stopping it: a drop. Asked before `line(for:)`, which moves
    /// the tracker on.
    func isDrop(_ status: NEVPNStatus) -> Bool {
        (status == .disconnected || status == .invalid) && connected && !userStop && !restarting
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
            if Self.endedUnreported(status: status, record: record, reportedStartId: reportedStartId) {
                return emit("disconnected:\(StopReason.killed)") ?? "disconnected"
            }
            return emit("disconnected") ?? "disconnected"
        }
    }

    /// Whether the launch finds a tunnel that ended with no stop and that
    /// no line reported yet: iOS says it is down while the extension's
    /// record still says running and holds no stop code. A tunnel the
    /// person stopped has a record with a stop code, so it never counts.
    static func endedUnreported(status: NEVPNStatus, record: TunnelRecord?, reportedStartId: Int64?) -> Bool {
        switch status {
        case .connected, .reasserting, .connecting, .disconnecting:
            return false
        default:
            guard let record = record else { return false }
            return record.state == TunnelRecord.State.running && record.stopCode == nil
                && record.startId != reportedStartId
        }
    }

    /// The start id to keep as reported after the line at launch, or nil to
    /// keep none. Only a line sent while iOS says the tunnel is down reports
    /// how the record's tunnel ended. A tunnel that is up or on its way at
    /// launch has not ended yet: if iOS ends it later, for example while the
    /// app is closed, the next launch must still read disconnected:killed.
    /// A tunnel that ended with no stop is kept as reported only once Dart
    /// has filed it as a drop (StatusFlow.filedAtLaunch), so a launch that
    /// ends before then leaves it for the next one.
    static func reportedAtLaunch(status: NEVPNStatus, record: TunnelRecord?, reportedStartId: Int64?) -> Int64? {
        if endedUnreported(status: status, record: record, reportedStartId: reportedStartId) { return nil }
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

    /// "disconnected:killed" at launch, before the line for a tunnel that is
    /// up or on its way, when an earlier tunnel ended with no stop and a
    /// start iOS made replaced it.
    mutating func endedBeforeLaunch() -> String? {
        emit("disconnected:\(StopReason.killed)")
    }

    /// The line for a tunnel this run saw up that ended with no stop while
    /// the app was not told, and that a new start replaced since
    /// (TunnelEndStore): "disconnected:killed", before the new start's own
    /// lines. Nil when the tracker did not have it up.
    mutating func endedMeanwhile(record: TunnelRecord) -> String? {
        guard connected else { return nil }
        connected = false
        startSince = nil
        return emit(Self.drop(record: record))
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

/// The ends of tunnels the app reports as drops, with what the extension's
/// record says about each (TunnelRecord.endFacts). Dart takes each once:
/// "tunnelEnd" for a drop it saw while it ran, "tunnelEndAtLaunch" for a
/// tunnel that ended with no stop while the app was closed or suspended.
/// Kept apart from NetworkExtension so the tests can drive it.
struct TunnelEnds {
    /// The record read when a tunnel that was up went down while the app
    /// ran, and when that was (Unix ms).
    private(set) var seen: (record: TunnelRecord, at: Int64)?
    /// A tunnel that the launch found ended with no stop and not reported,
    /// until Dart takes it.
    private(set) var atLaunch: TunnelRecord?
    /// The start id of that tunnel, from the launch until Dart says it
    /// filed the drop (filedAtLaunch), or until another start is kept as
    /// reported (`reported`).
    private(set) var pending: Int64?
    /// Ends of earlier tunnels that the launch found kept and unreported
    /// (TunnelEndStore), oldest first, until each is given to Dart. They
    /// come before `atLaunch`, which is of a later start.
    private(set) var kept: [TunnelRecord] = []
    /// The start id of the kept end given to Dart last, until Dart says it
    /// filed it.
    private(set) var keptGiven: Int64?

    /// A tunnel that was up went down (StatusTracker.isDrop).
    mutating func dropped(record: TunnelRecord?, at: Int64) {
        seen = record.map { ($0, at) }
    }

    /// A new start: an end seen before it is not this start's.
    mutating func startBegan() {
        seen = nil
    }

    /// What the launch found (StatusTracker.endedUnreported), and the kept
    /// ends of earlier tunnels not reported yet.
    mutating func launched(status: NEVPNStatus, record: TunnelRecord?, reportedStartId: Int64?,
                           kept: [TunnelRecord] = []) {
        let ended = StatusTracker.endedUnreported(status: status, record: record, reportedStartId: reportedStartId)
        atLaunch = ended ? record : nil
        pending = ended ? record?.startId : nil
        self.kept = kept.filter { $0.startId != record?.startId }.sorted { $0.startId < $1.startId }
        keptGiven = nil
    }

    /// The start id of the kept end Dart has filed, once, or nil when the
    /// end given last was not a kept one.
    mutating func filedKept() -> Int64? {
        defer { keptGiven = nil }
        return keptGiven
    }

    /// The facts of the drop seen last, once.
    mutating func takeSeen() -> [String: Any]? {
        guard let end = seen else { return nil }
        seen = nil
        return end.record.endFacts(now: end.at)
    }

    /// The facts of the tunnel the launch found ended, once, counted to
    /// `now`, with when it ended in Unix ms (`ended_ms`, the record's last
    /// sign of life). Dart files the drop at that time, so the same end
    /// given again after a launch that did not file it carries the same
    /// time, and the backend stores it once. A drop Dart files while it
    /// runs is the end of a tunnel that was up during this launch, so it
    /// is never this one.
    ///
    /// The kept ends of earlier tunnels come first, one at a time: the next
    /// is given only once Dart has filed the one before.
    mutating func takeAtLaunch(now: Int64) -> [String: Any]? {
        if keptGiven != nil { return nil }
        if !kept.isEmpty {
            let record = kept.removeFirst()
            keptGiven = record.startId
            return Self.foundFacts(record, now: now)
        }
        guard let record = atLaunch else { return nil }
        atLaunch = nil
        return Self.foundFacts(record, now: now)
    }

    private static func foundFacts(_ record: TunnelRecord, now: Int64) -> [String: Any] {
        var facts = record.endFacts(now: now)
        facts["ended_ms"] = record.lastAliveMs
        return facts
    }

    /// Dart has filed the drop that takeAtLaunch gave it: the start id to
    /// keep as reported, once, or nil.
    mutating func filedAtLaunch() -> Int64? {
        guard atLaunch == nil, let startId = pending else { return nil }
        pending = nil
        return startId
    }

    /// The start id now kept as reported. When it is another start's,
    /// state.json no longer holds the record the launch found, so that
    /// record's start id must not take its place later.
    mutating func reported(_ startId: Int64) {
        if startId != pending { pending = nil }
    }
}

/// Where the app keeps the start id of the last tunnel whose end it
/// reported, so that no later launch reports that end again.
protocol ReportedStartKeeping: AnyObject {
    var startId: Int64? { get set }
}

/// The start id in UserDefaults, which outlive a launch.
final class SavedReportedStart: ReportedStartKeeping {
    private static let key = "fortiva_reported_start_id"

    var startId: Int64? {
        get { UserDefaults.standard.object(forKey: Self.key) as? Int64 }
        set { UserDefaults.standard.set(newValue, forKey: Self.key) }
    }
}

/// The ends the extension kept when a new start replaced them in
/// state.json (TunnelEndStore). A protocol, so the tests keep them in
/// memory.
protocol TunnelEndKeeping: AnyObject {
    /// Every end kept, oldest start first.
    func all() -> [TunnelRecord]
    func remove(_ startId: Int64)
}

/// The ends kept in the app group's files.
final class KeptEndFiles: TunnelEndKeeping {
    func all() -> [TunnelRecord] { TunnelEndStore.all() }
    func remove(_ startId: Int64) { TunnelEndStore.remove(startId) }
}

/// No ends kept: for a flow that reads no files.
final class NoKeptEnds: TunnelEndKeeping {
    func all() -> [TunnelRecord] { [] }
    func remove(_ startId: Int64) {}
}

/// What TunnelManager does with the status of our configuration, kept
/// apart from NetworkExtension so the tests can drive it: the line for each
/// status, the ends of tunnels Dart files as drops (TunnelEnds), and the
/// start id kept as reported.
struct StatusFlow {
    var tracker = StatusTracker()
    private(set) var ends = TunnelEnds()
    let reported: ReportedStartKeeping
    let kept: TunnelEndKeeping
    /// The start id of the tunnel this run last saw up, from state.json,
    /// until it goes down. When iOS ends that tunnel and a start it makes on
    /// demand replaces it, its end is in `kept`.
    private(set) var upStartId: Int64?
    /// The start ids kept as reported in this run. A start can keep the end
    /// of one of them after its line went out, and that end is not
    /// reported again.
    private var reportedNow: Set<Int64> = []
    /// The launch found kept ends of earlier tunnels, which Dart may take
    /// before the launch's lines go out.
    private var launchFoundKept = false

    init(reported: ReportedStartKeeping, kept: TunnelEndKeeping = NoKeptEnds()) {
        self.reported = reported
        self.kept = kept
    }

    /// At launch, before a connect can start a new record: keeps a tunnel
    /// that ended with no stop while the app was away, and the kept ends of
    /// earlier tunnels, for "tunnelEndAtLaunch". `bootMs` is when the phone
    /// last started.
    mutating func noteLaunch(status: NEVPNStatus, record: TunnelRecord?, bootMs: Int64?) {
        let earlier = unreportedKept(bootMs: bootMs)
        ends.launched(status: status, record: record, reportedStartId: reportedId(record, bootMs: bootMs),
                      kept: earlier)
        launchFoundKept = !earlier.isEmpty
        if [.connected, .reasserting].contains(status) { upStartId = Self.startId(of: record) }
    }

    /// The lines at launch. When an earlier tunnel ended with no stop and a
    /// start iOS made since is up or on its way, "disconnected:killed" goes
    /// first, so that end is reported before the tunnel that replaced it.
    mutating func launchLines(status: NEVPNStatus, record: TunnelRecord?, bootMs: Int64?) -> [String] {
        var lines: [String] = []
        let up: [NEVPNStatus] = [.connected, .reasserting, .connecting]
        if launchFoundKept, up.contains(status), let line = tracker.endedBeforeLaunch() {
            lines.append(line)
        }
        lines.append(launchLine(status: status, record: record, bootMs: bootMs))
        return lines
    }

    /// The first line at launch, sent unless a connect or disconnect since
    /// owns the status. Keeps as reported the record whose end the line
    /// reports (StatusTracker.reportedAtLaunch).
    mutating func launchLine(status: NEVPNStatus, record: TunnelRecord?, bootMs: Int64?) -> String {
        let reportedId = reportedId(record, bootMs: bootMs)
        let line = tracker.initialLine(status: status, record: record, reportedStartId: reportedId)
        if let startId = StatusTracker.reportedAtLaunch(status: status, record: record, reportedStartId: reportedId) {
            keep(startId)
        }
        return line
    }

    /// The lines for a new status while the app runs, often none. A tunnel
    /// that was up and went down without a stop by the person or a restart
    /// is kept for "tunnelEnd". A record read when the tunnel went down is
    /// kept as reported once its line goes out, so the next launch does not
    /// file it again, except the one the launch found, which waits until
    /// Dart has filed it. `record` is state.json, read when the tunnel went
    /// down or came up.
    ///
    /// When the tunnel this run saw up ended with no stop and a new start
    /// took its place in state.json, its kept end is the record of the
    /// drop: with the status down, it is the record the line reads; with a
    /// start iOS made on demand on its way or up, "disconnected:killed"
    /// goes out before that start's own line.
    mutating func changed(to status: NEVPNStatus, record: TunnelRecord?, now: Int64) -> [String] {
        var lines: [String] = []
        let down = status == .disconnected || status == .invalid
        var record = record
        // Read on every change, so a kept end reported already is deleted
        // before a later start id is kept as reported in its place.
        let earlier = unreportedKept(bootMs: nil)
        if let up = upStartId, let end = earlier.first(where: { $0.startId == up }) {
            upStartId = nil
            if down {
                record = end
            } else if let line = tracker.endedMeanwhile(record: end) {
                ends.dropped(record: end, at: now)
                keep(end.startId)
                lines.append(line)
            }
        }
        if tracker.isDrop(status) { ends.dropped(record: record, at: now) }
        if let line = tracker.line(for: status, record: down ? record : nil, now: now) {
            if down, let record = record, record.startId != ends.pending { keep(record.startId) }
            lines.append(line)
        }
        if down {
            upStartId = nil
        } else if status == .connected, let startId = Self.startId(of: record) {
            upStartId = startId
        }
        return lines
    }

    /// Whether the tunnel this run saw up has a kept end: iOS ended it and
    /// started it again, and no status change has said so yet, as when the
    /// app was suspended meanwhile.
    func endedMeanwhile() -> Bool {
        guard let up = upStartId else { return false }
        return kept.all().contains { $0.startId == up } && up != reported.startId && !reportedNow.contains(up)
    }

    /// A start the app made.
    mutating func beginStart(now: Int64) {
        tracker.beginStart(now: now)
        ends.startBegan()
    }

    mutating func takeSeen() -> [String: Any]? {
        ends.takeSeen()
    }

    mutating func takeAtLaunch(now: Int64) -> [String: Any]? {
        ends.takeAtLaunch(now: now)
    }

    /// Dart has queued the drop that takeAtLaunch gave it, so its start is
    /// kept as reported and no later launch files it again. A launch that
    /// ends before this leaves it for the next one. A kept end is deleted
    /// instead.
    mutating func filedAtLaunch() {
        if let startId = ends.filedKept() {
            reportedNow.insert(startId)
            kept.remove(startId)
            return
        }
        if let startId = ends.filedAtLaunch() {
            reported.startId = startId
            reportedNow.insert(startId)
        }
    }

    private mutating func keep(_ startId: Int64) {
        reported.startId = startId
        reportedNow.insert(startId)
        ends.reported(startId)
        kept.remove(startId)
    }

    /// The kept ends not reported yet, oldest first. The others are
    /// deleted: those reported already, and with `bootMs` those last alive
    /// before the phone's current boot.
    private mutating func unreportedKept(bootMs: Int64?) -> [TunnelRecord] {
        var out: [TunnelRecord] = []
        for record in kept.all() {
            let beforeBoot = bootMs.map { record.lastAliveMs < $0 } ?? false
            if beforeBoot || record.startId == reported.startId || reportedNow.contains(record.startId) {
                kept.remove(record.startId)
            } else {
                out.append(record)
            }
        }
        return out
    }

    /// The start id of a record of a tunnel up or starting.
    private static func startId(of record: TunnelRecord?) -> Int64? {
        guard let record = record,
              record.state == TunnelRecord.State.running || record.state == TunnelRecord.State.starting else {
            return nil
        }
        return record.startId
    }

    /// The start id to take as reported: the one kept, or the record's own
    /// when its last sign of life came before the phone's current boot.
    /// Then the phone was switched off or restarted, or its battery ran
    /// out, with the tunnel up. iOS did not end that tunnel on its own, so
    /// it is not filed as a drop.
    func reportedId(_ record: TunnelRecord?, bootMs: Int64?) -> Int64? {
        if let record = record, let boot = bootMs, record.lastAliveMs < boot { return record.startId }
        return reported.startId
    }
}

/// Why the app stops our tunnel on purpose. Dart sends the word with
/// "disconnect" and "forgetLink" (TunnelStop in
/// lib/services/vpn_service.dart). Every one turns Connect On Demand off.
enum AppStop: String, CaseIterable {
    /// The person stopped it in the app.
    case user
    /// The daily allowance is spent.
    case allowance
    /// Disconnect on the required update's dialog.
    case update
    /// The account was deleted.
    case accountDeleted = "account_deleted"
    /// Another app's VPN holds the slot and nobody tapped to take it
    /// (failed:slot_taken).
    case slotTaken = "slot_taken"
    /// The tunnel carried nothing, and the app gave up on it.
    case stalled
    /// The app's connect gave up on this start: its traffic check failed or
    /// the start never answered.
    case failed
    /// The app stops it to start again, for a new connect.
    case restart
    /// Dart sent no word this build knows.
    case other

    init(word: Any?) {
        self = (word as? String).flatMap(AppStop.init(rawValue:)) ?? .other
    }

    /// Its number in the unified log, which carries no word in public.
    var number: Int {
        switch self {
        case .user: return 1
        case .allowance: return 2
        case .update: return 3
        case .accountDeleted: return 4
        case .slotTaken: return 5
        case .stalled: return 6
        case .failed: return 7
        case .restart: return 8
        case .other: return 9
        }
    }
}

/// iOS's Connect On Demand for our configuration, the way a tunnel iOS
/// ended comes back as Android restarts a killed one: one
/// NEOnDemandRuleConnect, on while the person wants Fortiva on. Kept apart
/// from NetworkExtension's managers so the tests can drive it.
enum OnDemand {
    enum Event: Equatable {
        /// A start the app made reached connected.
        case appStartConnected
        /// The app stops the tunnel.
        case appStop(AppStop)
        /// Our tunnel went down with a stop the app did not make, with iOS's
        /// number for it (NEProviderStopReason).
        case stoppedOutsideApp(code: Int)
        /// Our tunnel was up and went down with no stop: iOS ended the
        /// extension, for example for its memory, or it crashed.
        case endedWithoutStop
        /// A start the app did not make, on demand or from Settings, failed.
        case outsideStartFailed
        /// Our configuration is switched off: another app's VPN was chosen.
        case configurationOff

        /// Its number in the unified log.
        var number: Int {
            switch self {
            case .appStartConnected: return 1
            case .appStop(let stop): return 100 + stop.number
            case .stoppedOutsideApp(let code): return 200 + code
            case .endedWithoutStop: return 2
            case .outsideStartFailed: return 3
            case .configurationOff: return 4
            }
        }
    }

    /// Whether Connect On Demand is to be on after `event`, or nil to leave
    /// it as it is.
    ///
    /// Only a start the app made turns it on, so it never starts a tunnel
    /// the person did not start. Every stop the app makes turns it off
    /// before the stop, or iOS would start the tunnel again. A stop from
    /// outside the app turns it off when the person made it (the switch in
    /// Settings, iOS's userInitiated) or another configuration took the
    /// slot (revoked, replaced); a lost network leaves it on, so the tunnel
    /// comes back with the network. An end with no stop leaves it on: that
    /// is the tunnel it brings back. A start iOS made that failed turns it
    /// off, so iOS does not try the same start over and over.
    static func wanted(after event: Event) -> Bool? {
        switch event {
        case .appStartConnected:
            return true
        case .appStop:
            return false
        case .stoppedOutsideApp(let code):
            switch StopReason.word(rawValue: code) {
            case nil, StopReason.revoked, StopReason.replaced:
                return false
            default:
                return nil
            }
        case .endedWithoutStop:
            return nil
        case .outsideStartFailed, .configurationOff:
            return false
        }
    }

    /// The event of a new status while the app runs, or nil. `record` is
    /// state.json when the tunnel went down; `appStart` says a start the app
    /// made waits to connect; `appStopping` that the app is stopping the
    /// tunnel itself; `wasUp` that the tunnel was up.
    static func event(for status: NEVPNStatus, record: TunnelRecord?, appStart: Bool, appStopping: Bool,
                      wasUp: Bool) -> Event? {
        switch status {
        case .connected:
            return appStart ? .appStartConnected : nil
        case .disconnected, .invalid:
            if appStopping { return nil }
            if let record = record, record.state == TunnelRecord.State.stopped, let code = record.stopCode {
                return .stoppedOutsideApp(code: code)
            }
            if !wasUp { return appStart ? nil : .outsideStartFailed }
            return .endedWithoutStop
        default:
            return nil
        }
    }

    /// Whether a start the app made still waits to connect after `status`.
    /// Connected ends the wait, and so does the tunnel going down, unless
    /// that is the stop of the tunnel a restart replaces (`restarting`),
    /// whose status change can come after the new start began.
    static func startStillWaits(_ waits: Bool, after status: NEVPNStatus, restarting: Bool) -> Bool {
        switch status {
        case .connected:
            return false
        case .disconnected, .invalid:
            return waits && restarting
        default:
            return waits
        }
    }

    /// The event the launch finds, or nil: what happened while the app was
    /// away. The app turns Connect On Demand off before each of its own
    /// stops, so a stop recorded with it still on was not the app's.
    static func launchEvent(status: NEVPNStatus, record: TunnelRecord?, enabled: Bool) -> Event? {
        if !enabled { return .configurationOff }
        switch status {
        case .connected, .reasserting, .connecting, .disconnecting:
            return nil
        default:
            guard let record = record else { return nil }
            if record.state == TunnelRecord.State.stopped, let code = record.stopCode {
                return .stoppedOutsideApp(code: code)
            }
            return record.state == TunnelRecord.State.failed ? .outsideStartFailed : nil
        }
    }

    /// Whether the configuration differs from `on`: the switch, and with it
    /// on, the one rule.
    static func differs(_ manager: NEVPNManager, from on: Bool) -> Bool {
        if manager.isOnDemandEnabled != on { return true }
        guard on else { return false }
        let rules = manager.onDemandRules ?? []
        return rules.count != 1 || !(rules[0] is NEOnDemandRuleConnect) || rules[0].interfaceTypeMatch != .any
    }

    /// Sets the switch, and the one rule: connect on any network.
    static func set(_ manager: NEVPNManager, on: Bool) {
        let rule = NEOnDemandRuleConnect()
        rule.interfaceTypeMatch = .any
        manager.onDemandRules = [rule]
        manager.isOnDemandEnabled = on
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
        let word = Self.code(for: error, saving: saving)
        write(error, code: word, saving: saving)
        return FlutterError(code: word, message: message(for: error), details: nil)
    }

    private static let log = OSLog(subsystem: "com.example.fortivavpn", category: "tunnel")

    /// One line in the unified log for each error the channel sends, in
    /// fixed words and the error's number, so a test on a phone can record
    /// what each iOS version sends. The error's description, which may be
    /// in the phone's language, is not logged.
    static func write(_ error: Error, code: String, saving: Bool) {
        let ns = error as NSError
        let number = ns.code
        if ns.domain != NEVPNErrorDomain {
            if saving {
                os_log("channel error EXCEPTION while saving: another domain, code %{public}ld",
                       log: log, type: .default, number)
            } else {
                os_log("channel error EXCEPTION: another domain, code %{public}ld", log: log, type: .default, number)
            }
        } else if code == permissionDenied {
            os_log("channel error PERMISSION_DENIED: NEVPNErrorDomain code=%{public}ld", log: log, type: .default, number)
        } else if code == permissionBlocked {
            os_log("channel error PERMISSION_BLOCKED: NEVPNErrorDomain code=%{public}ld", log: log, type: .default, number)
        } else if saving {
            os_log("channel error EXCEPTION while saving: NEVPNErrorDomain code=%{public}ld",
                   log: log, type: .default, number)
        } else {
            os_log("channel error EXCEPTION: NEVPNErrorDomain code=%{public}ld", log: log, type: .default, number)
        }
    }
}

/// What the channel asks of the VPN configuration. A protocol, so the tests
/// can stand in for NetworkExtension.
protocol TunnelControlling: AnyObject {
    /// Whether our tunnel is up or on its way.
    var isUp: Bool { get }
    func connect(_ payload: TunnelPayload, completion: @escaping (FlutterError?) -> Void)
    /// Stops our tunnel on purpose, for `reason`: Connect On Demand goes
    /// off first.
    func disconnect(reason: AppStop, completion: @escaping () -> Void)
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
    /// What the record says about the tunnel whose drop the status stream
    /// sent last, once, or nil (TunnelEnds.takeSeen).
    func takeEnd(completion: @escaping ([String: Any]?) -> Void)
    /// What the record says about a tunnel that ended with no stop while
    /// the app was away, once per launch, or nil (TunnelEnds.takeAtLaunch).
    func takeEndAtLaunch(completion: @escaping ([String: Any]?) -> Void)
    /// Dart has queued the drop takeEndAtLaunch gave it, so no later
    /// launch gives it again (StatusFlow.filedAtLaunch).
    func endAtLaunchFiled()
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
    private var flow = StatusFlow(reported: SavedReportedStart(), kept: KeptEndFiles())
    private var status: NEVPNStatus = .invalid
    /// Moved on by every connect and disconnect, so a status read begun
    /// before one is not sent after it.
    private var generation = 0
    private var awaitingPermission = false
    private var started = false
    /// Whether start() has read the status and the record at launch, and
    /// the calls waiting for that.
    private var launchRead = false
    private var afterLaunchRead: [() -> Void] = []
    /// Whether Connect On Demand is to be on, as the app last decided
    /// (OnDemand.wanted). The configuration's own switch follows it.
    private var onDemandWanted = false
    /// A start the app made waits to reach connected: then Connect On
    /// Demand goes on.
    private var appStartWaits = false
    /// Writes of our configuration that must not overlap, run one at a
    /// time in order. Each loads the configuration afresh, so none saves
    /// over another's change with what it loaded before.
    private var writes: [(@escaping () -> Void) -> Void] = []
    private var writing = false
    private let log = OSLog(subsystem: "com.example.fortivavpn", category: "tunnel")

    var isUp: Bool { [.connected, .connecting, .reasserting].contains(status) }

    /// Starts watching our configuration's status. Called once at launch.
    func start() {
        guard !started else { return }
        started = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(statusChanged(_:)), name: .NEVPNStatusDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(becameActive(_:)), name: UIApplication.didBecomeActiveNotification, object: nil
        )
        let generation = self.generation
        loadOurs { [weak self] ours, _ in
            guard let self = self else { return }
            if self.manager == nil { self.manager = ours }
            let status = ours?.connection.status ?? .invalid
            self.status = status
            let record = TunnelRecordStore.read()
            let boot = BootTime.ms()
            // Read before a connect can start a new record.
            self.flow.noteLaunch(status: status, record: record, bootMs: boot)
            self.launchRead = true
            let waiting = self.afterLaunchRead
            self.afterLaunchRead = []
            waiting.forEach { $0() }
            // A connect or disconnect since owns the status and Connect On
            // Demand.
            guard generation == self.generation else { return }
            if let ours = ours {
                self.onDemandWanted = ours.isOnDemandEnabled
                if let event = OnDemand.launchEvent(status: status, record: record, enabled: ours.isEnabled) {
                    self.decideOnDemand(event)
                }
            }
            self.flow.launchLines(status: status, record: record, bootMs: boot).forEach { self.send($0) }
        }
    }

    /// The app is in front again. While it was suspended, iOS may have
    /// ended the tunnel and started it again on demand, with no status
    /// change left to tell: the tunnel is up now as it was before. Then the
    /// end is reported as a status change would report it.
    @objc private func becameActive(_ note: Notification) {
        guard launchRead, let connection = manager?.connection, connection.status == .connected,
              flow.endedMeanwhile() else { return }
        apply(connection.status)
    }

    @objc private func statusChanged(_ note: Notification) {
        guard let connection = note.object as? NEVPNConnection, Self.isOurs(connection.manager) else { return }
        if Thread.isMainThread {
            apply(connection.status)
        } else {
            DispatchQueue.main.async { [weak self] in self?.apply(connection.status) }
        }
    }

    /// Sends the lines for a new status of our configuration, if it has
    /// any, and turns Connect On Demand on or off when the change calls for
    /// it (OnDemand.event).
    private func apply(_ status: NEVPNStatus) {
        self.status = status
        let down = status == .disconnected || status == .invalid
        let record = down || status == .connected ? TunnelRecordStore.read() : nil
        let event = OnDemand.event(
            for: status, record: down ? record : nil, appStart: appStartWaits,
            appStopping: flow.tracker.userStop || flow.tracker.restarting, wasUp: flow.tracker.connected
        )
        appStartWaits = OnDemand.startStillWaits(appStartWaits, after: status, restarting: flow.tracker.restarting)
        if let event = event { decideOnDemand(event) }
        for line in flow.changed(to: status, record: record, now: TunnelRecord.nowMs()) {
            send(line)
        }
    }

    // MARK: - connect and disconnect

    func connect(_ payload: TunnelPayload, completion: @escaping (FlutterError?) -> Void) {
        generation += 1
        appStartWaits = false
        // Off before a tunnel that is up stops for this start, or iOS would
        // start it again on demand. On again once this start is connected.
        decideOnDemand(.appStop(.restart)) { [weak self] in
            self?.connectAfterOnDemandOff(payload, completion: completion)
        }
    }

    private func connectAfterOnDemandOff(_ payload: TunnelPayload, completion: @escaping (FlutterError?) -> Void) {
        loadOurs { [weak self] existing, error in
            guard let self = self else { return }
            if let error = error {
                return completion(TunnelErrors.flutter(error, saving: false))
            }
            self.waitForStop(existing) {
                // Another app's VPN was enabled since ours: a start nobody
                // tapped for does not take its place.
                if let ours = existing, !ours.isEnabled, !payload.takeSlot {
                    self.decideOnDemand(.appStop(.slotTaken))
                    self.send("failed:slot_taken")
                    return completion(nil)
                }
                let ours = existing ?? NETunnelProviderManager()
                let first = existing == nil
                Self.configure(ours, payload)
                OnDemand.set(ours, on: false)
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
                                self.flow.beginStart(now: TunnelRecord.nowMs())
                                self.appStartWaits = true
                                do {
                                    guard let session = ours.connection as? NETunnelProviderSession else {
                                        throw NEVPNError(.configurationInvalid)
                                    }
                                    try session.startTunnel(options: nil)
                                    completion(nil)
                                } catch {
                                    self.flow.tracker.startSince = nil
                                    self.appStartWaits = false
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
            if restart { flow.tracker.restarting = true } else { flow.tracker.userStop = true }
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
                        self?.flow.tracker.restarting = false
                    }
                }
                return next()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: check)
        }
        check()
    }

    func disconnect(reason: AppStop, completion: @escaping () -> Void) {
        generation += 1
        flow.tracker.userStop = true
        appStartWaits = false
        // Off before the stop, or iOS would start the tunnel again on demand.
        decideOnDemand(.appStop(reason)) { [weak self] in
            self?.loadOurs { ours, _ in
                ours?.connection.stopVPNTunnel()
                completion()
            }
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
        write { [weak self] done in
            let finish = {
                done()
                completion()
            }
            guard let self = self else { return finish() }
            self.loadOurs { ours, _ in
                guard let ours = ours,
                      let config = ours.protocolConfiguration as? NETunnelProviderProtocol,
                      let payload = TunnelPayload(providerConfiguration: config.providerConfiguration) else {
                    return finish()
                }
                config.providerConfiguration = payload.settingBlockAdult(on).providerConfiguration
                ours.protocolConfiguration = config
                ours.saveToPreferences { _ in DispatchQueue.main.async(execute: finish) }
            }
        }
    }

    // MARK: - After the account is deleted

    /// The configuration stays, switched on or off as it was, so the next
    /// connect saves over it without the Add VPN Configurations alert. A
    /// start from Settings then finds no payload and fails (bad_profile).
    func forgetPayload(completion: @escaping (FlutterError?) -> Void) {
        generation += 1
        appStartWaits = false
        // Off before the stop, so iOS does not start the tunnel again.
        decideOnDemand(.appStop(.accountDeleted)) { [weak self] in
            self?.forgetPayloadAfterOnDemandOff(completion: completion)
        }
    }

    private func forgetPayloadAfterOnDemandOff(completion: @escaping (FlutterError?) -> Void) {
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

    // MARK: - Ends of tunnels

    func takeEnd(completion: @escaping ([String: Any]?) -> Void) {
        guard let facts = flow.takeSeen() else { return completion(nil) }
        withDisconnectCode(facts, completion)
    }

    func takeEndAtLaunch(completion: @escaping ([String: Any]?) -> Void) {
        let take = { [weak self] in
            guard let self = self, let facts = self.flow.takeAtLaunch(now: TunnelRecord.nowMs()) else {
                return completion(nil)
            }
            self.withDisconnectCode(facts, completion)
        }
        if launchRead { take() } else { afterLaunchRead.append(take) }
    }

    func endAtLaunchFiled() {
        flow.filedAtLaunch()
    }

    /// The facts with iOS's own code for the last disconnect of our
    /// configuration (NEVPNConnectionError), 0 when iOS has none. Only the
    /// number, never the error's text.
    private func withDisconnectCode(_ facts: [String: Any], _ completion: @escaping ([String: Any]?) -> Void) {
        guard let connection = manager?.connection else { return completion(facts) }
        let lock = NSLock()
        var answered = false
        let finish: (Int?) -> Void = { code in
            lock.lock()
            let first = !answered
            answered = true
            lock.unlock()
            guard first else { return }
            var out = facts
            if let code = code { out["ne_error_code"] = code }
            DispatchQueue.main.async { completion(out) }
        }
        connection.fetchLastDisconnectError { error in
            guard let error = error else { return finish(0) }
            let ns = error as NSError
            finish(ns.domain == NEVPNConnectionErrorDomain ? ns.code : nil)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { finish(nil) }
    }

    // MARK: - Connect On Demand

    /// Takes the decision for `event` (OnDemand.wanted) and makes the
    /// configuration follow it, then runs `next`. An event that leaves it
    /// as it is runs `next` at once.
    private func decideOnDemand(_ event: OnDemand.Event, then next: (() -> Void)? = nil) {
        guard let want = OnDemand.wanted(after: event) else {
            next?()
            return
        }
        onDemandWanted = want
        os_log("on demand %{public}ld after event %{public}ld", log: log, type: .default, want ? 1 : 0, event.number)
        syncOnDemand(then: next)
    }

    /// Saves Connect On Demand as `onDemandWanted` says, when the
    /// configuration says otherwise, then runs `next`. It reads the wish
    /// when its turn comes, so the last of several syncs saves the last
    /// decision. With no configuration of ours there is nothing to save.
    private func syncOnDemand(then next: (() -> Void)? = nil) {
        write { [weak self] done in
            let finish = {
                done()
                next?()
            }
            guard let self = self else { return finish() }
            let want = self.onDemandWanted
            self.loadOurs { ours, _ in
                guard let ours = ours, OnDemand.differs(ours, from: want) else { return finish() }
                OnDemand.set(ours, on: want)
                ours.saveToPreferences { error in
                    DispatchQueue.main.async {
                        if let error = error {
                            os_log("on demand save failed, code %{public}ld", log: self.log, type: .error,
                                   (error as NSError).code)
                            return finish()
                        }
                        // Loaded again after the save, so the instance the
                        // app keeps holds what iOS saved.
                        ours.loadFromPreferences { _ in
                            DispatchQueue.main.async {
                                self.manager = ours
                                finish()
                            }
                        }
                    }
                }
            }
        }
    }

    /// Runs `step` once the writes before it are done. `step` calls its
    /// argument when it is done, on the main thread.
    private func write(_ step: @escaping (@escaping () -> Void) -> Void) {
        writes.append(step)
        nextWrite()
    }

    private func nextWrite() {
        guard !writing, !writes.isEmpty else { return }
        writing = true
        let step = writes.removeFirst()
        step { [weak self] in
            self?.writing = false
            self?.nextWrite()
        }
    }

    // MARK: - Helpers

    private func send(_ line: String) {
        lastLine = line
        onLine?(line)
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
    /// name in Settings. The server address is a word, not a real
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

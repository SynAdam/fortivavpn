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

    /// For a down that is no drop (isDrop), why the app keeps no record
    /// of it for Dart (NoRecord): a stop by the person or a restart was
    /// under way, or the tracker did not have the tunnel up. Nil for any
    /// other status and for a drop. Asked before `line(for:)`, as isDrop.
    func noRecordWord(_ status: NEVPNStatus) -> String? {
        guard status == .disconnected || status == .invalid, !isDrop(status) else { return nil }
        if userStop || restarting { return NoRecord.stopping }
        return NoRecord.notUp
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
            // Connected after down ends a stop the app made before. A
            // repeat of connected while up does not: a manager object the
            // app's own stop loads can post it, and the stop still waits
            // for its down. A new start of the app clears it in beginStart.
            if !connected { userStop = false }
            connected = true
            startSince = nil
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
    /// was already reported. So does a record of a tunnel iOS stopped for an
    /// internal error after it was up (endedUnreported).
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

    /// Whether the launch finds a tunnel that ended and that no line
    /// reported yet, while iOS says it is down: the extension's record still
    /// says running and holds no stop code, or says iOS stopped the tunnel
    /// for an internal error after it was up
    /// (TunnelRecord.internalStopWhileUp). Both are drops no status change
    /// told while the app was away. A tunnel the person stopped has a record
    /// with another stop code, so it never counts.
    static func endedUnreported(status: NEVPNStatus, record: TunnelRecord?, reportedStartId: Int64?) -> Bool {
        switch status {
        case .connected, .reasserting, .connecting, .disconnecting:
            return false
        default:
            guard let record = record, record.startId != reportedStartId else { return false }
            return record.endedWithoutStop || record.internalStopWhileUp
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

/// A start the app made, from the start until it connects or ends: the
/// manager it was made on, and whether a status of it was seen. Kept apart
/// from NetworkExtension so the tests can drive it.
///
/// iOS posts each status change on the connection of every manager object
/// the app loaded, and a connection the start was not made on can post a
/// status that is not this start's. On 2026-12-04 build 83 filed its first
/// start as ended 63 ms after it made it, and that start's tunnel came up.
/// The "disconnected" was most likely such a status. It may instead have
/// been a start iOS ended before its own connection posted anything, as
/// TunnelManagerRestartTests reads 00:31:30. Both are handled: while the
/// start waits, only the connection of its own manager counts, and a
/// "disconnected" from another connection, or from its own before any
/// other status of the start, makes the app read the start's own
/// connection a moment later (TunnelManager.checkStart). The app also
/// reads it a few seconds after every start, and again while the start is
/// on its way, so a start whose own connection posts nothing is still
/// seen to connect or end.
struct StartWatch {
    enum Verdict: Equatable {
        /// The status counts.
        case take
        /// Posted by the connection of another manager object.
        case otherConnection
        /// Down before any status of the start was seen.
        case downBeforeStart
    }

    /// The manager the start was made on, while the start waits.
    private(set) var source: ObjectIdentifier?
    /// A status of the start other than down was seen.
    private(set) var seen = false
    /// Counts the starts, so a check made for one start does nothing for a
    /// later one.
    private(set) var serial = 0

    var waiting: Bool { source != nil }

    mutating func began(on source: ObjectIdentifier) {
        self.source = source
        seen = false
        serial += 1
    }

    mutating func end() {
        source = nil
        seen = false
    }

    /// What to do with `status`, posted by the connection of the manager
    /// `from`, or read by the app itself when `from` is nil.
    func verdict(_ status: NEVPNStatus, from: ObjectIdentifier?) -> Verdict {
        guard let source = source else { return .take }
        if let from = from, from != source { return .otherConnection }
        if (status == .disconnected || status == .invalid) && !seen { return .downBeforeStart }
        return .take
    }

    /// A status of the start was taken. Connected or down ends the wait.
    mutating func took(_ status: NEVPNStatus) {
        guard waiting else { return }
        switch status {
        case .connected, .disconnected, .invalid:
            end()
        case .connecting, .reasserting, .disconnecting:
            seen = true
        @unknown default:
            break
        }
    }

    /// The facts of a failed start for its report: `start_record` 1 when
    /// state.json holds a record the extension wrote for this start (its
    /// start id at or after `since`, when the app made the start), with that
    /// record's state word, else 0. Numbers and words only.
    static func failureFacts(record: TunnelRecord?, since: Int64) -> [String: Any] {
        guard let record = record, record.startId >= since else { return ["start_record": 0] }
        return ["start_record": 1, "record_state": record.state]
    }
}

/// Why "tunnelEnd" has no record of the extension to give for a drop Dart
/// files, as one fixed word under `no_record` (TunnelEnds.takeSeen). Dart
/// files a drop when its own status went from up to down without the
/// person's stop (reportDrop in lib/services/vpn_service.dart), and the app
/// keeps a record only for a down StatusTracker counts as a drop, with
/// state.json read. When the two disagree, the word says which part was
/// missing (issue #524). Words only, as `record_state`.
enum NoRecord {
    /// The key of the word in what "tunnelEnd" answers.
    static let key = "no_record"
    /// The tracker did not have the tunnel up when it went down.
    static let notUp = "not_up"
    /// A stop by the person or a restart by the app was under way.
    static let stopping = "stopping"
    /// The tunnel was up and went down with no stop, and state.json could
    /// not be read.
    static let unreadable = "unreadable"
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

    /// Why the first down since the tunnel last came up kept no record,
    /// as a NoRecord word, until Dart takes it, a start begins or the
    /// tunnel comes up again.
    private(set) var missing: String?

    /// A tunnel that was up went down (StatusTracker.isDrop). With no
    /// record, state.json could not be read.
    mutating func dropped(record: TunnelRecord?, at: Int64) {
        seen = record.map { ($0, at) }
        missing = record == nil ? NoRecord.unreadable : nil
    }

    /// A down that is no drop, and why (StatusTracker.noRecordWord). An
    /// earlier down since the tunnel came up keeps what it said: iOS can
    /// tell a down again, and the first one is the end.
    mutating func downWithoutDrop(_ why: String) {
        if seen == nil && missing == nil { missing = why }
    }

    /// The tunnel came up: a word about an earlier down is not this
    /// tunnel's. A record seen stays until Dart takes it.
    mutating func cameUp() {
        missing = nil
    }

    /// A new start: an end seen before it is not this start's.
    mutating func startBegan() {
        seen = nil
        missing = nil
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

    /// The facts of the drop seen last, once. An end whose start id is in
    /// `restarted` says so (`restarted` 1). With no record kept, why, once:
    /// `no_record` and its NoRecord word. Nil when no down came since the
    /// last take, start or connect.
    mutating func takeSeen(restarted: Set<Int64> = []) -> [String: Any]? {
        defer { missing = nil }
        guard let end = seen else { return missing.map { [NoRecord.key: $0] } }
        seen = nil
        return Self.marked(end.record.endFacts(now: end.at), end.record, restarted)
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
    mutating func takeAtLaunch(now: Int64, restarted: Set<Int64> = []) -> [String: Any]? {
        if keptGiven != nil { return nil }
        if !kept.isEmpty {
            let record = kept.removeFirst()
            keptGiven = record.startId
            return Self.foundFacts(record, now: now, restarted)
        }
        guard let record = atLaunch else { return nil }
        atLaunch = nil
        return Self.foundFacts(record, now: now, restarted)
    }

    private static func foundFacts(_ record: TunnelRecord, now: Int64, _ restarted: Set<Int64>) -> [String: Any] {
        var facts = record.endFacts(now: now)
        facts["ended_ms"] = record.lastAliveMs
        return marked(facts, record, restarted)
    }

    private static func marked(_ facts: [String: Any], _ record: TunnelRecord,
                               _ restarted: Set<Int64>) -> [String: Any] {
        guard restarted.contains(record.startId) else { return facts }
        var out = facts
        out["restarted"] = 1
        return out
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
    /// The start ids of tunnels iOS stopped for an internal error that the
    /// app decided to start again (OnDemand.restartAfterInternalStop). The
    /// facts of their ends say so.
    private(set) var restarted: Set<Int64> = []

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
        if tracker.isDrop(status) {
            ends.dropped(record: record, at: now)
        } else if let why = tracker.noRecordWord(status) {
            ends.downWithoutDrop(why)
        } else if status == .connected {
            ends.cameUp()
        }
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
        ends.takeSeen(restarted: restarted)
    }

    mutating func takeAtLaunch(now: Int64) -> [String: Any]? {
        ends.takeAtLaunch(now: now, restarted: restarted)
    }

    /// The app decided to start the tunnel of `startId` again.
    mutating func noteRestarted(_ startId: Int64) {
        restarted.insert(startId)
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
        /// The app starts our tunnel again after iOS stopped it for an
        /// internal error (restartAfterInternalStop).
        case internalStopRestart

        /// Its number in the unified log.
        var number: Int {
            switch self {
            case .appStartConnected: return 1
            case .appStop(let stop): return 100 + stop.number
            case .stoppedOutsideApp(let code): return 200 + code
            case .endedWithoutStop: return 2
            case .outsideStartFailed: return 3
            case .configurationOff: return 4
            case .internalStopRestart: return 5
            }
        }
    }

    /// Whether Connect On Demand is to be on after `event`, or nil to leave
    /// it as it is.
    ///
    /// The app turns it on only after a start it made, and the extension
    /// after any other start (OnDemandSwitch), so it brings back only a
    /// tunnel someone started. The app's restart after a stop for an
    /// internal error is such a start, of a tunnel the person still wants. Every stop the app makes turns it off
    /// before the stop, or iOS would start the tunnel again. A stop from
    /// outside the app turns it off when the person made it (the switch in
    /// Settings, iOS's userInitiated) or another configuration took the
    /// slot (revoked, replaced); a lost network leaves it on, so the tunnel
    /// comes back with the network. An end with no stop leaves it on: that
    /// is the tunnel it brings back. A start iOS made that failed turns it
    /// off, so iOS does not try the same start over and over.
    static func wanted(after event: Event) -> Bool? {
        switch event {
        case .appStartConnected, .internalStopRestart:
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
    /// tunnel itself; `wasUp` that the tunnel was up; `newStart` the start
    /// the down can end, nil when this run saw none (newStart(startSince:)).
    static func event(for status: NEVPNStatus, record: TunnelRecord?, appStart: Bool, appStopping: Bool,
                      wasUp: Bool, newStart: NewStart?) -> Event? {
        switch status {
        case .connected:
            return appStart ? .appStartConnected : nil
        case .disconnected, .invalid:
            if appStopping { return nil }
            if let record = record, record.state == TunnelRecord.State.stopped, let code = record.stopCode {
                return .stoppedOutsideApp(code: code)
            }
            if wasUp { return .endedWithoutStop }
            if appStart { return nil }
            switch newStart {
            case nil:
                // A down with no start since repeats a down the app knows,
                // so it is no failed start.
                return nil
            case .endedWithoutStop?:
                // That start connected while the app did not see it, so it
                // is the tunnel Connect On Demand brings back.
                return .endedWithoutStop
            case .notUp?:
                return .outsideStartFailed
            }
        default:
            return nil
        }
    }

    /// A start a down can end that the tracker never saw up
    /// (newStart(startSince:)).
    enum NewStart: Equatable {
        /// State.json does not say it was up: it failed, or it ended before
        /// the extension wrote its record. The down is a failed start.
        case notUp
        /// Its record says it was up and ended with no stop
        /// (TunnelRecord.endedWithoutStop): iOS ended it, or it crashed.
        case endedWithoutStop
    }

    /// The start a down can end, which this run saw and which has not ended
    /// yet, or nil: the tracker took a "connecting" since the tunnel was
    /// last down (`startSince`), or state.json holds a start newer than
    /// every record this run has read (`newestRead`). Without one, a down
    /// only repeats what the app knows. iOS posts the status of every
    /// manager object the app loads, the one it holds too: the object the
    /// launch holds posts the down of a tunnel iOS ended while the app was
    /// away, and after a drop the held object can post the same down that
    /// another object's post already reported. Read as a failed start, such
    /// a down turned Connect On Demand off, and the tunnel iOS ended never
    /// came back.
    ///
    /// The start's own record tells whether it was up. With `startSince`,
    /// that is a record dated from the start on, as failedStart reads it: an
    /// older one says nothing of this start, which can end before the
    /// extension writes any. Without it, the newer record is the start's.
    static func newStart(startSince: Int64?, record: TunnelRecord?, newestRead: Int64?) -> NewStart? {
        if let since = startSince {
            guard let record = record, record.startId >= since - StatusTracker.recordSlackMs else { return .notUp }
            return record.endedWithoutStop ? .endedWithoutStop : .notUp
        }
        guard let record = record else { return nil }
        if let newest = newestRead, record.startId <= newest { return nil }
        return record.endedWithoutStop ? .endedWithoutStop : .notUp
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

    /// The wish the launch starts from, and a resume that finds the tunnel
    /// down. A tunnel that is up gives on: every start turns Connect On
    /// Demand on, the app's own once it is connected and any other in the
    /// extension (OnDemandSwitch), so the person wants that tunnel back.
    /// iOS's switch can still say off for a moment then, before the
    /// extension's save. With the tunnel down, iOS's switch is the newer
    /// fact: the extension turns it off at a stop from Settings and on at a
    /// start from outside the app, and the person can change it in Settings
    /// > VPN > (i). None of these reach the wish the app keeps. Only when
    /// the app's last save failed does its own decision win, because iOS
    /// never got it.
    static func launchWish(kept: Bool?, lastSaveFailed: Bool, onInIOS: Bool?, status: NEVPNStatus) -> Bool {
        if status == .connected || status == .reasserting { return true }
        if !lastSaveFailed, let onInIOS = onInIOS { return onInIOS }
        return kept ?? onInIOS ?? false
    }

    /// The most restarts after a stop for an internal error in an hour.
    static let restartsPerHour = 3

    /// Whether the app starts our tunnel again itself after iOS stopped it
    /// for an internal error (StopReason.internalError), as Connect On
    /// Demand is there to do. Only while iOS says the tunnel is down and the
    /// extension's record says it stopped for that error, once per record
    /// (`lastRestartedStartId`), while the person wants Fortiva on (`wish`,
    /// the app's last decision), while our configuration holds the slot
    /// (`enabled`), while no connect or disconnect of the app is under way
    /// (`appBusy`), and with fewer than restartsPerHour restarts in the last
    /// hour. Every other stop keeps what Connect On Demand does with it, and
    /// a stop the person made never restarts.
    static func restartAfterInternalStop(status: NEVPNStatus, record: TunnelRecord?, wish: Bool, enabled: Bool,
                                         appBusy: Bool, lastRestartedStartId: Int64?,
                                         restartsLastHour: Int) -> Bool {
        guard status == .disconnected || status == .invalid, let record = record,
              record.state == TunnelRecord.State.stopped, record.stopCode == StopReason.internalError else {
            return false
        }
        return record.startId != lastRestartedStartId && wish && enabled && !appBusy
            && restartsLastHour < restartsPerHour
    }

    /// The times of `times` (Unix ms) in the hour up to `now`.
    static func restartsInLastHour(_ times: [Int64], now: Int64) -> [Int64] {
        times.filter { $0 > now - 3_600_000 && $0 <= now }
    }

    /// Whether the configuration differs from `on`: the switch, and with it
    /// on, the one rule.
    static func differs(_ manager: NEVPNManager, from on: Bool) -> Bool {
        OnDemandSwitch.differs(manager, from: on)
    }

    /// Sets the switch, and the one rule: connect on any network. The
    /// extension sets them the same way (OnDemandSwitch).
    static func set(_ manager: NEVPNManager, on: Bool) {
        OnDemandSwitch.apply(manager, on: on)
    }
}

/// The app's restart after a stop for an internal error
/// (OnDemand.restartAfterInternalStop), from the decision until its tunnel
/// connects or its start ends. Kept apart from NetworkExtension so the tests
/// can drive it.
struct InternalStopRestart: Equatable {
    enum Phase: Equatable {
        /// No restart under way.
        case idle
        /// Decided, and the start is not made yet.
        case decided
        /// The start is made, and no status of it was seen yet.
        case started
        /// A status of the start was seen.
        case seen
    }

    enum Outcome: Equatable {
        case connected
        case failed
    }

    private(set) var phase = Phase.idle
    /// The generation of the app's connects and disconnects at the decision.
    private(set) var generation = 0
    /// The start id of the record of the stop the restart was decided for.
    private(set) var startId: Int64?

    var pending: Bool { phase != .idle }

    /// Decided, and the start is not made yet.
    var waitsForStart: Bool { phase == .decided }

    mutating func decide(generation: Int, startId: Int64) {
        phase = .decided
        self.generation = generation
        self.startId = startId
    }

    /// Whether `record`, state.json read now, is still the stop the restart
    /// was decided for. Any start since, from Settings, from iOS or from the
    /// app, writes a record of its own, so the restart is not for it.
    func isStill(_ record: TunnelRecord?) -> Bool {
        guard let record = record, let startId = startId else { return false }
        return record.startId == startId && record.state == TunnelRecord.State.stopped
            && record.stopCode == StopReason.internalError
    }

    /// The start is made, or iOS's own start was found under way.
    mutating func started() {
        if phase == .decided { phase = .started }
    }

    mutating func cancel() {
        phase = .idle
    }

    /// A new status while the restart is under way. Connected ends it well.
    /// Down after a status of its start was seen ends it as failed. Down
    /// before that is not counted, because it can be the status change of
    /// the stop itself, read after the start was made.
    mutating func changed(to status: NEVPNStatus) -> Outcome? {
        guard phase == .started || phase == .seen else { return nil }
        switch status {
        case .connected:
            phase = .idle
            return .connected
        case .connecting, .reasserting, .disconnecting:
            phase = .seen
            return nil
        case .disconnected, .invalid:
            guard phase == .seen else { return nil }
            phase = .idle
            return .failed
        @unknown default:
            return nil
        }
    }

    /// The Connect On Demand event of a status change once the restart's
    /// outcome is known. A restart that failed is a failed start from
    /// outside the app, which turns Connect On Demand off, so iOS does not
    /// try that start again. Its record can still be the one of the stop it
    /// restarted after, whose own event leaves Connect On Demand on.
    static func event(_ event: OnDemand.Event?, after outcome: Outcome?) -> OnDemand.Event? {
        outcome == .failed ? .outsideStartFailed : event
    }

    /// The check a few seconds after the start. Down while no status of the
    /// start was seen means iOS ended the start before the app could see
    /// it, as when it ends a start before the extension runs: the restart
    /// failed.
    mutating func checked(_ status: NEVPNStatus) -> Outcome? {
        guard phase == .started else { return nil }
        switch status {
        case .disconnected, .invalid:
            phase = .idle
            return .failed
        case .connected:
            phase = .idle
            return .connected
        case .connecting, .reasserting, .disconnecting:
            phase = .seen
            return nil
        @unknown default:
            return nil
        }
    }
}

/// What the app keeps about Connect On Demand across launches. A protocol,
/// so the tests keep it in memory.
protocol OnDemandKeeping: AnyObject {
    /// The app's last decision (OnDemand.wanted), or nil before this build
    /// made one.
    var wish: Bool? { get set }
    /// iOS's error code of the last save of Connect On Demand that failed,
    /// until a save works.
    var saveError: Int? { get set }
    /// The start id of the last record the app restarted after.
    var restartedStartId: Int64? { get set }
    /// When the app restarted (Unix ms), in the last hour.
    var restartTimes: [Int64] { get set }
}

/// Kept in UserDefaults, which outlive a launch.
final class SavedOnDemand: OnDemandKeeping {
    private static let wishKey = "fortiva_on_demand_wish"
    private static let saveErrorKey = "fortiva_on_demand_save_error"
    private static let restartedKey = "fortiva_restarted_start_id"
    private static let timesKey = "fortiva_restart_times"

    var wish: Bool? {
        get { UserDefaults.standard.object(forKey: Self.wishKey) as? Bool }
        set { UserDefaults.standard.set(newValue, forKey: Self.wishKey) }
    }

    var saveError: Int? {
        get { UserDefaults.standard.object(forKey: Self.saveErrorKey) as? Int }
        set { UserDefaults.standard.set(newValue, forKey: Self.saveErrorKey) }
    }

    var restartedStartId: Int64? {
        get { UserDefaults.standard.object(forKey: Self.restartedKey) as? Int64 }
        set { UserDefaults.standard.set(newValue, forKey: Self.restartedKey) }
    }

    var restartTimes: [Int64] {
        get { (UserDefaults.standard.array(forKey: Self.timesKey) as? [NSNumber])?.map { $0.int64Value } ?? [] }
        set { UserDefaults.standard.set(newValue.map { NSNumber(value: $0) }, forKey: Self.timesKey) }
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
    /// The country whose sites go around the tunnel, nil for none, kept as
    /// setBlockAdult keeps its setting.
    func setDirectCountry(_ code: String?, completion: @escaping () -> Void)
    /// After the account is deleted: stops our tunnel if it is up, then
    /// saves our configuration without the payload, so it no longer holds
    /// the link. Nil when that is done or there is no configuration of ours.
    func forgetPayload(completion: @escaping (FlutterError?) -> Void)
    /// One call to the extension's core, or nil when it is not running or
    /// did not answer in time.
    func send(_ method: String, _ params: [String: Any]?, timeout: TimeInterval, completion: @escaping (CoreAnswer?) -> Void)
    /// What the record says about the tunnel whose drop the status stream
    /// sent last, or a word for why there is no record, once, or nil
    /// (TunnelEnds.takeSeen).
    func takeEnd(completion: @escaping ([String: Any]?) -> Void)
    /// What the record says about a tunnel that ended with no stop while
    /// the app was away, once per launch, or nil (TunnelEnds.takeAtLaunch).
    func takeEndAtLaunch(completion: @escaping ([String: Any]?) -> Void)
    /// Dart has queued the drop takeEndAtLaunch gave it, so no later
    /// launch gives it again (StatusFlow.filedAtLaunch).
    func endAtLaunchFiled()
    /// What the app knows about the start whose failure the status stream
    /// sent last, once, or nil (TunnelManager.takeStartFailure).
    func takeStartFailure(completion: @escaping ([String: Any]?) -> Void)
    /// Whether another app's VPN holds the phone's VPN slot (otherVpn).
    func otherVpnHoldsSlot(completion: @escaping (Bool) -> Void)
    /// Takes the slot from another app's VPN for a tap, before its search
    /// (takeSlot). True once that VPN is down.
    func takeSlot(completion: @escaping (Bool) -> Void)
}

/// What TunnelManager asks of NetworkExtension, of the extension's record
/// and of the main queue's timers. A protocol, so the tests can drive
/// TunnelManager itself. Every call back comes on the main thread.
protocol TunnelSystem: AnyObject {
    /// Our configuration, or nil when none is saved.
    func loadOurs(_ done: @escaping (NETunnelProviderManager?, Error?) -> Void)
    /// iOS's status of the tunnel of `manager`.
    func status(of manager: NETunnelProviderManager) -> NEVPNStatus
    /// Starts the saved configuration's tunnel. Throws when iOS refuses.
    func startTunnel(_ manager: NETunnelProviderManager) throws
    func stopTunnel(_ manager: NETunnelProviderManager)
    /// Saves `manager` in iOS's preferences.
    func save(_ manager: NETunnelProviderManager, _ done: @escaping (Error?) -> Void)
    /// Loads `manager` again from iOS's preferences.
    func reload(_ manager: NETunnelProviderManager, _ done: @escaping (Error?) -> Void)
    /// iOS's code for the last disconnect of `manager`
    /// (NEVPNConnectionError), 0 when iOS has none, nil for an error of
    /// another domain.
    func lastDisconnectCode(_ manager: NETunnelProviderManager, _ done: @escaping (Int?) -> Void)
    /// The extension's record of the last start (state.json).
    func readRecord() -> TunnelRecord?
    /// Runs `block` on the main queue after `seconds`.
    func after(_ seconds: TimeInterval, _ block: @escaping () -> Void)
    /// How many VPN interfaces are up (NetworkFacts.vpnInterfaceCount), ours
    /// included, or nil when iOS does not say.
    func vpnInterfaces(_ done: @escaping (Int?) -> Void)
}

/// NetworkExtension, the app group and the main queue.
final class NetworkExtensionSystem: TunnelSystem {
    func loadOurs(_ done: @escaping (NETunnelProviderManager?, Error?) -> Void) {
        NETunnelProviderManager.loadAllFromPreferences { managers, error in
            let ours = managers?.first { TunnelManager.isOurs($0) }
            DispatchQueue.main.async { done(ours, error) }
        }
    }

    func status(of manager: NETunnelProviderManager) -> NEVPNStatus {
        manager.connection.status
    }

    func startTunnel(_ manager: NETunnelProviderManager) throws {
        guard let session = manager.connection as? NETunnelProviderSession else {
            throw NEVPNError(.configurationInvalid)
        }
        // The extension tells the app's starts from iOS's by this key, and
        // turns Connect On Demand on only after iOS's (StartSource).
        try session.startTunnel(options: StartSource.appOptions)
    }

    func stopTunnel(_ manager: NETunnelProviderManager) {
        manager.connection.stopVPNTunnel()
    }

    func save(_ manager: NETunnelProviderManager, _ done: @escaping (Error?) -> Void) {
        manager.saveToPreferences { error in DispatchQueue.main.async { done(error) } }
    }

    func reload(_ manager: NETunnelProviderManager, _ done: @escaping (Error?) -> Void) {
        manager.loadFromPreferences { error in DispatchQueue.main.async { done(error) } }
    }

    func lastDisconnectCode(_ manager: NETunnelProviderManager, _ done: @escaping (Int?) -> Void) {
        manager.connection.fetchLastDisconnectError { error in
            let code: Int?
            if let ns = error.map({ $0 as NSError }) {
                code = ns.domain == NEVPNConnectionErrorDomain ? ns.code : nil
            } else {
                code = 0
            }
            DispatchQueue.main.async { done(code) }
        }
    }

    func readRecord() -> TunnelRecord? {
        TunnelRecordStore.read()
    }

    func after(_ seconds: TimeInterval, _ block: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: block)
    }

    func vpnInterfaces(_ done: @escaping (Int?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let count = NetworkFacts.vpnInterfaceCount()
            DispatchQueue.main.async { done(count) }
        }
    }
}

/// The VPN configuration of this app (NETunnelProviderManager). Every
/// method is called on the main thread and calls back on it.
final class TunnelManager: TunnelControlling {
    static let shared = TunnelManager()

    /// Receives each line of the status stream, on the main thread.
    var onLine: ((String) -> Void)?
    /// The last line, for a listener that comes later.
    private(set) var lastLine: String?

    private let system: TunnelSystem
    private var manager: NETunnelProviderManager?
    private var flow: StatusFlow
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
    /// (OnDemand.wanted) or took from iOS (takeWish). The configuration's
    /// own switch follows the app's decisions. Kept across launches in
    /// `onDemandKept`.
    private var onDemandWanted = false
    private let onDemandKept: OnDemandKeeping
    /// A start the app made waits to reach connected: then Connect On
    /// Demand goes on.
    private var appStartWaits = false
    /// The restart after a stop for an internal error, while one is under
    /// way (restartIfInternalStop).
    private var restart = InternalStopRestart()
    /// How long a restart waits before its start, so iOS's own Connect On
    /// Demand can start the tunnel first, and how long after its start it
    /// checks that iOS did not end that start unseen.
    private let restartWait: TimeInterval = 3
    private let restartCheck: TimeInterval = 5
    /// The app's start while it waits to connect (StartWatch), and the
    /// manager it was made on, kept so that manager's connection keeps
    /// posting the start's statuses.
    private var startWatch = StartWatch()
    private var startManager: NETunnelProviderManager?
    /// How long after a "disconnected" that came before any status of the
    /// app's start the app reads the start's status itself (checkStart).
    private let startCheck: TimeInterval = 2
    /// How long after the app's start, and then again each time while the
    /// start is on its way, the app reads the start's status itself
    /// (checkStart), so a start whose own connection posts nothing is
    /// still seen to connect or end.
    private let startPoll: TimeInterval = 3
    /// The facts of the last start of the app that failed, until Dart takes
    /// them or the next connect begins (takeStartFailure).
    private var startFailure: [String: Any]?
    /// The newest start id of the records this run has read, at launch and
    /// at each status change (OnDemand.newStart).
    private var newestStartId: Int64?
    /// Connect On Demand in iOS's saved configuration when the app learned
    /// of the last end, read before any save of the app's since: the end's
    /// on_demand fact. Nil when there was none to read.
    private var onDemandAtEnd: Bool?
    /// Reads of it under way, and the calls waiting for them.
    private var onDemandReads = 0
    private var afterOnDemandRead: [() -> Void] = []
    /// Writes of our configuration that must not overlap, run one at a
    /// time in order. Each loads the configuration afresh, so none saves
    /// over another's change with what it loaded before.
    private var writes: [(@escaping () -> Void) -> Void] = []
    private var writing = false
    private let log = OSLog(subsystem: "com.example.fortivavpn", category: "tunnel")

    var isUp: Bool { [.connected, .connecting, .reasserting].contains(status) }

    /// `system` is NetworkExtension itself except in the tests, which keep
    /// the start id, the ends and Connect On Demand's facts in memory too.
    init(system: TunnelSystem = NetworkExtensionSystem(),
         flow: StatusFlow = StatusFlow(reported: SavedReportedStart(), kept: KeptEndFiles()),
         onDemandKept: OnDemandKeeping = SavedOnDemand()) {
        self.system = system
        self.flow = flow
        self.onDemandKept = onDemandKept
    }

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
        launch()
    }

    /// Reads the status and the record at launch, sends the first lines,
    /// and takes the launch's decisions about Connect On Demand and the
    /// restart. start() calls it once.
    func launch() {
        let generation = self.generation
        loadOurs { [weak self] ours, _ in
            guard let self = self else { return }
            if self.manager == nil { self.manager = ours }
            let status = ours.map { self.system.status(of: $0) } ?? .invalid
            self.status = status
            let record = self.system.readRecord()
            self.noteRead(record)
            let boot = BootTime.ms()
            // Read before a connect can start a new record.
            self.flow.noteLaunch(status: status, record: record, bootMs: boot)
            // Read from iOS just now, before any save of the app's: the
            // fact for an end found at launch.
            self.onDemandAtEnd = ours?.isOnDemandEnabled
            let wish = OnDemand.launchWish(kept: self.onDemandKept.wish,
                                           lastSaveFailed: self.onDemandKept.saveError != nil,
                                           onInIOS: ours?.isOnDemandEnabled, status: status)
            // Decided before Dart can take the end found at launch, whose
            // facts say whether the app starts the tunnel again.
            if generation == self.generation {
                self.restartIfInternalStop(status: status, record: record, wish: wish,
                                           enabled: ours?.isEnabled ?? false)
            }
            self.launchRead = true
            let waiting = self.afterLaunchRead
            self.afterLaunchRead = []
            waiting.forEach { $0() }
            // A connect or disconnect since owns the status and Connect On
            // Demand.
            guard generation == self.generation else { return }
            if let ours = ours {
                self.takeWish(wish, from: .iOS)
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
    /// end is reported as a status change would report it. With the tunnel
    /// down, a tunnel this run saw up is reported the same way, and a stop
    /// for an internal error gets its restart (restartIfInternalStop) even
    /// when no status change comes.
    @objc private func becameActive(_ note: Notification) {
        resumed()
    }

    func resumed() {
        guard launchRead, let manager = manager else { return }
        let status = system.status(of: manager)
        switch status {
        case .connected:
            if flow.endedMeanwhile() { apply(status) }
            // A start outside the app may have connected while the app was
            // suspended, with no status change left to tell.
            if !appBusy { takeWish(true, from: .startOutsideApp) }
        case .disconnected, .invalid:
            if flow.tracker.connected {
                apply(status)
            } else {
                // A start outside the app may have turned Connect On Demand
                // on while the app was suspended, before iOS ended that
                // tunnel unseen. The restart decides with iOS's switch.
                readWishFromIOS(status: status) { [weak self] in
                    guard let self = self else { return }
                    self.restartIfInternalStop(status: status, record: self.system.readRecord())
                }
            }
        default:
            break
        }
    }

    @objc private func statusChanged(_ note: Notification) {
        guard let connection = note.object as? NEVPNConnection, Self.isOurs(connection.manager) else { return }
        // Which manager object's connection posted it (StartWatch), worked
        // out on the main thread, which alone writes the managers it reads.
        let take = { [weak self] in
            guard let self = self else { return }
            self.apply(connection.status, from: self.sourceId(of: connection))
        }
        if Thread.isMainThread {
            take()
        } else {
            DispatchQueue.main.async(execute: take)
        }
    }

    /// The manager object whose connection posted a status. The start's
    /// manager and the one the app holds are matched by either link iOS
    /// gives, the connection's manager or the manager's connection, so the
    /// match does not hang on one of them alone. Main thread only.
    private func sourceId(of connection: NEVPNConnection) -> ObjectIdentifier {
        for held in [startManager, manager].compactMap({ $0 })
        where connection === held.connection || connection.manager === held {
            return ObjectIdentifier(held)
        }
        return ObjectIdentifier(connection.manager)
    }

    /// Sends the lines for a new status of our configuration, if it has
    /// any, and turns Connect On Demand on or off when the change calls for
    /// it (OnDemand.event).
    ///
    /// `from` is the manager object whose connection posted the status, nil
    /// when the app read it itself. While a start of the app waits, a
    /// status from the connection of another manager object is not this
    /// start's, and a "disconnected" from another connection, from the
    /// start's own before any status of the start, or one the start's own
    /// connection does not say, goes to checkStart (StartWatch). The stop
    /// of the tunnel this start replaces (waitForStop) still counts as
    /// before. At other times a "disconnected" from another connection
    /// counts only when the connection of the manager the app holds says
    /// down too (downElsewhere).
    ///
    /// A restart after a stop for an internal error that iOS ended once it
    /// was seen turns Connect On Demand off, as any failed start from
    /// outside the app does, so iOS does not try that start again. A down
    /// with no start since, from any object, is no failed start, and
    /// neither is the end of a start whose record says it was up
    /// (OnDemand.newStart).
    func apply(_ status: NEVPNStatus, from source: ObjectIdentifier? = nil) {
        let down = status == .disconnected || status == .invalid
        switch startWatch.verdict(status, from: source) {
        case .otherConnection:
            os_log("status %{public}ld of another connection left out during a start", log: log, type: .default,
                   status.rawValue)
            if down {
                // The first down while a connect replaces a tunnel is that
                // tunnel's stop, from whichever connection, as before.
                flow.tracker.restarting = false
                // A start iOS ended may show only here.
                checkStartLater()
            }
            return
        case .downBeforeStart where !flow.tracker.restarting:
            os_log("status %{public}ld before the start left to the check", log: log, type: .default, status.rawValue)
            checkStartLater()
            return
        case .downBeforeStart:
            // The stop of the tunnel this start replaces: the tracker reads
            // it as before, and the start still waits. It can also be the
            // new start ended at once, so the check reads the start's own
            // connection.
            checkStartLater()
        case .take:
            if down, startWatch.waiting, let start = startManager,
               ![.disconnected, .invalid].contains(system.status(of: start)) {
                // A down the start's own connection does not say: an older
                // connection of the same manager can post it, as after a
                // reload. Read as the stop of the tunnel this start
                // replaces, if it waits for one, as above.
                os_log("status %{public}ld the start's connection does not say left to the check", log: log,
                       type: .default, status.rawValue)
                flow.tracker.restarting = false
                checkStartLater()
                return
            }
            if !startWatch.waiting, echoes(status, from: source) {
                os_log("status %{public}ld the app holds already left out", log: log, type: .debug,
                       status.rawValue)
                return
            }
            if !startWatch.waiting, downElsewhere(status, from: source) {
                os_log("status %{public}ld of another connection left out while ours is up", log: log,
                       type: .default, status.rawValue)
                return
            }
            startWatch.took(status)
            if !startWatch.waiting { startManager = nil }
        }
        self.status = status
        let record = down || status == .connected ? system.readRecord() : nil
        // Whether a start the app made waited for this change.
        let appStart = appStartWaits
        // When the start that this change may fail was made.
        let since = flow.tracker.startSince
        // The start this down can end: asked before this record counts as
        // read.
        let newStart = OnDemand.newStart(startSince: since, record: record, newestRead: newestStartId)
        noteRead(record)
        // Before any save this change queues.
        if flow.tracker.isDrop(status) { readOnDemandAtEnd() }
        let outcome = restart.changed(to: status)
        let event = InternalStopRestart.event(OnDemand.event(
            for: status, record: down ? record : nil, appStart: appStartWaits,
            appStopping: flow.tracker.userStop || flow.tracker.restarting, wasUp: flow.tracker.connected,
            newStart: newStart
        ), after: outcome)
        if outcome == .connected {
            os_log("restart connected", log: log, type: .default)
        } else if outcome == .failed {
            os_log("restart failed", log: log, type: .default)
        }
        // A start the app did not make is up. Read before appStartWaits
        // ends, so the app's own start is never taken for one.
        if status == .connected, event == nil, !appBusy { takeWish(true, from: .startOutsideApp) }
        appStartWaits = OnDemand.startStillWaits(appStartWaits, after: status, restarting: flow.tracker.restarting)
        if let event = event { decideOnDemand(event) }
        // Decided before the line goes out, so the drop's facts say so.
        if down, event == .stoppedOutsideApp(code: StopReason.internalError) {
            restartIfInternalStop(status: status, record: record)
        }
        for line in flow.changed(to: status, record: record, now: TunnelRecord.nowMs()) {
            if line.hasPrefix("failed"), appStart, let since = since {
                var facts = StartWatch.failureFacts(record: record, since: since)
                facts["core"] = TunnelIds.version
                startFailure = facts
            }
            send(line)
        }
    }

    /// Whether `status` only repeats the status the app holds, from the
    /// connection of a manager object other than the one it holds. Every
    /// load of our configuration (loadAllFromPreferences) gives new manager
    /// objects, and iOS posts the status of each one's connection once it
    /// has read it. That is no change. Taken as one, a "disconnected" with a
    /// stop or a failed start in state.json decided Connect On Demand
    /// again, and the decision loads the configuration again (syncOnDemand),
    /// whose new connection posts "disconnected" again. On 2026-12-06 that
    /// loop ran about 7,500 times a second from launch, and iOS ended the app
    /// at its Mach port limit 107 seconds later (build 85; build 84 on 12-04
    /// after 17 seconds).
    ///
    /// Both down statuses count as the same. While the app holds no manager
    /// object (the launch's load failed, or a first save's reload failed),
    /// every source is one it does not hold. A down that the app's own stop
    /// or restart waits for (userStop, restarting) is that stop, from
    /// whichever connection, so it is never left out.
    private func echoes(_ status: NEVPNStatus, from source: ObjectIdentifier?) -> Bool {
        guard let source = source, source != manager.map(ObjectIdentifier.init) else { return false }
        let down: [NEVPNStatus] = [.disconnected, .invalid]
        if down.contains(status), flow.tracker.userStop || flow.tracker.restarting { return false }
        return status == self.status || (down.contains(status) && down.contains(self.status))
    }

    /// Whether `status` is a "disconnected" from the connection of a manager
    /// object other than the one the app holds, while the connection of the
    /// one it holds does not say down. After a start connects, Connect On
    /// Demand's save loads another manager object, and its connection can
    /// post such a status. The held connection posts the tunnel's own end.
    /// A down the app's own stop or restart waits for counts as before.
    private func downElsewhere(_ status: NEVPNStatus, from source: ObjectIdentifier?) -> Bool {
        guard status == .disconnected || status == .invalid, let source = source, let held = manager,
              source != ObjectIdentifier(held), !flow.tracker.userStop, !flow.tracker.restarting else {
            return false
        }
        return ![.disconnected, .invalid].contains(system.status(of: held))
    }

    /// Raises newestStartId to the start id of `record`.
    private func noteRead(_ record: TunnelRecord?) {
        guard let record = record else { return }
        newestStartId = max(newestStartId ?? record.startId, record.startId)
    }

    private func checkStartLater() {
        let serial = startWatch.serial
        system.after(startCheck) { [weak self] in self?.checkStart(serial) }
    }

    /// The read startPoll after the app's start, then again each startPoll
    /// while the start is on its way, until the start connects or ends.
    private func pollStartLater() {
        let serial = startWatch.serial
        system.after(startPoll) { [weak self] in self?.checkStart(serial, again: true) }
    }

    /// The app reads the start's own connection itself: a moment after a
    /// "disconnected" from another connection during the app's start, or
    /// from the start's own before any other status of it, and each
    /// startPoll while the start waits (`again`). iOS can end a start so
    /// fast that its own connection posts no other status of it, and a
    /// device could post the start's statuses on another connection only.
    /// Down now, the start failed, and its failure goes out as it did
    /// before this check. Connected now, the start connected, and that goes
    /// out as its own status would. Anything else is left to the start's
    /// own statuses and, with `again`, to the next read.
    private func checkStart(_ serial: Int, again: Bool = false) {
        guard startWatch.waiting, startWatch.serial == serial, let manager = startManager else { return }
        let status = system.status(of: manager)
        switch status {
        case .disconnected, .invalid:
            os_log("start down at the check", log: log, type: .default)
            endStartWatch()
            apply(status)
        case .connected:
            os_log("start connected at the check", log: log, type: .default)
            apply(status, from: ObjectIdentifier(manager))
        default:
            if again { pollStartLater() }
        }
    }

    private func endStartWatch() {
        startWatch.end()
        startManager = nil
    }

    // MARK: - Restart after a stop for an internal error

    /// No connect, disconnect or VPN permission alert of the app is under
    /// way.
    private var appBusy: Bool {
        flow.tracker.userStop || flow.tracker.restarting || appStartWaits || awaitingPermission
    }

    /// Why a restart the app decided made no start, by its number in the
    /// log.
    private enum RestartSkip: Int {
        /// A connect or disconnect of the app came since.
        case appBusy = 1
        /// Our configuration is gone or switched off.
        case notOurs = 2
        /// The tunnel is up or on its way: iOS's Connect On Demand started it.
        case alreadyUp = 3
        /// Connect On Demand was turned off after the decision: the person
        /// stopped a tunnel in Settings, or a start from outside the app
        /// failed.
        case notWanted = 4
        /// state.json holds a start that came after the decision.
        case newerStart = 5
    }

    /// Starts our tunnel again once when iOS stopped it for an internal error
    /// (OnDemand.restartAfterInternalStop), and answers whether it decided
    /// to. iOS's Connect On Demand is there to do that, and when it does
    /// not, the app does it once it runs. `wish` and `enabled` default to
    /// what the app holds now.
    ///
    /// The start waits restartWait first, so iOS's own Connect On Demand can
    /// start the tunnel. Then Connect On Demand goes on, which also repairs
    /// a save of it that failed, and the saved configuration starts with no
    /// new payload and no call to Dart, as iOS would start it. The start
    /// counts as one from outside the app (appStartWaits stays false). If
    /// it fails, Connect On Demand goes off and the person is at Tap to
    /// connect.
    ///
    /// The wait has no upper bound, because the timer does not run while
    /// the app is suspended. So before the save and again before the start
    /// the app checks that Connect On Demand is still wanted and that
    /// state.json still holds the stop (restartGivenUp). A decision to turn
    /// Connect On Demand off gives the restart up at once (decideOnDemand).
    @discardableResult
    private func restartIfInternalStop(status: NEVPNStatus, record: TunnelRecord?, wish: Bool? = nil,
                                       enabled: Bool? = nil) -> Bool {
        let now = TunnelRecord.nowMs()
        let recent = OnDemand.restartsInLastHour(onDemandKept.restartTimes, now: now)
        guard let record = record, OnDemand.restartAfterInternalStop(
            status: status, record: record, wish: wish ?? onDemandWanted,
            enabled: enabled ?? manager?.isEnabled ?? false, appBusy: appBusy || restart.pending,
            lastRestartedStartId: onDemandKept.restartedStartId, restartsLastHour: recent.count
        ) else { return false }
        onDemandKept.restartedStartId = record.startId
        onDemandKept.restartTimes = recent + [now]
        flow.noteRestarted(record.startId)
        restart.decide(generation: generation, startId: record.startId)
        os_log("restart after stop %{public}ld", log: log, type: .default, record.stopCode ?? 0)
        system.after(restartWait) { [weak self] in
            self?.restartAfterWait()
        }
        return true
    }

    private func restartAfterWait() {
        guard restart.pending else { return }
        loadOurs { [weak self] ours, _ in
            guard let self = self, self.restart.pending else { return }
            guard self.restart.generation == self.generation, !self.appBusy else { return self.skipRestart(.appBusy) }
            guard let ours = ours, ours.isEnabled else { return self.skipRestart(.notOurs) }
            guard [.disconnected, .invalid].contains(self.system.status(of: ours)) else {
                return self.skipRestart(.alreadyUp)
            }
            if let why = self.restartGivenUp() { return self.skipRestart(why) }
            self.manager = ours
            self.decideOnDemand(.internalStopRestart) { [weak self] in self?.startRestart() }
        }
    }

    /// Why a restart decided earlier is no longer for the person, or nil.
    /// Connect On Demand is off now: the person stopped a tunnel in
    /// Settings since, or a start from outside the app failed. Or state.json
    /// holds a newer start than the stop: the person or iOS started the
    /// tunnel since, and that tunnel ended.
    private func restartGivenUp() -> RestartSkip? {
        guard onDemandWanted else { return .notWanted }
        return restart.isStill(system.readRecord()) ? nil : .newerStart
    }

    /// The restart's start, once Connect On Demand is saved on. Saving it
    /// on can make iOS start the tunnel itself: that start is then the
    /// restart's.
    private func startRestart() {
        guard restart.pending else { return }
        guard restart.generation == generation, !appBusy else { return skipRestart(.appBusy) }
        guard let manager = manager else { return skipRestart(.notOurs) }
        if [.disconnected, .invalid].contains(system.status(of: manager)) {
            if let why = restartGivenUp() { return skipRestart(why) }
            do {
                try system.startTunnel(manager)
            } catch {
                os_log("restart failed, code %{public}ld", log: log, type: .default, (error as NSError).code)
                restart.cancel()
                return decideOnDemand(.outsideStartFailed)
            }
        }
        restart.started()
        system.after(restartCheck) { [weak self] in
            self?.checkRestart()
        }
    }

    /// iOS can end a start before the extension runs, so fast that no status
    /// change of it is seen. A restart still down then failed.
    private func checkRestart() {
        guard let manager = manager else { return }
        switch restart.checked(system.status(of: manager)) {
        case .connected?:
            os_log("restart connected", log: log, type: .default)
        case .failed?:
            os_log("restart failed", log: log, type: .default)
            decideOnDemand(.outsideStartFailed)
        case nil:
            break
        }
    }

    private func skipRestart(_ why: RestartSkip) {
        restart.cancel()
        os_log("restart skipped %{public}ld", log: log, type: .default, why.rawValue)
    }

    // MARK: - connect and disconnect

    func connect(_ payload: TunnelPayload, completion: @escaping (FlutterError?) -> Void) {
        generation += 1
        appStartWaits = false
        restart.cancel()
        endStartWatch()
        // Dart asks for the facts of a failed start before any new connect.
        startFailure = nil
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
            self.waitForStop(existing) { self.reloadAfterStop(existing) {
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
                self.system.save(ours) { error in
                    self.awaitingPermission = false
                    if let error = error {
                        return completion(TunnelErrors.flutter(error, saving: true))
                    }
                    // A configuration saved for the first time must be
                    // loaded again before it starts.
                    self.system.reload(ours) { error in
                        if let error = error {
                            return completion(TunnelErrors.flutter(error, saving: false))
                        }
                        self.manager = ours
                        self.flow.beginStart(now: TunnelRecord.nowMs())
                        self.appStartWaits = true
                        self.startWatch.began(on: ObjectIdentifier(ours))
                        self.startManager = ours
                        do {
                            try self.system.startTunnel(ours)
                            self.pollStartLater()
                            completion(nil)
                        } catch {
                            self.flow.tracker.startSince = nil
                            self.appStartWaits = false
                            self.endStartWatch()
                            completion(TunnelErrors.flutter(error, saving: false))
                        }
                    }
                }
            } }
        }
    }

    /// Loads `ours` again after waitForStop, before the app changes and
    /// saves it. The extension can save the configuration during that stop
    /// (Connect On Demand off at stop 1, when the app's own save of it
    /// failed), and iOS can refuse a save of a copy loaded before that
    /// (NEVPNError.configurationStale). A load that fails leaves the copy
    /// as it was, and the save goes on as before.
    private func reloadAfterStop(_ ours: NETunnelProviderManager?, then next: @escaping () -> Void) {
        guard let ours = ours else { return next() }
        system.reload(ours) { [weak self] error in
            if let error = error, let self = self {
                os_log("reload after stop failed, code %{public}ld", log: self.log, type: .default,
                       (error as NSError).code)
            }
            next()
        }
    }

    /// Lets a stop in progress finish, and stops a tunnel that is up. The
    /// stop for a restart before a new start is not sent on the stream; any
    /// other stop goes out as the app's own, with no reason.
    private func waitForStop(_ ours: NETunnelProviderManager?, restart: Bool = true,
                             then next: @escaping () -> Void) {
        guard let ours = ours else { return next() }
        switch system.status(of: ours) {
        case .connected, .connecting, .reasserting:
            if restart { flow.tracker.restarting = true } else { flow.tracker.userStop = true }
            system.stopTunnel(ours)
        case .disconnecting:
            break
        default:
            return next()
        }
        let deadline = Date().addingTimeInterval(8)
        func check() {
            let status = system.status(of: ours)
            if status == .disconnected || status == .invalid || Date() > deadline {
                self.status = status
                if restart {
                    // The tracker clears `restarting` when the stop's own
                    // status change arrives. Should none arrive, it is
                    // cleared here.
                    system.after(2) { [weak self] in
                        self?.flow.tracker.restarting = false
                    }
                }
                return next()
            }
            system.after(0.1, check)
        }
        check()
    }

    func disconnect(reason: AppStop, completion: @escaping () -> Void) {
        generation += 1
        flow.tracker.userStop = true
        appStartWaits = false
        restart.cancel()
        endStartWatch()
        // Off before the stop, or iOS would start the tunnel again on demand.
        decideOnDemand(.appStop(reason)) { [weak self] in
            self?.loadOurs { ours, _ in
                if let ours = ours { self?.system.stopTunnel(ours) }
                completion()
            }
        }
    }

    /// "connected" only while iOS says so; "awaiting_permission" while the
    /// alert is open; otherwise "disconnected". Read from iOS each time.
    func statusWord(completion: @escaping (String) -> Void) {
        loadOurs { [weak self] ours, _ in
            guard let self = self else { return }
            if let ours = ours, self.system.status(of: ours) == .connected { return completion("connected") }
            completion(self.awaitingPermission ? "awaiting_permission" : "disconnected")
        }
    }

    func vpnPermission(completion: @escaping (Bool) -> Void) {
        loadOurs { ours, _ in completion(ours?.isEnabled ?? false) }
    }

    /// Keeps the setting in the stored payload, so a start without the app
    /// uses it. A tunnel that is up keeps what it started with.
    func setBlockAdult(_ on: Bool, completion: @escaping () -> Void) {
        changeStoredPayload({ $0.settingBlockAdult(on) }, completion: completion)
    }

    /// Keeps the country as setBlockAdult keeps its setting.
    func setDirectCountry(_ code: String?, completion: @escaping () -> Void) {
        changeStoredPayload({ $0.settingDirectCountry(code) }, completion: completion)
    }

    /// Saves our configuration with its stored payload changed by `change`.
    /// Nothing is saved when there is no configuration or payload of ours.
    private func changeStoredPayload(_ change: @escaping (TunnelPayload) -> TunnelPayload,
                                     completion: @escaping () -> Void) {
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
                config.providerConfiguration = change(payload).providerConfiguration
                ours.protocolConfiguration = config
                self.system.save(ours) { _ in finish() }
            }
        }
    }

    // MARK: - Another app's VPN

    /// iOS runs the VPN of the configuration chosen in Settings, one at a
    /// time. Choosing ours there ends another app's VPN that is up (tried on
    /// an iPhone with V2Box on 2026-12-17), and the app chooses ours as that
    /// tap does: isEnabled, saved.
    ///
    /// Another app's VPN holds the slot when a VPN interface is up while
    /// our tunnel is down and ours is not the configuration chosen. With
    /// ours chosen, an interface the check counts is none of another app's
    /// VPN in our slot, so the answer is false.
    func otherVpnHoldsSlot(completion: @escaping (Bool) -> Void) {
        if isUp { return completion(false) }
        system.vpnInterfaces { [weak self] count in
            guard let self = self, let count = count, count > 0 else { return completion(false) }
            self.loadOurs { ours, _ in completion(ours?.isEnabled != true) }
        }
    }

    /// For a tap made while another app's VPN holds the slot
    /// (VpnService.takeSlotForTap): chooses our configuration before the
    /// tap's search, so iOS ends that VPN, and the door checks and the
    /// control fetch see the phone's own network and not that VPN's. True
    /// once fewer VPN interfaces are up than before, within
    /// takeSlotPolls * takeSlotPoll seconds.
    ///
    /// False, with nothing changed, while our tunnel is up or on its way,
    /// with no VPN interface up, with ours chosen already, and with no
    /// configuration of ours: saving the first one shows the Add VPN
    /// Configurations alert, and the tap's dial shows it as before. The
    /// configuration keeps the payload it has; the dial saves the new one.
    func takeSlot(completion: @escaping (Bool) -> Void) {
        if isUp { return completion(false) }
        system.vpnInterfaces { [weak self] before in
            guard let self = self, let before = before, before > 0 else { return completion(false) }
            self.loadOurs { ours, error in
                guard error == nil, let ours = ours, !ours.isEnabled else { return completion(false) }
                // Off first, as for the tap's connect: iOS would otherwise
                // start our tunnel with the last connect's payload the
                // moment ours is chosen.
                self.decideOnDemand(.appStop(.restart)) {
                    self.chooseOurs { chosen in
                        guard chosen else { return completion(false) }
                        os_log("slot taken for a tap", log: self.log, type: .default)
                        self.waitForFewerVpns(than: before, polls: Self.takeSlotPolls, completion)
                    }
                }
            }
        }
    }

    /// How often takeSlot reads the VPN interfaces, and how many times
    /// before it gives up. VpnService.takeSlotForTap waits 4 seconds for
    /// the answer.
    static let takeSlotPoll: TimeInterval = 0.25
    static let takeSlotPolls = 10

    /// Saves our configuration chosen, with Connect On Demand off. False
    /// when it is gone or the save failed.
    private func chooseOurs(_ done: @escaping (Bool) -> Void) {
        write { [weak self] finish in
            guard let self = self else {
                finish()
                return done(false)
            }
            self.loadOurs { ours, _ in
                guard let ours = ours else {
                    finish()
                    return done(false)
                }
                ours.isEnabled = true
                OnDemand.set(ours, on: false)
                self.system.save(ours) { error in
                    finish()
                    if let error = error {
                        os_log("choosing ours failed, code %{public}ld", log: self.log, type: .error,
                               (error as NSError).code)
                        return done(false)
                    }
                    done(true)
                }
            }
        }
    }

    /// Reads the VPN interfaces until fewer than `before` are up, at most
    /// `polls` more times.
    private func waitForFewerVpns(than before: Int, polls: Int, _ done: @escaping (Bool) -> Void) {
        system.vpnInterfaces { [weak self] now in
            if let now = now, now < before { return done(true) }
            guard let self = self, polls > 0 else { return done(false) }
            self.system.after(Self.takeSlotPoll) {
                self.waitForFewerVpns(than: before, polls: polls - 1, done)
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
        restart.cancel()
        endStartWatch()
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
            let wasUp = [.connected, .connecting, .reasserting, .disconnecting].contains(self.system.status(of: ours))
            self.waitForStop(ours, restart: false) {
                // The stop's line goes out before the answer, so the app
                // hears that the tunnel is down while the deletion runs.
                if wasUp { self.apply(self.system.status(of: ours)) }
                self.manager = ours
                self.reloadAfterStop(ours) {
                    guard Self.removePayload(from: ours) else { return completion(nil) }
                    self.system.save(ours) { error in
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

    /// The facts of the start whose failure the status stream sent last,
    /// once: `start_record` and `record_state` (StartWatch.failureFacts),
    /// `core`, the build the core carries in its diagnostics
    /// (TunnelIds.version), and `ne_error_code`, iOS's code for the last
    /// disconnect of our configuration (NEVPNConnectionError), 0 when iOS
    /// has none. Nil when no start of the app failed since the last
    /// connect began, or Dart took it already. Numbers and words only. Waits at most 2
    /// seconds for iOS's code. Runs on the main thread.
    func takeStartFailure(completion: @escaping ([String: Any]?) -> Void) {
        guard let facts = startFailure else { return completion(nil) }
        startFailure = nil
        guard let manager = manager else { return completion(facts) }
        var answered = false
        let finish: ([String: Any]) -> Void = { out in
            guard !answered else { return }
            answered = true
            completion(out)
        }
        system.lastDisconnectCode(manager) { code in
            var out = facts
            if let code = code { out["ne_error_code"] = code }
            finish(out)
        }
        system.after(2) { finish(facts) }
    }

    /// The facts with iOS's own code for the last disconnect of our
    /// configuration (NEVPNConnectionError, `ne_error_code`), 0 when iOS has
    /// none, and what the app knows of Connect On Demand at this end:
    ///
    /// - on_demand: 1 when it was on in iOS's saved configuration as the
    ///   app learned of the end, before any save of the app's since, else 0;
    /// - on_demand_wish: 1 when the app wants it on, else 0;
    /// - on_demand_save_error: iOS's error code of the last save of it that
    ///   failed, until a save works.
    ///
    /// `restarted` comes with the facts (StatusFlow). Numbers only, never an
    /// error's text. Waits at most 2 seconds. Runs on the main thread.
    private func withDisconnectCode(_ facts: [String: Any], _ completion: @escaping ([String: Any]?) -> Void) {
        var out = facts
        out["on_demand_wish"] = onDemandWanted ? 1 : 0
        if let code = onDemandKept.saveError { out["on_demand_save_error"] = code }
        var waiting = 2
        var answered = false
        let finish: (Bool) -> Void = { force in
            guard !answered, force || waiting == 0 else { return }
            answered = true
            completion(out)
        }
        whenOnDemandRead { [weak self] in
            if !answered, let on = self?.onDemandAtEnd { out["on_demand"] = on ? 1 : 0 }
            waiting -= 1
            finish(false)
        }
        if let manager = manager {
            system.lastDisconnectCode(manager) { code in
                if !answered, let code = code { out["ne_error_code"] = code }
                waiting -= 1
                finish(false)
            }
        } else {
            waiting -= 1
            finish(false)
        }
        system.after(2) { finish(true) }
    }

    /// Reads Connect On Demand as iOS holds it now, for the end the app has
    /// just learned of (onDemandAtEnd). It runs in the order of the writes,
    /// so before any save queued after it.
    private func readOnDemandAtEnd() {
        onDemandReads += 1
        write { [weak self] done in
            guard let self = self else { return done() }
            self.loadOurs { ours, _ in
                self.onDemandAtEnd = ours?.isOnDemandEnabled
                self.onDemandReads -= 1
                if self.onDemandReads == 0 {
                    let waiting = self.afterOnDemandRead
                    self.afterOnDemandRead = []
                    waiting.forEach { $0() }
                }
                done()
            }
        }
    }

    private func whenOnDemandRead(_ next: @escaping () -> Void) {
        if onDemandReads == 0 { next() } else { afterOnDemandRead.append(next) }
    }

    // MARK: - Connect On Demand

    /// Where a wish the app takes without a save comes from.
    enum WishSource {
        /// iOS's switch, read at the launch or a resume (OnDemand.launchWish).
        case iOS
        /// A start the app did not make reached connected: the extension
        /// turns Connect On Demand on for it (OnDemandSwitch), and the
        /// app's save would race the extension's.
        case startOutsideApp
    }

    /// Takes `wish` as the app's decision without saving it, because iOS
    /// holds it or the extension saves it. When it changes the kept wish, a
    /// save of the app's that failed no longer counts: that decision is
    /// older. A kept wish of nil, before the app's first decision, stays.
    private func takeWish(_ wish: Bool, from source: WishSource) {
        onDemandWanted = wish
        guard let kept = onDemandKept.wish, kept != wish else { return }
        onDemandKept.wish = wish
        onDemandKept.saveError = nil
        switch source {
        case .iOS:
            os_log("on demand wish %{public}ld from iOS", log: log, type: .default, wish ? 1 : 0)
        case .startOutsideApp:
            os_log("on demand wish 1 after a start outside the app", log: log, type: .default)
        }
    }

    /// Reads iOS's switch once the writes before it are done, takes it as
    /// the wish by the launch's rule (OnDemand.launchWish), then runs
    /// `next`. While a connect or disconnect of the app is under way, the
    /// wish is that one's and stays.
    private func readWishFromIOS(status: NEVPNStatus, then next: @escaping () -> Void) {
        write { [weak self] done in
            guard let self = self else { return done() }
            self.loadOurs { ours, _ in
                if let ours = ours, !self.appBusy {
                    let wish = OnDemand.launchWish(kept: self.onDemandKept.wish,
                                                   lastSaveFailed: self.onDemandKept.saveError != nil,
                                                   onInIOS: ours.isOnDemandEnabled, status: status)
                    self.takeWish(wish, from: .iOS)
                }
                done()
                next()
            }
        }
    }

    /// Takes the decision for `event` (OnDemand.wanted) and makes the
    /// configuration follow it, then runs `next`. An event that leaves it
    /// as it is runs `next` at once.
    ///
    /// A decision to turn it off gives up a restart that waits for its
    /// start (restartIfInternalStop): the person stopped a tunnel in
    /// Settings, or a start from outside the app failed, since the restart
    /// was decided.
    private func decideOnDemand(_ event: OnDemand.Event, then next: (() -> Void)? = nil) {
        guard let want = OnDemand.wanted(after: event) else {
            next?()
            return
        }
        onDemandWanted = want
        onDemandKept.wish = want
        os_log("on demand %{public}ld after event %{public}ld", log: log, type: .default, want ? 1 : 0, event.number)
        if !want, restart.waitsForStart { skipRestart(.notWanted) }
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
                guard let ours = ours, OnDemand.differs(ours, from: want) else {
                    // iOS holds the wish: a save of it that failed no
                    // longer counts (OnDemand.launchWish).
                    if ours != nil { self.onDemandKept.saveError = nil }
                    return finish()
                }
                OnDemand.set(ours, on: want)
                self.system.save(ours) { error in
                    if let error = error {
                        os_log("on demand save failed, code %{public}ld", log: self.log, type: .error,
                               (error as NSError).code)
                        self.onDemandKept.saveError = (error as NSError).code
                        return finish()
                    }
                    self.onDemandKept.saveError = nil
                    // Loaded again after the save, so the instance the app
                    // keeps holds what iOS saved.
                    self.system.reload(ours) { _ in
                        self.manager = ours
                        finish()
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
        system.loadOurs(done)
    }

    static func isOurs(_ manager: NEVPNManager?) -> Bool {
        TunnelIds.isOurs(manager)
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

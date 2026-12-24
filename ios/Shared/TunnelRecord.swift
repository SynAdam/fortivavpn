// The extension's record of its last start, in the app group's state.json,
// and the words both processes use for why a start failed or a tunnel went
// down (design section 2.8). Compiled into the app and the extension.

import Foundation

/// What the extension last did, as words and numbers only: never a link, an
/// address, a host, a config or an error text. The one exception is the
/// summary of the core's last crash, which the core makes without them.
/// The extension writes it, the app reads it.
struct TunnelRecord: Codable, Equatable {
    static let version = 1

    var v: Int = TunnelRecord.version
    /// When the start began, in Unix milliseconds. Tells one start from the
    /// next.
    var startId: Int64
    /// starting, running, failed or stopped.
    var state: String
    /// For a failed start: the step and the reason (StartFailure).
    var step: String?
    var reason: String?
    /// For a stopped tunnel: Android's word for why (StopReason), nil for a
    /// stop the person made, and iOS's own number for it
    /// (NEProviderStopReason), with when the stop reached the extension, in
    /// Unix milliseconds.
    var stopReason: String?
    var stopCode: Int?
    var stoppedMs: Int64?
    /// The extension's memory as iOS counts it (phys_footprint), at the last
    /// reading and its highest since the start, in MiB (design section
    /// 2.19), when that reading was taken, in Unix milliseconds, and how
    /// many seconds after it the next reading was due (FootprintPace).
    var footprintMiB: Double?
    var footprintPeakMiB: Double?
    var footprintMs: Int64?
    var footprintEverySeconds: Int?
    /// The Go runtime's heap in use in the extension, now and its highest
    /// since the start, in MiB, all the memory the Go runtime holds (heap,
    /// stacks and its own), and its goroutines now (the core's call
    /// "memory"). With the footprint they tell the core's share of it.
    var goHeapMiB: Double?
    var goHeapPeakMiB: Double?
    var goMiB: Double?
    var goroutines: Int?
    /// The core ended the extension's previous run with a crash.
    var lastCrash: Bool?
    /// That crash's short summary from the core's FortivaInit
    /// (engine.CrashSummary in windows/core): the trace's first line with
    /// every address, host, link, path and id taken out, and the Go
    /// function it stopped in, each at most 120 characters. The app sends
    /// them only while the backend's crash_summary switch is on.
    var lastCrashLine: String?
    var lastCrashFunc: String?
    /// The tunnel's own checks while the app was away (SelfCheck.swift):
    /// the last one's result word and when it was made, in Unix
    /// milliseconds, and for this tunnel the checks that fetched and the
    /// stalls among them.
    var selfCheck: String?
    var selfCheckMs: Int64?
    var selfChecks: Int?
    var selfStalls: Int?
    /// How many times this tunnel asked the core to free memory near iOS's
    /// limit (MemoryTrim), and how many connections those calls ended.
    var trims: Int?
    var trimClosed: Int?
    /// The core's TUN inbound at the last memory reading (the core's call
    /// "memory", issue #524): the TCP connections open through it, the SYNs
    /// it dropped at its limit of 224 at once (retries included), and the idle ones it
    /// ended by itself near that limit. The last two count from the
    /// tunnel's start.
    var tcpOpen: Int?
    var synRefused: Int?
    var limitClosed: Int?
    /// The time of the last write, in Unix milliseconds.
    var updatedMs: Int64

    enum CodingKeys: String, CodingKey {
        case v
        case startId = "start_id"
        case state
        case step
        case reason
        case stopReason = "stop_reason"
        case stopCode = "stop_code"
        case stoppedMs = "stopped_ms"
        case footprintMiB = "footprint_mib"
        case footprintPeakMiB = "footprint_peak_mib"
        case footprintMs = "footprint_ms"
        case footprintEverySeconds = "footprint_every_s"
        case goHeapMiB = "go_heap_mib"
        case goHeapPeakMiB = "go_heap_peak_mib"
        case goMiB = "go_mib"
        case goroutines
        case lastCrash = "last_crash"
        case lastCrashLine = "last_crash_line"
        case lastCrashFunc = "last_crash_func"
        case selfCheck = "self_check"
        case selfCheckMs = "self_check_ms"
        case selfChecks = "self_checks"
        case selfStalls = "self_stalls"
        case trims
        case trimClosed = "trim_closed"
        case tcpOpen = "tcp_open"
        case synRefused = "syn_refused"
        case limitClosed = "limit_closed"
        case updatedMs = "updated_ms"
    }

    enum State {
        static let starting = "starting"
        static let running = "running"
        static let failed = "failed"
        static let stopped = "stopped"
    }

    init(startId: Int64, state: String) {
        self.startId = startId
        self.state = state
        self.updatedMs = startId
    }

    /// The record with every word that is not a short lower-case word
    /// removed, so nothing else can reach the file or the app. The crash
    /// summary is cut to 120 characters, and goes when there was no crash.
    var checked: TunnelRecord {
        var out = self
        out.state = Self.word(state) ?? State.failed
        out.step = step.flatMap(Self.word)
        out.reason = reason.flatMap(Self.word)
        out.stopReason = stopReason.flatMap(Self.word)
        out.selfCheck = selfCheck.flatMap(Self.word)
        let crashed = lastCrash == true
        out.lastCrashLine = crashed ? lastCrashLine.flatMap(Self.crashSummary) : nil
        out.lastCrashFunc = crashed ? lastCrashFunc.flatMap(Self.crashSummary) : nil
        return out
    }

    /// A part of the core's crash summary, at most 120 characters, or nil
    /// when it is empty.
    static func crashSummary(_ text: String) -> String? {
        text.isEmpty ? nil : String(text.prefix(120))
    }

    /// A word as Dart accepts it in a status line
    /// (nativeStartFailure in lib/services/vpn_service.dart), or nil.
    static func word(_ text: String) -> String? {
        let pattern = "^[a-z][a-z0-9_]{0,31}$"
        return text.range(of: pattern, options: .regularExpression) == nil ? nil : text
    }

    static func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    /// The memory readings as the extension's tunnelStats carries them, for
    /// the app's log line, the trims (MemoryTrim) and the TUN inbound's
    /// counts. Numbers only; nil when there is no reading yet.
    var memory: [String: Any]? {
        var out: [String: Any] = [:]
        if let value = footprintMiB { out["footprint_mib"] = value }
        if let value = footprintPeakMiB { out["footprint_peak_mib"] = value }
        if let value = goHeapMiB { out["go_heap_mib"] = value }
        if let value = goHeapPeakMiB { out["go_heap_peak_mib"] = value }
        if let value = goMiB { out["go_mib"] = value }
        if let value = goroutines { out["goroutines"] = value }
        if let value = trims { out["trims"] = value }
        if let value = trimClosed { out["trim_closed"] = value }
        if let value = tcpOpen { out["tcp_open"] = value }
        if let value = synRefused { out["syn_refused"] = value }
        if let value = limitClosed { out["limit_closed"] = value }
        return out.isEmpty ? nil : out
    }

    /// Takes the core's answer to "trimMemory" ({closed, open}): one more
    /// trim, and the connections it ended.
    mutating func noteTrim(_ answer: [String: Any]?) {
        trims = (trims ?? 0) + 1
        let closed = (answer?["closed"] as? NSNumber)?.intValue ?? 0
        trimClosed = (trimClosed ?? 0) + max(0, closed)
    }

    /// Takes the core's answer to "memory" ({heap_mib, go_mib, goroutines,
    /// ...}). Answers whether the heap reached a new peak. The TUN
    /// inbound's counts come only while a tunnel is up, so a reading
    /// without them keeps the last.
    @discardableResult
    mutating func noteGoMemory(_ answer: [String: Any]) -> Bool {
        if let value = (answer["tcp_open"] as? NSNumber)?.intValue { tcpOpen = value }
        if let value = (answer["syn_refused"] as? NSNumber)?.intValue { synRefused = value }
        if let value = (answer["limit_closed"] as? NSNumber)?.intValue { limitClosed = value }
        guard let heap = (answer["heap_mib"] as? NSNumber)?.doubleValue else { return false }
        goHeapMiB = heap
        goMiB = (answer["go_mib"] as? NSNumber)?.doubleValue
        goroutines = (answer["goroutines"] as? NSNumber)?.intValue
        if heap > (goHeapPeakMiB ?? 0) {
            goHeapPeakMiB = heap
            return true
        }
        return false
    }
}

extension TunnelRecord {
    /// When the extension was last known to run: when iOS's stop reached
    /// it, or else the last write of the file.
    var lastAliveMs: Int64 { stoppedMs ?? updatedMs }

    /// The tunnel was up and ended with no stop from iOS: iOS ended the
    /// extension, for example for its memory, or the extension crashed.
    var endedWithoutStop: Bool { state == State.running && stopCode == nil }

    /// iOS stopped the tunnel for an internal error of its own
    /// (StopReason.internalError) after the tunnel was up. The extension
    /// reads its memory only once the tunnel is up, so a record with a
    /// reading was up. No person makes this stop.
    var internalStopWhileUp: Bool {
        state == State.stopped && stopCode == StopReason.internalError && footprintMs != nil
    }

    /// What the app sends with a drop about the tunnel this record is of
    /// (the channel's "tunnelEnd" and "tunnelEndAtLaunch"): numbers and the
    /// state word only, never the start id. Every age is counted to `now`,
    /// when the app learned that the tunnel had ended.
    ///
    /// - record_state: the state the extension last wrote. "running" means
    ///   it ended with no stop from iOS: a kill or a crash.
    /// - stop_code: iOS's NEProviderStopReason number, when iOS stopped it.
    /// - ran_s: from the start to the last sign of life (lastAliveMs).
    /// - alive_age_s: from that last sign of life to `now`.
    /// - footprint_age_s, footprint_every_s: the age of the last memory
    ///   reading, and how many seconds after it the next one was due.
    /// - the memory readings (`memory`), with `trims` and `trim_closed`
    ///   once the tunnel asked the core to free memory (MemoryTrim), and
    ///   the TUN inbound's `tcp_open`, `syn_refused` and `limit_closed`.
    func endFacts(now: Int64) -> [String: Any] {
        var out: [String: Any] = memory ?? [:]
        out["record_state"] = state
        if let code = stopCode { out["stop_code"] = code }
        out["ran_s"] = Self.seconds(lastAliveMs - startId)
        out["alive_age_s"] = Self.seconds(now - lastAliveMs)
        if let at = footprintMs { out["footprint_age_s"] = Self.seconds(now - at) }
        if let every = footprintEverySeconds { out["footprint_every_s"] = every }
        return out
    }

    /// Milliseconds as seconds to one decimal, never below zero (the phone's
    /// clock can move back).
    static func seconds(_ ms: Int64) -> Double {
        (Double(max(0, ms)) / 100).rounded() / 10
    }
}

/// How often the extension reads its memory (design section 2.19): every
/// 10 s, and every second once the footprint passes 30 MiB, until it falls
/// below 25 MiB or has stayed at or below 30 MiB for a minute. iOS ends the
/// extension above about 50 MiB without a stop, so near that limit the last
/// reading in state.json is at most about a second older than the end, and
/// a footprint that settles between 25 and 30 MiB does not keep the file
/// written every second.
struct FootprintPace: Equatable {
    static let slow = 10
    static let fast = 1
    static let fastAboveMiB = 30.0
    static let slowBelowMiB = 25.0
    /// At the fast pace, this many readings in a row at or below
    /// fastAboveMiB bring the slow pace back: a minute.
    static let calmReadings = 60
    /// At the slow pace a reading goes into state.json when it is a new peak
    /// or when this long has passed since the file was last written, so a
    /// steady tunnel does not write it every 10 seconds.
    static let writeEveryMs: Int64 = 30_000

    /// Seconds from one reading to the next.
    private(set) var every = FootprintPace.slow
    /// Readings in a row at or below fastAboveMiB at the fast pace.
    private var calm = 0

    /// Takes a reading, in MiB. Answers whether the pace changed.
    mutating func note(_ mib: Double) -> Bool {
        let before = every
        if mib > Self.fastAboveMiB {
            every = Self.fast
            calm = 0
        } else if mib < Self.slowBelowMiB {
            every = Self.slow
            calm = 0
        } else if every == Self.fast {
            calm += 1
            if calm >= Self.calmReadings {
                every = Self.slow
                calm = 0
            }
        }
        return every != before
    }

    /// Whether the reading just taken goes into state.json: every reading at
    /// the fast pace, a new peak, or a reading `writeEveryMs` or more after
    /// the last write.
    func writes(newPeak: Bool, sinceWriteMs: Int64) -> Bool {
        every == Self.fast || newPeak || sinceWriteMs >= Self.writeEveryMs
    }
}

/// When the extension asks the core to free memory (the core's call
/// "trimMemory", issue #524): at a reading above 42 MiB, and then at most
/// every 5 seconds while the readings stay above it. iOS ends the extension
/// above 50 MiB with no stop. The core then ends the TCP connections idle
/// longest and gives the memory the Go runtime does not use back to the
/// system, with a full collection. Above 30 MiB the footprint is read
/// every second (FootprintPace), so the first reading above the mark asks
/// at once.
///
/// A trim that closed nothing found no connection idle for 10 seconds.
/// After one, the next waits 10 seconds instead of 5, unless more
/// connections are open than at that trim, so busy connections above the
/// mark do not cost a full collection every 5 seconds.
struct MemoryTrim: Equatable {
    static let aboveMiB = 42.0
    static let everyMs: Int64 = 5_000
    static let quietEveryMs: Int64 = 10_000

    /// When it last asked, in Unix milliseconds.
    private(set) var lastMs: Int64?
    /// The connections open at the last trim, when it closed none.
    private(set) var quietOpen: Int?

    /// Whether a reading of `mib` at `now` asks the core to free memory,
    /// with `open` the TCP connections open at the last reading
    /// (TunnelRecord.tcpOpen), nil when unknown. When it does, the time is
    /// kept. A clock that moved back does not hold the next one up.
    mutating func due(_ mib: Double, open: Int? = nil, now: Int64) -> Bool {
        guard mib > Self.aboveMiB else { return false }
        if let last = lastMs, now >= last {
            var wait = Self.everyMs
            if let quiet = quietOpen, let open = open, open <= quiet { wait = Self.quietEveryMs }
            if now - last < wait { return false }
        }
        lastMs = now
        return true
    }

    /// Takes the core's answer to the trim `due` asked for: how many
    /// connections it closed, of how many open.
    mutating func took(closed: Int, open: Int) {
        quietOpen = closed > 0 ? nil : open
    }
}

/// Which trims (MemoryTrim) get a line among the extension's last 60
/// (LineRing), which diagnostics sends, so a footprint that stays above the
/// mark does not push out the stop, network, self check and peak lines
/// that explain a drop. A trim gets a line only when it closed a
/// connection, at most one a minute and 10 a start. The unified log gets
/// every trim, and the record counts them all (trims, trim_closed).
struct TrimLines: Equatable {
    static let everyMs: Int64 = 60_000
    static let most = 10

    /// The lines written since the start.
    private(set) var written = 0
    /// When the last was written, in Unix milliseconds.
    private(set) var lastMs: Int64?

    /// Whether a trim at `now` that closed `closed` connections gets a
    /// line. When it does, the line is counted. A clock that moved back
    /// does not hold the next one up.
    mutating func writes(closed: Int, now: Int64) -> Bool {
        guard closed > 0, written < Self.most else { return false }
        if let last = lastMs, now >= last, now - last < Self.everyMs { return false }
        written += 1
        lastMs = now
        return true
    }
}

/// Where a start failed, as `failed:<step>:<reason>` (design section 2.8).
struct StartFailure: Equatable {
    let step: String
    let reason: String

    /// The payload is missing or unreadable.
    static let badProfile = StartFailure(step: "session", reason: "bad_profile")
    /// The config builder refused the request.
    static let configError = StartFailure(step: "core", reason: "config_error")
    /// The core did not start.
    static let startupFailed = StartFailure(step: "core", reason: "startup_failed")
    /// The core could not verify the connection.
    static let verifyFailed = StartFailure(step: "core", reason: "verify_failed")
    /// setTunnelNetworkSettings failed.
    static let establishError = StartFailure(step: "interface", reason: "establish_error")
    /// No utun file descriptor.
    static let fdNotSent = StartFailure(step: "interface", reason: "fd_not_sent")
    /// The TUN inbound did not start.
    static let startError = StartFailure(step: "core", reason: "start_error")
    /// The extension ended during its start with nothing written: a crash,
    /// or iOS ended it.
    static let ended = StartFailure(step: "session", reason: "ended")

    /// The status line the app sends.
    var line: String { "failed:\(step):\(reason)" }

    /// The failure for the core's reason in a failed status
    /// (engine.ReasonConfig and the rest in windows/core/internal/engine).
    static func fromCore(reason: String?) -> StartFailure {
        switch reason {
        case "config": return .configError
        case "verify": return .verifyFailed
        case "adapter": return .startError
        default: return .startupFailed
        }
    }

    /// The failure for an error answer of "prepare": a request the core
    /// cannot read is a config error, anything else a core that did not
    /// start.
    static func fromPrepareError(code: String?) -> StartFailure {
        switch code {
        case CoreCode.badRequest, CoreCode.invalidLink: return .configError
        default: return .startupFailed
        }
    }
}

/// Android's words for why a tunnel went down, from iOS's stop reason
/// (NEProviderStopReason). Read by number, so a reason newer than the SDK
/// still maps. Many numbers share the word killed, so a drop also carries
/// the number itself (TunnelRecord.endFacts, stop_code).
enum StopReason {
    static let revoked = "revoked"
    static let replaced = "replaced"
    static let networkLost = "network_lost"
    static let killed = "killed"

    /// NEProviderStopReason.internalError: an internal error of
    /// NetworkExtension. A number here, because that case of the enum is
    /// iOS 18.1 or later and the app runs from iOS 17.
    static let internalError = 17

    /// Nil for a stop the person made. The raw numbers are
    /// NEProviderStopReason's.
    static func word(rawValue: Int) -> String? {
        switch rawValue {
        case 1: return nil                      // userInitiated
        case 3, 4: return networkLost           // noNetworkAvailable, unrecoverableNetworkChange
        case 5, 9, 10, 12, 13: return revoked   // providerDisabled, configurationDisabled, configurationRemoved, userLogout, userSwitch
        case 11: return replaced                // superceded
        default: return killed
        }
    }

    /// Whether the extension turns Connect On Demand off as it stops
    /// (OnDemandSwitch): only at a stop the person made (userInitiated).
    /// Other stops leave it as it is: a lost network keeps it on, so the
    /// tunnel comes back with the network, and the app decides the rest
    /// when it runs (OnDemand.wanted).
    ///
    /// The app's own stops are userInitiated too, and the app turns
    /// Connect On Demand off before each of them, so the extension finds it
    /// off and saves nothing. It finds it on after a stop from outside the
    /// app, or after an app stop whose save of it failed.
    static func turnsOnDemandOff(stopCode: Int) -> Bool {
        stopCode == 1
    }

    /// How long a stop waits for that save before it ends anyway.
    static let onDemandSaveWait: TimeInterval = 3
}

/// state.json in the app group.
enum TunnelRecordStore {
    static let fileName = "state.json"
    /// What the old extension left in the app group: the full link and
    /// config, and the core's access log. Deleted on the first start of this
    /// build.
    static let oldFiles = ["tunnel_debug.log", "xray.log", "ping_config.json"]

    static var url: URL? { TunnelIds.groupFolder?.appendingPathComponent(fileName) }

    static func read(from url: URL? = TunnelRecordStore.url) -> TunnelRecord? {
        guard let url = url, let data = try? Data(contentsOf: url) else { return nil }
        guard let record = try? JSONDecoder().decode(TunnelRecord.self, from: data),
              record.v == TunnelRecord.version else {
            return nil
        }
        return record.checked
    }

    /// Writes the record. With `stamp`, its time of last write is now;
    /// without, the record keeps its own, as a copy of an older record must.
    @discardableResult
    static func write(_ record: TunnelRecord, to url: URL? = TunnelRecordStore.url, stamp: Bool = true) -> Bool {
        guard let url = url else { return false }
        var record = record.checked
        if stamp { record.updatedMs = TunnelRecord.nowMs() }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(record) else { return false }
        do {
            try data.write(to: url, options: [.atomic])
            return true
        } catch {
            return false
        }
    }

    /// Deletes the old builds' files from the app group.
    static func removeOldFiles(in folder: URL? = TunnelIds.groupFolder) {
        guard let folder = folder else { return }
        for name in oldFiles {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }
}

/// The records of tunnels that ended with no stop and that a later start
/// replaced in state.json before the app reported them: iOS's Connect On
/// Demand starts the tunnel again after iOS ends the extension, and the new
/// start writes its own record. Each is a file of its own in the app group,
/// `ended-<start id>.json`. Only the extension writes one, when a start
/// finds the last record ended with no stop; only the app deletes one, once
/// it has reported that end. So neither process rewrites a file the other
/// writes.
enum TunnelEndStore {
    static let prefix = "ended-"
    /// The most kept. A phone that piles up more ends than this before the
    /// app runs again loses the oldest.
    static let limit = 10

    static var folder: URL? { TunnelIds.groupFolder }

    /// Whether a start that found `record` in state.json keeps it: a
    /// tunnel that ended with no stop since the phone last started. A
    /// tunnel last alive before the boot was up when the phone went off,
    /// and iOS did not end it on its own.
    static func keeps(_ record: TunnelRecord?, bootMs: Int64?) -> Bool {
        guard let record = record, record.endedWithoutStop else { return false }
        if let boot = bootMs, record.lastAliveMs < boot { return false }
        return true
    }

    /// Writes the record into its own file, then deletes the oldest files
    /// beyond `limit`.
    @discardableResult
    static func keep(_ record: TunnelRecord, in folder: URL? = TunnelEndStore.folder) -> Bool {
        guard let folder = folder else { return false }
        let url = folder.appendingPathComponent("\(prefix)\(record.startId).json")
        guard TunnelRecordStore.write(record, to: url, stamp: false) else { return false }
        let kept = all(in: folder)
        for old in kept.dropLast(limit) { remove(old.startId, in: folder) }
        return true
    }

    /// Every record kept, oldest start first.
    static func all(in folder: URL? = TunnelEndStore.folder) -> [TunnelRecord] {
        guard let folder = folder,
              let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else {
            return []
        }
        let records = names
            .filter { $0.hasPrefix(prefix) && $0.hasSuffix(".json") }
            .compactMap { TunnelRecordStore.read(from: folder.appendingPathComponent($0)) }
        return records.sorted { $0.startId < $1.startId }
    }

    static func remove(_ startId: Int64, in folder: URL? = TunnelEndStore.folder) {
        guard let folder = folder else { return }
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("\(prefix)\(startId).json"))
    }
}

/// When the phone last started, from iOS's kern.boottime.
enum BootTime {
    /// In Unix milliseconds, or nil when iOS does not answer. Read on the
    /// phone only: nothing read from it is sent.
    static func ms() -> Int64? {
        var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        var boot = timeval()
        var size = MemoryLayout<timeval>.stride
        guard sysctl(&mib, u_int(mib.count), &boot, &size, nil, 0) == 0, boot.tv_sec > 0 else { return nil }
        return Int64(boot.tv_sec) * 1000 + Int64(boot.tv_usec) / 1000
    }
}

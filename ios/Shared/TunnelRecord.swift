// The extension's record of its last start, in the app group's state.json,
// and the words both processes use for why a start failed or a tunnel went
// down (design section 2.8). Compiled into the app and the extension.

import Foundation

/// What the extension last did, as words and numbers only: never a link, an
/// address, a host, a config or an error text. The extension writes it, the
/// app reads it.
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
    /// stop the person made, and iOS's own number for it.
    var stopReason: String?
    var stopCode: Int?
    /// The extension's memory as iOS counts it (phys_footprint), now and its
    /// highest since the start, in MiB (design section 2.19).
    var footprintMiB: Double?
    var footprintPeakMiB: Double?
    /// The Go runtime's heap in use in the extension, now and its highest
    /// since the start, in MiB, and its goroutines now (the core's call
    /// "memory"). With the footprint they tell the core's share of it.
    var goHeapMiB: Double?
    var goHeapPeakMiB: Double?
    var goroutines: Int?
    /// The core ended the extension's previous run with a crash.
    var lastCrash: Bool?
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
        case footprintMiB = "footprint_mib"
        case footprintPeakMiB = "footprint_peak_mib"
        case goHeapMiB = "go_heap_mib"
        case goHeapPeakMiB = "go_heap_peak_mib"
        case goroutines
        case lastCrash = "last_crash"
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
    /// removed, so nothing else can reach the file or the app.
    var checked: TunnelRecord {
        var out = self
        out.state = Self.word(state) ?? State.failed
        out.step = step.flatMap(Self.word)
        out.reason = reason.flatMap(Self.word)
        out.stopReason = stopReason.flatMap(Self.word)
        return out
    }

    /// A word as Dart accepts it in a status line
    /// (nativeStartFailure in lib/services/vpn_service.dart), or nil.
    static func word(_ text: String) -> String? {
        let pattern = "^[a-z][a-z0-9_]{0,31}$"
        return text.range(of: pattern, options: .regularExpression) == nil ? nil : text
    }

    static func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    /// The memory readings as the extension's tunnelStats carries them, for
    /// the app's log line. Numbers only; nil when there is no reading yet.
    var memory: [String: Any]? {
        var out: [String: Any] = [:]
        if let value = footprintMiB { out["footprint_mib"] = value }
        if let value = footprintPeakMiB { out["footprint_peak_mib"] = value }
        if let value = goHeapMiB { out["go_heap_mib"] = value }
        if let value = goHeapPeakMiB { out["go_heap_peak_mib"] = value }
        if let value = goroutines { out["goroutines"] = value }
        return out.isEmpty ? nil : out
    }

    /// Takes the core's answer to "memory" ({heap_mib, goroutines, ...}).
    /// Answers whether the heap reached a new peak.
    @discardableResult
    mutating func noteGoMemory(_ answer: [String: Any]) -> Bool {
        guard let heap = (answer["heap_mib"] as? NSNumber)?.doubleValue else { return false }
        goHeapMiB = heap
        goroutines = (answer["goroutines"] as? NSNumber)?.intValue
        if heap > (goHeapPeakMiB ?? 0) {
            goHeapPeakMiB = heap
            return true
        }
        return false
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
    /// No door answered the check fetch.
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
/// still maps.
enum StopReason {
    static let revoked = "revoked"
    static let replaced = "replaced"
    static let networkLost = "network_lost"
    static let killed = "killed"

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

    @discardableResult
    static func write(_ record: TunnelRecord, to url: URL? = TunnelRecordStore.url) -> Bool {
        guard let url = url else { return false }
        var record = record.checked
        record.updatedMs = TunnelRecord.nowMs()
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

// The packet tunnel extension. It runs the tunnel with FortivaCore, the
// shared Go core (windows/core), and keeps only what needs Apple's
// NetworkExtension API: start and stop, the interface's addresses, routes
// and resolvers, the utun descriptor, path changes and the record in the
// app group (design sections 2.3 and 2.7 to 2.19).
//
// Nothing here logs or writes a link, an address, a host, a config or an
// error text. The unified log gets fixed words and numbers, and state.json
// gets words and numbers (TunnelRecord). The fixed lines and their
// numbers, which iOS shows in full, let Console.app and ios/device-kit
// follow the tunnel's starts and stops on a device.

import Foundation
import Network
import NetworkExtension
import os.log

final class PacketTunnelProvider: NEPacketTunnelProvider {
    private let log = OSLog(subsystem: "com.example.fortivavpn.tunnel-ext", category: "tunnel")
    private let core: CoreCalling = FortivaCoreBridge.shared
    /// Starts, stops and path changes run here in order. FortivaCore's
    /// calls block, and NetworkExtension calls the provider on its own
    /// queue, which must not wait on them.
    private let work = DispatchQueue(label: "com.example.fortivavpn.tunnel-ext.work")
    /// The app's messages (counters, diagnostics) run here, so a read does
    /// not wait behind a start.
    private let messages = DispatchQueue(label: "com.example.fortivavpn.tunnel-ext.messages", attributes: .concurrent)

    private var record = TunnelRecord(startId: 0, state: TunnelRecord.State.stopped)
    private var path: PhysicalPath?
    private var footprintTimer: DispatchSourceTimer?
    /// Whether a tunnel is up. Read and written on `work` only.
    private var running = false
    /// NetworkExtension asked for a stop since the current start began.
    /// Guarded by `recordLock`, because the stop sets it at once, off `work`.
    private var stopRequested = false
    private let recordLock = NSLock()
    /// The NAT64 prefixes across readings, the prefixes last sent to the
    /// core, and a number moved on by each reading, so a second reading of
    /// an older path is dropped. All on `work` only.
    private var nat64 = Nat64Memory()
    private var nat64Sent: [String] = []
    private var nat64Reading = 0

    /// The extension's own lines, fixed words and numbers, for the
    /// diagnostics the app sends with a failure.
    private let lines = LineRing(capacity: 60)

    /// The core's memory settings in the extension (design section 2.19):
    /// iOS ends a packet tunnel extension above 50 MiB.
    static let memoryLimitMiB = 30
    static let gcPercent = 10
    /// How often the footprint is read.
    static let footprintEvery: TimeInterval = 10
    /// How long after a NAT64 reading that found no prefix it is read again.
    static let nat64ReadAgainAfter: TimeInterval = 3

    // MARK: - Start

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        // Cleared here, before `work` runs the start, so a stop that comes
        // while the start waits on `work` still counts.
        recordLock.lock()
        stopRequested = false
        recordLock.unlock()
        work.async { self.start(completionHandler) }
    }

    private func start(_ done: @escaping (Error?) -> Void) {
        TunnelRecordStore.removeOldFiles()
        updateRecord { $0 = TunnelRecord(startId: TunnelRecord.nowMs(), state: TunnelRecord.State.starting) }
        note("start")
        os_log("start", log: log, type: .default)

        guard let protocolConfig = protocolConfiguration as? NETunnelProviderProtocol,
              let payload = TunnelPayload(providerConfiguration: protocolConfig.providerConfiguration) else {
            return fail(.badProfile, done)
        }

        let assets = Bundle.main.resourcePath ?? ""
        let initAnswer = core.initialize([
            "process": "extension",
            "stateDir": TunnelIds.privateFolder("FortivaCore").path,
            "assetDir": assets,
            "memoryLimitMiB": Self.memoryLimitMiB,
            "gcPercent": Self.gcPercent,
            "version": TunnelIds.version,
        ])
        guard initAnswer.ok else {
            return fail(.startupFailed, done)
        }
        if initAnswer.map?["lastCrash"] as? Bool == true {
            updateRecord { $0.lastCrash = true }
            note("the core ended the last run with a crash")
        }

        // The network's facts before the doors are dialled: on an IPv6-only
        // network with NAT64, IPv4 door addresses go through its prefix.
        let monitor = PhysicalPath(label: "com.example.fortivavpn.tunnel-ext.path")
        monitor.onChange = { [weak self] path in self?.work.async { self?.pathChanged(path) } }
        path = monitor
        let nat64 = applyNat64(monitor.current(wait: 2))
        if nat64["ipv4"] as? Bool == false {
            note("ipv6-only network")
            os_log("ipv6-only network", log: log, type: .default)
        }

        // A stop that came since startTunnel: the core's stop found no
        // attempt to end, so a prepare now would run its whole course.
        if isStopRequested { return endReplaced(done) }
        let prepared = core.call("prepare", payload.coreRequest)
        if !prepared.ok {
            if prepared.code == CoreCode.notConnected {
                // A stop or another start replaced this one meanwhile.
                note("start replaced")
                updateRecord { $0.state = TunnelRecord.State.stopped }
                return done(NEVPNError(.connectionFailed))
            }
            return fail(.fromPrepareError(code: prepared.code), done)
        }
        let state = prepared.map?["state"] as? String
        if state != "connecting" {
            return fail(.fromCore(reason: prepared.map?["reason"] as? String), done)
        }
        let doors = prepared.map?["doors"] as? Int ?? 1
        note("doors ready: \(doors)")
        os_log("doors ready: %ld", log: log, type: .default, doors)

        // A stop that came while the doors were made: the interface is not
        // set up for a tunnel that is already stopping.
        if isStopRequested {
            _ = core.call("stop", nil)
            return endReplaced(done)
        }
        setTunnelNetworkSettings(payload.networkSettings) { [weak self] error in
            guard let self = self else { return }
            self.work.async { self.attach(error: error, done) }
        }
    }

    private func attach(error: Error?, _ done: @escaping (Error?) -> Void) {
        if isStopRequested {
            // The stop came while iOS set the interface up. The core has
            // stopped already, so the attach would fail; that failure is not
            // the start's, and the stop writes the record.
            _ = core.call("stop", nil)
            return endReplaced(done)
        }
        if error != nil {
            _ = core.call("stop", nil)
            return fail(.establishError, done)
        }
        guard let fd = Self.utunDescriptor() else {
            _ = core.call("stop", nil)
            return fail(.fdNotSent, done)
        }
        let attached = core.attachTun(fd)
        guard attached.ok else {
            _ = core.call("stop", nil)
            // A stop that came after the check above ended the prepared
            // tunnel before the attach took it (NOT_CONNECTED). That is the
            // stop's end, not a failure of the core.
            if isStopRequested { return endReplaced(done) }
            return fail(.startError, done)
        }
        updateRecord { $0.state = TunnelRecord.State.running }
        running = true
        note("connected")
        os_log("connected", log: log, type: .default)
        startFootprint()
        done(nil)
    }

    /// Ends a start that a stop replaced. The stop, queued on `work` behind
    /// this start, writes the record with iOS's reason.
    private func endReplaced(_ done: @escaping (Error?) -> Void) {
        stopWatching()
        note("start replaced")
        done(NEVPNError(.connectionFailed))
    }

    /// Ends a start: the record says why, then the start fails.
    private func fail(_ failure: StartFailure, _ done: @escaping (Error?) -> Void) {
        updateRecord {
            $0.state = TunnelRecord.State.failed
            $0.step = failure.step
            $0.reason = failure.reason
        }
        note("start failed: \(failure.step) \(failure.reason)")
        os_log("start failed", log: log, type: .error)
        stopWatching()
        done(NEVPNError(.connectionFailed))
    }

    /// The utun descriptor NetworkExtension made for this tunnel: the one
    /// socket whose control name is a utun interface.
    static func utunDescriptor() -> Int32? {
        // SYSPROTO_CONTROL and UTUN_OPT_IFNAME, which the iOS SDK does not
        // export.
        let sysprotoControl: Int32 = 2
        let utunOptIfname: Int32 = 2
        var name = [CChar](repeating: 0, count: Int(IFNAMSIZ))
        for fd: Int32 in 0...1024 {
            var length = socklen_t(name.count)
            if getsockopt(fd, sysprotoControl, utunOptIfname, &name, &length) == 0,
               String(cString: name).hasPrefix("utun") {
                return fd
            }
        }
        return nil
    }

    // MARK: - Stop

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        // A start can wait more than 8 seconds in "prepare" on `work`. The
        // core's stop ends it at once (prepare then answers NOT_CONNECTED),
        // so the stop below does not wait behind the whole start.
        recordLock.lock()
        stopRequested = true
        recordLock.unlock()
        messages.async { _ = self.core.call("stop", nil) }
        work.async {
            let word = StopReason.word(rawValue: reason.rawValue)
            self.updateRecord {
                $0.stopCode = reason.rawValue
                // A start that failed keeps its step and reason: the app
                // reports that failure, not the stop that followed it.
                guard $0.state != TunnelRecord.State.failed else { return }
                $0.state = TunnelRecord.State.stopped
                $0.stopReason = word
            }
            self.note("stop \(reason.rawValue)")
            os_log("stop %ld", log: self.log, type: .default, reason.rawValue)
            self.stopWatching()
            _ = self.core.call("stop", nil)
            completionHandler()
        }
    }

    private func stopWatching() {
        running = false
        footprintTimer?.cancel()
        footprintTimer = nil
        path?.cancel()
        path = nil
    }

    // MARK: - Path changes, sleep and wake

    /// A new network: its NAT64 facts, then the door group measures every
    /// door again (engine.NetworkChanged).
    private func pathChanged(_ newPath: Network.NWPath) {
        guard running, newPath.status == .satisfied else { return }
        _ = applyNat64(newPath)
        _ = core.call("networkChanged", nil)
        note("network changed: \(PhysicalPath.networkName(newPath))")
        os_log("network changed", log: log, type: .default)
    }

    /// Tells the core the network's NAT64 facts for a path and answers the
    /// parameters sent. When an IPv6-only network's reading found no prefix,
    /// the core gets the last one read or the well-known one
    /// (Nat64Memory), so IPv4 door addresses stay reachable, and the
    /// reading runs once more a moment later.
    private func applyNat64(_ newPath: Network.NWPath?) -> [String: Any] {
        nat64Reading += 1
        let reading = nat64Reading
        let params = nat64.params(newPath)
        sendNat64(params)
        if nat64.guessed {
            note("nat64 prefix not read")
            work.asyncAfter(deadline: .now() + Self.nat64ReadAgainAfter) { [weak self] in
                self?.readNat64Again(reading)
            }
        }
        return params
    }

    /// The second reading, unless the path changed or the tunnel stopped
    /// since. A prefix found now replaces the one guessed, and the doors
    /// are measured again through it.
    private func readNat64Again(_ reading: Int) {
        guard reading == nat64Reading, let monitor = path, let current = monitor.current() else { return }
        let params = nat64.params(current)
        guard !nat64.guessed, (params["prefixes"] as? [String] ?? []) != nat64Sent else { return }
        sendNat64(params)
        note("nat64 prefix read again")
        if running { _ = core.call("networkChanged", nil) }
    }

    private func sendNat64(_ params: [String: Any]) {
        _ = core.call("setNat64", params)
        nat64Sent = params["prefixes"] as? [String] ?? []
    }

    override func sleep(completionHandler: @escaping () -> Void) {
        os_log("sleep", log: log, type: .default)
        completionHandler()
    }

    override func wake() {
        os_log("wake", log: log, type: .default)
        work.async {
            guard self.running else { return }
            _ = self.core.call("networkChanged", nil)
        }
    }

    // MARK: - Messages from the app

    /// The app's calls that the extension answers: `{"v":1,"method":...,
    /// "params":...}`, answered in the core's framing. Only reads pass;
    /// starting and stopping go through NetworkExtension.
    static let appCalls: Set<String> = ["tunnelStats", "diagnostics", "status", "logs"]

    override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)?) {
        messages.async {
            completionHandler?(self.answer(messageData))
        }
    }

    private func answer(_ data: Data) -> Data? {
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let request = object as? [String: Any],
              let method = request["method"] as? String,
              Self.appCalls.contains(method) else {
            return Self.encode(["ok": false, "error": ["code": CoreCode.badRequest, "message": "unknown call"]])
        }
        let answer = core.call(method, request["params"] as? [String: Any])
        var result: Any? = answer.result
        if answer.ok, method == "tunnelStats", var map = answer.map, let memory = currentRecord().memory {
            // The memory readings, for the app's log line (design PR 14).
            // The app keeps them on the phone.
            map["memory"] = memory
            result = map
        }
        if answer.ok, method == "diagnostics", var map = answer.map {
            let current = currentRecord()
            map["footprint_mib"] = current.footprintMiB
            map["footprint_peak_mib"] = current.footprintPeakMiB
            if let tail = map["core_log"] as? String {
                map["core_log"] = ([tail] + lines.all()).joined(separator: "\n")
            }
            result = map
        }
        var out: [String: Any] = ["ok": answer.ok]
        if answer.ok {
            out["result"] = result ?? NSNull()
        } else {
            out["error"] = ["code": answer.code ?? CoreCode.internal, "message": answer.message ?? ""]
        }
        return Self.encode(out)
    }

    private static func encode(_ object: [String: Any]) -> Data? {
        guard JSONSerialization.isValidJSONObject(object) else { return nil }
        return try? JSONSerialization.data(withJSONObject: object)
    }

    // MARK: - Footprint (design section 2.19)

    private func startFootprint() {
        readFootprint()
        readGoMemory()
        let timer = DispatchSource.makeTimerSource(queue: work)
        timer.schedule(deadline: .now() + Self.footprintEvery, repeating: Self.footprintEvery)
        timer.setEventHandler { [weak self] in
            self?.readFootprint()
            self?.readGoMemory()
        }
        timer.resume()
        footprintTimer = timer
    }

    /// Reads the footprint. state.json is written only when the peak rises,
    /// so a steady tunnel does not write the file every 10 seconds; the
    /// current reading goes out with diagnostics.
    private func readFootprint() {
        guard let now = Footprint.mib() else { return }
        var newPeak = false
        recordLock.lock()
        record.footprintMiB = now
        if now > (record.footprintPeakMiB ?? 0) {
            record.footprintPeakMiB = now
            newPeak = true
        }
        let copy = record
        recordLock.unlock()
        if newPeak {
            TunnelRecordStore.write(copy)
            note("footprint peak \(now) MiB")
        }
    }

    /// Reads the Go runtime's share with the footprint (design PR 14): the
    /// heap in use and the goroutines, from the core's call "memory". Each
    /// reading goes to the unified log as numbers, which is how the device
    /// memory test reads the core's part of the footprint over time.
    /// state.json is written when the heap reaches a new peak.
    private func readGoMemory() {
        let answer = core.call("memory", nil)
        guard answer.ok, let memory = answer.map else { return }
        recordLock.lock()
        let newPeak = record.noteGoMemory(memory)
        let copy = record
        recordLock.unlock()
        guard let heap = copy.goHeapMiB else { return }
        os_log("go heap %{public}.1f MiB, peak %{public}.1f MiB, goroutines %{public}ld", log: log, type: .default,
               heap, copy.goHeapPeakMiB ?? heap, copy.goroutines ?? 0)
        if newPeak {
            TunnelRecordStore.write(copy)
            note("go heap peak \(heap) MiB, goroutines \(copy.goroutines ?? 0)")
        }
    }

    // MARK: - Record and lines

    private func updateRecord(_ change: (inout TunnelRecord) -> Void) {
        recordLock.lock()
        change(&record)
        let copy = record
        recordLock.unlock()
        TunnelRecordStore.write(copy)
    }

    private var isStopRequested: Bool {
        recordLock.lock()
        defer { recordLock.unlock() }
        return stopRequested
    }

    private func currentRecord() -> TunnelRecord {
        recordLock.lock()
        defer { recordLock.unlock() }
        return record
    }

    /// A line of fixed words and numbers.
    private func note(_ line: String) {
        lines.add("[extension] \(line)")
    }
}

/// The last lines, oldest first.
final class LineRing {
    private let capacity: Int
    private var lines: [String] = []
    private let lock = NSLock()

    init(capacity: Int) { self.capacity = capacity }

    func add(_ line: String) {
        lock.lock()
        defer { lock.unlock() }
        let stamp = ISO8601DateFormatter().string(from: Date())
        lines.append("\(stamp) \(line)")
        if lines.count > capacity { lines.removeFirst(lines.count - capacity) }
    }

    func all() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return lines
    }
}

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
    /// Calls the core's selfCheck (design PR 19) on a queue of its own: a
    /// check that fetches takes up to about 35 seconds, and must not hold
    /// up a stop or a path change on `work`.
    private let selfCheckTimer = SelfCheckTimer(
        queue: DispatchQueue(label: "com.example.fortivavpn.tunnel-ext.checks", qos: .utility)
    )
    /// Whether the phone's own path is usable, for selfCheck. Guarded by
    /// `recordLock`.
    private var online = true

    private var record = TunnelRecord(startId: 0, state: TunnelRecord.State.stopped)
    private var path: PhysicalPath?
    private var footprintTimer: DispatchSourceTimer?
    /// How often the memory is read, on `work` only.
    private var pace = FootprintPace()
    /// When the core is asked to free memory, and which of those asks get
    /// a line, on `work` only.
    private var trim = MemoryTrim()
    private var trimLines = TrimLines()
    /// The peaks last written to the lines, so a footprint that climbs at
    /// the fast pace does not fill them. On `work` only.
    private var notedPeaks = (footprint: 0.0, goHeap: 0.0)
    /// When state.json was last written. Guarded by `recordLock`.
    private var savedMs: Int64 = 0
    /// Whether a tunnel is up. Read and written on `work` only.
    private var running = false
    /// NetworkExtension asked for a stop since the current start began.
    /// Guarded by `recordLock`, because the stop sets it at once, off `work`.
    private var stopRequested = false
    /// Moved on by each start and stop, and by a stop whose wait for its
    /// Connect On Demand save ran out. A save begun for an earlier one is
    /// dropped (OnDemandSwitch's isCurrent). Guarded by `recordLock`.
    private var onDemandTurn = 0
    /// The turn the start under way took in startTunnel, when it was made
    /// outside the app, so Connect On Demand goes on once it is connected
    /// (StartSource). Nil for the app's own starts. On `work` only.
    private var outsideStartTurn: Int?
    /// The Connect On Demand saves, one at a time, so a stop's load reads
    /// what a start's save left.
    private let onDemandLine = OnDemandLine()
    private let recordLock = NSLock()
    /// The NAT64 prefixes across readings, the prefixes last sent to the
    /// core, and a number moved on by each reading, so a second reading of
    /// an older path is dropped. All on `work` only.
    private var nat64 = Nat64Memory()
    private var nat64Sent: [String] = []
    private var nat64Reading = 0
    /// Which paths do the network-change work, from the path at start
    /// (PathWork). On `work` only.
    private var pathWork = PathWork(first: nil)

    /// The extension's own lines, fixed words and numbers, for the
    /// diagnostics the app sends with a failure.
    private let lines = LineRing(capacity: 60)

    /// The core's memory settings in the extension (design section 2.19):
    /// iOS ends a packet tunnel extension above 50 MiB. How often the
    /// footprint is read is FootprintPace.
    static let memoryLimitMiB = 30
    static let gcPercent = 10
    /// A new peak goes to the lines when it is this much above the last one
    /// written there.
    static let peakNoteStepMiB = 1.0
    /// How long after a NAT64 reading that found no prefix it is read again.
    static let nat64ReadAgainAfter: TimeInterval = 3

    // MARK: - Start

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        // Cleared here, before `work` runs the start, so a stop that comes
        // while the start waits on `work` still counts.
        recordLock.lock()
        stopRequested = false
        onDemandTurn += 1
        let turn = onDemandTurn
        recordLock.unlock()
        // The turn is taken here, so a stop at any point after this one
        // drops the start's save.
        let outsideTurn = StartSource.turnsOnDemandOn(options: options) ? turn : nil
        selfCheckTimer.onFire = { [weak self] in self?.selfCheck() }
        selfCheckTimer.onCancel = { [weak self] in self?.endSelfCheck() }
        work.async { self.start(outsideTurn: outsideTurn, completionHandler) }
    }

    private func start(outsideTurn: Int?, _ done: @escaping (Error?) -> Void) {
        outsideStartTurn = outsideTurn
        TunnelRecordStore.removeOldFiles()
        // The last tunnel ended with no stop, and this start, for example
        // one iOS made on demand, takes its place in state.json: its record
        // is kept, so the app still reports that end.
        let before = TunnelRecordStore.read()
        if TunnelEndStore.keeps(before, bootMs: BootTime.ms()), let before = before {
            TunnelEndStore.keep(before)
            note("kept the end of the last start")
            os_log("kept the end of the last start", log: log, type: .default)
        }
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
            // The crash's summary goes in the record only, never in a
            // note: the app sends the notes whatever the backend's
            // crash_summary switch says.
            let line = initAnswer.map?["lastCrashLine"] as? String
            let fn = initAnswer.map?["lastCrashFunc"] as? String
            updateRecord {
                $0.lastCrash = true
                $0.lastCrashLine = line
                $0.lastCrashFunc = fn
            }
            note("the core ended the last run with a crash")
        }

        // The network's NAT64 facts go to the core before prepare: on an
        // IPv6-only network, IPv4 addresses are reached through its prefix.
        let monitor = PhysicalPath(label: "com.example.fortivavpn.tunnel-ext.path")
        monitor.onChange = { [weak self] path in self?.work.async { self?.pathChanged(path) } }
        path = monitor
        let firstPath = monitor.current(wait: 2)
        pathWork = PathWork(first: firstPath.map { PathKey($0) })
        setOnline(firstPath.map { $0.status == .satisfied } ?? true)
        let nat64 = applyNat64(firstPath)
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

        // A stop that came during prepare: the interface is not set up for
        // a tunnel that is already stopping.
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
        // Not over a stop that came after the check above: that record must
        // keep saying stopped, or the app would take it for a kill.
        updateRecord { if $0.stoppedMs == nil { $0.state = TunnelRecord.State.running } }
        running = true
        note("connected")
        os_log("connected", log: log, type: .default)
        startFootprint()
        selfCheckTimer.start()
        done(nil)
        // After done, so iOS has the tunnel up before the configuration
        // changes. The turn is the one this start took in startTunnel, so
        // the save is dropped after any stop since, even one that came
        // after the checks above.
        if let turn = outsideStartTurn {
            setOnDemand(true, turn: turn, stopCode: nil)
        }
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
        onDemandTurn += 1
        let turn = onDemandTurn
        recordLock.unlock()
        // The stop goes into state.json at once, not only when `work` gets
        // to it: `work` can be busy in a core call, and iOS can end the
        // extension before the stop's turn comes. A record left at running
        // would read at the app's next launch as a tunnel that ended with no
        // stop, and the app would file it as a drop.
        writeStop(reason.rawValue, onlyWhileActive: true)
        // Started now, so the save runs while the core stops. The stop ends
        // only after it, so iOS has Connect On Demand off before the tunnel
        // is down (StopReason.turnsOnDemandOff, OnDemandSwitch).
        let onDemandSaved = DispatchGroup()
        if StopReason.turnsOnDemandOff(stopCode: reason.rawValue) {
            onDemandSaved.enter()
            setOnDemand(false, turn: turn, stopCode: reason.rawValue) { onDemandSaved.leave() }
        }
        messages.async { _ = self.core.call("stop", nil) }
        work.async {
            self.writeStop(reason.rawValue, onlyWhileActive: false)
            self.note("stop \(reason.rawValue)")
            os_log("stop %ld", log: self.log, type: .default, reason.rawValue)
            self.stopWatching()
            _ = self.core.call("stop", nil)
            if onDemandSaved.wait(timeout: .now() + StopReason.onDemandSaveWait) == .timedOut {
                // The decision is the app's again: a load that answers
                // after this saves nothing.
                self.endOnDemandTurn(turn)
                os_log("on demand save took too long", log: self.log, type: .error)
            }
            completionHandler()
        }
    }

    /// Sets Connect On Demand to `on` for the start or stop of `turn`
    /// (OnDemandSwitch), writes one fixed line for what happened, then
    /// calls `done`. `stopCode` is the stop's, nil for a start. The lines
    /// are written with `log` alone, so each outcome leaves one even when
    /// the provider is gone. It waits in `onDemandLine` until the saves
    /// before it have answered. So a stop's load reads what a start's save
    /// left, even a save that passed its turn check just before the stop.
    private func setOnDemand(_ on: Bool, turn: Int, stopCode: Int?, then done: @escaping () -> Void = {}) {
        let log = self.log
        onDemandLine.run { [weak self] finished in
            OnDemandSwitch.set(
                on,
                load: { NETunnelProviderManager.loadAllFromPreferences(completionHandler: $0) },
                save: { manager, saved in manager.saveToPreferences(completionHandler: saved) },
                isCurrent: { [weak self] in self?.isOnDemandTurn(turn) ?? false },
                done: { [weak self] outcome in
                    Self.writeLine(outcome, on: on, stopCode: stopCode, log: log)
                    if outcome == .changed {
                        self?.note(stopCode.map { "on demand off after stop \($0)" }
                                       ?? "on demand on after a start outside the app")
                    }
                    finished()
                    done()
                })
        }
    }

    /// The fixed line for what OnDemandSwitch did. ios/device-kit reads
    /// these lines (LIFE_LINES), and kit_test checks that it knows each.
    private static func writeLine(_ outcome: OnDemandSwitch.Outcome, on: Bool, stopCode: Int?, log: OSLog) {
        switch outcome {
        case .changed:
            if let code = stopCode {
                os_log("on demand off after stop %ld", log: log, type: .default, code)
            } else {
                os_log("on demand on after a start outside the app", log: log, type: .default)
            }
        case .alreadySet:
            if let code = stopCode {
                os_log("on demand already off at stop %ld", log: log, type: .default, code)
            } else {
                os_log("on demand already on at start", log: log, type: .default)
            }
        case .noConfiguration:
            os_log("on demand not changed: no configuration", log: log, type: .default)
        case .notCurrent:
            os_log("on demand not changed: a newer start or stop", log: log, type: .default)
        case .loadFailed(let code):
            os_log("on demand load failed, code %ld", log: log, type: .error, code)
        case .saveFailed(let code):
            os_log("on demand save failed, code %ld", log: log, type: .error, code)
        }
    }

    private func currentOnDemandTurn() -> Int {
        recordLock.lock()
        defer { recordLock.unlock() }
        return onDemandTurn
    }

    private func isOnDemandTurn(_ turn: Int) -> Bool {
        currentOnDemandTurn() == turn
    }

    /// Ends `turn` if no newer start or stop has.
    private func endOnDemandTurn(_ turn: Int) {
        recordLock.lock()
        defer { recordLock.unlock() }
        if onDemandTurn == turn { onDemandTurn += 1 }
    }

    /// Writes iOS's stop into the record: its number, when it came and,
    /// unless the start failed, the state stopped with Android's word for
    /// it. With `onlyWhileActive`, nothing is written unless the record in
    /// memory is of a start that is under way or up. A stop that comes
    /// before this process's start has run then leaves state.json alone,
    /// where the last start's record stays until the start writes its own.
    private func writeStop(_ code: Int, onlyWhileActive: Bool) {
        recordLock.lock()
        defer { recordLock.unlock() }
        let active = record.state == TunnelRecord.State.starting || record.state == TunnelRecord.State.running
        if onlyWhileActive && !active { return }
        record.stopCode = code
        if record.stoppedMs == nil { record.stoppedMs = TunnelRecord.nowMs() }
        // A start that failed keeps its step and reason: the app reports
        // that failure, not the stop that followed it.
        if record.state != TunnelRecord.State.failed {
            record.state = TunnelRecord.State.stopped
            record.stopReason = StopReason.word(rawValue: code)
        }
        save(record)
    }

    private func stopWatching() {
        running = false
        selfCheckTimer.stop()
        footprintTimer?.cancel()
        footprintTimer = nil
        path?.cancel()
        path = nil
    }

    // MARK: - Path changes, sleep and wake

    /// A new path: when the network really changed or came back
    /// (PathWork), its NAT64 facts, then the core's networkChanged call.
    /// The same network again is counted, and its NAT64 prefix is read
    /// again only while the last reading guessed it. The line says what
    /// changed, in the log as a number (PathKey.bits).
    private func pathChanged(_ newPath: Network.NWPath) {
        setOnline(newPath.status == .satisfied)
        switch pathWork.take(PathKey(newPath), running: running) {
        case .nothing:
            return
        case .repeated:
            if let params = nat64.readAgain(newPath, sent: nat64Sent) {
                sendNat64(params)
                note("nat64 prefix read again")
                _ = core.call("networkChanged", nil)
            }
            // The phone's uptime, not its clock, so setting the clock back
            // does not hold the line back.
            let uptimeMs = Int64(ProcessInfo.processInfo.systemUptime * 1000)
            // Only in the phone's own log: the lines (note) go out with the
            // diagnostics, and a count of the same network says the phone's
            // own addresses did not change.
            if let count = pathWork.repeatsToNote(nowMs: uptimeMs) {
                os_log("network unchanged %{public}ld times", log: log, type: .default, count)
            }
        case .work(let words):
            _ = applyNat64(newPath)
            _ = core.call("networkChanged", nil)
            // The lines (note) go out with the diagnostics, so they name only
            // the network's type. What changed, "addresses" among it, comes
            // from the phone's own addresses and stays in the phone's own
            // log, as a number (PathKey.bits).
            note("network changed: \(PhysicalPath.networkName(newPath))")
            os_log("network changed %{public}ld", log: log, type: .default, PathKey.bits(words))
        }
    }

    /// Tells the core the network's NAT64 facts for a path and answers the
    /// parameters sent. When an IPv6-only network's reading found no prefix,
    /// the core gets the last one read or the well-known one
    /// (Nat64Memory), so IPv4 addresses stay reachable, and the reading
    /// runs once more a moment later.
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
    /// since. A prefix found now replaces the one guessed, and the core is
    /// told the network changed.
    private func readNat64Again(_ reading: Int) {
        guard reading == nat64Reading, let monitor = path, let current = monitor.current(),
              let params = nat64.readAgain(current, sent: nat64Sent) else { return }
        sendNat64(params)
        note("nat64 prefix read again")
        if running { _ = core.call("networkChanged", nil) }
    }

    private func sendNat64(_ params: [String: Any]) {
        _ = core.call("setNat64", params)
        nat64Sent = params["prefixes"] as? [String] ?? []
    }

    /// The phone goes to sleep: the tunnel's own check waits until it
    /// wakes, so it never wakes the phone itself, and a check under way
    /// ends first (endSelfCheck).
    override func sleep(completionHandler: @escaping () -> Void) {
        os_log("sleep", log: log, type: .default)
        selfCheckTimer.pause()
        completionHandler()
    }

    /// The phone woke: the core's networkChanged runs, as before, and the
    /// check's next call comes five minutes from now.
    override func wake() {
        os_log("wake", log: log, type: .default)
        selfCheckTimer.resume()
        work.async {
            guard self.running else { return }
            _ = self.core.call("networkChanged", nil)
        }
    }

    // MARK: - The tunnel's own check (design PR 19)

    /// One call of the core's selfCheck, on the timer's queue. The core decides
    /// whether the check is due and what it does; a check that fetched goes
    /// into state.json and the lines, as words and numbers.
    private func selfCheck() {
        let answer = core.call("selfCheck", ["online": isOnline])
        guard answer.ok, let check = SelfCheckAnswer(answer.map) else {
            os_log("self check not run", log: log, type: .error)
            return
        }
        guard check.fetched else { return }
        updateRecord { $0.noteSelfCheck(check, nowMs: TunnelRecord.nowMs()) }
        if check.result == SelfCheckAnswer.stalled {
            note("self check stalled after \(check.tries) tries, group asked \(check.kicked ? 1 : 0), stalls \(check.stalls) of \(check.checks)")
            os_log("self check stalled, stalls %{public}ld of %{public}ld", log: log, type: .default, check.stalls, check.checks)
        } else {
            note("self check passed after \(check.tries) tries, checks \(check.checks)")
            os_log("self check passed, checks %{public}ld", log: log, type: .default, check.checks)
        }
    }

    /// The phone goes to sleep while a check runs: the core ends it, and it
    /// counts nothing. Runs in sleep(), before iOS hears that the extension
    /// is ready to sleep.
    private func endSelfCheck() {
        guard SelfCheckTimer.endCheck(core, on: messages) else { return }
        note("self check ended at sleep")
        os_log("self check ended at sleep", log: log, type: .default)
    }

    private func setOnline(_ value: Bool) {
        recordLock.lock()
        online = value
        recordLock.unlock()
    }

    private var isOnline: Bool {
        recordLock.lock()
        defer { recordLock.unlock() }
        return online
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
        pace = FootprintPace()
        trim = MemoryTrim()
        trimLines = TrimLines()
        notedPeaks = (0, 0)
        let timer = DispatchSource.makeTimerSource(queue: work)
        timer.setEventHandler { [weak self] in self?.readMemory() }
        footprintTimer = timer
        readMemory()
        schedule(timer)
        timer.resume()
    }

    private func schedule(_ timer: DispatchSourceTimer) {
        let every = DispatchTimeInterval.seconds(pace.every)
        timer.schedule(deadline: .now() + every, repeating: every)
    }

    /// Reads the footprint and the Go runtime's share of it (design PR 14):
    /// the heap in use, all the memory the runtime holds and the
    /// goroutines, from the core's call "memory". Each reading goes to the
    /// unified log as numbers, which is how the device memory test reads
    /// the core's part of the footprint over time.
    ///
    /// The reading and its time go into the record. state.json gets them at
    /// each reading near the limit, and otherwise with a new peak or every
    /// 30 s (FootprintPace), so after iOS ends the extension the file holds
    /// a reading taken shortly before. The current reading also goes out
    /// with diagnostics and tunnelStats.
    ///
    /// Above 42 MiB it asks the core to end the connections idle longest
    /// and give back the memory it does not use (MemoryTrim, the core's
    /// call "trimMemory", issue #524), so a burst of new connections does
    /// not take the extension to iOS's limit. The call waits at most about
    /// a second for those connections to end. Each trim goes to the
    /// unified log, and only some to the lines (TrimLines).
    private func readMemory() {
        let footprint = Footprint.mib()
        var trimAnswer: CoreAnswer?
        if let mib = footprint, trim.due(mib, open: currentRecord().tcpOpen, now: TunnelRecord.nowMs()) {
            trimAnswer = core.call("trimMemory", nil)
        }
        let goAnswer = core.call("memory", nil)
        let paceChanged = footprint.map { pace.note($0) } ?? false
        recordLock.lock()
        let now = TunnelRecord.nowMs()
        var newPeak = false
        if let answer = trimAnswer {
            record.noteTrim(answer.ok ? answer.map : nil)
        }
        if let mib = footprint {
            record.footprintMiB = mib
            record.footprintMs = now
            record.footprintEverySeconds = pace.every
            if mib > (record.footprintPeakMiB ?? 0) {
                record.footprintPeakMiB = mib
                newPeak = true
            }
        }
        if goAnswer.ok, let memory = goAnswer.map, record.noteGoMemory(memory) {
            newPeak = true
        }
        let copy = record
        if pace.writes(newPeak: newPeak, sinceWriteMs: now - savedMs) {
            save(copy)
        }
        recordLock.unlock()

        if let answer = trimAnswer, let mib = footprint {
            let closed = (answer.map?["closed"] as? NSNumber)?.intValue ?? 0
            let open = (answer.map?["open"] as? NSNumber)?.intValue ?? 0
            if answer.ok { trim.took(closed: closed, open: open) }
            if trimLines.writes(closed: closed, now: now) {
                note("trim at \(mib) MiB: closed \(closed) of \(open) connections; "
                     + "\(copy.trims ?? 0) trims closed \(copy.trimClosed ?? 0) since the start")
            }
            os_log("trim at %{public}.1f MiB: closed %{public}ld of %{public}ld connections, ok %{public}ld",
                   log: log, type: .default, mib, closed, open, answer.ok ? 1 : 0)
        }
        if let heap = copy.goHeapMiB, goAnswer.ok {
            os_log("go heap %{public}.1f MiB, peak %{public}.1f MiB, goroutines %{public}ld", log: log, type: .default,
                   heap, copy.goHeapPeakMiB ?? heap, copy.goroutines ?? 0)
        }
        if let peak = copy.footprintPeakMiB, peak >= notedPeaks.footprint + Self.peakNoteStepMiB {
            notedPeaks.footprint = peak
            note("footprint peak \(peak) MiB")
        }
        if let peak = copy.goHeapPeakMiB, peak >= notedPeaks.goHeap + Self.peakNoteStepMiB {
            notedPeaks.goHeap = peak
            note("go heap peak \(peak) MiB, goroutines \(copy.goroutines ?? 0)")
        }
        if paceChanged, let timer = footprintTimer, let mib = footprint {
            schedule(timer)
            note("footprint every \(pace.every) s from \(mib) MiB")
            os_log("footprint every %ld s from %.1f MiB", log: log, type: .default, pace.every, mib)
        }
    }

    // MARK: - Record and lines

    /// Changes the record and writes it. The write happens under the lock,
    /// so two writes from different queues land in the order of their
    /// changes and the file never goes back to an older record.
    private func updateRecord(_ change: (inout TunnelRecord) -> Void) {
        recordLock.lock()
        defer { recordLock.unlock() }
        change(&record)
        save(record)
    }

    /// Writes `copy` to state.json. Called with `recordLock` held.
    private func save(_ copy: TunnelRecord) {
        TunnelRecordStore.write(copy)
        savedMs = TunnelRecord.nowMs()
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

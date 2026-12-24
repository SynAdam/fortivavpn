// The method channel fortiva/tunnel on iOS: the calls and the
// shapes Android and the desktop core answer, so the Dart code written for
// them runs unchanged (design section 2.7).
//
// Work that blocks (FortivaCore's link checks, network lookups, waiting on
// the extension) runs on background queues, and every answer goes back to
// Flutter on the main thread.

import Flutter
import Foundation

/// The network facts the channel answers. A protocol, so the tests can stand
/// in for the phone's network.
protocol NetworkFactsProviding: AnyObject {
    func diagnostics() -> [String: Any]
    func place(ourTunnelUp: Bool) -> [String: Any]
    func ipv6Route() -> Bool?
    func linkFacts() -> [String: Any]
    func networkTypes() -> [String]
    func nat64Params(throughTunnel: Bool) -> [String: Any]
    func checkInterface() -> Int?
    func networkKey(saltHex: String?, periodSeconds: Int) -> [String: Any]?
    func metered() -> Bool?
    func networkName() -> String?
}

extension NetworkFacts: NetworkFactsProviding {
    func metered() -> Bool? {
        guard let path = path.current(wait: 0.5), path.status == .satisfied else { return nil }
        return path.isExpensive
    }

    func networkName() -> String? {
        path.current(wait: 0.5).map(PhysicalPath.networkName)
    }
}

final class TunnelChannel {
    private let tunnel: TunnelControlling
    private let core: CoreCalling
    private let facts: NetworkFactsProviding
    private let work: DispatchQueue
    /// Up to 12 checks run at once (engine/ping.go); more wait.
    private let checks = DispatchSemaphore(value: 12)
    private let initLock = NSLock()
    private var coreReady = false
    /// What setNat64 last said: through the tunnel or not. Guarded by
    /// initLock.
    private var nat64ThroughTunnel: Bool?
    /// The interface index last sent with bindChecks, 0 for none, and the
    /// core's `aroundTunnel` answer to it. Guarded by bindLock, which also
    /// keeps two bindChecks calls from running at once.
    private let bindLock = NSLock()
    private var boundIndex = 0
    private var boundAround = false

    /// How long the extension has to answer a read (design section 2.7:
    /// "null when there is no answer in 3 s, never zeros").
    static let extensionTimeout: TimeInterval = 3

    init(
        tunnel: TunnelControlling = TunnelManager.shared,
        core: CoreCalling = FortivaCoreBridge.shared,
        facts: NetworkFactsProviding = NetworkFacts.shared,
        work: DispatchQueue = DispatchQueue(label: "com.example.fortivavpn.channel", qos: .userInitiated, attributes: .concurrent)
    ) {
        self.tunnel = tunnel
        self.core = core
        self.facts = facts
        self.work = work
    }

    /// Answers one call. Called on the main thread; `result` is called on
    /// the main thread too.
    func handle(_ method: String, _ arguments: Any?, _ result: @escaping FlutterResult) {
        let reply: (Any?) -> Void = { value in
            if Thread.isMainThread { result(value) } else { DispatchQueue.main.async { result(value) } }
        }
        let args = arguments as? [String: Any] ?? [:]
        switch method {
        case "connect":
            guard let payload = TunnelPayload(arguments: arguments) else {
                return reply(FlutterError(code: TunnelErrors.invalidArgument, message: "no link", details: nil))
            }
            // The link must be one FortivaCore can read before iOS is asked
            // for anything.
            background { [self] in
                guard ensureCore() else {
                    return reply(FlutterError(code: TunnelErrors.exception, message: "the core did not start", details: nil))
                }
                if !linkReadable(payload.link) {
                    return reply(FlutterError(code: TunnelErrors.importFailed, message: "the link could not be read", details: nil))
                }
                DispatchQueue.main.async {
                    self.tunnel.connect(payload) { error in reply(error) }
                }
            }

        case "disconnect":
            // Dart says why it stops the tunnel (AppStop). Every stop turns
            // Connect On Demand off first.
            tunnel.disconnect(reason: AppStop(word: args["reason"])) { reply(nil) }

        case "getStatus":
            tunnel.statusWord { reply($0) }

        case "setBlockAdult":
            tunnel.setBlockAdult(args["on"] as? Bool ?? false) { reply(nil) }

        case "setDirectCountry":
            // Dart sends the code in lower case, or nothing for off.
            tunnel.setDirectCountry(args["country"] as? String) { reply(nil) }

        case "forgetLink":
            // After the account is deleted (lib/api/account_service.dart).
            tunnel.forgetPayload { reply($0) }

        case "takeSlot":
            // A tap made while another app's VPN holds the slot, before its
            // search (TunnelManager.takeSlot).
            tunnel.takeSlot { reply($0) }

        case "otherVpn":
            tunnel.otherVpnHoldsSlot { reply($0) }

        case "otherVpnCount":
            reply(nil)

        case "realPing", "realPingDetail":
            guard let params = Self.checkParams(args) else {
                return reply(method == "realPing" ? -1 : ["ms": -1, "error": "link could not be read"])
            }
            let up = tunnel.isUp
            background { [self] in
                checks.wait()
                defer { checks.signal() }
                reply(check(method, params: params, tunnelUp: up))
            }

        case "realPingConfig":
            // A variant test's own config (lib/services/variant_tests.dart),
            // checked by FortivaCore in the app. While our tunnel is up it
            // runs only when the checks are bound around it, as reach does.
            // A check that did not run answers "refused", which Dart reads
            // as nothing to report.
            guard let params = Self.configParams(args) else {
                return reply(Self.refused("config could not be read"))
            }
            let up = tunnel.isUp
            background { [self] in
                checks.wait()
                defer { checks.signal() }
                reply(checkConfig(params, tunnelUp: up))
            }

        case "reach":
            // The control fetch (lib/services/connect_diagnostics.dart)
            // made by FortivaCore on the phone's own interface while our
            // tunnel is up, as Android's app makes it outside its tunnel.
            // Nil tells Dart to make the fetch itself: our tunnel is down,
            // or the checks are not bound around it.
            guard let params = Self.reachParams(args) else { return reply(nil) }
            let up = tunnel.isUp
            background { [self] in
                guard up, ensureCore(), bindChecks(tunnelUp: true), aroundTunnel else { return reply(nil) }
                updateNat64(throughTunnel: false)
                let answer = core.call("reach", params)
                reply(answer.ok ? answer.map : nil)
            }

        case "prepareTimedChecks":
            // Nothing to do: FortivaInit, which runs before the first
            // check (ensureCore), puts in place what the timed check
            // needs, in every run.
            reply(nil)

        case "checksAroundTunnel":
            // True while our tunnel is up, when a fresh bindChecks
            // succeeded and the core answered `aroundTunnel`. Asked afresh
            // each time, because the answer holds only for the tunnel as it
            // is now.
            let up = tunnel.isUp
            background { [self] in
                guard up, ensureCore() else { return reply(false) }
                reply(bindChecks(tunnelUp: true, again: true) && aroundTunnel)
            }

        case "tunnelStats":
            let params: [String: Any]? = args["beat"] as? Bool == true ? ["beat": true] : nil
            tunnel.send("tunnelStats", params, timeout: Self.extensionTimeout) { [self] answer in
                guard let answer = answer, answer.ok, var stats = answer.map else { return reply(nil) }
                background { [self] in
                    if let network = facts.networkName() { stats["network"] = network }
                    if let metered = facts.metered() { stats["metered"] = metered }
                    reply(stats)
                }
            }

        case "tunnelEnd":
            // What the extension's record says about the tunnel whose drop
            // the status stream sent last, for that drop's report. Numbers
            // and the state word only (TunnelRecord.endFacts). Without a
            // record, a word for why (NoRecord).
            tunnel.takeEnd { reply($0) }

        case "tunnelEndAtLaunch":
            // The same for a tunnel that ended with no stop while the app
            // was away, with when it ended. A launch gives it until Dart
            // says it has queued the drop.
            tunnel.takeEndAtLaunch { reply($0) }

        case "tunnelEndAtLaunchFiled":
            tunnel.endAtLaunchFiled()
            reply(nil)

        case "startFailure":
            // What the app knows about the start whose failure the status
            // stream sent last, for that failure's report, once. Numbers
            // and words only (TunnelManager.takeStartFailure).
            tunnel.takeStartFailure { reply($0) }

        case "throughputSample":
            guard let bytes = args["bytes"] as? Int, let capMs = args["capMs"] as? Int else { return reply(nil) }
            ThroughputSample.run(bytes: bytes, capMs: capMs) { reply($0) }

        case "diagnostics":
            let up = tunnel.isUp
            background { [self] in
                var out = facts.diagnostics()
                out["through_vpn"] = up
                let record = TunnelRecordStore.read()
                if let peak = record?.footprintPeakMiB { out["footprint_peak_mib"] = peak }
                if record?.lastCrash == true {
                    out["core_crash"] = true
                    // Its summary. Dart drops both keys unless the backend's
                    // crash_summary switch is on (ConnectDiagnostics).
                    if let line = record?.lastCrashLine { out["core_crash_line"] = line }
                    if let fn = record?.lastCrashFunc { out["core_crash_func"] = fn }
                }
                DispatchQueue.main.async {
                    self.tunnel.vpnPermission { allowed in
                        out["vpn_permission"] = allowed
                        self.extensionDiagnostics(into: out, record: record, reply)
                    }
                }
            }

        case "place":
            let up = tunnel.isUp
            background { [self] in reply(facts.place(ourTunnelUp: up)) }

        case "ipv6Route":
            background { [self] in reply(facts.ipv6Route()) }

        case "linkFacts":
            background { [self] in reply(facts.linkFacts()) }

        case "networkTypes":
            background { [self] in reply(facts.networkTypes()) }

        case "networkKey":
            let salt = args["salt"] as? String
            let period = args["periodSeconds"] as? Int ?? 0
            background { [self] in reply(facts.networkKey(saltHex: salt, periodSeconds: period)) }

        case "notices":
            background { reply(Notices.text()) }

        case "isTestLab":
            // A Simulator build registers as a test device, which the
            // backend leaves out of its counts (lib/services/test_lab.dart).
            // A phone answers false, as it did with no answer at all.
            reply(Self.isSimulator)

        default:
            // connectPsiphon and forgetPsiphon (no Psiphon on iOS),
            // testConnection and localSocks (no local port on iOS), and
            // Android's own calls.
            reply(FlutterMethodNotImplemented)
        }
    }

    /// The extension's part of diagnostics: the core's versions, state,
    /// log lines and memory. When the extension does not answer, the
    /// failure the last start recorded.
    private func extensionDiagnostics(into report: [String: Any], record: TunnelRecord?,
                                      _ reply: @escaping (Any?) -> Void) {
        var out = report
        tunnel.send("diagnostics", nil, timeout: Self.extensionTimeout) { answer in
            if let core = answer?.map {
                // Never the core's failure_error: an error text can name a
                // host.
                for key in ["core", "xray", "state", "core_log", "failure", "footprint_mib", "footprint_peak_mib"] {
                    if let value = core[key], !(value is NSNull) { out[key] = value }
                }
            } else if let record = record, record.state == TunnelRecord.State.failed,
                      let step = record.step, let reason = record.reason {
                out["failure"] = "\(step):\(reason)"
            }
            reply(out)
        }
    }

    private func background(_ block: @escaping () -> Void) {
        work.async(execute: block)
    }

    /// FortivaInit in the app, once: no asset folder, no memory limit,
    /// crash traces in the app's own folder.
    private func ensureCore() -> Bool {
        initLock.lock()
        defer { initLock.unlock() }
        if coreReady { return true }
        let answer = core.initialize([
            "process": "app",
            "stateDir": TunnelIds.privateFolder("FortivaCore").path,
            "version": TunnelIds.version,
        ])
        coreReady = answer.ok
        return coreReady
    }

    /// Sends the core's bindChecks: the interface from checkInterface while
    /// our tunnel is up, 0 when it is down. It is sent only when the
    /// interface changed, or with `again`. Answers whether the checks are
    /// bound now.
    @discardableResult
    private func bindChecks(tunnelUp: Bool, again: Bool = false) -> Bool {
        let index = tunnelUp ? (facts.checkInterface() ?? 0) : 0
        bindLock.lock()
        defer { bindLock.unlock() }
        if index == boundIndex && !again { return boundIndex > 0 }
        let answer = core.call("bindChecks", ["interface": index])
        if answer.ok {
            boundIndex = index
            boundAround = index > 0 && answer.map?["aroundTunnel"] as? Bool == true
        } else {
            // Not bound: the checks go where the system sends them.
            boundIndex = 0
            boundAround = false
        }
        return boundIndex > 0
    }

    private var aroundTunnel: Bool {
        bindLock.lock()
        defer { bindLock.unlock() }
        return boundAround
    }

    /// Sends setNat64 before a check. With `throughTunnel` it is sent only
    /// when that flag changed; otherwise the network is read again each
    /// time, because it can change between checks.
    private func updateNat64(throughTunnel: Bool) {
        initLock.lock()
        let changed = nat64ThroughTunnel != throughTunnel
        nat64ThroughTunnel = throughTunnel
        initLock.unlock()
        if changed || !throughTunnel {
            _ = core.call("setNat64", facts.nat64Params(throughTunnel: throughTunnel))
        }
    }

    /// Whether FortivaCore can read a link and make its outbound, without
    /// dialling it (the core's checkLink).
    private func linkReadable(_ link: String) -> Bool {
        core.call("checkLink", ["link": link]).ok
    }

    /// The core's parameters for a door check, from what Dart sent
    /// (lib/services/ping_service.dart): the link, and when Dart sent them,
    /// the backend's outbound for the door, the app's TLS hello split, how
    /// long to wait for data, whether to time the check and the address to
    /// fetch, which Android takes too. A timed check answers with Android's
    /// timeline. Nil without a link.
    static func checkParams(_ args: [String: Any]) -> [String: Any]? {
        guard let link = args["link"] as? String, !link.isEmpty else { return nil }
        var params = commonCheckParams(args)
        params["link"] = link
        if let outbound = args["doorOutbound"] as? String, !outbound.isEmpty {
            params["doorOutbound"] = outbound
        }
        return params
    }

    /// The core's parameters for a variant test's config, from what Dart
    /// sent (PingService.readConfig): the config, the address to fetch, how
    /// long to wait, the app's split and whether to time the check. Nil
    /// without a config. The core refuses a check without the address or
    /// the wait.
    static func configParams(_ args: [String: Any]) -> [String: Any]? {
        guard let config = args["config"] as? String, !config.isEmpty else { return nil }
        var params = commonCheckParams(args)
        params["config"] = config
        return params
    }

    /// What door checks and config checks both take from Dart: the split,
    /// the wait, whether to time the check, and the address to fetch. What
    /// Dart sends empty or false is left out.
    private static func commonCheckParams(_ args: [String: Any]) -> [String: Any] {
        var params: [String: Any] = [:]
        if let splitter = args["splitter"] as? String, !splitter.isEmpty {
            params["splitter"] = splitter
        }
        if let timeout = args["timeoutMs"] as? Int {
            params["timeoutMs"] = timeout
        }
        if args["timed"] as? Bool == true {
            params["timed"] = true
        }
        if let url = args["url"] as? String, !url.isEmpty {
            params["url"] = url
        }
        return params
    }

    /// The answer of a config check that did not run: nothing was dialled,
    /// so Dart reports nothing.
    static func refused(_ why: String) -> [String: Any] {
        ["ms": -1, "refused": true, "error": why]
    }

    /// The core's parameters for the control fetch, from what Dart sent:
    /// the addresses, and when Dart sent them, how long each gets and
    /// which answers count. Nil without an address.
    static func reachParams(_ args: [String: Any]) -> [String: Any]? {
        guard let urls = args["urls"] as? [String], !urls.isEmpty else { return nil }
        var params: [String: Any] = ["urls": urls]
        if let timeout = args["timeoutMs"] as? Int {
            params["timeoutMs"] = timeout
        }
        if let answer = args["answer"] as? String, !answer.isEmpty {
            params["answer"] = answer
        }
        return params
    }

    /// One check of a door through FortivaCore, in the app (design section
    /// 2.1): realPing or realPingDetail, with checkParams.
    private func check(_ method: String, params: [String: Any], tunnelUp: Bool) -> Any {
        guard ensureCore() else {
            return method == "realPing" ? -1 : ["ms": -1, "error": "the core did not start"]
        }
        let bound = bindChecks(tunnelUp: tunnelUp)
        updateNat64(throughTunnel: tunnelUp && !bound)
        let answer = core.call(method, params)
        if method == "realPing" {
            return (answer.result as? NSNumber)?.intValue ?? -1
        }
        return answer.map ?? ["ms": -1, "error": answer.message ?? "no answer"]
    }

    /// One check of a variant test's config through FortivaCore, in the
    /// app. With our tunnel up it runs only bound around the tunnel.
    private func checkConfig(_ params: [String: Any], tunnelUp: Bool) -> [String: Any] {
        guard ensureCore() else { return Self.refused("the core did not start") }
        let bound = bindChecks(tunnelUp: tunnelUp)
        if tunnelUp && !(bound && aroundTunnel) {
            return Self.refused("the check cannot go around the tunnel")
        }
        updateNat64(throughTunnel: false)
        let answer = core.call("realPingConfig", params)
        return answer.map ?? Self.refused(answer.message ?? "no answer")
    }
}

/// The licence notices of what the iOS build ships, written into
/// FortivaCore.framework by ios/core/build.sh.
enum Notices {
    static func text() -> String? {
        guard let folder = Bundle.main.privateFrameworksPath else { return nil }
        let url = URL(fileURLWithPath: folder)
            .appendingPathComponent("FortivaCore.framework")
            .appendingPathComponent("Notices.txt")
        return try? String(contentsOf: url, encoding: .utf8)
    }
}

extension TunnelChannel {
    /// Whether this build runs in the iOS Simulator, which cannot run the
    /// tunnel. Known when the app is compiled.
    static let isSimulator: Bool = {
        #if targetEnvironment(simulator)
        return true
        #else
        return false
        #endif
    }()
}

// The method channel fortiva/tunnel on iOS: the calls and the
// shapes Android and the desktop core answer, so the Dart code written for
// them runs unchanged (design section 2.7).
//
// Work that blocks (FortivaCore's door checks, network lookups, waiting on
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
    /// The app checks up to 12 doors at once (engine/ping.go); more wait.
    private let checks = DispatchSemaphore(value: 12)
    private let initLock = NSLock()
    private var coreReady = false
    /// What setNat64 last said: through the tunnel or not. Guarded by
    /// initLock.
    private var nat64ThroughTunnel: Bool?
    /// The interface the core binds the door checks to (bindChecks), 0 for
    /// none, and whether a socket bound to it leaves on it rather than in
    /// our tunnel. Guarded by bindLock, which also keeps two checks from
    /// binding at once.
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
            tunnel.disconnect { reply(nil) }

        case "getStatus":
            tunnel.statusWord { reply($0) }

        case "setBlockAdult":
            tunnel.setBlockAdult(args["on"] as? Bool ?? false) { reply(nil) }

        case "forgetLink":
            // After the account is deleted (lib/api/account_service.dart).
            tunnel.forgetPayload { reply($0) }

        case "takeSlot":
            // Enabling our configuration on a tapped connect is the take.
            reply(false)

        case "otherVpn":
            let up = tunnel.isUp
            background { reply(up ? false : (NetworkFacts.vpnInterfaceIsUp() ?? false)) }

        case "otherVpnCount":
            reply(nil)

        case "realPing", "realPingDetail":
            guard let link = args["link"] as? String, !link.isEmpty else {
                return reply(method == "realPing" ? -1 : ["ms": -1, "error": "link could not be read"])
            }
            let up = tunnel.isUp
            background { [self] in
                checks.wait()
                defer { checks.signal() }
                reply(check(method, link: link, tunnelUp: up))
            }

        case "prepareTimedChecks":
            reply(nil)

        case "checksAroundTunnel":
            // Whether the app's door checks read the phone's own network
            // while our tunnel is up: they are bound to its interface, and
            // a socket bound there just now left on it rather than in the
            // tunnel. Asked afresh each time, because the answer is only
            // worth something while the tunnel's routes are in place.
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
            // and the state word only (TunnelRecord.endFacts).
            tunnel.takeEnd { reply($0) }

        case "tunnelEndAtLaunch":
            // The same for a tunnel that ended with no stop while the app
            // was away, with when it ended. A launch gives it until Dart
            // says it has queued the drop.
            tunnel.takeEndAtLaunch { reply($0) }

        case "tunnelEndAtLaunchFiled":
            tunnel.endAtLaunchFiled()
            reply(nil)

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
                if record?.lastCrash == true { out["core_crash"] = true }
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
            // realPingConfig (design PR 18), testConnection and localSocks
            // (no local port on iOS), and Android's own calls.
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

    /// FortivaInit in the app, once: no routing data (door checks use
    /// none), no memory limit, crash traces in the app's own folder.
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

    /// Binds the core's door checks to the phone's own interface while our
    /// tunnel is up, and stops binding them when it is down (design PR 13).
    /// iOS sends an app's sockets into a VPN tunnel like any other app's;
    /// bound to the Wi-Fi or cellular interface they go around it, so a
    /// check reads the door on the phone's network, as Android's do. A
    /// bindChecks is sent only when the interface changed, or with `again`.
    /// Answers whether the checks are bound now.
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

    /// Tells the core what the phone's network reaches. Checks that go
    /// through our tunnel keep IPv4, and the core is told only when that
    /// changes. Any other check reads the network again, because the
    /// network can change between checks.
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

    /// One door check through FortivaCore, in the app (design section 2.1).
    /// While our tunnel is up it goes around it, on the phone's own
    /// interface (bindChecks).
    private func check(_ method: String, link: String, tunnelUp: Bool) -> Any {
        guard ensureCore() else {
            return method == "realPing" ? -1 : ["ms": -1, "error": "the core did not start"]
        }
        let bound = bindChecks(tunnelUp: tunnelUp)
        updateNat64(throughTunnel: tunnelUp && !bound)
        let answer = core.call(method, ["link": link])
        if method == "realPing" {
            return (answer.result as? NSNumber)?.intValue ?? -1
        }
        return answer.map ?? ["ms": -1, "error": answer.message ?? "no answer"]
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

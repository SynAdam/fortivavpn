// The method channel com.vpn.fortivavpn/tunnel on iOS: the calls and the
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
    func nat64Params(ourTunnelUp: Bool) -> [String: Any]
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
    private var nat64Up: Bool?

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

    /// Tells the core what the phone's network reaches, when that changed
    /// since the last check.
    private func updateNat64(tunnelUp: Bool) {
        initLock.lock()
        let changed = nat64Up != tunnelUp
        nat64Up = tunnelUp
        initLock.unlock()
        // Re-read on every check while our tunnel is down: the network can
        // change between checks.
        if changed || !tunnelUp {
            _ = core.call("setNat64", facts.nat64Params(ourTunnelUp: tunnelUp))
        }
    }

    /// Whether FortivaCore can read a link and make its outbound, without
    /// dialling it (the core's checkLink).
    private func linkReadable(_ link: String) -> Bool {
        core.call("checkLink", ["link": link]).ok
    }

    /// One door check through FortivaCore, in the app (design section 2.1).
    private func check(_ method: String, link: String, tunnelUp: Bool) -> Any {
        guard ensureCore() else {
            return method == "realPing" ? -1 : ["ms": -1, "error": "the core did not start"]
        }
        updateNat64(tunnelUp: tunnelUp)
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

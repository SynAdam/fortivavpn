// What the app can tell about the phone and its network, in the keys
// Android sends. Read from the physical network (PhysicalPath), so the
// answers hold while our tunnel is up.

import CFNetwork
import CoreTelephony
import CryptoKit
import Foundation
import Network

final class NetworkFacts {
    static let shared = NetworkFacts()

    let path = PhysicalPath(label: "com.example.fortivavpn.path")

    // MARK: - Diagnostics and place

    /// Everything the platform knows that explains a failed connection, in
    /// the keys Android sends. What iOS cannot answer is left out.
    func diagnostics() -> [String: Any] {
        var out: [String: Any] = [:]
        if let path = path.current(wait: 0.5) {
            out["network"] = PhysicalPath.networkName(path)
            out["validated"] = path.status == .satisfied
            // isExpensive is cellular or a personal hotspot, the question
            // Android's isActiveNetworkMetered answers.
            out["metered"] = path.isExpensive
            // Low Data Mode, the closest switch to Android's Data Saver.
            out["data_saver"] = path.isConstrained
        }
        out["power_save"] = ProcessInfo.processInfo.isLowPowerModeEnabled
        out["device"] = Self.deviceModel()
        if let carrier = Self.carrierName() { out["carrier"] = carrier }
        if let radio = Self.radioAccess() { out["radio"] = radio }
        return out
    }

    /// Where the phone is, as the phone knows it. iOS has told apps no cell
    /// or SIM country since iOS 16, so this is the time zone and, while our
    /// tunnel is down, whether another VPN is up.
    func place(ourTunnelUp: Bool) -> [String: Any] {
        var out: [String: Any] = ["time_zone": TimeZone.current.identifier]
        if !ourTunnelUp, let other = Self.vpnInterfaceIsUp() {
            out["other_vpn"] = other
        }
        return out
    }

    /// Whether a VPN interface has its own proxy scope, which is how a
    /// running VPN shows up to an app. Nil when the system does not say.
    static func vpnInterfaceIsUp() -> Bool? {
        guard let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any],
              let scoped = settings["__SCOPED__"] as? [String: Any] else {
            return nil
        }
        return scoped.keys.contains { name in
            ["tun", "tap", "ppp", "ipsec"].contains { name.contains($0) }
        }
    }

    // MARK: - Network facts of the channel

    /// Whether the phone's network has IPv6 (ipv6Route). Nil when not known.
    func ipv6Route() -> Bool? {
        guard let path = path.current(wait: 1), path.status == .satisfied else { return nil }
        return path.supportsIPv6
    }

    /// linkFacts: the transport. iOS gives an app neither the link's MTU nor
    /// a Private DNS mode.
    func linkFacts() -> [String: Any] {
        guard let path = path.current(wait: 1), path.status == .satisfied else { return [:] }
        let transport: String
        if path.usesInterfaceType(.wifi) {
            transport = "wifi"
        } else if path.usesInterfaceType(.cellular) {
            transport = "cellular"
        } else if path.usesInterfaceType(.wiredEthernet) {
            transport = "ethernet"
        } else {
            transport = "other"
        }
        return ["transport": transport]
    }

    /// networkTypes, in connectivity_plus's names.
    func networkTypes() -> [String] {
        guard let path = path.current(wait: 1), path.status == .satisfied else { return ["none"] }
        var out: [String] = []
        if path.usesInterfaceType(.wifi) { out.append("wifi") }
        if path.usesInterfaceType(.cellular) { out.append("mobile") }
        if path.usesInterfaceType(.wiredEthernet) { out.append("ethernet") }
        if out.isEmpty { out.append("other") }
        return out
    }

    /// The `{"ipv4": ..., "prefixes": [...]}` of setNat64 for the app's own
    /// door checks. While our tunnel is up the app's sockets go through it,
    /// and the tunnel refuses IPv6, so the checks keep IPv4 until they are
    /// bound to the physical interface (design PR 13).
    func nat64Params(ourTunnelUp: Bool) -> [String: Any] {
        if ourTunnelUp { return ["ipv4": true, "prefixes": [String]()] }
        return PhysicalPath.nat64Params(path.current(wait: 1))
    }

    // MARK: - networkKey

    /// The keys of the Wi-Fi network the phone is on, as Android makes them
    /// (NetworkKey.kt): an HMAC-SHA256 under the install's salt, 16 hex
    /// characters each. iOS gives an app only the network's gateways
    /// without the location permission, so the iOS key is made from those
    /// alone, under its own version word.
    func networkKey(saltHex: String?, periodSeconds: Int) -> [String: Any]? {
        guard let salt = Self.bytes(hex: saltHex), salt.count >= 16,
              let path = path.current(wait: 1), path.status == .satisfied,
              path.usesInterfaceType(.wifi) else {
            return nil
        }
        let gateways = path.gateways.compactMap(Self.host)
        guard let inputs = Self.canonical(gateways: gateways) else { return nil }
        let keys = Self.keys(inputs: inputs, salt: salt, periodSeconds: periodSeconds,
                             nowSeconds: Int64(Date().timeIntervalSince1970))
        var answer: [String: Any] = ["local": keys.local]
        if let shared = keys.shared { answer["shared"] = shared }
        return answer
    }

    /// The gateways in one fixed form, or nil when there are none.
    static func canonical(gateways: [String]) -> String? {
        let list = Set(gateways.map { $0.lowercased() }.filter { !$0.isEmpty }).sorted()
        guard !list.isEmpty else { return nil }
        return "ios1|gw=" + list.joined(separator: ",")
    }

    static func keys(inputs: String, salt: [UInt8], periodSeconds: Int, nowSeconds: Int64) -> (local: String, shared: String?) {
        let local = String(hmac(salt, "local|\(inputs)").prefix(16))
        guard periodSeconds > 0 else { return (local, nil) }
        // Each install starts its periods at its own offset, so not every
        // phone's key changes at the same moment.
        let offset = Int64(UInt64(hmac(salt, "offset").prefix(12), radix: 16)! % UInt64(periodSeconds))
        let period = (nowSeconds + offset) / Int64(periodSeconds)
        let shared = String(hmac(salt, "shared|\(period)|\(inputs)").prefix(16))
        return (local, shared)
    }

    static func hmac(_ key: [UInt8], _ message: String) -> String {
        let code = HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: SymmetricKey(data: key))
        return code.map { String(format: "%02x", $0) }.joined()
    }

    static func bytes(hex: String?) -> [UInt8]? {
        guard let hex = hex, hex.count % 2 == 0 else { return nil }
        var out: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            out.append(byte)
            index = next
        }
        return out
    }

    /// An endpoint's address as text, without an IPv6 scope, which names
    /// the phone's interface rather than the network.
    static func host(_ endpoint: NWEndpoint) -> String? {
        guard case let .hostPort(host, _) = endpoint else { return nil }
        let text: String
        switch host {
        case let .ipv4(address): text = "\(address)"
        case let .ipv6(address): text = "\(address)"
        case let .name(name, _): text = name
        @unknown default: return nil
        }
        return text.split(separator: "%").first.map(String.init)
    }

    // MARK: - Device

    /// "Apple iPhone15,2", to match the "MANUFACTURER MODEL" Android sends.
    static func deviceModel() -> String {
        var info = utsname()
        uname(&info)
        let identifier = withUnsafePointer(to: &info.machine) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
        }
        return identifier.isEmpty ? "Apple" : "Apple \(identifier)"
    }

    /// The SIM's operator name, only below iOS 16, where it is still real.
    @available(iOS, deprecated: 16.0)
    static func carrierName() -> String? {
        if #available(iOS 16.0, *) { return nil }
        guard let providers = CTTelephonyNetworkInfo().serviceSubscriberCellularProviders else { return nil }
        for (_, carrier) in providers {
            guard let name = carrier.carrierName, !name.isEmpty, name != "--" else { continue }
            return name
        }
        return nil
    }

    /// The radio the phone is on: lte, nr, wcdma and so on.
    static func radioAccess() -> String? {
        guard let radios = CTTelephonyNetworkInfo().serviceCurrentRadioAccessTechnology else { return nil }
        for (_, value) in radios {
            let name = value.replacingOccurrences(of: "CTRadioAccessTechnology", with: "").lowercased()
            if !name.isEmpty { return name }
        }
        return nil
    }
}

/// throughputSample: a plain download in the app, the desktop's shape,
/// because the app's traffic goes through the tunnel
/// (lib/services/desktop_tunnel.dart).
final class ThroughputSample: NSObject, URLSessionDataDelegate {
    private let capMs: Int
    private let done: ([String: Any]?) -> Void
    private var read = 0
    private var began = Date()
    private var finished = false
    private var session: URLSession?

    private init(capMs: Int, done: @escaping ([String: Any]?) -> Void) {
        self.capMs = capMs
        self.done = done
    }

    static func run(bytes: Int, capMs: Int, done: @escaping ([String: Any]?) -> Void) {
        guard bytes > 0, capMs > 0,
              let url = URL(string: "https://speed.cloudflare.com/__down?bytes=\(bytes)") else {
            return done(nil)
        }
        let sample = ThroughputSample(capMs: capMs, done: done)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = Double(capMs) / 1000
        let session = URLSession(configuration: config, delegate: sample, delegateQueue: nil)
        sample.session = session
        sample.began = Date()
        session.dataTask(with: url).resume()
        DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(capMs)) {
            sample.finish(cancel: true)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        objc_sync_enter(self)
        read += data.count
        objc_sync_exit(self)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        finish(cancel: false)
    }

    private func finish(cancel: Bool) {
        objc_sync_enter(self)
        defer { objc_sync_exit(self) }
        guard !finished else { return }
        finished = true
        let ms = Int(Date().timeIntervalSince(began) * 1000)
        if cancel { session?.invalidateAndCancel() } else { session?.finishTasksAndInvalidate() }
        done(read > 0 && ms > 0 ? ["bytes": read, "ms": ms] : nil)
    }
}

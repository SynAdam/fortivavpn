// What the app can tell about the phone and its network, in the keys
// Android sends. Read from the physical network (PhysicalPath), so the
// answers hold while our tunnel is up.

import CFNetwork
import CoreTelephony
import CryptoKit
import Foundation
import Network
import os.log

final class NetworkFacts {
    static let shared = NetworkFacts()

    let path = PhysicalPath(label: "com.example.fortivavpn.path")

    private static let log = OSLog(subsystem: "com.example.fortivavpn", category: "network")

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
        // No "carrier": iOS gives apps a fixed placeholder for the SIM's
        // operator (CTCarrier, deprecated since iOS 16), so iOS sends none.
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
    /// Each reading goes to the unified log in fixed words and counts
    /// (ScopedInterfaces), so a test on a phone can record what it says
    /// with and without another app's VPN up.
    static func vpnInterfaceIsUp() -> Bool? {
        vpnInterfaceCount().map { $0 > 0 }
    }

    /// How many VPN interfaces have their own proxy scope, read as
    /// vpnInterfaceIsUp reads them. Nil when the system does not say.
    /// TunnelManager.takeSlot waits for the count to fall.
    static func vpnInterfaceCount() -> Int? {
        guard let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any],
              let scoped = settings["__SCOPED__"] as? [String: Any] else {
            os_log("other vpn: unknown", log: log, type: .default)
            return nil
        }
        let kinds = ScopedInterfaces(names: scoped.keys)
        kinds.write(to: log)
        return kinds.vpnCount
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
    /// checks. With `throughTunnel` it is IPv4 with no prefix, because the
    /// tunnel refuses IPv6. Otherwise it is what the phone's network has.
    func nat64Params(throughTunnel: Bool) -> [String: Any] {
        if throughTunnel { return ["ipv4": true, "prefixes": [String]()] }
        return PhysicalPath.nat64Params(path.current(wait: 1))
    }

    /// The index of the phone's own interface, Wi-Fi or cellular, for
    /// bindChecks. The path leaves VPN tunnels out, and its first interface
    /// is the one the system prefers. Nil when there is no usable network.
    func checkInterface() -> Int? {
        guard let path = path.current(wait: 1), path.status == .satisfied,
              let first = path.availableInterfaces.first(where: { $0.type != .other && $0.type != .loopback }),
              first.index > 0 else {
            return nil
        }
        return first.index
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

/// The interfaces that have their own proxy scope, by kind: the four kinds
/// vpnInterfaceIsUp counts as a VPN's (a name with tun, ipsec, ppp or tap
/// in it) and every other, such as Wi-Fi and cellular. Counts only, so the
/// log line holds no interface's name.
struct ScopedInterfaces: Equatable {
    private(set) var tun = 0
    private(set) var ipsec = 0
    private(set) var ppp = 0
    private(set) var tap = 0
    private(set) var other = 0

    init<Names: Sequence>(names: Names) where Names.Element == String {
        for name in names {
            if name.contains("ipsec") {
                ipsec += 1
            } else if name.contains("ppp") {
                ppp += 1
            } else if name.contains("tap") {
                tap += 1
            } else if name.contains("tun") {
                tun += 1
            } else {
                other += 1
            }
        }
    }

    /// How many of them are a VPN's.
    var vpnCount: Int { tun + ipsec + ppp + tap }

    /// Whether one of them is a VPN's.
    var vpnUp: Bool { vpnCount > 0 }

    /// One line in the unified log: what vpnInterfaceIsUp answers, and the
    /// counts.
    func write(to log: OSLog) {
        if vpnUp {
            os_log("other vpn: yes; scoped interfaces: tun %{public}ld, ipsec %{public}ld, ppp %{public}ld, tap %{public}ld, other %{public}ld",
                   log: log, type: .default, tun, ipsec, ppp, tap, other)
        } else {
            os_log("other vpn: no; scoped interfaces: tun %{public}ld, ipsec %{public}ld, ppp %{public}ld, tap %{public}ld, other %{public}ld",
                   log: log, type: .default, tun, ipsec, ppp, tap, other)
        }
    }
}

/// throughputSample: a plain download in the app, with the answer Android
/// gives (lib/services/vpn_service.dart reads it):
///
/// - The connection and the page's answer get capMs each, so the headers
///   must come within twice capMs.
/// - The bytes get capMs from the moment the headers came, and `ms` counts
///   from then, so the rate is the download's and not the setup's. After
///   capMs the next byte ends the download, as Android's read loop ends at
///   the first read that returns after capMs.
/// - A 200 body that stops, with no byte for capMs, answers
///   `failed_bytes` alone: the bytes that had come, which is no reading.
///   The session's idle limit (timeoutIntervalForRequest) is capMs, as
///   Android's read timeout (soTimeout) is, and Android answers the same
///   when it fires. Before clients #781 this answered with the bytes that
///   had come as `bytes`, so a path that stopped each download after a few
///   KB gave a low rate on iOS and no rate on Android, and only Android's
///   stall watch checked the tunnel at once (StallWatch.sampleFailed).
/// - A body cut short by a closed connection answers with the bytes that
///   came, as Android's read loop ends at the end of the stream.
/// - The answer carries the page's `status`.
/// - No answer at all is `failed_bytes` 0. Dart sends the count only while
///   the backend's failed_bytes switch is on.
final class ThroughputSample: NSObject, URLSessionDataDelegate {
    private let capMs: Int
    private let want: Int
    private let done: ([String: Any]?) -> Void
    private let lock = NSLock()
    private var read = 0
    private var status: Int?
    private var headersAt: Date?
    /// capMs have passed since the headers: the next byte ends the download.
    private var capped = false
    private var finished = false
    private var session: URLSession?

    private init(bytes: Int, capMs: Int, done: @escaping ([String: Any]?) -> Void) {
        self.want = bytes
        self.capMs = capMs
        self.done = done
    }

    static func run(bytes: Int, capMs: Int, done: @escaping ([String: Any]?) -> Void) {
        guard bytes > 0, capMs > 0,
              let url = URL(string: "https://speed.cloudflare.com/__down?bytes=\(bytes)") else {
            return done(nil)
        }
        let sample = ThroughputSample(bytes: bytes, capMs: capMs, done: done)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = Double(capMs) / 1000
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: config, delegate: sample, delegateQueue: nil)
        sample.session = session
        session.dataTask(with: url).resume()
        // The connection and the answer: capMs each.
        DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(capMs * 2)) {
            sample.giveUpWithoutHeaders()
        }
    }

    /// The shape of the answer: `failed_bytes` alone without headers, and
    /// for a 200 body that stopped (`stalled`: no byte came for capMs), as
    /// Android answers when its read times out; otherwise the status, the
    /// bytes read and the milliseconds since the headers came.
    static func result(status: Int?, bytes: Int, headersAt: Date?, now: Date,
                       stalled: Bool = false) -> [String: Any] {
        guard let headersAt = headersAt else { return ["failed_bytes": bytes] }
        if stalled && (status ?? 200) == 200 { return ["failed_bytes": bytes] }
        let ms = max(1, Int(now.timeIntervalSince(headersAt) * 1000))
        var sample: [String: Any] = ["bytes": bytes, "ms": ms]
        if let status = status { sample["status"] = status }
        return sample
    }

    /// Whether the download ended because no byte came for capMs: the
    /// session's idle limit. A lost or cancelled connection is not a stall.
    static func stalled(by error: Error?) -> Bool {
        (error as? URLError)?.code == .timedOut
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        lock.lock()
        status = (response as? HTTPURLResponse)?.statusCode
        headersAt = Date()
        lock.unlock()
        // The bytes: capMs from now, and then until the next one. A body
        // that stopped ends at the idle limit, capMs after its last byte,
        // and at the latest capMs after the cap, where Android's last read
        // has timed out too.
        DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(capMs)) { [weak self] in
            self?.reachCap()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(capMs * 2)) { [weak self] in
            self?.finish(cancel: true, stalled: true)
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        read += data.count
        let over = read >= want || capped
        lock.unlock()
        if over { finish(cancel: true) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        finish(cancel: false, stalled: Self.stalled(by: error))
    }

    private func reachCap() {
        lock.lock()
        capped = true
        lock.unlock()
    }

    private func giveUpWithoutHeaders() {
        lock.lock()
        let waiting = headersAt == nil
        lock.unlock()
        if waiting { finish(cancel: true) }
    }

    private func finish(cancel: Bool, stalled: Bool = false) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        let answer = Self.result(status: status, bytes: read, headersAt: headersAt, now: Date(),
                                 stalled: stalled)
        lock.unlock()
        if cancel { session?.invalidateAndCancel() } else { session?.finishTasksAndInvalidate() }
        session = nil
        done(answer)
    }
}

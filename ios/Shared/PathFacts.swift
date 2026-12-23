// What the phone's network can reach, and the process's memory. Compiled
// into the app and the extension.

import Darwin
import Foundation
import Network

/// The phone's own network, without any VPN tunnel. A monitor that leaves
/// out the `.other` interfaces (VPN tunnels are of that type) sees the
/// Wi-Fi or cellular path even while our tunnel is up, which is what the
/// facts the app sends and the extension's NAT64 setting must describe.
final class PhysicalPath {
    private let monitor = NWPathMonitor(prohibitedInterfaceTypes: [.other])
    private let queue: DispatchQueue
    private let lock = NSLock()
    private var latest: NWPath?
    private var waiters: [DispatchSemaphore] = []
    /// Called on the monitor's queue for every path after the first.
    var onChange: ((NWPath) -> Void)?

    init(label: String) {
        queue = DispatchQueue(label: label)
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self = self else { return }
            self.lock.lock()
            let first = self.latest == nil
            self.latest = path
            let waiting = self.waiters
            self.waiters = []
            self.lock.unlock()
            waiting.forEach { $0.signal() }
            if !first { self.onChange?(path) }
        }
        monitor.start(queue: queue)
    }

    deinit { monitor.cancel() }

    func cancel() { monitor.cancel() }

    /// The current path. The first reading can take a moment after start;
    /// this waits up to `wait` for it, and answers nil when none came.
    /// Never wait on the main thread.
    func current(wait: TimeInterval = 0) -> NWPath? {
        lock.lock()
        if let path = latest {
            lock.unlock()
            return path
        }
        guard wait > 0 else {
            lock.unlock()
            return nil
        }
        let signal = DispatchSemaphore(value: 0)
        waiters.append(signal)
        lock.unlock()
        _ = signal.wait(timeout: .now() + wait)
        lock.lock()
        defer { lock.unlock() }
        return latest
    }

    /// Android's names for the path's type: wifi, mobile, ethernet, other,
    /// or none when it is not usable.
    static func networkName(_ path: NWPath) -> String {
        if path.status != .satisfied { return "none" }
        if path.usesInterfaceType(.wifi) { return "wifi" }
        if path.usesInterfaceType(.cellular) { return "mobile" }
        if path.usesInterfaceType(.wiredEthernet) { return "ethernet" }
        return "other"
    }

    /// The core's setNat64 parameters for a path: whether the network has
    /// IPv4 and, when it has not, its NAT64 prefixes. A reading that finds
    /// no prefix gives the well-known one (Nat64Memory).
    static func nat64Params(_ path: NWPath?) -> [String: Any] {
        var memory = Nat64Memory()
        return memory.params(path)
    }

    /// Whether the path is IPv6 only, as setNat64's ipv4 says: false when
    /// the path is not known or not usable, because every network but an
    /// IPv6-only one has IPv4.
    static func ipv6Only(_ path: NWPath?) -> Bool {
        guard let path = path, path.status == .satisfied else { return false }
        return !path.supportsIPv4 && path.supportsIPv6
    }
}

/// What tells one network from another in a path. NWPathMonitor posts a new
/// path whenever anything in it changes, even while the phone stays on the
/// same network, so the extension compares these to tell whether the
/// network really changed. The addresses are compared in memory only: never
/// log, write or send them.
struct PathKey: Equatable {
    struct Interface: Equatable {
        let name: String
        let type: NWInterface.InterfaceType
    }

    /// The words changes(from:) answers, in their order. Their place in this
    /// list is their bit in the extension's log line (bits(_:)), which
    /// ios/device-kit turns back into words (NETWORK_WORDS).
    static let words = ["first", "status", "interfaces", "addresses", "ipv4", "ipv6", "dns", "expensive",
                        "constrained", "back"]

    let status: NWPath.Status
    /// The path's interfaces, in its order.
    let interfaces: [Interface]
    let supportsIPv4: Bool
    let supportsIPv6: Bool
    let supportsDNS: Bool
    let isExpensive: Bool
    let isConstrained: Bool
    /// The global unicast addresses on those interfaces, as bytes.
    let addresses: Set<[UInt8]>

    /// `addresses` are the bytes of each address on the interfaces; only
    /// the ones that count (counts(_:)) are kept.
    init(status: NWPath.Status, interfaces: [Interface], supportsIPv4: Bool, supportsIPv6: Bool,
         supportsDNS: Bool, isExpensive: Bool, isConstrained: Bool, addresses: [[UInt8]]) {
        self.status = status
        self.interfaces = interfaces
        self.supportsIPv4 = supportsIPv4
        self.supportsIPv6 = supportsIPv6
        self.supportsDNS = supportsDNS
        self.isExpensive = isExpensive
        self.isConstrained = isConstrained
        self.addresses = Set(addresses.filter(Self.counts))
    }

    /// The key of a path, with the addresses its interfaces have now.
    init(_ path: NWPath) {
        let interfaces = path.availableInterfaces.map { Interface(name: $0.name, type: $0.type) }
        self.init(status: path.status, interfaces: interfaces, supportsIPv4: path.supportsIPv4,
                  supportsIPv6: path.supportsIPv6, supportsDNS: path.supportsDNS, isExpensive: path.isExpensive,
                  isConstrained: path.isConstrained, addresses: Self.addresses(on: Set(interfaces.map { $0.name })))
    }

    /// A word for each part that differs from `previous`, in the order of
    /// `words`, or "first" when there is none.
    func changes(from previous: PathKey?) -> [String] {
        guard let previous = previous else { return ["first"] }
        var out: [String] = []
        if status != previous.status { out.append("status") }
        if interfaces != previous.interfaces { out.append("interfaces") }
        if addresses != previous.addresses { out.append("addresses") }
        if supportsIPv4 != previous.supportsIPv4 { out.append("ipv4") }
        if supportsIPv6 != previous.supportsIPv6 { out.append("ipv6") }
        if supportsDNS != previous.supportsDNS { out.append("dns") }
        if isExpensive != previous.isExpensive { out.append("expensive") }
        if isConstrained != previous.isConstrained { out.append("constrained") }
        return out
    }

    /// The words as one number, a bit for each word's place in `words`, for
    /// the log line: the extension logs fixed words and numbers only.
    static func bits(_ changed: [String]) -> Int {
        changed.reduce(0) { sum, word in sum | (words.firstIndex(of: word).map { 1 << $0 } ?? 0) }
    }

    /// Whether an address counts: every IPv4 address, and an IPv6 address
    /// outside fe80::/10, whose link-local addresses change with nothing.
    static func counts(_ address: [UInt8]) -> Bool {
        switch address.count {
        case 4: return true
        case 16: return !(address[0] == 0xfe && address[1] & 0xc0 == 0x80)
        default: return false
        }
    }

    /// The bytes of the IPv4 and IPv6 addresses on the named interfaces.
    static func addresses(on names: Set<String>) -> [[UInt8]] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(first) }
        var out: [[UInt8]] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            cursor = entry.pointee.ifa_next
            guard let address = entry.pointee.ifa_addr, names.contains(String(cString: entry.pointee.ifa_name)) else {
                continue
            }
            switch Int32(address.pointee.sa_family) {
            case AF_INET:
                out.append(address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { pointer -> [UInt8] in
                    var raw = pointer.pointee.sin_addr
                    return withUnsafeBytes(of: &raw) { Array($0) }
                })
            case AF_INET6:
                out.append(address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { pointer -> [UInt8] in
                    var raw = pointer.pointee.sin6_addr
                    return withUnsafeBytes(of: &raw) { Array($0) }
                })
            default:
                continue
            }
        }
        return out
    }
}

/// Which of the paths NWPathMonitor posts do the extension's network-change
/// work (a NAT64 reading and the core's networkChanged, which measures a
/// door group's doors again). A path that is usable and has the key of the
/// last path that did the work is the same network and is only counted.
/// A path that was not usable in between makes the next one do the work
/// even on the same network, so the doors are measured again after a loss
/// of the network. On the extension's `work` queue only.
struct PathWork {
    /// The repeats are written to the log at most this often.
    static let unchangedNoteEveryMs: Int64 = 60_000

    enum Decision: Equatable {
        /// Nothing to do: the tunnel is not up, or the path is not usable.
        case nothing
        /// The same network as the last path that did the work.
        case repeated
        /// The work runs; the words say what changed (PathKey.words).
        case work([String])
    }

    /// The key of the last path that did the work, or of the path at start.
    private(set) var last: PathKey?
    /// A path that was not usable came after `last`.
    private(set) var lost = false
    /// The repeats not yet written to the log.
    private(set) var repeats = 0
    /// When the repeats were last written to the log.
    private var notedMs: Int64?

    init(first: PathKey?) {
        last = first
    }

    /// Takes a path's key and answers what to do with it.
    mutating func take(_ key: PathKey, running: Bool) -> Decision {
        guard key.status == .satisfied else {
            lost = true
            return .nothing
        }
        guard running else { return .nothing }
        var words = key.changes(from: last)
        if words.isEmpty && !lost {
            repeats += 1
            return .repeated
        }
        if lost { words.append("back") }
        last = key
        lost = false
        return .work(words)
    }

    /// The repeats to write to the log now, or nil: at most once every
    /// `unchangedNoteEveryMs`. The count starts again after.
    mutating func repeatsToNote(nowMs: Int64) -> Int? {
        guard repeats > 0 else { return nil }
        if let noted = notedMs, nowMs - noted < Self.unchangedNoteEveryMs { return nil }
        let count = repeats
        repeats = 0
        notedMs = nowMs
        return count
    }
}

/// The NAT64 prefixes the core is given across readings.
///
/// A reading on an IPv6-only network can find no prefix: right after a
/// network change the system may not have learned the new network's prefix
/// yet, and while our tunnel is up the lookup can see the tunnel's own IPv4
/// address and answer the plain IPv4 literal. With no prefix the core
/// translates nothing, and every connection to an IPv4 address fails. So
/// a reading that finds none keeps the last prefix this memory read, or,
/// when it has read none, uses the well-known prefix 64:ff9b::/96 (RFC
/// 6052), which many NAT64 networks use.
struct Nat64Memory {
    static let wellKnown = "64:ff9b::/96"

    /// The prefixes of the last reading that found any.
    private(set) var lastRead: [String] = []
    /// The last reading was on an IPv6-only network and found no prefix,
    /// so the prefixes given are kept or well-known ones, worth reading
    /// again.
    private(set) var guessed = false

    /// The setNat64 parameters for a path, read now. Blocks for a lookup on
    /// an IPv6-only network; never on the main thread.
    mutating func params(_ path: NWPath?) -> [String: Any] {
        let ipv6Only = PhysicalPath.ipv6Only(path)
        return params(ipv6Only: ipv6Only, read: ipv6Only ? Nat64.prefixes() : [])
    }

    /// The setNat64 parameters for a reading: whether the network is IPv6
    /// only, and the prefixes Nat64.prefixes() found on it.
    mutating func params(ipv6Only: Bool, read: [String]) -> [String: Any] {
        guard ipv6Only else {
            guessed = false
            return ["ipv4": true, "prefixes": [String]()]
        }
        if !read.isEmpty {
            lastRead = read
            guessed = false
            return ["ipv4": false, "prefixes": read]
        }
        guessed = true
        return ["ipv4": false, "prefixes": lastRead.isEmpty ? [Self.wellKnown] : lastRead]
    }

    /// Reads the prefix again while the last reading only guessed it: the
    /// parameters to send when the reading finds a prefix that differs
    /// from `sent`, else nil. Reads nothing when the prefix is not guessed.
    /// A path of the same network does no other network-change work
    /// (PathWork), so this is what keeps a guessed prefix from staying
    /// until the network changes.
    mutating func readAgain(_ path: NWPath?, sent: [String]) -> [String: Any]? {
        guard guessed else { return nil }
        let ipv6Only = PhysicalPath.ipv6Only(path)
        return readAgain(ipv6Only: ipv6Only, read: { ipv6Only ? Nat64.prefixes() : [] }, sent: sent)
    }

    /// readAgain with the reading given as a function, so a test can count
    /// the lookups.
    mutating func readAgain(ipv6Only: Bool, read: () -> [String], sent: [String]) -> [String: Any]? {
        guard guessed else { return nil }
        let found = self.params(ipv6Only: ipv6Only, read: read())
        guard !guessed, (found["prefixes"] as? [String] ?? []) != sent else { return nil }
        return found
    }
}

/// The NAT64 prefixes of an IPv6-only network.
///
/// iOS gives an app no call for them, so they are read the way RFC 7050
/// describes: iOS synthesizes an IPv6 address for an IPv4 literal on such
/// a network, and the well-known address 192.0.0.170 sits inside that
/// address at a place that gives away the prefix's length (RFC 6052).
enum Nat64 {
    /// 192.0.0.170, the address RFC 7050 reserves for this.
    static let probe: [UInt8] = [192, 0, 0, 170]

    /// The prefixes, as text such as "2001:db8:64::/96". Empty when the network
    /// synthesizes nothing. Blocks for a lookup; never on the main thread.
    static func prefixes() -> [String] {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        hints.ai_flags = AI_V4MAPPED_CFG | AI_ADDRCONFIG
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo("192.0.0.170", nil, &hints, &list) == 0, let first = list else { return [] }
        defer { freeaddrinfo(first) }
        var out: [String] = []
        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let entry = cursor {
            if entry.pointee.ai_family == AF_INET6, let address = entry.pointee.ai_addr {
                let bytes = address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { pointer -> [UInt8] in
                    var raw = pointer.pointee.sin6_addr
                    return withUnsafeBytes(of: &raw) { Array($0) }
                }
                if let prefix = prefix(of: bytes), !out.contains(prefix) { out.append(prefix) }
            }
            cursor = entry.pointee.ai_next
        }
        return out
    }

    /// Where the four bytes of an IPv4 address sit for each prefix length
    /// (RFC 6052, section 2.2). Byte 8 is always skipped.
    static let layouts: [(bits: Int, at: [Int])] = [
        (96, [12, 13, 14, 15]),
        (64, [9, 10, 11, 12]),
        (56, [7, 9, 10, 11]),
        (48, [6, 7, 9, 10]),
        (40, [5, 6, 7, 9]),
        (32, [4, 5, 6, 7]),
    ]

    /// The prefix of a synthesized address of 192.0.0.170, or nil when the
    /// address holds it at no RFC 6052 place, or is IPv4-mapped.
    static func prefix(of address: [UInt8]) -> String? {
        guard address.count == 16 else { return nil }
        // ::ffff:0:0/96, an IPv4-mapped address: the network has IPv4.
        if address[0..<10].allSatisfy({ $0 == 0 }) && address[10] == 0xff && address[11] == 0xff {
            return nil
        }
        for layout in layouts where layout.at.map({ address[$0] }) == probe {
            var masked = [UInt8](repeating: 0, count: 16)
            for i in 0..<(layout.bits / 8) { masked[i] = address[i] }
            return "\(text(masked))/\(layout.bits)"
        }
        return nil
    }

    static func text(_ bytes: [UInt8]) -> String {
        var raw = in6_addr()
        withUnsafeMutableBytes(of: &raw) { $0.copyBytes(from: bytes) }
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        _ = inet_ntop(AF_INET6, &raw, &buffer, socklen_t(INET6_ADDRSTRLEN))
        return String(cString: buffer)
    }
}

/// The process's memory as iOS counts it against a packet tunnel
/// extension's 50 MiB: phys_footprint (design section 2.19).
enum Footprint {
    static func mib() -> Double? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return (Double(info.phys_footprint) / 1_048_576 * 10).rounded() / 10
    }
}

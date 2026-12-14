// What the app hands the packet tunnel extension, and the fixed names both
// processes share. Compiled into the app and the extension.

import Foundation
import NetworkExtension

/// The identifiers the app and the extension share. The app group comes
/// from the target's Info.plist (`FortivaAppGroup`, set from the
/// FORTIVA_APP_GROUP build setting), so moving to another group is a change
/// of one build setting.
enum TunnelIds {
    /// The extension's bundle identifier: the app's own, then ".tunnel-ext".
    static var extensionBundleId: String {
        let main = Bundle.main.bundleIdentifier ?? ""
        if main.hasSuffix(".tunnel-ext") { return main }
        return main + ".tunnel-ext"
    }

    /// Whether `manager` is our configuration: the one that starts this
    /// extension.
    static func isOurs(_ manager: NEVPNManager?) -> Bool {
        (manager?.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier
            == extensionBundleId
    }

    static var appGroup: String? {
        let value = Bundle.main.object(forInfoDictionaryKey: "FortivaAppGroup") as? String
        guard let group = value, !group.isEmpty, !group.contains("$(") else { return nil }
        return group
    }

    /// The app group's folder, or nil when the group is missing (a build
    /// signed without it).
    static var groupFolder: URL? {
        guard let group = appGroup else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    }

    /// A folder of this process's own, outside the app group, for the core's
    /// crash traces: the app group holds only state.json.
    static func privateFolder(_ name: String) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent(name, isDirectory: true)
    }

    /// The app's version and build, for the core's hello and diagnostics.
    static var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let short = info["CFBundleShortVersionString"] as? String ?? "0"
        let build = info["CFBundleVersion"] as? String ?? "0"
        return "\(short)+\(build)"
    }
}

/// The interface the extension gives the tunnel (design section 2.9). The
/// addresses sit inside the networks of the core's iOS adapter
/// (config.IOSAdapter in windows/core/internal/config/config.go), so the
/// core's rule that refuses the interface's own network matches them. As on
/// macOS, the core's IPv4 address is the far end and the interface takes the
/// next one. TestTheIOSExtensionSitsInsideTheTunnelNetworks in that package
/// checks these constants.
enum TunnelInterface {
    static let remoteAddress = "10.102.111.1"
    static let ipv4Address = "10.102.111.2"
    static let ipv4Mask = "255.255.255.252"
    static let ipv6Address = "fd66:6f72:7469:7661::2"
    static let ipv6PrefixLength = 126
    /// Android's and the desktop's MTU.
    static let mtu = 1500
}

/// The connect call's arguments, as Dart sent them
/// (lib/services/vpn_service.dart), stored whole in the VPN configuration
/// as one versioned JSON object. A start the app did not make (the
/// Settings switch, a start by iOS) rebuilds the same tunnel from it.
struct TunnelPayload {
    static let version = 1
    /// The key in NETunnelProviderProtocol.providerConfiguration.
    static let key = "payload"

    /// The resolver the tunnel asks when the person chose none, and the one
    /// it asks while adult sites are blocked: config.DefaultDNS and
    /// config.FamilyDNS.
    static let defaultDNS = "1.1.1.1"
    static let familyDNS = "1.1.1.3"

    /// The connect arguments.
    let arguments: [String: Any]

    /// Reads the connect call's arguments. Nil when there is no link or a
    /// value JSON cannot hold.
    init?(arguments raw: Any?) {
        guard let map = raw as? [String: Any],
              let link = map["link"] as? String,
              !link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              JSONSerialization.isValidJSONObject(map) else {
            return nil
        }
        arguments = map
    }

    /// Reads the payload a VPN configuration holds. Nil when it is missing,
    /// of another version, or has no link.
    init?(providerConfiguration: [String: Any]?) {
        guard let text = providerConfiguration?[Self.key] as? String,
              let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let map = object as? [String: Any],
              (map["v"] as? Int) == Self.version else {
            return nil
        }
        self.init(arguments: map["connect"])
    }

    /// What goes into providerConfiguration.
    var providerConfiguration: [String: Any] {
        let object: [String: Any] = ["v": Self.version, "connect": arguments]
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
        return [Self.key: String(data: data, encoding: .utf8) ?? ""]
    }

    var link: String { arguments["link"] as? String ?? "" }

    /// Whether this connect may take the VPN slot from another app's VPN.
    var takeSlot: Bool { arguments["take_slot"] as? Bool ?? false }

    var blockAdult: Bool { arguments["block_adult"] as? Bool ?? false }

    /// The same payload with the setting to block adult content changed.
    func settingBlockAdult(_ on: Bool) -> TunnelPayload {
        var map = arguments
        if on { map["block_adult"] = true } else { map.removeValue(forKey: "block_adult") }
        return TunnelPayload(arguments: map) ?? self
    }

    /// The country whose sites and addresses go around the tunnel, as two
    /// lower-case letters, or nil while the setting is off. The core sends
    /// nothing around for a code it does not know (directCountry in
    /// windows/core/internal/config/direct.go).
    var directCountry: String? { (arguments["direct_country"] as? String).flatMap(Self.countryCode) }

    /// The same payload with that country changed; nil, or a text that is
    /// no code, turns it off.
    func settingDirectCountry(_ code: String?) -> TunnelPayload {
        var map = arguments
        map.removeValue(forKey: "direct_country")
        if let normal = code.flatMap(Self.countryCode) { map["direct_country"] = normal }
        return TunnelPayload(arguments: map) ?? self
    }

    /// `text` as a country code in lower case, or nil when it is not two
    /// letters.
    static func countryCode(_ text: String) -> String? {
        let code = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return code.count == 2 && code.unicodeScalars.allSatisfy({ ("a"..."z").contains($0) }) ? code : nil
    }

    /// The DNS screen's resolvers that the core accepts. Dart sends them as
    /// "ip,ip". The core refuses the whole start when one of them is not an
    /// address it reads (isCoreResolver), so one it would refuse is dropped
    /// here and never reaches prepare. A payload saved by an older build, or
    /// started from Settings without the app, can still hold one.
    var dns: [String] {
        let raw: [String]
        if let text = arguments["dns"] as? String {
            raw = text.split(separator: ",").map(String.init)
        } else if let list = arguments["dns"] as? [String] {
            raw = list
        } else {
            raw = []
        }
        return raw.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter(Self.isCoreResolver)
    }

    /// The resolvers the tunnel asks, as the core chooses them
    /// (config.dnsServers): the person's, each once, or the default. The
    /// extension hands these to iOS.
    var resolvers: [String] {
        var out: [String] = []
        for server in dns where !out.contains(server) {
            out.append(server)
        }
        if out.isEmpty { out = [blockAdult ? Self.familyDNS : Self.defaultDNS] }
        return out
    }

    /// The request of the core's "prepare" (config.Request in
    /// windows/core/internal/config), built from the connect arguments as
    /// the desktop builds it (lib/services/desktop_tunnel.dart).
    var coreRequest: [String: Any] {
        var out: [String: Any] = ["link": link]
        if let list = arguments["alternates"] as? [Any], !list.isEmpty { out["alternates"] = list }
        if let list = arguments["exits"] as? [Any], !list.isEmpty { out["exits"] = list }
        if let list = arguments["penalties"] as? [Any], !list.isEmpty { out["penalties"] = list }
        let servers = dns
        if !servers.isEmpty { out["dns"] = servers }
        if blockAdult { out["blockAdult"] = true }
        if let country = directCountry { out["directCountry"] = country }
        // Outbounds as JSON text, one per entry, "" for an entry without
        // one. The core checks each one before it uses it.
        if let list = arguments["doorOutbounds"] as? [Any],
           list.contains(where: { ($0 as? String).map { !$0.isEmpty } ?? false }) {
            out["doorOutbounds"] = list
        }
        if let list = arguments["own_doors"] as? [Any], !list.isEmpty { out["ownDoors"] = list }
        if let every = Self.int(arguments["move_back_every_s"]) { out["moveBackEverySec"] = every }
        // The backend's session readings; zero is off.
        if let ms = Self.int(arguments["session_sample_ms"]), ms > 0 { out["sessionSampleMs"] = ms }
        if let ms = Self.int(arguments["session_stall_ms"]), ms > 0 { out["sessionStallMs"] = ms }
        if let bytes = Self.int(arguments["session_busy_bytes"]), bytes > 0 { out["sessionBusyBytes"] = bytes }
        return out
    }

    /// An integer the codec or JSON gave, never a Bool.
    static func int(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else {
            return nil
        }
        return number.intValue
    }

    /// Whether the core takes `text` as a resolver: the rule of
    /// config.dnsServers in windows/core/internal/config/config.go, which
    /// reads it with Go's netip.ParseAddr and wants IPv4. That is four
    /// decimal parts of 0 to 255, each without a leading zero, and nothing
    /// else. lib/utils/core_resolvers.dart is the same rule for the DNS
    /// screen and the desktop apps.
    static func isCoreResolver(_ text: String) -> Bool {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        for part in parts {
            let digits = Array(part.utf8)
            guard (1...3).contains(digits.count),
                  digits.allSatisfy({ $0 >= UInt8(ascii: "0") && $0 <= UInt8(ascii: "9") }),
                  digits.count == 1 || digits[0] != UInt8(ascii: "0"),
                  let value = Int(part), value <= 255 else {
                return false
            }
        }
        return true
    }
}

extension TunnelPayload {
    /// The interface: IPv4 and IPv6 routes into the tunnel, the resolvers,
    /// and the MTU (design sections 2.9 and 2.10).
    ///
    /// Every IPv4 and IPv6 address enters the tunnel, the local networks
    /// too, and no route is left out. The extension's own sockets do not
    /// enter its tunnel. The core answers IPv6 with a reset at once, so
    /// apps fall back to IPv4 and nothing leaves over IPv6 outside the
    /// tunnel. Every lookup goes to the tunnel's resolvers.
    var networkSettings: NEPacketTunnelNetworkSettings {
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: TunnelInterface.remoteAddress)
        let ipv4 = NEIPv4Settings(addresses: [TunnelInterface.ipv4Address], subnetMasks: [TunnelInterface.ipv4Mask])
        ipv4.includedRoutes = [NEIPv4Route.default()]
        ipv4.excludedRoutes = []
        settings.ipv4Settings = ipv4
        let ipv6 = NEIPv6Settings(
            addresses: [TunnelInterface.ipv6Address],
            networkPrefixLengths: [NSNumber(value: TunnelInterface.ipv6PrefixLength)]
        )
        ipv6.includedRoutes = [NEIPv6Route.default()]
        ipv6.excludedRoutes = []
        settings.ipv6Settings = ipv6
        let dns = NEDNSSettings(servers: resolvers)
        dns.matchDomains = [""]
        settings.dnsSettings = dns
        settings.mtu = NSNumber(value: TunnelInterface.mtu)
        return settings
    }
}

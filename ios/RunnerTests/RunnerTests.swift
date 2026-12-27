// The simulator tests of the iOS tunnel (design section 3.3). A packet
// tunnel cannot run in the simulator, so these test everything around it:
// the connect payload and the core request built from it, the status
// stream's lines and failure words, the error codes, the record in the app
// group, the interface's settings, the channel's threading, and the real
// FortivaCore binary (its simulator slice) on the app's and the
// extension's code paths.
//
// Every address is a documentation address and every id is made up.

import Flutter
import Network
import NetworkExtension
import XCTest
@testable import Runner

// MARK: - Fakes

final class FakeCore: CoreCalling {
    private let lock = NSLock()
    private(set) var calls: [(method: String, onMain: Bool)] = []
    /// The parameters of each call, in order.
    private(set) var sent: [(method: String, params: [String: Any]?)] = []
    var answers: [String: CoreAnswer] = [:]

    func initialize(_ params: [String: Any]) -> CoreAnswer {
        note("init")
        return CoreAnswer(ok: true, result: [String: Any](), code: nil, message: nil)
    }

    func call(_ method: String, _ params: [String: Any]?) -> CoreAnswer {
        note(method)
        lock.lock()
        defer { lock.unlock() }
        sent.append((method, params))
        return answers[method] ?? CoreAnswer(ok: true, result: nil, code: nil, message: nil)
    }

    func attachTun(_ fd: Int32) -> CoreAnswer {
        note("attach")
        return CoreAnswer(ok: true, result: nil, code: nil, message: nil)
    }

    private func note(_ method: String) {
        lock.lock()
        calls.append((method, Thread.isMainThread))
        lock.unlock()
    }

    var methods: [String] {
        lock.lock()
        defer { lock.unlock() }
        return calls.map { $0.method }
    }

    /// The parameters of every call of one method, in order.
    func params(of method: String) -> [[String: Any]] {
        lock.lock()
        defer { lock.unlock() }
        return sent.filter { $0.method == method }.map { $0.params ?? [:] }
    }
}

/// The start id kept as reported, in memory, shared by the launches of a
/// test as UserDefaults are by the app's.
final class MemoryReportedStart: ReportedStartKeeping {
    var startId: Int64?
}

/// The ends the extension kept, in memory.
final class MemoryKeptEnds: TunnelEndKeeping {
    var records: [TunnelRecord] = []
    func all() -> [TunnelRecord] { records.sorted { $0.startId < $1.startId } }
    func remove(_ startId: Int64) { records.removeAll { $0.startId == startId } }
}

final class FakeTunnel: TunnelControlling {
    var isUp = false
    var connected: [TunnelPayload] = []
    var stats: CoreAnswer?
    let reported = MemoryReportedStart()
    lazy var flow = StatusFlow(reported: reported)
    var launchNow: Int64 = 0

    func connect(_ payload: TunnelPayload, completion: @escaping (FlutterError?) -> Void) {
        connected.append(payload)
        completion(nil)
    }

    /// Why each stop was made.
    var stops: [AppStop] = []
    func disconnect(reason: AppStop, completion: @escaping () -> Void) {
        stops.append(reason)
        completion()
    }
    func statusWord(completion: @escaping (String) -> Void) { completion("disconnected") }
    func vpnPermission(completion: @escaping (Bool) -> Void) { completion(true) }
    func setBlockAdult(_ on: Bool, completion: @escaping () -> Void) { completion() }
    var directCountries: [String?] = []
    func setDirectCountry(_ code: String?, completion: @escaping () -> Void) {
        directCountries.append(code)
        completion()
    }

    var forgets = 0
    var forgetError: FlutterError?
    func forgetPayload(completion: @escaping (FlutterError?) -> Void) {
        forgets += 1
        completion(forgetError)
    }

    func send(_ method: String, _ params: [String: Any]?, timeout: TimeInterval, completion: @escaping (CoreAnswer?) -> Void) {
        completion(stats)
    }

    func takeEnd(completion: @escaping ([String: Any]?) -> Void) {
        completion(flow.takeSeen())
    }

    func takeEndAtLaunch(completion: @escaping ([String: Any]?) -> Void) {
        completion(flow.takeAtLaunch(now: launchNow))
    }

    func endAtLaunchFiled() {
        flow.filedAtLaunch()
    }

    /// The facts of a failed start, given once.
    var startFailure: [String: Any]?
    func takeStartFailure(completion: @escaping ([String: Any]?) -> Void) {
        let facts = startFailure
        startFailure = nil
        completion(facts)
    }

    /// What otherVpn and takeSlot answer, and the takes asked for.
    var otherVpnHolds = false
    var takeAnswer = false
    var takes = 0
    func otherVpnHoldsSlot(completion: @escaping (Bool) -> Void) { completion(otherVpnHolds) }
    func takeSlot(completion: @escaping (Bool) -> Void) {
        takes += 1
        completion(takeAnswer)
    }
}

final class FakeFacts: NetworkFactsProviding {
    /// The phone's own interface; nil is no usable network.
    var interface: Int? = 5
    /// What the phone's network has, on an IPv6-only network with NAT64.
    static let ownNetwork: [String: Any] = ["ipv4": false, "prefixes": ["64:ff9b::/96"]]

    func diagnostics() -> [String: Any] { ["network": "wifi"] }
    func place(ourTunnelUp: Bool) -> [String: Any] { ["time_zone": "UTC"] }
    func ipv6Route() -> Bool? { true }
    func linkFacts() -> [String: Any] { ["transport": "wifi"] }
    func networkTypes() -> [String] { ["wifi"] }
    func nat64Params(throughTunnel: Bool) -> [String: Any] {
        throughTunnel ? ["ipv4": true, "prefixes": [String]()] : Self.ownNetwork
    }
    func checkInterface() -> Int? { interface }
    func networkKey(saltHex: String?, periodSeconds: Int) -> [String: Any]? { nil }
    func metered() -> Bool? { false }
    func networkName() -> String? { "wifi" }
}

/// A web server on this machine's loopback interface that answers every
/// request with 204, for the real core's control fetch.
final class LocalSite {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "local-site")

    init() throws {
        let params = NWParameters.tcp
        params.requiredInterfaceType = .loopback
        listener = try NWListener(using: params)
        listener.newConnectionHandler = { [queue] connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { _, _, _, _ in
                let reply = Data("HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n".utf8)
                connection.send(content: reply, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
    }

    /// Starts listening and returns the port, 0 when it did not start.
    func start() -> UInt16 {
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready, .failed, .cancelled: ready.signal()
            default: break
            }
        }
        listener.start(queue: queue)
        _ = ready.wait(timeout: .now() + 5)
        return listener.port?.rawValue ?? 0
    }

    func stop() { listener.cancel() }
}

/// A link to a documentation address, with a made-up id.
let testLink = "vless://00000000-0000-4000-8000-000000000001@192.0.2.1:443?security=tls&sni=example.net&type=ws&host=example.net&path=%2Fws#door"
let testAlternate = "vless://00000000-0000-4000-8000-000000000002@198.51.100.1:443?security=tls&sni=example.com&type=grpc&serviceName=g#spare"

/// The connect arguments as lib/services/vpn_service.dart sends them.
func dartConnectArguments() -> [String: Any] {
    [
        "link": testLink,
        "alternates": [testAlternate],
        "exits": ["7", ""],
        "penalties": [0, 1500],
        "doorOutbounds": ["", ""],
        "own_doors": [1],
        "move_back_every_s": 600,
        "dns": "9.9.9.9, 9.9.9.9,149.112.112.112",
        "block_adult": true,
        "direct_country": "ru",
        "take_slot": true,
        "session_sample_ms": 5000,
        "session_stall_ms": 0,
        "session_busy_bytes": 65536,
    ]
}

// MARK: - The payload and the core request

final class PayloadTests: XCTestCase {
    func testAConnectWithoutALinkIsRefused() {
        XCTAssertNil(TunnelPayload(arguments: nil))
        XCTAssertNil(TunnelPayload(arguments: ["dns": "1.1.1.1"]))
        XCTAssertNil(TunnelPayload(arguments: ["link": "  "]))
        XCTAssertNotNil(TunnelPayload(arguments: ["link": testLink]))
    }

    func testThePayloadIsStoredWholeAndVersioned() throws {
        let payload = try XCTUnwrap(TunnelPayload(arguments: dartConnectArguments()))
        let stored = payload.providerConfiguration
        let text = try XCTUnwrap(stored[TunnelPayload.key] as? String)
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        XCTAssertEqual(object["v"] as? Int, 1)
        let back = try XCTUnwrap(TunnelPayload(providerConfiguration: stored))
        XCTAssertEqual(back.link, testLink)
        XCTAssertEqual(back.coreRequest as NSDictionary, payload.coreRequest as NSDictionary)
        XCTAssertTrue(back.takeSlot)
    }

    func testAPayloadOfAnotherVersionIsNotRead() {
        let other = ["payload": #"{"v":2,"connect":{"link":"x"}}"#]
        XCTAssertNil(TunnelPayload(providerConfiguration: other))
        XCTAssertNil(TunnelPayload(providerConfiguration: ["vlessLink": testLink]))
        XCTAssertNil(TunnelPayload(providerConfiguration: nil))
    }

    func testTheCoreRequestHasTheDesktopsNames() throws {
        let request = try XCTUnwrap(TunnelPayload(arguments: dartConnectArguments())).coreRequest
        XCTAssertEqual(request["link"] as? String, testLink)
        XCTAssertEqual(request["alternates"] as? [String], [testAlternate])
        XCTAssertEqual(request["exits"] as? [String], ["7", ""])
        XCTAssertEqual(request["penalties"] as? [Int], [0, 1500])
        XCTAssertEqual(request["dns"] as? [String], ["9.9.9.9", "9.9.9.9", "149.112.112.112"])
        XCTAssertEqual(request["blockAdult"] as? Bool, true)
        XCTAssertEqual(request["directCountry"] as? String, "ru")
        XCTAssertEqual(request["ownDoors"] as? [Int], [1])
        XCTAssertEqual(request["moveBackEverySec"] as? Int, 600)
        XCTAssertEqual(request["sessionSampleMs"] as? Int, 5000)
        XCTAssertEqual(request["sessionBusyBytes"] as? Int, 65536)
        // Zero turns a reading off, and a list of empty outbounds is none.
        XCTAssertNil(request["sessionStallMs"])
        XCTAssertNil(request["doorOutbounds"])
        // Every key is a field of the core's config.Request, which refuses
        // any other.
        let fields: Set<String> = ["link", "alternates", "exits", "penalties", "dns", "blockAdult",
                                   "directCountry", "doorOutbounds", "ownDoors", "moveBackEverySec", "sessionSampleMs",
                                   "sessionStallMs", "sessionBusyBytes"]
        XCTAssertTrue(Set(request.keys).isSubset(of: fields), "\(request.keys)")
    }

    func testDoorOutboundsGoWhenOneDoorHasOne() throws {
        var args = dartConnectArguments()
        args["doorOutbounds"] = [#"{"outbound":{"tag":"proxy","protocol":"vless"}}"#, ""]
        let request = try XCTUnwrap(TunnelPayload(arguments: args)).coreRequest
        XCTAssertEqual((request["doorOutbounds"] as? [String])?.count, 2)
    }

    func testTheResolversAreTheCoresChoice() throws {
        XCTAssertEqual(TunnelPayload(arguments: ["link": testLink])?.resolvers, ["1.1.1.1"])
        XCTAssertEqual(TunnelPayload(arguments: ["link": testLink, "block_adult": true])?.resolvers, ["1.1.1.3"])
        XCTAssertEqual(TunnelPayload(arguments: dartConnectArguments())?.resolvers, ["9.9.9.9", "149.112.112.112"])
        XCTAssertEqual(TunnelPayload(arguments: ["link": testLink, "dns": "2001:db8::1,nope"])?.resolvers, ["1.1.1.1"])
    }

    /// What Go's netip.ParseAddr, then Is4, says of each text: the core's
    /// rule for a resolver (dnsServers in windows/core/internal/config).
    /// test/core_resolvers_test.dart holds the same table for the DNS screen.
    static let resolverCases: [(String, Bool)] = [
        ("1.1.1.1", true), ("0.0.0.0", true), ("255.255.255.255", true), ("9.9.9.9", true),
        ("10.0.0.1", true), ("192.0.2.53", true),
        ("01.1.1.1", false), ("1.1.1.01", false), ("00.1.1.1", false), ("192.0.2.010", false),
        ("1.1.1.0001", false), ("256.1.1.1", false), ("1111.1.1.1", false), ("1.1.1", false),
        ("1.1.1.1.1", false), ("1..1.1", false), (".1.1.1", false), ("1.1.1.1.", false),
        ("+1.1.1.1", false), ("-0.1.1.1", false), ("0x1.1.1.1", false), ("1.1.1.1:53", false),
        ("1.1.1.1/32", false), ("1.1.1.1%en0", false), ("2001:db8::1", false),
        ("::ffff:192.0.2.1", false), ("one.one.one.one", false), ("\u{0661}.\u{0661}.\u{0661}.\u{0661}", false),
        ("", false),
    ]

    func testAResolverTheCoreRefusesNeverReachesIt() throws {
        for (text, ok) in Self.resolverCases {
            XCTAssertEqual(TunnelPayload.isCoreResolver(text), ok, text)
        }
        let mixed = try XCTUnwrap(TunnelPayload(arguments: ["link": testLink, "dns": " 01.1.1.1, 192.0.2.53 ,0x1.1.1.1"]))
        XCTAssertEqual(mixed.coreRequest["dns"] as? [String], ["192.0.2.53"])
        XCTAssertEqual(mixed.resolvers, ["192.0.2.53"])
        // None the core takes: no resolvers in the request, and the core's
        // default on the interface.
        let none = try XCTUnwrap(TunnelPayload(arguments: ["link": testLink, "dns": "192.0.2.010", "block_adult": true]))
        XCTAssertNil(none.coreRequest["dns"])
        XCTAssertEqual(none.resolvers, ["1.1.1.3"])
        let list = try XCTUnwrap(TunnelPayload(arguments: ["link": testLink, "dns": ["256.0.0.1", "198.51.100.53\n"]]))
        XCTAssertEqual(list.coreRequest["dns"] as? [String], ["198.51.100.53"])
    }

    func testBlockAdultChangesOnlyThatSetting() throws {
        let payload = try XCTUnwrap(TunnelPayload(arguments: ["link": testLink, "dns": "9.9.9.9"]))
        let on = payload.settingBlockAdult(true)
        XCTAssertTrue(on.blockAdult)
        XCTAssertEqual(on.coreRequest["dns"] as? [String], ["9.9.9.9"])
        XCTAssertFalse(on.settingBlockAdult(false).blockAdult)
        XCTAssertNil(on.settingBlockAdult(false).coreRequest["blockAdult"])
    }

    func testTheDirectCountryIsOffUntilOneIsPicked() throws {
        let payload = try XCTUnwrap(TunnelPayload(arguments: ["link": testLink, "block_adult": true]))
        XCTAssertNil(payload.directCountry)
        XCTAssertNil(payload.coreRequest["directCountry"])
        let iran = payload.settingDirectCountry("IR")
        XCTAssertEqual(iran.directCountry, "ir")
        XCTAssertEqual(iran.coreRequest["directCountry"] as? String, "ir")
        XCTAssertTrue(iran.blockAdult)
        XCTAssertNil(iran.settingDirectCountry(nil).coreRequest["directCountry"])
        // Not a code: the setting stays off, and the stored payload drops it.
        let bad = iran.settingDirectCountry("iran")
        XCTAssertNil(bad.directCountry)
        XCTAssertNil(bad.arguments["direct_country"])
        XCTAssertNil(TunnelPayload(arguments: ["link": testLink, "direct_country": "1r"])?.directCountry)
    }
}

// MARK: - After the account is deleted

final class ForgetPayloadTests: XCTestCase {
    /// The configuration a connect saves, as TunnelManager.connect makes it.
    func savedByAConnect() throws -> NETunnelProviderManager {
        let manager = NETunnelProviderManager()
        TunnelManager.configure(manager, try XCTUnwrap(TunnelPayload(arguments: dartConnectArguments())))
        return manager
    }

    /// The parts of the connect that name a server.
    let doorParts = [testLink, testAlternate, "192.0.2.1", "198.51.100.1", "00000000-0000-4000-8000-000000000001"]

    func testTheLinkIsTakenOutAndTheConfigurationStaysOurs() throws {
        let manager = try savedByAConnect()
        let before = try XCTUnwrap(manager.protocolConfiguration as? NETunnelProviderProtocol)
        XCTAssertEqual(TunnelPayload(providerConfiguration: before.providerConfiguration)?.link, testLink)

        XCTAssertTrue(TunnelManager.removePayload(from: manager))

        let config = try XCTUnwrap(manager.protocolConfiguration as? NETunnelProviderProtocol)
        XCTAssertNil(config.providerConfiguration)
        // What the extension reads at a start: nothing, so a start from
        // Settings fails rather than use the old link.
        XCTAssertNil(TunnelPayload(providerConfiguration: config.providerConfiguration))
        // Still ours and still switched on, so the next connect saves over
        // it without the Add VPN Configurations alert.
        XCTAssertEqual(config.providerBundleIdentifier, TunnelIds.extensionBundleId)
        XCTAssertEqual(config.serverAddress, "Fortiva")
        XCTAssertFalse(config.disconnectOnSleep)
        XCTAssertTrue(manager.isEnabled)
        XCTAssertEqual(manager.localizedDescription, "Fortiva VPN")
        for part in doorParts {
            XCTAssertFalse(String(describing: config).contains(part), "the configuration still names a door")
        }
    }

    func testTheDescriptionWouldShowALinkLeftBehind() throws {
        // The check above reads the configuration's description, which
        // holds the payload while one is there.
        let config = try XCTUnwrap(try savedByAConnect().protocolConfiguration as? NETunnelProviderProtocol)
        XCTAssertTrue(doorParts.contains { String(describing: config).contains($0) })
    }

    func testNothingToTakeOutMeansNoSave() throws {
        let manager = try savedByAConnect()
        XCTAssertTrue(TunnelManager.removePayload(from: manager))
        XCTAssertFalse(TunnelManager.removePayload(from: manager))
        XCTAssertFalse(TunnelManager.removePayload(from: NETunnelProviderManager()))
    }

    func testAConnectAfterwardsStoresTheNewPayload() throws {
        let manager = try savedByAConnect()
        TunnelManager.removePayload(from: manager)
        let next = try XCTUnwrap(TunnelPayload(arguments: ["link": testAlternate]))
        TunnelManager.configure(manager, next)
        let config = try XCTUnwrap(manager.protocolConfiguration as? NETunnelProviderProtocol)
        XCTAssertEqual(TunnelPayload(providerConfiguration: config.providerConfiguration)?.link, testAlternate)
    }
}

// MARK: - The interface

final class NetworkSettingsTests: XCTestCase {
    func testEverythingEntersTheTunnelAndTheResolversAreTheCores() throws {
        let settings = try XCTUnwrap(TunnelPayload(arguments: dartConnectArguments())).networkSettings
        let ipv4 = try XCTUnwrap(settings.ipv4Settings)
        XCTAssertEqual(ipv4.addresses, ["10.102.111.2"])
        XCTAssertEqual(ipv4.includedRoutes?.map { $0.destinationAddress }, ["0.0.0.0"])
        // The local networks enter too: no excluded route.
        XCTAssertEqual(ipv4.excludedRoutes?.count ?? 0, 0)
        let ipv6 = try XCTUnwrap(settings.ipv6Settings)
        XCTAssertEqual(ipv6.addresses, ["fd66:6f72:7469:7661::2"])
        XCTAssertEqual(ipv6.includedRoutes?.map { $0.destinationAddress }, ["::"])
        XCTAssertEqual(ipv6.excludedRoutes?.count ?? 0, 0)
        let dns = try XCTUnwrap(settings.dnsSettings)
        XCTAssertEqual(dns.servers, ["9.9.9.9", "149.112.112.112"])
        XCTAssertEqual(dns.matchDomains, [""])
        XCTAssertEqual(settings.mtu?.intValue, 1500)
    }
}

// MARK: - The status stream

final class StatusTests: XCTestCase {
    let now: Int64 = 1_700_000_000_000

    func record(_ state: String, startId: Int64? = nil, step: String? = nil, reason: String? = nil,
                stop: String? = nil) -> TunnelRecord {
        var record = TunnelRecord(startId: startId ?? now, state: state)
        record.step = step
        record.reason = reason
        record.stopReason = stop
        return record
    }

    func testAStartThatConnectsAndIsStoppedByThePerson() {
        var tracker = StatusTracker()
        tracker.beginStart(now: now)
        XCTAssertEqual(tracker.line(for: .connecting, record: nil, now: now), "connecting")
        XCTAssertEqual(tracker.line(for: .connected, record: nil, now: now), "connected")
        XCTAssertNil(tracker.line(for: .reasserting, record: nil, now: now))
        tracker.userStop = true
        XCTAssertEqual(tracker.line(for: .disconnecting, record: nil, now: now), "disconnecting")
        // A stop the person made has no reason, whatever iOS wrote.
        XCTAssertEqual(tracker.line(for: .disconnected, record: record("stopped", stop: "revoked"), now: now), "disconnected")
    }

    func testADropSaysWhy() {
        for (stop, line) in [("revoked", "disconnected:revoked"), ("replaced", "disconnected:replaced"),
                             ("network_lost", "disconnected:network_lost")] {
            var tracker = StatusTracker()
            _ = tracker.line(for: .connected, record: nil, now: now)
            XCTAssertEqual(tracker.line(for: .disconnected, record: record("stopped", stop: stop), now: now), line)
        }
        // Up, then down with no stop written: iOS ended the extension.
        var tracker = StatusTracker()
        _ = tracker.line(for: .connected, record: nil, now: now)
        XCTAssertEqual(tracker.line(for: .disconnected, record: record("running"), now: now), "disconnected:killed")
    }

    func testAFailedStartSendsTheExtensionsWords() {
        var tracker = StatusTracker()
        tracker.beginStart(now: now)
        _ = tracker.line(for: .connecting, record: nil, now: now)
        let failed = record("failed", startId: now + 50, step: "core", reason: "verify_failed")
        XCTAssertEqual(tracker.line(for: .disconnected, record: failed, now: now + 900), "failed:core:verify_failed")
    }

    func testAnOlderRecordIsNotThisStartsFailure() {
        var tracker = StatusTracker()
        tracker.beginStart(now: now)
        _ = tracker.line(for: .connecting, record: nil, now: now)
        let old = record("failed", startId: now - 60_000, step: "core", reason: "config_error")
        XCTAssertEqual(tracker.line(for: .disconnected, record: old, now: now), "failed:session:ended")
    }

    /// A repeat of connected while up, as from a manager object the app's
    /// own stop loads, leaves that stop as it is: its down is the stop and
    /// no drop. Connected after down still ends an earlier stop.
    func testARepeatedConnectedKeepsTheAppsStop() {
        var tracker = StatusTracker()
        _ = tracker.line(for: .connected, record: nil, now: now)
        tracker.userStop = true
        XCTAssertNil(tracker.line(for: .connected, record: nil, now: now))
        XCTAssertTrue(tracker.userStop)
        XCTAssertFalse(tracker.isDrop(.disconnected))
        XCTAssertEqual(tracker.line(for: .disconnected, record: record("running"), now: now), "disconnected")

        // The app's stop found the tunnel down, and a start from Settings
        // connected later: that tunnel's end is a drop.
        var later = StatusTracker()
        later.userStop = true
        XCTAssertEqual(later.line(for: .connected, record: nil, now: now), "connected")
        XCTAssertFalse(later.userStop)
        XCTAssertTrue(later.isDrop(.disconnected))
    }

    func testARestartIsNotNews() {
        var tracker = StatusTracker()
        _ = tracker.line(for: .connected, record: nil, now: now)
        tracker.restarting = true
        XCTAssertNil(tracker.line(for: .disconnecting, record: nil, now: now))
        XCTAssertNil(tracker.line(for: .disconnected, record: record("stopped"), now: now))
        XCTAssertFalse(tracker.restarting)
        tracker.beginStart(now: now)
        XCTAssertEqual(tracker.line(for: .connecting, record: nil, now: now), "connecting")
    }

    func testTheFirstLineAtLaunch() {
        var tracker = StatusTracker()
        XCTAssertEqual(tracker.initialLine(status: .connected, record: nil, reportedStartId: nil), "connected")
        var down = StatusTracker()
        XCTAssertEqual(down.initialLine(status: .disconnected, record: record("running"), reportedStartId: nil),
                       "disconnected:killed")
        var reported = StatusTracker()
        XCTAssertEqual(reported.initialLine(status: .disconnected, record: record("running"), reportedStartId: now),
                       "disconnected")
        var none = StatusTracker()
        XCTAssertEqual(none.initialLine(status: .invalid, record: nil, reportedStartId: nil), "disconnected")
    }

    /// One launch as TunnelManager.start makes it, with the start id kept
    /// in `store` across launches: the record noted, the first line, and the
    /// drop found at launch that Dart takes (TunnelManager.takeEndAtLaunch)
    /// and, with `files`, has queued (endAtLaunchFiled).
    @discardableResult
    func launch(_ status: NEVPNStatus, _ record: TunnelRecord?, _ store: MemoryReportedStart,
                boot: Int64? = nil, files: Bool = true) -> (line: String, taken: [String: Any]?) {
        var flow = StatusFlow(reported: store)
        flow.noteLaunch(status: status, record: record, bootMs: boot)
        let line = flow.launchLine(status: status, record: record, bootMs: boot)
        let taken = flow.takeAtLaunch(now: now + 600_000)
        if taken != nil && files { flow.filedAtLaunch() }
        return (line, taken)
    }

    /// Connected at one launch, then ended by iOS while the app was closed:
    /// the next launch reports the kill.
    func testAKillAfterALaunchWhileConnectedIsReported() {
        let running = record("running")
        for up in [NEVPNStatus.connected, .reasserting, .connecting, .disconnecting] {
            let store = MemoryReportedStart()
            XCTAssertNil(launch(up, running, store).taken)
            XCTAssertNil(store.startId, "\(up.rawValue)")
            XCTAssertEqual(launch(.disconnected, running, store).line, "disconnected:killed")
            // Reported once: the launch after that says only disconnected.
            XCTAssertEqual(store.startId, now)
            XCTAssertEqual(launch(.disconnected, running, store).line, "disconnected")
        }
        // A record that ended with a stop is reported at the launch that
        // finds the tunnel down.
        let store = MemoryReportedStart()
        XCTAssertEqual(launch(.invalid, record("stopped", stop: "revoked"), store).line, "disconnected")
        XCTAssertEqual(store.startId, now)
        XCTAssertEqual(launch(.disconnected, nil, store).line, "disconnected")
        XCTAssertEqual(store.startId, now)
    }

    /// The kill found at launch is kept as reported only once Dart has
    /// queued its drop (StatusFlow.filedAtLaunch): until then every launch
    /// gives it again, with the same end time, and after that none does.
    func testAKillFoundAtLaunchIsReportedOnceDartHasFiledIt() throws {
        var running = record("running")
        running.updatedMs = now + 90_000
        let store = MemoryReportedStart()

        // The app ended before Dart queued it.
        let first = launch(.disconnected, running, store, files: false)
        XCTAssertEqual(first.line, "disconnected:killed")
        XCTAssertNotNil(first.taken)
        XCTAssertNil(store.startId, "not reported before Dart has filed it")

        let second = launch(.disconnected, running, store)
        XCTAssertEqual(second.line, "disconnected:killed")
        XCTAssertEqual(try XCTUnwrap(second.taken?["ended_ms"] as? Int64), now + 90_000)
        XCTAssertEqual(second.taken?["ended_ms"] as? Int64, first.taken?["ended_ms"] as? Int64,
                       "the same time, so the backend keeps one row")
        XCTAssertEqual(store.startId, now)

        let third = launch(.disconnected, running, store)
        XCTAssertEqual(third.line, "disconnected")
        XCTAssertNil(third.taken, "filed once")

        // A launch whose line a connect overtook still keeps it for Dart.
        let fresh = MemoryReportedStart()
        var flow = StatusFlow(reported: fresh)
        flow.noteLaunch(status: .disconnected, record: running, bootMs: nil)
        XCTAssertNotNil(flow.takeAtLaunch(now: now + 600_000))
        flow.filedAtLaunch()
        XCTAssertEqual(fresh.startId, now)
    }

    /// A tunnel whose last sign of life came before the phone's current
    /// boot went down with the phone. It is not filed, and the launch line
    /// does not call it a kill.
    func testATunnelUpWhenThePhoneWentOffIsNotFiled() {
        var running = record("running")
        running.updatedMs = now + 90_000

        let off = MemoryReportedStart()
        let restarted = launch(.disconnected, running, off, boot: now + 300_000)
        XCTAssertEqual(restarted.line, "disconnected")
        XCTAssertNil(restarted.taken)
        XCTAssertEqual(off.startId, now, "kept as reported at once")

        // Ended after the boot, or no boot time: iOS ended it.
        for boot in [now - 60_000, nil] as [Int64?] {
            let store = MemoryReportedStart()
            let killed = launch(.disconnected, running, store, boot: boot)
            XCTAssertEqual(killed.line, "disconnected:killed")
            XCTAssertNotNil(killed.taken)
        }
    }

    /// The phone's boot time reads, and lies before now.
    func testTheBootTimeIsRead() throws {
        let boot = try XCTUnwrap(BootTime.ms())
        XCTAssertLessThan(boot, TunnelRecord.nowMs())
        XCTAssertGreaterThan(boot, TunnelRecord.nowMs() - 365 * 24 * 3_600_000)
    }

    /// The words Dart reads from a status line (nativeStartFailure and
    /// splitNativeStatus in lib/services/vpn_service.dart).
    func testEveryLineIsInDartsWords() {
        let word = try! NSRegularExpression(pattern: "^[a-z][a-z0-9_]{0,31}$")
        let failures: [StartFailure] = [.badProfile, .configError, .startupFailed, .verifyFailed,
                                        .establishError, .fdNotSent, .startError, .ended]
        for failure in failures {
            let parts = failure.line.split(separator: ":").map(String.init)
            XCTAssertEqual(parts.count, 3, failure.line)
            XCTAssertEqual(parts[0], "failed")
            for part in parts {
                XCTAssertNotNil(word.firstMatch(in: part, range: NSRange(part.startIndex..., in: part)), part)
            }
        }
        XCTAssertEqual(StartFailure.fromCore(reason: "config"), .configError)
        XCTAssertEqual(StartFailure.fromCore(reason: "start"), .startupFailed)
        XCTAssertEqual(StartFailure.fromCore(reason: "verify"), .verifyFailed)
        XCTAssertEqual(StartFailure.fromCore(reason: "adapter"), .startError)
        XCTAssertEqual(StartFailure.fromPrepareError(code: "INVALID_LINK"), .configError)
        XCTAssertEqual(StartFailure.fromPrepareError(code: "INTERNAL"), .startupFailed)
    }

    /// A drop is a tunnel that was up going down with no stop from the
    /// person and no restart.
    func testADropIsToldFromAStopAndARestart() {
        var tracker = StatusTracker()
        XCTAssertFalse(tracker.isDrop(.disconnected), "never up")
        _ = tracker.line(for: .connected, record: nil, now: now)
        XCTAssertFalse(tracker.isDrop(.connected))
        XCTAssertFalse(tracker.isDrop(.disconnecting))
        XCTAssertTrue(tracker.isDrop(.disconnected))
        XCTAssertTrue(tracker.isDrop(.invalid))
        tracker.userStop = true
        XCTAssertFalse(tracker.isDrop(.disconnected), "the person stopped it")
        tracker.userStop = false
        tracker.restarting = true
        XCTAssertFalse(tracker.isDrop(.disconnected), "a restart")
    }

    /// What Dart files for a drop it saw: the record read when the tunnel
    /// went down, once, and nothing once a new start began.
    func testADropSeenIsTakenOnce() throws {
        var ends = TunnelEnds()
        XCTAssertNil(ends.takeSeen())
        var running = record("running")
        running.updatedMs = now + 199_400
        ends.dropped(record: running, at: now + 200_600)
        let facts = try XCTUnwrap(ends.takeSeen())
        XCTAssertEqual(facts["record_state"] as? String, "running")
        XCTAssertEqual(facts["ran_s"] as? Double, 199.4)
        XCTAssertEqual(facts["alive_age_s"] as? Double, 1.2)
        XCTAssertNil(ends.takeSeen(), "once")

        ends.dropped(record: running, at: now + 200_600)
        ends.startBegan()
        XCTAssertNil(ends.takeSeen(), "a new start's drop is its own")
        ends.dropped(record: nil, at: now)
        XCTAssertEqual(try XCTUnwrap(ends.takeSeen()) as? [String: String], ["no_record": "unreadable"],
                       "no record, no facts, and the word for why")
        XCTAssertNil(ends.takeSeen(), "once")
    }

    /// A drop Dart files with no record of the extension says why, in one
    /// fixed word for each reason the app kept none (issue #524): the
    /// tracker did not have the tunnel up, a stop or restart was under
    /// way, or state.json could not be read.
    func testADropWithNoRecordSaysWhy() throws {
        let running = record("running")
        func word(_ flow: inout StatusFlow) throws -> String? {
            let facts = try XCTUnwrap(flow.takeSeen())
            XCTAssertEqual(facts.count, 1, "the word alone: \(facts)")
            XCTAssertNil(flow.takeSeen(), "once")
            return facts["no_record"] as? String
        }

        // The tracker never had the tunnel up.
        var notUp = StatusFlow(reported: MemoryReportedStart())
        _ = notUp.changed(to: .disconnected, record: running, now: now)
        XCTAssertEqual(try word(&notUp), "not_up")

        // The person's stop, and the app's restart.
        for restart in [false, true] {
            var flow = StatusFlow(reported: MemoryReportedStart())
            _ = flow.changed(to: .connected, record: running, now: now)
            if restart { flow.tracker.restarting = true } else { flow.tracker.userStop = true }
            _ = flow.changed(to: .disconnected, record: record("stopped"), now: now + 1_000)
            XCTAssertEqual(try word(&flow), "stopping", "restart \(restart)")
        }

        // Up, then down with no stop, and state.json not read.
        var unreadable = StatusFlow(reported: MemoryReportedStart())
        _ = unreadable.changed(to: .connected, record: running, now: now)
        XCTAssertEqual(unreadable.changed(to: .disconnected, record: nil, now: now + 1_000), ["disconnected"])
        XCTAssertEqual(try word(&unreadable), "unreadable")

        // A drop with a record gives its facts and no word.
        var kept = StatusFlow(reported: MemoryReportedStart())
        _ = kept.changed(to: .connected, record: running, now: now)
        _ = kept.changed(to: .disconnected, record: running, now: now + 1_000)
        let facts = try XCTUnwrap(kept.takeSeen())
        XCTAssertEqual(facts["record_state"] as? String, "running")
        XCTAssertNil(facts["no_record"])
    }

    /// The word is the first down's since the tunnel came up: iOS can tell
    /// a down again, and a later one does not change why the end has no
    /// record. A connect or a start of the app clears it.
    func testTheWordIsTheFirstDownsSinceTheTunnelCameUp() throws {
        var flow = StatusFlow(reported: MemoryReportedStart())
        _ = flow.changed(to: .connected, record: record("running"), now: now)
        _ = flow.changed(to: .disconnected, record: nil, now: now + 1_000)
        _ = flow.changed(to: .disconnected, record: nil, now: now + 1_200)
        XCTAssertEqual(try XCTUnwrap(flow.takeSeen())["no_record"] as? String, "unreadable")

        // A drop's record is not replaced by a later down's word.
        _ = flow.changed(to: .connected, record: record("running"), now: now + 2_000)
        _ = flow.changed(to: .disconnected, record: record("running"), now: now + 3_000)
        _ = flow.changed(to: .disconnected, record: nil, now: now + 3_100)
        XCTAssertEqual(try XCTUnwrap(flow.takeSeen())["record_state"] as? String, "running")
        XCTAssertNil(flow.takeSeen())

        // A down's word is not this tunnel's once it comes up again.
        _ = flow.changed(to: .disconnected, record: nil, now: now + 4_000)
        _ = flow.changed(to: .connecting, record: nil, now: now + 4_100)
        _ = flow.changed(to: .connected, record: record("running"), now: now + 4_500)
        XCTAssertNil(flow.takeSeen(), "came up since")

        // Nor once the app begins a start.
        _ = flow.changed(to: .disconnected, record: nil, now: now + 5_000)
        flow.beginStart(now: now + 5_100)
        XCTAssertNil(flow.takeSeen(), "a start of the app since")
    }

    /// What TunnelManager does with a status while the app runs
    /// (StatusFlow.changed): a tunnel that was up and went down with no stop
    /// from the person is kept for Dart's "tunnelEnd", and its start is kept
    /// as reported, so the next launch does not file it again.
    func testADropSeenWhileTheAppRunsGoesToDartAndIsReported() throws {
        var running = record("running")
        running.updatedMs = now + 199_400
        let store = MemoryReportedStart()
        var flow = StatusFlow(reported: store)
        flow.beginStart(now: now)
        XCTAssertEqual(flow.changed(to: .connecting, record: nil, now: now), ["connecting"])
        XCTAssertEqual(flow.changed(to: .connected, record: nil, now: now + 900), ["connected"])
        XCTAssertNil(flow.takeSeen(), "nothing has ended")
        XCTAssertEqual(flow.changed(to: .disconnected, record: running, now: now + 200_600), ["disconnected:killed"])

        let facts = try XCTUnwrap(flow.takeSeen())
        XCTAssertEqual(facts["record_state"] as? String, "running")
        XCTAssertEqual(facts["alive_age_s"] as? Double, 1.2)
        XCTAssertNil(flow.takeSeen(), "once")
        XCTAssertEqual(store.startId, now)
        let next = launch(.disconnected, running, store)
        XCTAssertEqual(next.line, "disconnected")
        XCTAssertNil(next.taken)

        // A stop the person made is no drop.
        var stopped = StatusFlow(reported: MemoryReportedStart())
        _ = stopped.changed(to: .connected, record: nil, now: now)
        stopped.tracker.userStop = true
        _ = stopped.changed(to: .disconnected, record: record("stopped"), now: now + 1_000)
        XCTAssertEqual(try XCTUnwrap(stopped.takeSeen()) as? [String: String], ["no_record": "stopping"],
                       "no facts, only why")
    }

    /// The tunnel the launch found waits for Dart to file it, even when a
    /// status line reads its record first. Once another start's end is kept
    /// as reported, filing the old one does not take that one's place.
    func testTheEndFoundAtLaunchWaitsForDart() throws {
        let running = record("running")
        let store = MemoryReportedStart()
        var flow = StatusFlow(reported: store)
        flow.noteLaunch(status: .disconnected, record: running, bootMs: nil)
        XCTAssertEqual(flow.launchLine(status: .disconnected, record: running, bootMs: nil), "disconnected:killed")
        // iOS may tell the status again as the configuration loads.
        XCTAssertEqual(flow.changed(to: .disconnected, record: running, now: now + 1_000), ["disconnected"])
        XCTAssertNil(store.startId)
        flow.filedAtLaunch()
        XCTAssertNil(store.startId, "not filed before Dart took it")
        XCTAssertNotNil(flow.takeAtLaunch(now: now + 2_000))
        flow.filedAtLaunch()
        XCTAssertEqual(store.startId, now)

        // A new start ends and is reported before Dart files the old one.
        let later = MemoryReportedStart()
        var busy = StatusFlow(reported: later)
        busy.noteLaunch(status: .disconnected, record: running, bootMs: nil)
        XCTAssertNotNil(busy.takeAtLaunch(now: now + 2_000))
        busy.beginStart(now: now + 3_000)
        _ = busy.changed(to: .connected, record: nil, now: now + 4_000)
        var next = record("running", startId: now + 3_000)
        next.updatedMs = now + 5_000
        XCTAssertEqual(busy.changed(to: .disconnected, record: next, now: now + 6_000), ["disconnected:killed"])
        busy.filedAtLaunch()
        XCTAssertEqual(later.startId, now + 3_000)
    }

    /// The launch gives Dart a tunnel that ended with no stop, never one
    /// the person stopped, never one up at launch, and never one a line
    /// already reported as it happened.
    func testATunnelThatEndedWhileAwayIsTakenOncePerStart() throws {
        var running = record("running")
        running.updatedMs = now + 90_000
        running.footprintMiB = 48.6
        running.footprintMs = now + 90_000
        running.footprintEverySeconds = 1

        var ends = TunnelEnds()
        ends.launched(status: .disconnected, record: running, reportedStartId: nil)
        XCTAssertNil(ends.filedAtLaunch(), "not taken yet")
        let taken = try XCTUnwrap(ends.takeAtLaunch(now: now + 600_000))
        XCTAssertEqual(taken["ran_s"] as? Double, 90)
        XCTAssertEqual(taken["alive_age_s"] as? Double, 510)
        XCTAssertEqual(taken["ended_ms"] as? Int64, now + 90_000)
        XCTAssertEqual(taken["footprint_mib"] as? Double, 48.6)
        XCTAssertEqual(taken["footprint_every_s"] as? Int, 1)
        XCTAssertNil(ends.takeAtLaunch(now: now + 600_000), "once")
        XCTAssertEqual(ends.filedAtLaunch(), now)
        XCTAssertNil(ends.filedAtLaunch(), "once")

        // The next launch, with that start kept as reported.
        ends.launched(status: .disconnected, record: running, reportedStartId: now)
        XCTAssertNil(ends.takeAtLaunch(now: now + 900_000))

        // A drop a line reported while the app ran is never filed again.
        var live = StatusTracker()
        _ = live.line(for: .connected, record: nil, now: now)
        XCTAssertTrue(live.isDrop(.disconnected))
        XCTAssertEqual(live.line(for: .disconnected, record: running, now: now + 91_000), "disconnected:killed")
        ends.launched(status: .disconnected, record: running, reportedStartId: running.startId)
        XCTAssertNil(ends.takeAtLaunch(now: now + 900_000))

        // Stopped by the person, by iOS with a reason, or a start that
        // failed: none ended with no stop.
        var person = record("stopped")
        person.stopCode = NEProviderStopReason.userInitiated.rawValue
        // A stop written and then a late write of the start's own.
        var late = record("running")
        late.stopCode = NEProviderStopReason.userInitiated.rawValue
        for other in [person, late, record("stopped", stop: "network_lost"),
                      record("failed", step: "core", reason: "verify_failed"), record("starting")] {
            ends.launched(status: .disconnected, record: other, reportedStartId: nil)
            XCTAssertNil(ends.takeAtLaunch(now: now), other.state)
        }
        // Up or on its way at launch: not ended yet.
        for up in [NEVPNStatus.connected, .reasserting, .connecting, .disconnecting] {
            ends.launched(status: up, record: running, reportedStartId: nil)
            XCTAssertNil(ends.takeAtLaunch(now: now), "\(up.rawValue)")
        }
        ends.launched(status: .invalid, record: nil, reportedStartId: nil)
        XCTAssertNil(ends.takeAtLaunch(now: now))
    }

    func testStopReasonsAreAndroidsWords() {
        XCTAssertNil(StopReason.word(rawValue: NEProviderStopReason.userInitiated.rawValue))
        XCTAssertEqual(StopReason.word(rawValue: NEProviderStopReason.noNetworkAvailable.rawValue), "network_lost")
        XCTAssertEqual(StopReason.word(rawValue: NEProviderStopReason.unrecoverableNetworkChange.rawValue), "network_lost")
        XCTAssertEqual(StopReason.word(rawValue: NEProviderStopReason.providerDisabled.rawValue), "revoked")
        XCTAssertEqual(StopReason.word(rawValue: NEProviderStopReason.configurationDisabled.rawValue), "revoked")
        XCTAssertEqual(StopReason.word(rawValue: NEProviderStopReason.configurationRemoved.rawValue), "revoked")
        XCTAssertEqual(StopReason.word(rawValue: NEProviderStopReason.userLogout.rawValue), "revoked")
        XCTAssertEqual(StopReason.word(rawValue: NEProviderStopReason.userSwitch.rawValue), "revoked")
        XCTAssertEqual(StopReason.word(rawValue: NEProviderStopReason.superceded.rawValue), "replaced")
        XCTAssertEqual(StopReason.word(rawValue: NEProviderStopReason.providerFailed.rawValue), "killed")
        XCTAssertEqual(StopReason.word(rawValue: NEProviderStopReason.idleTimeout.rawValue), "killed")
        XCTAssertEqual(StopReason.word(rawValue: 999), "killed")
    }
}

// MARK: - Error codes

/// Connect On Demand (OnDemand): on while the person wants Fortiva on, so a
/// tunnel iOS ended comes back, and off for every stop on purpose.
final class OnDemandTests: XCTestCase {
    func record(_ state: String, startId: Int64 = 1_700_000_000_000, stopCode: Int? = nil) -> TunnelRecord {
        var record = TunnelRecord(startId: startId, state: state)
        record.stopCode = stopCode
        if let code = stopCode { record.stopReason = StopReason.word(rawValue: code) }
        return record
    }

    func testOnlyAStartTheAppMadeTurnsItOn() {
        XCTAssertEqual(OnDemand.wanted(after: .appStartConnected), true)
        XCTAssertEqual(OnDemand.event(for: .connected, record: nil, appStart: true, appStopping: false, wasUp: false,
                                      newStart: .notUp), .appStartConnected)
        // A start iOS made on demand, or the person in Settings: left as it is.
        XCTAssertNil(OnDemand.event(for: .connected, record: nil, appStart: false, appStopping: false, wasUp: false,
                                    newStart: .notUp))
        for status in [NEVPNStatus.connecting, .reasserting, .disconnecting] {
            XCTAssertNil(OnDemand.event(for: status, record: nil, appStart: true, appStopping: false, wasUp: true,
                                        newStart: .notUp))
        }
    }

    /// The app's start waits to connect through the stop of the tunnel it
    /// replaces, and ends when it connects or goes down.
    func testAStartOfTheAppWaitsUntilItConnectsOrEnds() {
        XCTAssertTrue(OnDemand.startStillWaits(true, after: .connecting, restarting: false))
        XCTAssertTrue(OnDemand.startStillWaits(true, after: .disconnecting, restarting: true))
        XCTAssertTrue(OnDemand.startStillWaits(true, after: .disconnected, restarting: true),
                      "the old tunnel's stop, after the new start began")
        XCTAssertFalse(OnDemand.startStillWaits(true, after: .connected, restarting: false))
        XCTAssertFalse(OnDemand.startStillWaits(true, after: .connected, restarting: true))
        XCTAssertFalse(OnDemand.startStillWaits(true, after: .disconnected, restarting: false))
        XCTAssertFalse(OnDemand.startStillWaits(true, after: .invalid, restarting: false))
        XCTAssertFalse(OnDemand.startStillWaits(false, after: .connecting, restarting: true))
        XCTAssertFalse(OnDemand.startStillWaits(false, after: .disconnected, restarting: true))
    }

    /// The extension turns it off only at a stop the person made
    /// (userInitiated), such as the switch in Settings, which iOS 27 only
    /// pauses it for. Every other stop of NEProviderStopReason leaves it
    /// to the app's decision after that stop.
    func testTheExtensionTurnsItOffOnlyAtAStopThePersonMade() {
        for code in 0...StopReason.internalError {
            XCTAssertEqual(StopReason.turnsOnDemandOff(stopCode: code), code == 1, "stop \(code)")
        }
    }

    /// The extension turns it on after every start but the app's own: the
    /// app turns it on after those itself.
    func testTheExtensionLeavesOnlyTheAppsOwnStartsToTheApp() {
        XCTAssertFalse(StartSource.turnsOnDemandOn(options: StartSource.appOptions))
        XCTAssertTrue(StartSource.turnsOnDemandOn(options: nil), "the switch in Settings, Control Center, Shortcuts")
        XCTAssertTrue(StartSource.turnsOnDemandOn(options: [:]))
        XCTAssertTrue(StartSource.turnsOnDemandOn(options: ["is-on-demand": NSNumber(value: 1)]),
                      "a start Connect On Demand made, which finds it on")
        XCTAssertTrue(StartSource.turnsOnDemandOn(options: [StartSource.appKey: NSNumber(value: false)]))
    }

    /// A tunnel that is up gives on: every start turns it on. With the
    /// tunnel down, the launch takes iOS's switch, unless the app's last
    /// save of it failed.
    func testTheLaunchWantsATunnelThatIsUpAndOtherwiseTakesIOSSwitch() {
        for status: NEVPNStatus in [.connected, .reasserting] {
            for kept: Bool? in [true, false, nil] {
                for failed in [true, false] {
                    for onInIOS: Bool? in [true, false, nil] {
                        XCTAssertTrue(OnDemand.launchWish(kept: kept, lastSaveFailed: failed, onInIOS: onInIOS,
                                                          status: status),
                                      "status \(status.rawValue), kept \(String(describing: kept)), failed \(failed)")
                    }
                }
            }
        }
        for status: NEVPNStatus in [.disconnected, .invalid, .connecting, .disconnecting] {
            XCTAssertTrue(OnDemand.launchWish(kept: false, lastSaveFailed: false, onInIOS: true, status: status),
                          "a start from Settings that the extension turned it on for, then ended: \(status.rawValue)")
            XCTAssertFalse(OnDemand.launchWish(kept: true, lastSaveFailed: false, onInIOS: false, status: status),
                           "turned off at a stop from Settings, or by hand in Settings > VPN > (i)")
            XCTAssertTrue(OnDemand.launchWish(kept: true, lastSaveFailed: true, onInIOS: false, status: status),
                          "iOS never got the app's last decision")
            XCTAssertFalse(OnDemand.launchWish(kept: false, lastSaveFailed: true, onInIOS: true, status: status))
        }
        XCTAssertTrue(OnDemand.launchWish(kept: nil, lastSaveFailed: false, onInIOS: true, status: .disconnected))
        XCTAssertTrue(OnDemand.launchWish(kept: true, lastSaveFailed: false, onInIOS: nil, status: .invalid))
        XCTAssertFalse(OnDemand.launchWish(kept: nil, lastSaveFailed: false, onInIOS: nil, status: .invalid))
    }

    func testEveryStopOnPurposeTurnsItOff() {
        for stop in AppStop.allCases {
            XCTAssertEqual(OnDemand.wanted(after: .appStop(stop)), false, stop.rawValue)
        }
        // The stops the app makes on purpose have Dart's words.
        XCTAssertEqual(AppStop(word: "user"), .user)
        XCTAssertEqual(AppStop(word: "allowance"), .allowance)
        XCTAssertEqual(AppStop(word: "update"), .update)
        XCTAssertEqual(AppStop(word: "account_deleted"), .accountDeleted)
        XCTAssertEqual(AppStop(word: "slot_taken"), .slotTaken)
        XCTAssertEqual(AppStop(word: nil), .other)
        XCTAssertEqual(AppStop(word: 7), .other)
        // Each has its own number in the log.
        XCTAssertEqual(Set(AppStop.allCases.map { $0.number }).count, AppStop.allCases.count)
        // The status changes of the app's own stop decide nothing more.
        let stopped = record("stopped", stopCode: 1)
        XCTAssertNil(OnDemand.event(for: .disconnected, record: stopped, appStart: false, appStopping: true,
                                    wasUp: true, newStart: .notUp))
    }

    /// The person turned the VPN off in Settings (iOS's userInitiated, 1),
    /// with the app running or found at the next launch: off.
    func testTheSwitchInSettingsTurnsItOff() {
        let settings = record("stopped", stopCode: 1)
        let event = OnDemand.event(for: .disconnected, record: settings, appStart: false, appStopping: false,
                                   wasUp: true, newStart: nil)
        XCTAssertEqual(event, .stoppedOutsideApp(code: 1))
        XCTAssertEqual(OnDemand.wanted(after: .stoppedOutsideApp(code: 1)), false)
        XCTAssertEqual(OnDemand.launchEvent(status: .disconnected, record: settings, enabled: true),
                       .stoppedOutsideApp(code: 1))
    }

    /// Another configuration took the slot or ours went away: off, so
    /// choosing Fortiva again in Settings starts nothing by itself.
    func testAnotherConfigurationTurnsItOff() {
        for code in [5, 9, 10, 11, 12, 13] {
            XCTAssertEqual(OnDemand.wanted(after: .stoppedOutsideApp(code: code)), false, "\(code)")
        }
        XCTAssertEqual(OnDemand.launchEvent(status: .disconnected, record: nil, enabled: false), .configurationOff)
        XCTAssertEqual(OnDemand.launchEvent(status: .connected, record: nil, enabled: false), .configurationOff)
        XCTAssertEqual(OnDemand.wanted(after: .configurationOff), false)
        XCTAssertEqual(OnDemand.wanted(after: .appStop(.slotTaken)), false)
    }

    /// What it is there for: an end with no stop leaves it on, and so does
    /// a lost network or any stop iOS makes for its own reasons.
    func testAnEndIOSMadeLeavesItOn() {
        XCTAssertEqual(OnDemand.event(for: .disconnected, record: record("running"), appStart: false,
                                      appStopping: false, wasUp: true, newStart: nil), .endedWithoutStop)
        XCTAssertEqual(OnDemand.event(for: .invalid, record: nil, appStart: false, appStopping: false, wasUp: true,
                                      newStart: nil), .endedWithoutStop)
        XCTAssertNil(OnDemand.wanted(after: .endedWithoutStop))
        for code in [0, 2, 3, 4, 6, 7, 8, 14, 15, 16, 17] {
            XCTAssertNil(OnDemand.wanted(after: .stoppedOutsideApp(code: code)), "\(code)")
        }
        XCTAssertNil(OnDemand.launchEvent(status: .disconnected, record: record("running"), enabled: true))
        for up in [NEVPNStatus.connected, .connecting, .reasserting, .disconnecting] {
            XCTAssertNil(OnDemand.launchEvent(status: up, record: record("stopped", stopCode: 1), enabled: true))
        }
    }

    /// A start the app did not make that failed: off, so iOS does not try
    /// the same start over and over. A failed start of the app's own is
    /// the connect's to handle.
    func testAFailedStartFromOutsideTheAppTurnsItOff() {
        let failed = record("failed")
        XCTAssertEqual(OnDemand.event(for: .disconnected, record: failed, appStart: false, appStopping: false,
                                      wasUp: false, newStart: .notUp), .outsideStartFailed)
        XCTAssertEqual(OnDemand.wanted(after: .outsideStartFailed), false)
        XCTAssertNil(OnDemand.event(for: .disconnected, record: failed, appStart: true, appStopping: false,
                                    wasUp: false, newStart: .notUp))
        XCTAssertEqual(OnDemand.launchEvent(status: .invalid, record: failed, enabled: true), .outsideStartFailed)
    }

    /// A down with no start since repeats a down the app knows, as the
    /// launch's own manager object posts it after iOS ended the tunnel: no
    /// failed start, so Connect On Demand stays on and brings that tunnel
    /// back.
    func testADownWithNoStartSinceIsNoFailedStart() {
        for record in [record("running"), record("failed"), nil] as [TunnelRecord?] {
            for status in [NEVPNStatus.disconnected, .invalid] {
                XCTAssertNil(OnDemand.event(for: status, record: record, appStart: false, appStopping: false,
                                            wasUp: false, newStart: nil), record?.state ?? "no record")
            }
        }
    }

    /// A start this run saw: a "connecting" the tracker took, or state.json
    /// holding a start newer than every record read so far. Nothing else.
    func testANewStartIsOneThisRunSaw() {
        let read: Int64 = 1_700_000_000_000
        XCTAssertEqual(OnDemand.newStart(startSince: read + 5, record: nil, newestRead: read), .notUp,
                       "connecting taken")
        XCTAssertEqual(OnDemand.newStart(startSince: 0, record: nil, newestRead: nil), .notUp, "connecting at launch")
        XCTAssertEqual(OnDemand.newStart(startSince: nil, record: TunnelRecord(startId: read + 1, state: "failed"),
                                         newestRead: read), .notUp, "a newer record")
        XCTAssertEqual(OnDemand.newStart(startSince: nil, record: TunnelRecord(startId: read, state: "failed"),
                                         newestRead: nil), .notUp, "a record where the launch found none")
        XCTAssertNil(OnDemand.newStart(startSince: nil, record: TunnelRecord(startId: read, state: "running"),
                                       newestRead: read), "the record read already")
        XCTAssertNil(OnDemand.newStart(startSince: nil, record: TunnelRecord(startId: read - 1, state: "failed"),
                                       newestRead: read), "an older record")
        XCTAssertNil(OnDemand.newStart(startSince: nil, record: nil, newestRead: read), "no record")
        XCTAssertNil(OnDemand.newStart(startSince: nil, record: nil, newestRead: nil), "no record ever")
    }

    /// A new start whose own record says running with no stop was up: it
    /// connected while the app did not see it. Any other record of it, or a
    /// record older than the start the tracker took, says it never was up.
    func testANewStartWhoseRecordSaysRunningWasUp() {
        let read: Int64 = 1_700_000_000_000
        for state in ["starting", "failed"] {
            XCTAssertEqual(OnDemand.newStart(startSince: nil, record: TunnelRecord(startId: read + 1, state: state),
                                             newestRead: read), .notUp, "a newer record, \(state)")
        }
        XCTAssertEqual(OnDemand.newStart(startSince: nil, record: record("running", startId: read + 1),
                                         newestRead: read), .endedWithoutStop, "a newer record, running")
        XCTAssertEqual(OnDemand.newStart(startSince: nil, record: record("running", startId: read),
                                         newestRead: nil), .endedWithoutStop, "where the launch found none")
        XCTAssertEqual(OnDemand.newStart(startSince: nil, record: record("running", startId: read + 1, stopCode: 1),
                                         newestRead: read), .notUp, "running, with a stop code")
        // Connecting taken: the start's own record, dated from it on.
        let since = read + 60_000
        XCTAssertEqual(OnDemand.newStart(startSince: since, record: record("running", startId: since + 5),
                                         newestRead: read), .endedWithoutStop, "the start's record")
        XCTAssertEqual(OnDemand.newStart(startSince: since,
                                         record: record("running", startId: since - StatusTracker.recordSlackMs),
                                         newestRead: read), .endedWithoutStop, "the start's record, written first")
        // A record from before it: the start ended before the extension
        // wrote one, so it failed.
        XCTAssertEqual(OnDemand.newStart(startSince: since, record: record("running", startId: read),
                                         newestRead: read), .notUp, "an older record")
        XCTAssertEqual(OnDemand.newStart(startSince: since, record: record("running", startId: read + 30_000),
                                         newestRead: read), .notUp, "a newer record from before the start")
    }

    /// A down that ends a start the app did not see up, whose record says
    /// it was up: an end with no stop, which leaves Connect On Demand on,
    /// as the launch reads such a record. A start of the app's own is still
    /// the connect's to handle.
    func testTheEndOfAStartThatWasUpUnseenIsNoFailedStart() {
        for status in [NEVPNStatus.disconnected, .invalid] {
            let event = OnDemand.event(for: status, record: record("running"), appStart: false, appStopping: false,
                                       wasUp: false, newStart: .endedWithoutStop)
            XCTAssertEqual(event, .endedWithoutStop)
            XCTAssertNil(OnDemand.wanted(after: event!))
            XCTAssertNil(OnDemand.event(for: status, record: record("running"), appStart: true, appStopping: false,
                                        wasUp: false, newStart: .endedWithoutStop))
        }
        XCTAssertNil(OnDemand.launchEvent(status: .disconnected, record: record("running"), enabled: true))
    }

    /// One rule, connect on any network, and the switch.
    func testTheConfigurationHoldsOneConnectRule() throws {
        let manager = NETunnelProviderManager()
        XCTAssertFalse(OnDemand.differs(manager, from: false))
        XCTAssertTrue(OnDemand.differs(manager, from: true))
        OnDemand.set(manager, on: true)
        XCTAssertTrue(manager.isOnDemandEnabled)
        let rules = try XCTUnwrap(manager.onDemandRules)
        XCTAssertEqual(rules.count, 1)
        let rule = try XCTUnwrap(rules.first as? NEOnDemandRuleConnect)
        XCTAssertEqual(rule.interfaceTypeMatch, .any)
        XCTAssertNil(rule.ssidMatch)
        XCTAssertNil(rule.dnsSearchDomainMatch)
        XCTAssertNil(rule.probeURL)
        XCTAssertFalse(OnDemand.differs(manager, from: true))
        XCTAssertTrue(OnDemand.differs(manager, from: false))
        OnDemand.set(manager, on: false)
        XCTAssertFalse(manager.isOnDemandEnabled)
        XCTAssertFalse(OnDemand.differs(manager, from: false))
        // Another rule is not ours.
        manager.isOnDemandEnabled = true
        manager.onDemandRules = [NEOnDemandRuleDisconnect()]
        XCTAssertTrue(OnDemand.differs(manager, from: true))
    }

    /// The configuration a connect saves starts with it off: it goes on
    /// only once the start is connected.
    func testAConnectSavesItOff() throws {
        let manager = NETunnelProviderManager()
        manager.isOnDemandEnabled = true
        TunnelManager.configure(manager, try XCTUnwrap(TunnelPayload(arguments: ["link": testLink])))
        OnDemand.set(manager, on: false)
        XCTAssertFalse(manager.isOnDemandEnabled)
        XCTAssertTrue(manager.isEnabled)
    }
}

/// OnDemandSwitch, the extension's save of Connect On Demand at a stop
/// the person made and at a start outside the app, with a load and a save
/// of the test's own. Each run calls back once, after the save answered.
final class OnDemandSwitchTests: XCTestCase {
    /// Our configuration as a load gives it.
    func ours(onDemand: Bool, rule: Bool = true) -> NETunnelProviderManager {
        let manager = NETunnelProviderManager()
        let config = NETunnelProviderProtocol()
        config.providerBundleIdentifier = TunnelIds.extensionBundleId
        manager.protocolConfiguration = config
        if rule { OnDemandSwitch.apply(manager, on: onDemand) } else { manager.isOnDemandEnabled = onDemand }
        return manager
    }

    /// Another app's VPN configuration.
    func another(onDemand: Bool) -> NETunnelProviderManager {
        let manager = NETunnelProviderManager()
        let config = NETunnelProviderProtocol()
        config.providerBundleIdentifier = "org.example.other.tunnel"
        manager.protocolConfiguration = config
        manager.isOnDemandEnabled = onDemand
        return manager
    }

    /// Sets it to `on` with a load and a save that answer at once. Answers
    /// each outcome given and the managers saved.
    func run(_ on: Bool, _ managers: [NETunnelProviderManager]?, loadError: Error? = nil, saveError: Error? = nil,
             current: Bool = true) -> (outcomes: [OnDemandSwitch.Outcome], saved: [NETunnelProviderManager]) {
        var outcomes: [OnDemandSwitch.Outcome] = []
        var saved: [NETunnelProviderManager] = []
        OnDemandSwitch.set(on,
                           load: { done in done(loadError == nil ? managers : nil, loadError) },
                           save: { manager, done in
                               saved.append(manager)
                               done(saveError)
                           },
                           isCurrent: { current },
                           done: { outcomes.append($0) })
        return (outcomes, saved)
    }

    func testAStopFromSettingsTurnsItOffInOurConfigurationOnly() {
        let other = another(onDemand: true)
        let mine = ours(onDemand: true)
        let result = run(false, [other, mine])
        XCTAssertEqual(result.outcomes, [.changed])
        XCTAssertEqual(result.saved.map(ObjectIdentifier.init), [ObjectIdentifier(mine)])
        XCTAssertFalse(mine.isOnDemandEnabled)
        XCTAssertTrue(other.isOnDemandEnabled, "another app's configuration is left alone")
    }

    func testTheAppsOwnStopFindsItOffAndSavesNothing() {
        let result = run(false, [ours(onDemand: false)])
        XCTAssertEqual(result.outcomes, [.alreadySet])
        XCTAssertTrue(result.saved.isEmpty)
    }

    /// On, it gets the app's one rule too: connect on any network.
    func testAStartOutsideTheAppTurnsItOnWithTheRule() {
        let mine = ours(onDemand: false, rule: false)
        let result = run(true, [mine])
        XCTAssertEqual(result.outcomes, [.changed])
        XCTAssertTrue(mine.isOnDemandEnabled)
        XCTAssertFalse(OnDemand.differs(mine, from: true), "the same rule the app saves")
        XCTAssertEqual(result.saved.count, 1)
    }

    func testAStartConnectOnDemandMadeFindsItOn() {
        let result = run(true, [ours(onDemand: true)])
        XCTAssertEqual(result.outcomes, [.alreadySet])
        XCTAssertTrue(result.saved.isEmpty)
    }

    /// On, but with no rule: saved again with the rule.
    func testOnWithoutTheRuleIsSavedAgain() {
        let result = run(true, [ours(onDemand: true, rule: false)])
        XCTAssertEqual(result.outcomes, [.changed])
        XCTAssertEqual(result.saved.count, 1)
    }

    func testWithNoConfigurationOfOursNothingIsSaved() {
        for managers: [NETunnelProviderManager]? in [nil, [], [another(onDemand: true)]] {
            let result = run(false, managers)
            XCTAssertEqual(result.outcomes, [.noConfiguration])
            XCTAssertTrue(result.saved.isEmpty)
        }
    }

    func testAFailedLoadOrSaveGivesIOSCode() {
        let load = run(false, [ours(onDemand: true)], loadError: NEVPNError(.configurationReadWriteFailed))
        XCTAssertEqual(load.outcomes, [.loadFailed(code: NEVPNError.Code.configurationReadWriteFailed.rawValue)])
        XCTAssertTrue(load.saved.isEmpty)
        let save = run(false, [ours(onDemand: true)], saveError: NEVPNError(.configurationStale))
        XCTAssertEqual(save.outcomes, [.saveFailed(code: NEVPNError.Code.configurationStale.rawValue)])
    }

    /// The stop ended, or a newer start or stop came, before the load
    /// answered: nothing is saved over the newer decision.
    func testALoadThatAnswersAfterItsTurnSavesNothing() {
        let mine = ours(onDemand: true)
        let result = run(false, [mine], current: false)
        XCTAssertEqual(result.outcomes, [.notCurrent])
        XCTAssertTrue(result.saved.isEmpty)
        XCTAssertTrue(mine.isOnDemandEnabled)
    }

    /// The stop waits on the outcome, so it comes only once iOS answered
    /// the save.
    func testTheOutcomeComesAfterTheSaveAnswers() {
        var outcomes: [OnDemandSwitch.Outcome] = []
        var saveAnswer: ((Error?) -> Void)?
        var loadAnswer: (([NETunnelProviderManager]?, Error?) -> Void)?
        var current = true
        OnDemandSwitch.set(false,
                           load: { loadAnswer = $0 },
                           save: { _, done in saveAnswer = done },
                           isCurrent: { current },
                           done: { outcomes.append($0) })
        XCTAssertTrue(outcomes.isEmpty)
        loadAnswer?([ours(onDemand: true)], nil)
        XCTAssertTrue(outcomes.isEmpty, "the save has not answered")
        current = false
        saveAnswer?(nil)
        XCTAssertEqual(outcomes, [.changed], "a save under way when the turn ended still counts as made")
    }

    /// The extension's saves wait in OnDemandLine: a stop's load starts
    /// only after a start's save has answered, so it reads what that save
    /// left.
    func testTheLineRunsTheNextSaveOnlyAfterTheLastAnswered() {
        let line = OnDemandLine(limit: 5)
        let lock = NSLock()
        var order: [String] = []
        func note(_ step: String) {
            lock.lock()
            order.append(step)
            lock.unlock()
        }
        var finishFirst: (() -> Void)?
        let firstRuns = expectation(description: "the start's save runs")
        let secondRuns = expectation(description: "the stop's save runs")
        line.run { finished in
            note("start's save")
            finishFirst = finished
            firstRuns.fulfill()
        }
        line.run { finished in
            note("stop's load")
            finished()
            secondRuns.fulfill()
        }
        wait(for: [firstRuns], timeout: 2)
        Thread.sleep(forTimeInterval: 0.3)
        lock.lock()
        XCTAssertEqual(order, ["start's save"], "the stop waits while the start's save has not answered")
        lock.unlock()
        note("start's save answered")
        finishFirst?()
        wait(for: [secondRuns], timeout: 2)
        lock.lock()
        XCTAssertEqual(order, ["start's save", "start's save answered", "stop's load"])
        lock.unlock()
    }

    /// A save whose load never answers holds the line only for its limit.
    func testASaveThatNeverAnswersHoldsTheLineOnlyForItsLimit() {
        let line = OnDemandLine(limit: 0.2)
        line.run { _ in }
        let next = expectation(description: "the next save runs")
        line.run { finished in
            finished()
            next.fulfill()
        }
        wait(for: [next], timeout: 3)
    }
}

/// The end of a tunnel iOS ended and started again on demand: the new
/// start replaces it in state.json, and the extension keeps it, so the app
/// still reports disconnected:killed first.
final class KeptEndTests: XCTestCase {
    let now: Int64 = 1_700_000_000_000

    func running(_ startId: Int64, alive: Int64? = nil) -> TunnelRecord {
        var record = TunnelRecord(startId: startId, state: TunnelRecord.State.running)
        record.updatedMs = alive ?? startId + 60_000
        record.footprintMiB = 49.5
        return record
    }

    func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("kept-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testAStartKeepsOnlyAnEndWithNoStopSinceTheBoot() {
        let boot = now - 3_600_000
        XCTAssertTrue(TunnelEndStore.keeps(running(now), bootMs: boot))
        XCTAssertTrue(TunnelEndStore.keeps(running(now), bootMs: nil))
        XCTAssertFalse(TunnelEndStore.keeps(nil, bootMs: boot))
        // Up when the phone went off: iOS did not end it on its own.
        XCTAssertFalse(TunnelEndStore.keeps(running(boot - 120_000, alive: boot - 60_000), bootMs: boot))
        var stopped = running(now)
        stopped.state = TunnelRecord.State.stopped
        stopped.stopCode = 1
        XCTAssertFalse(TunnelEndStore.keeps(stopped, bootMs: boot))
        var failed = running(now)
        failed.state = TunnelRecord.State.failed
        XCTAssertFalse(TunnelEndStore.keeps(failed, bootMs: boot))
        var starting = running(now)
        starting.state = TunnelRecord.State.starting
        XCTAssertFalse(TunnelEndStore.keeps(starting, bootMs: boot))
        var stopCodeOnly = running(now)
        stopCodeOnly.stopCode = 15
        XCTAssertFalse(TunnelEndStore.keeps(stopCodeOnly, bootMs: boot))
    }

    /// Each end in a file of its own, with its own time of last write, the
    /// newest ten kept.
    func testTheFilesKeepEachEndAsItWas() throws {
        let dir = try folder()
        let first = running(now, alive: now + 90_000)
        XCTAssertTrue(TunnelEndStore.keep(first, in: dir))
        let read = TunnelEndStore.all(in: dir)
        XCTAssertEqual(read, [first.checked])
        XCTAssertEqual(read.first?.lastAliveMs, now + 90_000, "the end keeps when it was last alive")
        for i in 1...TunnelEndStore.limit + 2 {
            TunnelEndStore.keep(running(now + Int64(i) * 1_000_000), in: dir)
        }
        let kept = TunnelEndStore.all(in: dir)
        XCTAssertEqual(kept.count, TunnelEndStore.limit)
        XCTAssertEqual(kept.first?.startId, now + 3_000_000, "the oldest go first")
        XCTAssertEqual(kept.map { $0.startId }, kept.map { $0.startId }.sorted())
        TunnelEndStore.remove(now + 3_000_000, in: dir)
        XCTAssertEqual(TunnelEndStore.all(in: dir).count, TunnelEndStore.limit - 1)
        // state.json and anything else in the folder are not ends.
        TunnelRecordStore.write(running(now), to: dir.appendingPathComponent("state.json"))
        XCTAssertEqual(TunnelEndStore.all(in: dir).count, TunnelEndStore.limit - 1)
        // The file holds words and numbers only.
        let name = try XCTUnwrap(FileManager.default.contentsOfDirectory(atPath: dir.path)
            .first { $0.hasPrefix(TunnelEndStore.prefix) })
        XCTAssertTrue(name.range(of: "^ended-[0-9]+\\.json$", options: .regularExpression) != nil, name)
    }

    /// The app saw the tunnel up; iOS ended it and started it again before
    /// the app read state.json, which holds the new start.
    func testADropSeenWhileTheAppRunsIsTheKeptEnd() throws {
        let kept = MemoryKeptEnds()
        let reported = MemoryReportedStart()
        var flow = StatusFlow(reported: reported, kept: kept)
        let first = running(now)
        XCTAssertEqual(flow.changed(to: .connected, record: first, now: now + 1_000), ["connected"])
        XCTAssertEqual(flow.upStartId, now)

        let second = TunnelRecord(startId: now + 200_000, state: TunnelRecord.State.starting)
        kept.records = [first]
        XCTAssertEqual(flow.changed(to: .disconnected, record: second, now: now + 200_500), ["disconnected:killed"])
        let facts = try XCTUnwrap(flow.takeSeen())
        XCTAssertEqual(facts["footprint_mib"] as? Double, 49.5, "the facts of the tunnel that ended")
        XCTAssertEqual(reported.startId, now)
        XCTAssertTrue(kept.records.isEmpty, "reported, so deleted")

        // The start iOS made comes up.
        XCTAssertEqual(flow.changed(to: .connecting, record: nil, now: now + 200_600), ["connecting"])
        var up = second
        up.state = TunnelRecord.State.running
        XCTAssertEqual(flow.changed(to: .connected, record: up, now: now + 201_000), ["connected"])
        XCTAssertEqual(flow.upStartId, now + 200_000)
    }

    /// The app read state.json before the new start wrote over it, and
    /// reported the end; the new start keeps that end afterwards. It is
    /// not reported twice.
    func testAnEndReportedBeforeTheNewStartKeptItIsNotReportedAgain() {
        let kept = MemoryKeptEnds()
        let reported = MemoryReportedStart()
        var flow = StatusFlow(reported: reported, kept: kept)
        let first = running(now)
        _ = flow.changed(to: .connected, record: first, now: now + 1_000)
        XCTAssertEqual(flow.changed(to: .disconnected, record: first, now: now + 200_500), ["disconnected:killed"])
        _ = flow.takeSeen()
        kept.records = [first]
        XCTAssertEqual(flow.changed(to: .connecting, record: nil, now: now + 200_600), ["connecting"])
        XCTAssertTrue(kept.records.isEmpty)
        XCTAssertNil(flow.takeSeen())
        // Nor at the next launch.
        kept.records = [first]
        var next = StatusFlow(reported: reported, kept: kept)
        next.noteLaunch(status: .connected, record: running(now + 200_000), bootMs: nil)
        XCTAssertEqual(next.launchLines(status: .connected, record: running(now + 200_000), bootMs: nil),
                       ["connected"])
        XCTAssertNil(next.takeAtLaunch(now: now + 600_000))
        XCTAssertTrue(kept.records.isEmpty)
    }

    /// The app was suspended while iOS ended the tunnel and started it
    /// again: the status is connected before and after. The end goes out
    /// first, then connected again.
    func testAnEndWhileSuspendedIsReportedBeforeTheNewTunnel() throws {
        let kept = MemoryKeptEnds()
        let reported = MemoryReportedStart()
        var flow = StatusFlow(reported: reported, kept: kept)
        let first = running(now)
        _ = flow.changed(to: .connected, record: first, now: now + 1_000)
        XCTAssertFalse(flow.endedMeanwhile())

        kept.records = [first]
        XCTAssertTrue(flow.endedMeanwhile())
        let second = running(now + 300_000)
        XCTAssertEqual(flow.changed(to: .connected, record: second, now: now + 900_000),
                       ["disconnected:killed", "connected"])
        XCTAssertEqual(try XCTUnwrap(flow.takeSeen())["footprint_mib"] as? Double, 49.5)
        XCTAssertEqual(reported.startId, now)
        XCTAssertTrue(kept.records.isEmpty)
        XCTAssertFalse(flow.endedMeanwhile())
        XCTAssertEqual(flow.upStartId, now + 300_000)
        // Nothing more for the same status.
        XCTAssertEqual(flow.changed(to: .connected, record: second, now: now + 901_000), [])
    }

    /// The app was closed: iOS ended the tunnel more than once and started
    /// it again each time. The launch says disconnected:killed before
    /// connected, and gives each end to Dart once, oldest first.
    func testEndsWhileClosedAreEachFiledAtLaunch() throws {
        let kept = MemoryKeptEnds()
        let reported = MemoryReportedStart()
        kept.records = [running(now + 400_000), running(now)]
        let current = running(now + 800_000)
        var flow = StatusFlow(reported: reported, kept: kept)
        flow.noteLaunch(status: .connected, record: current, bootMs: now - 60_000)

        let first = try XCTUnwrap(flow.takeAtLaunch(now: now + 900_000))
        XCTAssertEqual(first["ended_ms"] as? Int64, now + 60_000)
        XCTAssertNil(flow.takeAtLaunch(now: now + 900_000), "the next waits until Dart filed this one")
        XCTAssertEqual(flow.launchLines(status: .connected, record: current, bootMs: now - 60_000),
                       ["disconnected:killed", "connected"])
        flow.filedAtLaunch()
        XCTAssertEqual(kept.records.map { $0.startId }, [now + 400_000])
        let second = try XCTUnwrap(flow.takeAtLaunch(now: now + 900_000))
        XCTAssertEqual(second["ended_ms"] as? Int64, now + 460_000)
        flow.filedAtLaunch()
        XCTAssertTrue(kept.records.isEmpty)
        XCTAssertNil(flow.takeAtLaunch(now: now + 900_000))
        // The tunnel up now is not reported as ended.
        XCTAssertNil(reported.startId)
    }

    /// The kept ends come before the end of the last tunnel, which ended
    /// with no stop too and was not started again.
    func testKeptEndsComeBeforeTheLastTunnelsOwn() throws {
        let kept = MemoryKeptEnds()
        let reported = MemoryReportedStart()
        kept.records = [running(now)]
        let last = running(now + 400_000)
        var flow = StatusFlow(reported: reported, kept: kept)
        flow.noteLaunch(status: .disconnected, record: last, bootMs: nil)
        XCTAssertEqual(flow.launchLines(status: .disconnected, record: last, bootMs: nil), ["disconnected:killed"])

        XCTAssertEqual(try XCTUnwrap(flow.takeAtLaunch(now: now + 900_000))["ended_ms"] as? Int64, now + 60_000)
        flow.filedAtLaunch()
        XCTAssertNil(reported.startId, "a kept end is deleted, not kept as reported")
        XCTAssertEqual(try XCTUnwrap(flow.takeAtLaunch(now: now + 900_000))["ended_ms"] as? Int64, now + 460_000)
        flow.filedAtLaunch()
        XCTAssertEqual(reported.startId, now + 400_000)
        XCTAssertNil(flow.takeAtLaunch(now: now + 900_000))
    }

    /// An end Dart has not filed stays kept for the next launch; one from
    /// before the phone's boot, or reported already, is deleted.
    func testAKeptEndWaitsForDartAndOldOnesGo() throws {
        let kept = MemoryKeptEnds()
        let reported = MemoryReportedStart()
        let boot = now + 100_000
        kept.records = [running(now), running(now + 200_000), running(now + 300_000)]
        reported.startId = now + 300_000
        var flow = StatusFlow(reported: reported, kept: kept)
        flow.noteLaunch(status: .disconnected, record: nil, bootMs: boot)
        XCTAssertEqual(kept.records.map { $0.startId }, [now + 200_000])
        XCTAssertNotNil(flow.takeAtLaunch(now: now + 900_000))
        // The app ended before Dart filed it.
        var next = StatusFlow(reported: reported, kept: kept)
        next.noteLaunch(status: .disconnected, record: nil, bootMs: boot)
        XCTAssertNotNil(next.takeAtLaunch(now: now + 900_000))
        next.filedAtLaunch()
        XCTAssertTrue(kept.records.isEmpty)
    }

    /// Without kept ends nothing changes: a kill with no start after it is
    /// reported from state.json, as before.
    func testWithoutKeptEndsTheKillIsReportedAsBefore() {
        var flow = StatusFlow(reported: MemoryReportedStart(), kept: MemoryKeptEnds())
        _ = flow.changed(to: .connected, record: running(now), now: now + 1_000)
        XCTAssertEqual(flow.changed(to: .disconnected, record: running(now), now: now + 9_000),
                       ["disconnected:killed"])
        XCTAssertNil(flow.upStartId)
    }
}

// MARK: - A stop iOS makes for an internal error

/// iOS can stop a tunnel that is up for an internal error of its own (stop
/// 17), and its Connect On Demand did not start it again. The app then starts
/// it once it runs (OnDemand.restartAfterInternalStop), files such a stop
/// found at launch as a drop, and says in the drop's facts whether it
/// started the tunnel again.
final class InternalStopTests: XCTestCase {
    let now: Int64 = 1_700_000_000_000

    /// The record of a tunnel iOS stopped with `code` after 329 seconds.
    /// With `up`, it had memory readings: it was up.
    func stopped(_ code: Int, startId: Int64? = nil, up: Bool = true) -> TunnelRecord {
        let start = startId ?? now
        var record = TunnelRecord(startId: start, state: TunnelRecord.State.stopped)
        record.stopCode = code
        record.stopReason = StopReason.word(rawValue: code)
        record.stoppedMs = start + 329_000
        if up {
            record.footprintMiB = 22.6
            record.footprintPeakMiB = 24.0
            record.footprintMs = start + 321_400
        }
        return record
    }

    func restarts(_ record: TunnelRecord?, status: NEVPNStatus = .disconnected, wish: Bool = true,
                  enabled: Bool = true, appBusy: Bool = false, last: Int64? = nil, recent: Int = 0) -> Bool {
        OnDemand.restartAfterInternalStop(status: status, record: record, wish: wish, enabled: enabled,
                                          appBusy: appBusy, lastRestartedStartId: last, restartsLastHour: recent)
    }

    func testOnlyAStopForAnInternalErrorRestarts() {
        XCTAssertEqual(StopReason.internalError, 17)
        XCTAssertTrue(restarts(stopped(17)))
        XCTAssertTrue(restarts(stopped(17), status: .invalid))
        XCTAssertTrue(restarts(stopped(17, up: false)), "stopped while it started")
        // The person's switch in Settings (1), a lost network (3, 4),
        // another configuration (5, 9 to 13) and iOS's other stops keep what
        // Connect On Demand does with them.
        for code in [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 18] {
            XCTAssertFalse(restarts(stopped(code)), "\(code)")
        }
        // An end with no stop is Connect On Demand's to bring back, and a
        // start that failed is no tunnel that was stopped.
        XCTAssertFalse(restarts(TunnelRecord(startId: now, state: TunnelRecord.State.running)))
        var failed = TunnelRecord(startId: now, state: TunnelRecord.State.failed)
        failed.stopCode = 17
        XCTAssertFalse(restarts(failed))
        XCTAssertFalse(restarts(nil))
    }

    func testOnlyWhileDownAndWhileThePersonWantsFortivaOn() {
        for status in [NEVPNStatus.connecting, .connected, .reasserting, .disconnecting] {
            XCTAssertFalse(restarts(stopped(17), status: status), "\(status.rawValue)")
        }
        XCTAssertFalse(restarts(stopped(17), wish: false), "the app turned Connect On Demand off")
        XCTAssertFalse(restarts(stopped(17), enabled: false), "another VPN holds the slot")
        XCTAssertFalse(restarts(stopped(17), appBusy: true), "a connect or disconnect of the app")
    }

    func testOncePerStopAndThreeAnHour() {
        XCTAssertFalse(restarts(stopped(17), last: now), "this stop had its restart")
        XCTAssertTrue(restarts(stopped(17, startId: now + 400_000), last: now), "a later stop")
        XCTAssertTrue(restarts(stopped(17), recent: 2))
        XCTAssertFalse(restarts(stopped(17), recent: 3))
        let hour: Int64 = 3_600_000
        let times = [now - hour - 1, now - hour, now - hour + 1, now - 5, now, now + 1]
        XCTAssertEqual(OnDemand.restartsInLastHour(times, now: now), [now - hour + 1, now - 5, now])
    }

    /// The restart turns Connect On Demand on. The stop itself still leaves
    /// it as it is.
    func testTheRestartTurnsConnectOnDemandOn() {
        XCTAssertEqual(OnDemand.wanted(after: .internalStopRestart), true)
        XCTAssertEqual(OnDemand.Event.internalStopRestart.number, 5)
        XCTAssertEqual(OnDemand.event(for: .disconnected, record: stopped(17), appStart: false, appStopping: false,
                                      wasUp: true, newStart: nil), .stoppedOutsideApp(code: 17))
        XCTAssertNil(OnDemand.wanted(after: .stoppedOutsideApp(code: 17)))
    }

    func testARestartThatConnects() {
        var restart = InternalStopRestart()
        XCTAssertFalse(restart.pending)
        XCTAssertNil(restart.changed(to: .connected), "no restart under way")
        restart.decide(generation: 4, startId: now)
        XCTAssertTrue(restart.pending)
        XCTAssertTrue(restart.waitsForStart)
        XCTAssertEqual(restart.generation, 4)
        XCTAssertNil(restart.changed(to: .disconnected), "before its start")
        restart.started()
        XCTAssertEqual(restart.phase, .started)
        XCTAssertFalse(restart.waitsForStart)
        XCTAssertNil(restart.changed(to: .disconnected), "the stop's own change, read after the start")
        XCTAssertTrue(restart.pending)
        XCTAssertNil(restart.changed(to: .connecting))
        XCTAssertEqual(restart.phase, .seen)
        XCTAssertEqual(restart.changed(to: .connected), .connected)
        XCTAssertFalse(restart.pending)
        XCTAssertNil(restart.checked(.connected), "the check after it has nothing to do")
        XCTAssertNil(InternalStopRestart.event(nil, after: .connected))
    }

    /// A restart is only for the stop it was decided for. Any start since
    /// writes its own record.
    func testARestartIsOnlyForItsOwnStop() {
        var restart = InternalStopRestart()
        XCTAssertFalse(restart.isStill(stopped(17)), "no restart decided")
        restart.decide(generation: 1, startId: now)
        XCTAssertTrue(restart.isStill(stopped(17)))
        XCTAssertFalse(restart.isStill(nil), "state.json unreadable")
        XCTAssertFalse(restart.isStill(stopped(17, startId: now + 60_000)), "iOS's own start, stopped again")
        XCTAssertFalse(restart.isStill(stopped(1, startId: now + 60_000)), "the person's start and stop in Settings")
        XCTAssertFalse(restart.isStill(TunnelRecord(startId: now + 60_000, state: TunnelRecord.State.running)))
        var failed = TunnelRecord(startId: now + 60_000, state: TunnelRecord.State.failed)
        failed.stopCode = 17
        XCTAssertFalse(restart.isStill(failed))
    }

    /// The guard against a restart that fails: Connect On Demand goes off,
    /// as for any failed start from outside the app, so iOS does not try the
    /// same start again, and the person is at Tap to connect.
    func testARestartThatFailsTurnsConnectOnDemandOff() {
        // iOS ended the start before the extension ran: state.json still
        // holds the stop it restarted after, whose own event leaves Connect
        // On Demand on.
        let old = stopped(17)
        let event = OnDemand.event(for: .disconnected, record: old, appStart: false, appStopping: false, wasUp: false,
                                   newStart: nil)
        XCTAssertEqual(event, .stoppedOutsideApp(code: 17))
        XCTAssertNil(OnDemand.wanted(after: event!))

        // Its start was seen, then the tunnel went down.
        var seen = InternalStopRestart()
        seen.decide(generation: 1, startId: now)
        seen.started()
        XCTAssertNil(seen.changed(to: .connecting))
        let failed = seen.changed(to: .disconnected)
        XCTAssertEqual(failed, .failed)
        XCTAssertFalse(seen.pending)
        XCTAssertEqual(InternalStopRestart.event(event, after: failed), .outsideStartFailed)
        XCTAssertEqual(OnDemand.wanted(after: .outsideStartFailed), false)
        XCTAssertFalse(restarts(old, last: old.startId), "no second restart of that stop")

        // Ended so fast that no status of it was seen: the check finds it
        // down.
        var unseen = InternalStopRestart()
        unseen.decide(generation: 1, startId: now)
        unseen.started()
        XCTAssertNil(unseen.changed(to: .invalid))
        XCTAssertEqual(unseen.checked(.disconnected), .failed)
        XCTAssertFalse(unseen.pending)

        // A start still on its way at the check is left to its status
        // changes.
        var slow = InternalStopRestart()
        slow.decide(generation: 1, startId: now)
        slow.started()
        XCTAssertNil(slow.checked(.connecting))
        XCTAssertEqual(slow.changed(to: .disconnected), .failed)

        // A connect or disconnect of the app ends it with no outcome.
        var cancelled = InternalStopRestart()
        cancelled.decide(generation: 1, startId: now)
        cancelled.started()
        cancelled.cancel()
        XCTAssertNil(cancelled.changed(to: .disconnected))
        XCTAssertNil(cancelled.checked(.disconnected))
        XCTAssertEqual(InternalStopRestart.event(.stoppedOutsideApp(code: 17), after: nil), .stoppedOutsideApp(code: 17))
    }

    /// Before this change a launch that found such a stop filed nothing as a
    /// drop and said plain "disconnected".
    func testAStopForAnInternalErrorFoundAtLaunchIsFiledOnce() throws {
        let record = stopped(17)
        let store = MemoryReportedStart()
        var flow = StatusFlow(reported: store)
        flow.noteLaunch(status: .disconnected, record: record, bootMs: nil)
        flow.noteRestarted(record.startId)
        XCTAssertEqual(flow.launchLine(status: .disconnected, record: record, bootMs: nil), "disconnected:killed")
        XCTAssertNil(store.startId, "kept as reported once Dart has filed it")
        let facts = try XCTUnwrap(flow.takeAtLaunch(now: now + 1_989_000))
        XCTAssertEqual(facts["record_state"] as? String, "stopped")
        XCTAssertEqual(facts["stop_code"] as? Int, 17)
        XCTAssertEqual(facts["ran_s"] as? Double, 329.0)
        XCTAssertEqual(facts["alive_age_s"] as? Double, 1660.0)
        XCTAssertEqual(facts["ended_ms"] as? Int64, now + 329_000)
        XCTAssertEqual(facts["restarted"] as? Int, 1)
        flow.filedAtLaunch()
        XCTAssertEqual(store.startId, now)

        var next = StatusFlow(reported: store)
        next.noteLaunch(status: .disconnected, record: record, bootMs: nil)
        XCTAssertEqual(next.launchLine(status: .disconnected, record: record, bootMs: nil), "disconnected")
        XCTAssertNil(next.takeAtLaunch(now: now + 2_000_000), "filed once")
    }

    func testOnlyAnInternalStopOfATunnelThatWasUpIsADropAtLaunch() {
        func ended(_ record: TunnelRecord?, _ status: NEVPNStatus = .disconnected, reported: Int64? = nil) -> Bool {
            StatusTracker.endedUnreported(status: status, record: record, reportedStartId: reported)
        }
        XCTAssertTrue(ended(stopped(17)))
        XCTAssertTrue(ended(stopped(17), .invalid))
        XCTAssertFalse(ended(stopped(17, up: false)), "stopped before it was up")
        XCTAssertFalse(ended(stopped(17), reported: now), "reported as it happened")
        XCTAssertFalse(ended(stopped(17), .connected), "a start since is up")
        XCTAssertFalse(ended(stopped(1)), "the person's stop")
        XCTAssertFalse(ended(stopped(3)), "a lost network, as before")
        XCTAssertTrue(ended(TunnelRecord(startId: now, state: TunnelRecord.State.running)), "an end with no stop, as before")
        XCTAssertFalse(stopped(17, up: false).internalStopWhileUp)
        XCTAssertTrue(stopped(17).internalStopWhileUp)
    }

    /// The drop seen while the app runs says whether the app decided to
    /// start the tunnel again, and only for that tunnel.
    func testTheDropSaysWhetherTheAppStartsItAgain() throws {
        var flow = StatusFlow(reported: MemoryReportedStart())
        _ = flow.changed(to: .connected, record: nil, now: now)
        flow.noteRestarted(now)
        XCTAssertEqual(flow.changed(to: .disconnected, record: stopped(17), now: now + 330_000),
                       ["disconnected:killed"])
        let facts = try XCTUnwrap(flow.takeSeen())
        XCTAssertEqual(facts["restarted"] as? Int, 1)
        XCTAssertEqual(facts["stop_code"] as? Int, 17)
        // The restart's start, as iOS reports it.
        XCTAssertEqual(flow.changed(to: .connecting, record: nil, now: now + 333_000), ["connecting"])
        XCTAssertEqual(flow.changed(to: .connected, record: nil, now: now + 334_000), ["connected"])

        var other = StatusFlow(reported: MemoryReportedStart())
        _ = other.changed(to: .connected, record: nil, now: now)
        other.noteRestarted(now - 1)
        _ = other.changed(to: .disconnected, record: stopped(17), now: now + 330_000)
        XCTAssertNil(try XCTUnwrap(other.takeSeen())["restarted"])
    }

    /// The app's last decision about Connect On Demand and its restarts
    /// outlive a launch.
    func testWhatTheAppKeepsOutlivesALaunch() {
        let saved = SavedOnDemand()
        let before = (saved.wish, saved.saveError, saved.restartedStartId, saved.restartTimes)
        defer {
            saved.wish = before.0
            saved.saveError = before.1
            saved.restartedStartId = before.2
            saved.restartTimes = before.3
        }
        saved.wish = true
        saved.saveError = 5
        saved.restartedStartId = now
        saved.restartTimes = [now - 5, now]
        let again = SavedOnDemand()
        XCTAssertEqual(again.wish, true)
        XCTAssertEqual(again.saveError, 5)
        XCTAssertEqual(again.restartedStartId, now)
        XCTAssertEqual(again.restartTimes, [now - 5, now])
        saved.wish = nil
        saved.saveError = nil
        XCTAssertNil(again.wish)
        XCTAssertNil(again.saveError)
    }
}

// MARK: - TunnelManager itself, on a fake NetworkExtension

/// NetworkExtension, state.json and the main queue's timers, for
/// TunnelManager itself. iOS's answers wait until the test settles them,
/// as they come later on the main queue in the app, and the timers wait
/// until the test fires them.
final class FakeSystem: TunnelSystem {
    /// Our configuration, or nil when none is saved.
    var ours: NETunnelProviderManager? = NETunnelProviderManager()
    /// What iOS has saved: our configuration's switch and Connect On Demand.
    var enabled = true
    var onDemand = false
    var status: NEVPNStatus = .disconnected
    var record: TunnelRecord?
    /// The error of every save while set.
    var saveError: Error?
    var startError: Error?
    /// iOS's code for the last disconnect (lastDisconnectCode).
    var disconnectCode: Int? = 0
    /// The VPN interfaces iOS shows (vpnInterfaces), nil when it does not
    /// say. A save that chooses ours ends another app's VPN that is up, as
    /// iOS ends it, while otherVpnEndsWhenOursChosen.
    var vpnCount: Int? = 0
    var otherVpnEndsWhenOursChosen = true
    private(set) var starts = 0
    private(set) var stops = 0
    /// Connect On Demand as each save that worked left it.
    private(set) var savedOnDemand: [Bool] = []
    /// While set, a save of a copy loaded before iOS's last change fails,
    /// as iOS's configurationStale.
    var refusesStale = false
    /// Runs at each stop, as the extension's own save during a stop.
    var duringStop: (() -> Void)?
    /// The changes iOS has saved, and the count each copy was loaded at.
    private var changes = 0
    private var loadedAt: [ObjectIdentifier: Int] = [:]
    /// Loads as iOS makes them: each load gives a new manager object, and
    /// iOS then posts the status of its connection, which `posted` gets
    /// with that object. Off, every load gives `ours`, and nothing is
    /// posted.
    var freshLoads = false
    var posted: ((NETunnelProviderManager) -> Void)?
    /// With freshLoads: an object that the app reloads posts after the
    /// answer to its first reload, once the app can hold it, instead of
    /// before. An object not reloaded posts as before.
    var postAfterReload = false
    /// The fresh objects whose post has not run, and those whose reload
    /// was asked for.
    private var unposted: [ObjectIdentifier: NETunnelProviderManager] = [:]
    private var reloadAsked: Set<ObjectIdentifier> = []
    /// The status iOS read for each fresh object at its load, which its
    /// first post can carry (statusAtLoad).
    private var loadStatus: [ObjectIdentifier: NEVPNStatus] = [:]
    /// The loads asked for. Past `loadLimit` a load gets no answer, so a
    /// loop of loads ends the test instead of running on.
    private(set) var loads = 0
    let loadLimit = 50
    var loadLimitReached: Bool { loads > loadLimit }
    /// The manager objects the fresh loads gave, in order, kept so none is
    /// freed and its ObjectIdentifier given to another.
    private(set) var given: [NETunnelProviderManager] = []
    private var answers: [() -> Void] = []
    private var timers: [(seconds: TimeInterval, block: () -> Void)] = []

    /// The seconds of the timers not fired yet, in the order they were set.
    var timerSeconds: [TimeInterval] { timers.map { $0.seconds } }

    /// Gives every answer iOS owes, and those they lead to.
    func settle() {
        while !answers.isEmpty { answers.removeFirst()() }
    }

    /// Fires the first `count` timers set so far, in order, each followed
    /// by the answers it leads to. The others stay set.
    func fire(first count: Int) {
        let due = Array(timers.prefix(count))
        timers.removeFirst(due.count)
        for timer in due {
            timer.block()
            settle()
        }
    }

    /// Fires the timers set so far, in order, each followed by the answers
    /// it leads to.
    func fire() {
        let due = timers
        timers = []
        for timer in due {
            timer.block()
            settle()
        }
    }

    /// The instance a load gives holds what iOS has saved.
    private func loaded(_ manager: NETunnelProviderManager) {
        manager.isEnabled = enabled
        OnDemand.set(manager, on: onDemand)
        loadedAt[ObjectIdentifier(manager)] = changes
    }

    /// A change another process saved: the extension's Connect On Demand.
    func changeOutsideApp(onDemand: Bool) {
        self.onDemand = onDemand
        changes += 1
    }

    func loadOurs(_ done: @escaping (NETunnelProviderManager?, Error?) -> Void) {
        loads += 1
        guard !loadLimitReached else { return }
        answers.append { [unowned self] in
            guard self.freshLoads, let ours = self.ours else {
                if let ours = self.ours { self.loaded(ours) }
                return done(self.ours, nil)
            }
            let fresh = NETunnelProviderManager()
            let id = ObjectIdentifier(fresh)
            fresh.protocolConfiguration = ours.protocolConfiguration
            self.loaded(fresh)
            self.given.append(fresh)
            self.unposted[id] = fresh
            self.loadStatus[id] = self.status
            done(fresh, nil)
            self.answers.append { [unowned self] in
                // A reload asked for meanwhile posts it after its answer.
                if self.postAfterReload, self.reloadAsked.contains(id) { return }
                self.post(id)
            }
        }
    }

    /// The posts made.
    private(set) var posts = 0

    /// Posts the status of the fresh object `id`, once.
    private func post(_ id: ObjectIdentifier) {
        guard let fresh = unposted.removeValue(forKey: id) else { return }
        posts += 1
        posted?(fresh)
    }

    /// The status iOS read for `manager` at its load, or the status now for
    /// an object no fresh load gave.
    func statusAtLoad(of manager: NETunnelProviderManager) -> NEVPNStatus {
        loadStatus[ObjectIdentifier(manager)] ?? status
    }

    func status(of manager: NETunnelProviderManager) -> NEVPNStatus { status }

    func startTunnel(_ manager: NETunnelProviderManager) throws {
        if let error = startError { throw error }
        starts += 1
    }

    func stopTunnel(_ manager: NETunnelProviderManager) {
        stops += 1
        status = .disconnected
        duringStop?()
    }

    func save(_ manager: NETunnelProviderManager, _ done: @escaping (Error?) -> Void) {
        answers.append { [unowned self] in
            if let error = self.saveError { return done(error) }
            if self.refusesStale, let at = self.loadedAt[ObjectIdentifier(manager)], at < self.changes {
                return done(NEVPNError(.configurationStale))
            }
            self.changes += 1
            self.loadedAt[ObjectIdentifier(manager)] = self.changes
            if manager.isEnabled, !self.enabled, self.otherVpnEndsWhenOursChosen,
               let count = self.vpnCount, count > 0 {
                self.vpnCount = count - 1
            }
            self.enabled = manager.isEnabled
            self.onDemand = manager.isOnDemandEnabled
            self.savedOnDemand.append(manager.isOnDemandEnabled)
            done(nil)
        }
    }

    func reload(_ manager: NETunnelProviderManager, _ done: @escaping (Error?) -> Void) {
        let id = ObjectIdentifier(manager)
        reloadAsked.insert(id)
        answers.append { [unowned self] in
            self.loaded(manager)
            done(nil)
            if self.postAfterReload, self.unposted[id] != nil {
                self.answers.append { [unowned self] in self.post(id) }
            }
        }
    }

    func lastDisconnectCode(_ manager: NETunnelProviderManager, _ done: @escaping (Int?) -> Void) {
        answers.append { [unowned self] in done(self.disconnectCode) }
    }

    func readRecord() -> TunnelRecord? { record }

    func after(_ seconds: TimeInterval, _ block: @escaping () -> Void) {
        timers.append((seconds: seconds, block: block))
    }

    func vpnInterfaces(_ done: @escaping (Int?) -> Void) {
        answers.append { [unowned self] in done(self.vpnCount) }
    }
}

/// A tap made while another app's VPN holds the slot (TunnelManager.takeSlot
/// and otherVpnHoldsSlot): ours is chosen before the tap's search, with
/// Connect On Demand off, as a tap on it in Settings chooses it, and the
/// answer waits for that VPN's interface to go.
final class TunnelManagerSlotTests: XCTestCase {
    let system = FakeSystem()
    let kept = MemoryOnDemand()
    lazy var tunnel = TunnelManager(system: system,
                                    flow: StatusFlow(reported: MemoryReportedStart(), kept: MemoryKeptEnds()),
                                    onDemandKept: kept)

    /// Another app's VPN is up and chosen. Ours is saved and not chosen,
    /// with Connect On Demand still on from the tunnel that VPN replaced.
    func otherAppsVpnUp() {
        system.enabled = false
        system.onDemand = true
        system.vpnCount = 1
    }

    func take() -> Bool? {
        var answer: Bool?
        tunnel.takeSlot { answer = $0 }
        system.settle()
        return answer
    }

    func holds() -> Bool? {
        var answer: Bool?
        tunnel.otherVpnHoldsSlot { answer = $0 }
        system.settle()
        return answer
    }

    func testATapChoosesOursAndAnswersOnceTheOtherVpnIsDown() {
        otherAppsVpnUp()
        XCTAssertEqual(holds(), true)

        XCTAssertEqual(take(), true)

        XCTAssertTrue(system.enabled)
        XCTAssertFalse(system.onDemand, "iOS would start the last connect's tunnel")
        XCTAssertFalse(system.savedOnDemand.contains(true))
        XCTAssertEqual(kept.wish, false)
        XCTAssertEqual(system.vpnCount, 0)
        XCTAssertEqual(system.starts, 0, "the take starts no tunnel: the dial does")
        XCTAssertTrue(system.timerSeconds.isEmpty)
        XCTAssertEqual(holds(), false)
    }

    func testAVpnThatStaysUpEndsTheWaitAfterThePolls() {
        otherAppsVpnUp()
        system.otherVpnEndsWhenOursChosen = false
        var answer: Bool?
        tunnel.takeSlot { answer = $0 }
        system.settle()
        for _ in 0..<TunnelManager.takeSlotPolls {
            XCTAssertNil(answer)
            XCTAssertEqual(system.timerSeconds, [TunnelManager.takeSlotPoll])
            system.fire()
        }
        XCTAssertEqual(answer, false)
        XCTAssertTrue(system.timerSeconds.isEmpty)
        XCTAssertTrue(system.enabled, "ours stays chosen for the dial")
        // Within the 4 seconds VpnService.takeSlotForTap waits.
        XCTAssertLessThanOrEqual(Double(TunnelManager.takeSlotPolls) * TunnelManager.takeSlotPoll, 3)
    }

    func testNoVpnUpTakesNothing() {
        system.enabled = false
        for count in [0, nil] as [Int?] {
            system.vpnCount = count
            XCTAssertEqual(holds(), false)
            XCTAssertEqual(take(), false)
        }
        XCTAssertFalse(system.enabled)
        XCTAssertTrue(system.savedOnDemand.isEmpty)
    }

    /// A VPN interface while ours is chosen is none of another app's VPN
    /// in our slot: iOS would have unchosen ours to run it.
    func testAVpnInterfaceWhileOursIsChosenTakesNothing() {
        system.enabled = true
        system.vpnCount = 1
        XCTAssertEqual(holds(), false)
        XCTAssertEqual(take(), false)
        XCTAssertTrue(system.savedOnDemand.isEmpty)
    }

    /// Saving the first configuration shows the Add VPN Configurations
    /// alert, which the tap's dial shows as before.
    func testNoConfigurationOfOursLeavesTheAlertToTheDial() {
        system.ours = nil
        system.vpnCount = 1
        XCTAssertEqual(holds(), true)
        XCTAssertEqual(take(), false)
        XCTAssertTrue(system.savedOnDemand.isEmpty)
    }

    func testASaveThatFailsTakesNothing() {
        otherAppsVpnUp()
        system.saveError = NEVPNError(.configurationReadWriteFailed)
        XCTAssertEqual(take(), false)
        XCTAssertFalse(system.enabled)
        XCTAssertEqual(system.vpnCount, 1)
    }

    func testOurTunnelUpOrStartingTakesNothing() {
        for status in [NEVPNStatus.connected, .connecting, .reasserting] {
            let system = FakeSystem()
            system.status = status
            system.vpnCount = 1
            let tunnel = TunnelManager(system: system,
                                       flow: StatusFlow(reported: MemoryReportedStart(), kept: MemoryKeptEnds()),
                                       onDemandKept: MemoryOnDemand())
            tunnel.launch()
            system.settle()
            XCTAssertTrue(tunnel.isUp, "\(status.rawValue)")
            var holds: Bool?
            var took: Bool?
            tunnel.otherVpnHoldsSlot { holds = $0 }
            tunnel.takeSlot { took = $0 }
            system.settle()
            XCTAssertEqual(holds, false)
            XCTAssertEqual(took, false)
        }
    }
}

/// What the app keeps about Connect On Demand, in memory, shared by the
/// launches of a test as UserDefaults are by the app's.
final class MemoryOnDemand: OnDemandKeeping {
    var wish: Bool?
    var saveError: Int?
    var restartedStartId: Int64?
    var restartTimes: [Int64] = []
}

/// TunnelManager's own code around a stop iOS makes for an internal error
/// (stop 17): the restart's call when a status change reports the stop, at
/// a cold launch and on a resume, the wait before the start, the start
/// itself, the wish kept across launches, and the guard that turns Connect
/// On Demand off after a restart that failed. The tunnel's own statuses
/// come from the test, as iOS would send them.
final class TunnelManagerRestartTests: XCTestCase {
    let system = FakeSystem()
    let kept = MemoryOnDemand()
    var lines: [String] = []
    lazy var tunnel = makeTunnel(system, kept)
    /// The start of the tunnel iOS stops.
    let start = TunnelRecord.nowMs() - 400_000

    func makeTunnel(_ system: FakeSystem, _ kept: MemoryOnDemand) -> TunnelManager {
        let tunnel = TunnelManager(system: system,
                                   flow: StatusFlow(reported: MemoryReportedStart(), kept: MemoryKeptEnds()),
                                   onDemandKept: kept)
        tunnel.onLine = { [weak self] line in self?.lines.append(line) }
        return tunnel
    }

    func running(startId: Int64? = nil) -> TunnelRecord {
        var record = TunnelRecord(startId: startId ?? start, state: TunnelRecord.State.running)
        record.updatedMs = (startId ?? start) + 300_000
        record.footprintMiB = 22.6
        record.footprintMs = (startId ?? start) + 300_000
        return record
    }

    /// The record of the tunnel iOS stopped with `code` after 329 seconds.
    func stopped(_ code: Int, startId: Int64? = nil) -> TunnelRecord {
        var record = running(startId: startId)
        record.state = TunnelRecord.State.stopped
        record.stopCode = code
        record.stopReason = StopReason.word(rawValue: code)
        record.stoppedMs = (startId ?? start) + 329_000
        return record
    }

    /// The app launches with the tunnel up, which its last connect turned
    /// Connect On Demand on for.
    func upAtLaunch() {
        kept.wish = true
        system.onDemand = true
        system.status = .connected
        system.record = running()
        tunnel.launch()
        system.settle()
        XCTAssertEqual(lines, ["connected"])
        XCTAssertTrue(system.timerSeconds.isEmpty)
    }

    /// iOS stops the tunnel with `code` while the app runs.
    func stop(_ code: Int) {
        system.status = .disconnected
        system.record = stopped(code)
        tunnel.apply(.disconnected)
        system.settle()
    }

    /// As at 00:37 UTC on 12-04, with the app in front: iOS stops the
    /// tunnel with code 17 and its Connect On Demand does not start it. The
    /// app waits 3 seconds, then starts the saved configuration once.
    func testAStopWhileTheAppRunsStartsTheTunnelAgain() throws {
        upAtLaunch()
        stop(17)
        XCTAssertEqual(lines.last, "disconnected:killed")
        var facts: [String: Any]?
        tunnel.takeEnd { facts = $0 }
        system.settle()
        let end = try XCTUnwrap(facts)
        XCTAssertEqual(end["stop_code"] as? Int, 17)
        XCTAssertEqual(end["restarted"] as? Int, 1)
        XCTAssertEqual(end["on_demand"] as? Int, 1)
        XCTAssertEqual(end["on_demand_wish"] as? Int, 1)
        XCTAssertEqual(end["ne_error_code"] as? Int, 0)

        XCTAssertEqual(system.timerSeconds, [3, 2], "the wait, and the facts' own time limit")
        XCTAssertEqual(system.starts, 0, "iOS's own Connect On Demand gets the first 3 seconds")
        system.fire()
        XCTAssertEqual(system.starts, 1)
        XCTAssertTrue(system.onDemand)
        XCTAssertEqual(kept.wish, true)
        XCTAssertEqual(system.timerSeconds, [5], "the check after the start")

        // iOS reports the restart's start.
        system.status = .connecting
        tunnel.apply(.connecting)
        system.status = .connected
        system.record = running(startId: start + 340_000)
        tunnel.apply(.connected)
        system.settle()
        XCTAssertEqual(Array(lines.suffix(2)), ["connecting", "connected"])
        system.fire()
        XCTAssertTrue(system.onDemand, "a restart that connected leaves Connect On Demand on")
        XCTAssertEqual(kept.wish, true)
        XCTAssertEqual(system.starts, 1)
        XCTAssertTrue(system.timerSeconds.isEmpty)
    }

    /// The app is opened after iOS stopped the tunnel with code 17 while it
    /// was away. Connect On Demand is off in iOS, because the app's last
    /// save of it failed. The app's own decision, kept across the launch,
    /// still says the person wants Fortiva on.
    func testAStopFoundAtLaunchStartsTheTunnelAgain() throws {
        kept.wish = true
        kept.saveError = 5
        system.status = .disconnected
        system.record = stopped(17)
        tunnel.launch()
        system.settle()
        XCTAssertEqual(lines, ["disconnected:killed"])
        var facts: [String: Any]?
        tunnel.takeEndAtLaunch { facts = $0 }
        system.settle()
        let end = try XCTUnwrap(facts)
        XCTAssertEqual(end["restarted"] as? Int, 1)
        XCTAssertEqual(end["on_demand"] as? Int, 0)
        XCTAssertEqual(end["on_demand_wish"] as? Int, 1)
        XCTAssertEqual(end["on_demand_save_error"] as? Int, 5)

        XCTAssertEqual(system.timerSeconds, [3, 2])
        system.fire()
        XCTAssertEqual(system.starts, 1)
        XCTAssertEqual(system.savedOnDemand, [true], "the restart saves Connect On Demand on first")
        XCTAssertNil(kept.saveError, "a save that worked clears the error")
    }

    /// The app's decision about Connect On Demand outlives a launch, even
    /// when iOS refused to save it.
    func testTheAppsDecisionOutlivesALaunchWhoseSaveFailed() throws {
        tunnel.launch()
        system.settle()
        var answered = false
        tunnel.connect(try XCTUnwrap(TunnelPayload(arguments: dartConnectArguments()))) { error in
            XCTAssertNil(error)
            answered = true
        }
        system.settle()
        XCTAssertTrue(answered)
        XCTAssertEqual(system.starts, 1)
        XCTAssertEqual(kept.wish, false, "off before the app's start")

        system.saveError = NSError(domain: NEVPNErrorDomain, code: 5)
        system.status = .connected
        system.record = running()
        tunnel.apply(.connected)
        system.settle()
        XCTAssertEqual(kept.wish, true)
        XCTAssertEqual(kept.saveError, 5)
        XCTAssertFalse(system.onDemand, "iOS kept it off")

        // iOS stops the tunnel with code 17 while the app is away, and the
        // app launches again.
        let next = FakeSystem()
        next.status = .disconnected
        next.record = stopped(17)
        let again = makeTunnel(next, kept)
        again.launch()
        next.settle()
        XCTAssertEqual(next.timerSeconds, [3])
        next.fire()
        XCTAssertEqual(next.starts, 1)
        XCTAssertTrue(next.onDemand)
    }

    /// iOS ends the restart's start before the extension runs, so fast that
    /// no status change of it comes, as it may have ended build 83's first
    /// start at 00:31:30 (TunnelManagerStartTests has the other reading of
    /// that start). The check 5 seconds after the start finds the tunnel down
    /// and turns Connect On Demand off, so iOS does not try that start
    /// again.
    func testARestartWhoseStartEndsUnseenTurnsConnectOnDemandOff() {
        upAtLaunch()
        stop(17)
        system.fire()
        XCTAssertEqual(system.starts, 1)
        XCTAssertTrue(system.onDemand)
        XCTAssertEqual(system.timerSeconds, [5])
        system.fire()
        XCTAssertFalse(system.onDemand)
        XCTAssertEqual(kept.wish, false)

        tunnel.resumed()
        system.settle()
        XCTAssertTrue(system.timerSeconds.isEmpty, "no second restart of that stop")
        XCTAssertEqual(system.starts, 1)
    }

    func testARestartThatGoesDownAfterItsStartTurnsConnectOnDemandOff() {
        upAtLaunch()
        stop(17)
        system.fire()
        system.status = .connecting
        tunnel.apply(.connecting)
        system.status = .disconnected
        tunnel.apply(.disconnected)
        system.settle()
        XCTAssertFalse(system.onDemand)
        XCTAssertEqual(kept.wish, false)
        system.fire()
        XCTAssertEqual(system.starts, 1)
        XCTAssertFalse(system.onDemand)
    }

    func testARestartIOSRefusesTurnsConnectOnDemandOff() {
        upAtLaunch()
        stop(17)
        system.startError = NSError(domain: NEVPNErrorDomain, code: 1)
        system.fire()
        XCTAssertEqual(system.starts, 0)
        XCTAssertFalse(system.onDemand)
        XCTAssertEqual(kept.wish, false)
        XCTAssertTrue(system.timerSeconds.isEmpty, "no check of a start iOS refused")
    }

    /// iOS's own Connect On Demand starts the tunnel during the wait: the
    /// app makes no start and saves nothing.
    func testAStartIOSMakesDuringTheWaitIsLeftToIOS() {
        upAtLaunch()
        stop(17)
        system.status = .connecting
        tunnel.apply(.connecting)
        system.fire()
        XCTAssertEqual(system.starts, 0)
        XCTAssertEqual(system.savedOnDemand, [])
    }

    /// The person's own stop in Settings never comes back.
    func testAStopThePersonMakesIsNotStartedAgain() {
        upAtLaunch()
        stop(1)
        XCTAssertEqual(lines.last, "disconnected")
        XCTAssertFalse(system.onDemand)
        XCTAssertEqual(kept.wish, false)
        XCTAssertTrue(system.timerSeconds.isEmpty)
        tunnel.resumed()
        system.settle()
        XCTAssertTrue(system.timerSeconds.isEmpty)
        XCTAssertEqual(system.starts, 0)
    }

    /// The app is suspended before the 3 second wait ends, and the person
    /// turns the VPN on and then off in Settings, which turns Connect On
    /// Demand off. At the next resume the status change comes before the
    /// overdue timer. The VPN stays off.
    func testAStopThePersonMakesWhileARestartWaitsStaysStopped() {
        upAtLaunch()
        stop(17)
        system.record = stopped(1, startId: start + 600_000)
        system.onDemand = false
        tunnel.apply(.disconnected)
        system.settle()
        XCTAssertEqual(kept.wish, false)
        system.fire()
        XCTAssertEqual(system.starts, 0)
        XCTAssertFalse(system.onDemand)
        XCTAssertEqual(system.savedOnDemand, [])
    }

    /// The same, with the overdue timer before any status change: the
    /// person's start is newer than the stop, so the restart gives up.
    func testARestartGivesUpWhenANewerStartCameMeanwhile() {
        upAtLaunch()
        stop(17)
        system.record = stopped(1, startId: start + 600_000)
        system.onDemand = false
        system.fire()
        XCTAssertEqual(system.starts, 0)
        XCTAssertFalse(system.onDemand)
        XCTAssertEqual(system.savedOnDemand, [])
    }

    /// A start from outside the app that fails during the wait turns
    /// Connect On Demand off and gives the restart up.
    func testAStartFromOutsideThatFailsDuringTheWaitEndsTheRestart() {
        upAtLaunch()
        stop(17)
        system.record = TunnelRecord(startId: start + 340_000, state: TunnelRecord.State.failed)
        tunnel.apply(.disconnected)
        system.settle()
        XCTAssertFalse(system.onDemand)
        system.fire()
        XCTAssertEqual(system.starts, 0)
        XCTAssertFalse(system.onDemand)
    }

    func testADisconnectOfTheAppEndsARestartThatWaits() {
        upAtLaunch()
        stop(17)
        var done = false
        tunnel.disconnect(reason: .user) { done = true }
        system.settle()
        XCTAssertTrue(done)
        system.fire()
        XCTAssertEqual(system.starts, 0)
        XCTAssertFalse(system.onDemand)
        XCTAssertEqual(kept.wish, false)
    }

    /// The app comes to the front with the tunnel down, and no status
    /// change told it of the stop: iOS started the tunnel on demand and
    /// stopped it with code 17 while the app was suspended.
    func testAResumeFindsAStopNoStatusChangeTold() {
        kept.wish = true
        system.onDemand = true
        tunnel.launch()
        system.settle()
        XCTAssertEqual(lines, ["disconnected"])
        system.record = stopped(17)
        tunnel.resumed()
        system.settle()
        XCTAssertEqual(system.timerSeconds, [3])
        system.fire()
        XCTAssertEqual(system.starts, 1)
    }

    /// The same with the tunnel up when the app was last told: the resume
    /// reports the drop and restarts.
    func testAResumeReportsTheDropAndStartsTheTunnelAgain() {
        upAtLaunch()
        system.status = .disconnected
        system.record = stopped(17)
        tunnel.resumed()
        system.settle()
        XCTAssertEqual(lines.last, "disconnected:killed")
        XCTAssertEqual(system.timerSeconds, [3])
        system.fire()
        XCTAssertEqual(system.starts, 1)
    }

    /// The person disconnected in the app, then started the VPN from
    /// Control Center with the app not running, and the extension turned
    /// Connect On Demand on. iOS stopped that tunnel with code 17 and did
    /// not start it again. The launch takes iOS's switch, so the app starts
    /// the tunnel.
    func testALaunchAfterAStartOutsideTheAppRestartsItsTunnel() {
        kept.wish = false
        system.onDemand = true
        system.status = .disconnected
        system.record = stopped(17)
        tunnel.launch()
        system.settle()
        XCTAssertEqual(kept.wish, true)
        XCTAssertEqual(system.timerSeconds, [3])
        system.fire()
        XCTAssertEqual(system.starts, 1)
    }

    /// The same start while the app runs: the app sees it connect and takes
    /// it as the person's wish. It saves nothing, because the extension
    /// saves Connect On Demand for that start.
    func testAStartOutsideTheAppWhileTheAppRunsTurnsTheWishOn() {
        kept.wish = false
        tunnel.launch()
        system.settle()
        system.changeOutsideApp(onDemand: true)
        system.status = .connected
        system.record = running(startId: start)
        tunnel.apply(.connected)
        system.settle()
        XCTAssertEqual(kept.wish, true)
        XCTAssertEqual(system.savedOnDemand, [], "the extension saves it, not the app")
        stop(17)
        XCTAssertEqual(system.timerSeconds, [3])
        system.fire()
        XCTAssertEqual(system.starts, 1)
    }

    /// A start outside the app connected while the app was suspended, and
    /// iOS stopped it with code 17 before the app came to the front. The
    /// resume reads iOS's switch before it decides the restart.
    func testAResumeAfterAStartOutsideTheAppRestartsItsTunnel() {
        kept.wish = false
        tunnel.launch()
        system.settle()
        system.changeOutsideApp(onDemand: true)
        system.record = stopped(17)
        tunnel.resumed()
        system.settle()
        XCTAssertEqual(kept.wish, true)
        XCTAssertEqual(system.timerSeconds, [3])
        system.fire()
        XCTAssertEqual(system.starts, 1)
    }

    /// The resume finds a start outside the app up, with no status change
    /// left to tell of it.
    func testAResumeFindsAStartOutsideTheAppUp() {
        kept.wish = false
        tunnel.launch()
        system.settle()
        system.changeOutsideApp(onDemand: true)
        system.status = .connected
        system.record = running(startId: start)
        tunnel.resumed()
        system.settle()
        XCTAssertEqual(kept.wish, true)
        XCTAssertEqual(system.savedOnDemand, [])
    }

    /// A "connected" that comes while the app stops the tunnel is not a
    /// start outside the app, and the wish stays off.
    func testAConnectedDuringTheAppsStopLeavesTheWishOff() {
        upAtLaunch()
        tunnel.disconnect(reason: .user) {}
        tunnel.apply(.connected)
        system.settle()
        XCTAssertEqual(kept.wish, false)
        XCTAssertFalse(system.onDemand)
    }

    /// The app's save of off failed at its disconnect, and the extension
    /// turned Connect On Demand off at that stop itself. The app's next
    /// sync finds iOS holds its wish, so the failed save no longer counts.
    func testASyncThatFindsTheWishInIOSDropsTheFailedSave() {
        kept.wish = false
        kept.saveError = NEVPNError.Code.configurationReadWriteFailed.rawValue
        system.onDemand = false
        system.record = stopped(1)
        tunnel.launch()
        system.settle()
        XCTAssertEqual(kept.wish, false)
        XCTAssertNil(kept.saveError)
        XCTAssertEqual(system.savedOnDemand, [])
    }
}

/// TunnelManager's own code around a start the app makes (StartWatch): only
/// the connection of the manager object the start was made on counts until
/// the start connects or ends, a "disconnected" from another connection or
/// before any status of the start waits for a check of the start's own
/// connection, and a failed start keeps its facts for its report. At 00:31
/// UTC on 2026-12-04 build 83 filed its first start as ended 63 ms after it
/// made it, and then started another tunnel over it. That start's tunnel
/// came up, so the "disconnected" was most likely from another connection.
/// It may instead have been a start iOS ended before its own connection
/// posted anything (testARestartWhoseStartEndsUnseenTurnsConnectOnDemandOff).
/// The tests below cover both.
final class TunnelManagerStartTests: XCTestCase {
    let system = FakeSystem()
    let kept = MemoryOnDemand()
    var lines: [String] = []
    lazy var tunnel: TunnelManager = {
        let tunnel = TunnelManager(system: system,
                                   flow: StatusFlow(reported: MemoryReportedStart(), kept: MemoryKeptEnds()),
                                   onDemandKept: kept)
        tunnel.onLine = { [weak self] line in self?.lines.append(line) }
        return tunnel
    }()

    /// The manager object the start is made on: the fake gives the same
    /// one at every load.
    var ours: ObjectIdentifier { ObjectIdentifier(system.ours!) }
    /// Another manager object of our configuration, as another load gives
    /// it in the app, with a connection of its own.
    let otherManager = NETunnelProviderManager()
    var other: ObjectIdentifier { ObjectIdentifier(otherManager) }

    var failures: [String] { lines.filter { $0.hasPrefix("failed") } }

    /// The app connects, and the start is made. Answers when, before the
    /// start (Unix ms).
    @discardableResult
    func connect() throws -> Int64 {
        let before = TunnelRecord.nowMs()
        var answered = false
        tunnel.connect(try XCTUnwrap(TunnelPayload(arguments: dartConnectArguments()))) { error in
            XCTAssertNil(error)
            answered = true
        }
        system.settle()
        XCTAssertTrue(answered)
        XCTAssertEqual(system.starts, 1)
        return before
    }

    /// The app launches with the tunnel down, then connects.
    @discardableResult
    func launchAndConnect() throws -> Int64 {
        tunnel.launch()
        system.settle()
        XCTAssertEqual(lines, ["disconnected"])
        return try connect()
    }

    func record(_ state: String, startId: Int64) -> TunnelRecord {
        TunnelRecord(startId: startId, state: state)
    }

    func takeFailure() -> [String: Any]? {
        var facts: [String: Any]?
        var answered = false
        tunnel.takeStartFailure { answer in
            facts = answer
            answered = true
        }
        system.settle()
        XCTAssertTrue(answered)
        return facts
    }

    /// (a) As at 00:31 UTC on 12-04: while the start connects, the
    /// connection of another manager object posts "disconnected". The start
    /// is not filed as failed, it connects, and Connect On Demand goes on.
    func testADisconnectedFromAnotherConnectionDuringAStartIsLeftOut() throws {
        try launchAndConnect()
        let written = TunnelRecord.nowMs()
        system.status = .connecting
        system.record = record(TunnelRecord.State.starting, startId: written)
        tunnel.apply(.connecting, from: ours)
        tunnel.apply(.disconnected, from: other)
        tunnel.apply(.invalid, from: other)
        system.settle()
        XCTAssertEqual(failures, [])
        XCTAssertTrue(tunnel.isUp)
        XCTAssertNil(takeFailure(), "no failed start")
        // The check reads the start's own connection, which is on its way.
        XCTAssertEqual(system.timerSeconds, [3, 2, 2], "the read after the start, and the checks")
        system.fire()
        XCTAssertEqual(failures, [])

        system.status = .connected
        system.record = record(TunnelRecord.State.running, startId: written)
        tunnel.apply(.connected, from: ours)
        system.settle()
        XCTAssertEqual(lines, ["disconnected", "connecting", "connected"])
        XCTAssertTrue(system.onDemand, "the app's start connected")
        XCTAssertEqual(kept.wish, true)
        XCTAssertEqual(system.starts, 1)
    }

    /// Any status of another connection is left out during the start, a
    /// "connected" too: it is not this start's.
    func testAConnectedFromAnotherConnectionDoesNotEndTheStart() throws {
        try launchAndConnect()
        system.status = .connecting
        tunnel.apply(.connected, from: other)
        XCTAssertEqual(lines, ["disconnected"])
        tunnel.apply(.connecting, from: ours)
        system.status = .disconnected
        tunnel.apply(.disconnected, from: ours)
        system.settle()
        XCTAssertEqual(lines.last, "failed:session:ended")
    }

    /// A connect while a tunnel is up stops that tunnel first
    /// (waitForStop). The stop's "disconnected" can come after the new
    /// start was made, from the start's own connection and from another
    /// one. Neither fails the new start.
    func testTheStopBeforeAStartIsNotItsFailure() throws {
        kept.wish = true
        system.onDemand = true
        system.status = .connected
        system.record = record(TunnelRecord.State.running, startId: TunnelRecord.nowMs() - 600_000)
        tunnel.launch()
        system.settle()
        XCTAssertEqual(lines, ["connected"])
        try connect()
        XCTAssertEqual(system.stops, 1)

        system.status = .connecting
        tunnel.apply(.disconnected, from: ours)
        tunnel.apply(.disconnected, from: other)
        system.settle()
        XCTAssertEqual(failures, [])
        XCTAssertEqual(lines, ["connected"], "the stop for a new start is not news")
        // The checks read the start's own connection, which is on its way.
        system.fire()
        XCTAssertEqual(failures, [])

        let written = TunnelRecord.nowMs()
        tunnel.apply(.connecting, from: ours)
        system.status = .connected
        system.record = record(TunnelRecord.State.running, startId: written)
        tunnel.apply(.connected, from: ours)
        system.settle()
        XCTAssertEqual(lines.last, "connected")
        XCTAssertEqual(kept.wish, true)
        XCTAssertTrue(system.onDemand)
    }

    /// (b) The start's own connection posts "disconnected" before any other
    /// status of the start. It is left out, and the check a moment later
    /// finds the start on its way and leaves it be.
    func testADisconnectedBeforeTheStartsConnectingIsLeftOut() throws {
        try launchAndConnect()
        system.status = .connecting
        tunnel.apply(.disconnected, from: ours)
        system.settle()
        XCTAssertEqual(failures, [])
        XCTAssertEqual(system.timerSeconds, [3, 2], "the read after the start, and the check")

        let written = TunnelRecord.nowMs()
        tunnel.apply(.connecting, from: ours)
        system.status = .connected
        system.record = record(TunnelRecord.State.running, startId: written)
        tunnel.apply(.connected, from: ours)
        system.settle()
        system.fire()
        XCTAssertEqual(failures, [])
        XCTAssertEqual(lines, ["disconnected", "connecting", "connected"])
        XCTAssertTrue(system.onDemand)
    }

    /// The check finds the start on its way when its first status comes
    /// late: nothing happens, and that status goes out when it comes.
    func testTheCheckLeavesAStartOnItsWayToItsOwnStatuses() throws {
        try launchAndConnect()
        system.status = .connecting
        tunnel.apply(.disconnected, from: ours)
        system.fire()
        XCTAssertEqual(lines, ["disconnected"])
        tunnel.apply(.connecting, from: ours)
        XCTAssertEqual(lines.last, "connecting")
    }

    /// iOS ends the start so fast that its connection posts only
    /// "disconnected". The check finds it down, and the start is filed as
    /// failed as before.
    func testAStartIOSEndsBeforeAnyStatusFailsAtTheCheck() throws {
        try launchAndConnect()
        system.status = .disconnected
        tunnel.apply(.disconnected, from: ours)
        system.settle()
        XCTAssertEqual(failures, [])
        system.fire()
        XCTAssertEqual(failures, ["failed:session:ended"])
        XCTAssertFalse(system.onDemand)
        XCTAssertEqual(kept.wish, false)
        XCTAssertNotNil(takeFailure())
    }

    /// (c) A start iOS ends after it was seen, with nothing written for it,
    /// is still filed as failed with session and ended, and Connect On
    /// Demand stays off.
    func testAStartThatEndsAfterConnectingWithNothingWrittenStillFails() throws {
        let before = try launchAndConnect()
        system.record = record(TunnelRecord.State.stopped, startId: before - 600_000)
        system.status = .connecting
        tunnel.apply(.connecting, from: ours)
        system.status = .disconnected
        tunnel.apply(.disconnected, from: ours)
        system.settle()
        XCTAssertEqual(lines, ["disconnected", "connecting", "failed:session:ended"])
        XCTAssertFalse(system.onDemand)
        XCTAssertEqual(kept.wish, false)
        XCTAssertFalse(tunnel.isUp)
    }

    /// The same end read by the app itself, with no connection named.
    func testAStartThatEndsReadByTheAppStillFails() throws {
        try launchAndConnect()
        tunnel.apply(.connecting)
        system.status = .disconnected
        tunnel.apply(.disconnected)
        system.settle()
        XCTAssertEqual(lines.last, "failed:session:ended")
    }

    /// The person stops the tunnel while it starts: the stop counts from
    /// any connection, as before.
    func testAStopThePersonMakesDuringAStartIsTaken() throws {
        try launchAndConnect()
        system.status = .connecting
        tunnel.apply(.connecting, from: ours)
        var done = false
        tunnel.disconnect(reason: .user) { done = true }
        system.settle()
        XCTAssertTrue(done)
        tunnel.apply(.disconnected, from: other)
        system.settle()
        XCTAssertEqual(lines.last, "disconnected")
        XCTAssertEqual(failures, [])
        XCTAssertFalse(system.onDemand)
    }

    /// The person turns the VPN off in Settings while it starts: iOS
    /// stops it, and the start's connection says so.
    func testAStopFromSettingsDuringAStartIsTaken() throws {
        try launchAndConnect()
        let written = TunnelRecord.nowMs()
        system.status = .connecting
        tunnel.apply(.connecting, from: ours)
        var stopped = record(TunnelRecord.State.stopped, startId: written)
        stopped.stopCode = 1
        system.record = stopped
        system.status = .disconnected
        tunnel.apply(.disconnected, from: ours)
        system.settle()
        XCTAssertEqual(lines.last, "disconnected")
        XCTAssertFalse(system.onDemand)
        XCTAssertEqual(kept.wish, false)
    }

    /// (d) A failed start keeps what the next failure needs for its report:
    /// iOS's error code, that the extension wrote a record for this start
    /// and its state, and the core's build. Dart takes them once.
    func testAFailedStartKeepsItsFactsForTheReport() throws {
        try launchAndConnect()
        system.disconnectCode = 12
        let written = TunnelRecord.nowMs()
        system.status = .connecting
        system.record = record(TunnelRecord.State.starting, startId: written)
        tunnel.apply(.connecting, from: ours)
        var failed = record(TunnelRecord.State.failed, startId: written)
        failed.step = "core"
        failed.reason = "start_error"
        system.record = failed
        system.status = .disconnected
        tunnel.apply(.disconnected, from: ours)
        system.settle()
        XCTAssertEqual(lines.last, "failed:core:start_error")

        let facts = try XCTUnwrap(takeFailure())
        XCTAssertEqual(Set(facts.keys), ["start_record", "record_state", "ne_error_code", "core"])
        XCTAssertEqual(facts["start_record"] as? Int, 1)
        XCTAssertEqual(facts["record_state"] as? String, "failed")
        XCTAssertEqual(facts["ne_error_code"] as? Int, 12)
        XCTAssertEqual(facts["core"] as? String, TunnelIds.version)
        XCTAssertNil(takeFailure(), "taken once")
    }

    /// A record of an earlier start is not this start's, even inside the
    /// slack the failure line allows; iOS with no code of its own says 0.
    func testAFailedStartWithNothingWrittenSaysSo() throws {
        let before = try launchAndConnect()
        system.record = record(TunnelRecord.State.running, startId: before - 1)
        system.status = .connecting
        tunnel.apply(.connecting, from: ours)
        system.status = .disconnected
        tunnel.apply(.disconnected, from: ours)
        system.settle()
        XCTAssertEqual(lines.last, "failed:session:ended")

        let facts = try XCTUnwrap(takeFailure())
        XCTAssertEqual(facts["start_record"] as? Int, 0)
        XCTAssertNil(facts["record_state"])
        XCTAssertEqual(facts["ne_error_code"] as? Int, 0)
        XCTAssertEqual(facts["core"] as? String, TunnelIds.version)
    }

    /// iOS's code waits at most 2 seconds; then the facts go without it.
    func testTheFactsDoNotWaitForIOSLongerThanTwoSeconds() throws {
        try launchAndConnect()
        tunnel.apply(.connecting, from: ours)
        system.status = .disconnected
        tunnel.apply(.disconnected, from: ours)
        system.settle()
        var facts: [String: Any]?
        tunnel.takeStartFailure { facts = $0 }
        XCTAssertEqual(system.timerSeconds, [3, 2], "the read after the start, and the facts' limit")
        system.fire()
        XCTAssertEqual(facts?["start_record"] as? Int, 0)
    }

    /// A new start drops the facts of a failure Dart did not take.
    func testANewStartDropsTheFactsOfTheLastFailure() throws {
        try launchAndConnect()
        tunnel.apply(.connecting, from: ours)
        system.status = .disconnected
        tunnel.apply(.disconnected, from: ours)
        system.settle()
        XCTAssertEqual(failures.count, 1)
        var answered = false
        tunnel.connect(try XCTUnwrap(TunnelPayload(arguments: dartConnectArguments()))) { _ in answered = true }
        system.settle()
        XCTAssertTrue(answered)
        XCTAssertNil(takeFailure())
    }

    /// A start iOS ends whose end shows only on another connection: the
    /// start's own connection posts nothing. The check reads the start's
    /// own connection, finds it down, and files the failure as before, so
    /// it does not wait for the app's 20 second limit.
    func testAStartEndedThatShowsOnlyOnAnotherConnectionFailsAtTheCheck() throws {
        try launchAndConnect()
        system.status = .disconnected
        tunnel.apply(.disconnected, from: other)
        system.settle()
        XCTAssertEqual(failures, [])
        XCTAssertEqual(system.timerSeconds, [3, 2])
        system.fire()
        XCTAssertEqual(failures, ["failed:session:ended"])
        XCTAssertNotNil(takeFailure())
    }

    /// A connect while a tunnel is up: the stop of the tunnel it replaces
    /// reaches the app only from another connection, after the new start
    /// was made. It still counts as that stop, so a failure of the new start
    /// right after it is filed.
    func testAStartThatFailsRightAfterASwitchStillFails() throws {
        kept.wish = true
        system.onDemand = true
        system.status = .connected
        system.record = record(TunnelRecord.State.running, startId: TunnelRecord.nowMs() - 600_000)
        tunnel.launch()
        system.settle()
        try connect()
        system.status = .connecting
        tunnel.apply(.disconnected, from: other)
        tunnel.apply(.connecting, from: ours)
        system.status = .disconnected
        tunnel.apply(.disconnected, from: ours)
        system.settle()
        XCTAssertEqual(failures, ["failed:session:ended"])
    }

    /// A start whose own connection never posts, while its status reads
    /// connected: the read 3 seconds after the start reports connected,
    /// turns Connect On Demand on and ends the watch. Later statuses from
    /// any connection count again, so a later end is a drop, not a failed
    /// start.
    func testAStartWhoseConnectionNeverPostsIsSeenConnectedAtTheRead() throws {
        try launchAndConnect()
        XCTAssertEqual(system.timerSeconds, [3])
        system.status = .connected
        system.record = record(TunnelRecord.State.running, startId: TunnelRecord.nowMs())
        system.fire()
        XCTAssertEqual(lines, ["disconnected", "connected"])
        XCTAssertTrue(system.onDemand)
        XCTAssertEqual(kept.wish, true)
        XCTAssertTrue(system.timerSeconds.isEmpty, "no more reads once connected")

        system.status = .disconnected
        tunnel.apply(.disconnected, from: other)
        system.settle()
        XCTAssertEqual(lines.last, "disconnected:killed")
        XCTAssertEqual(failures, [])
    }

    /// A start still on its way at the read is read again 3 seconds later,
    /// until it connects.
    func testASlowStartIsReadAgainUntilItConnects() throws {
        try launchAndConnect()
        system.status = .connecting
        system.fire()
        XCTAssertEqual(lines, ["disconnected"])
        XCTAssertEqual(system.timerSeconds, [3], "read again")
        system.fire()
        XCTAssertEqual(system.timerSeconds, [3], "and again")
        system.status = .connected
        system.record = record(TunnelRecord.State.running, startId: TunnelRecord.nowMs())
        system.fire()
        XCTAssertEqual(lines.last, "connected")
        XCTAssertTrue(system.onDemand)
        XCTAssertTrue(system.timerSeconds.isEmpty)
    }

    /// A start that connects as usual: the read later does nothing.
    func testTheReadAfterAStartThatConnectedDoesNothing() throws {
        try launchAndConnect()
        system.status = .connecting
        tunnel.apply(.connecting, from: ours)
        system.status = .connected
        system.record = record(TunnelRecord.State.running, startId: TunnelRecord.nowMs())
        tunnel.apply(.connected, from: ours)
        system.settle()
        let before = lines
        system.status = .disconnected
        system.fire()
        XCTAssertEqual(lines, before, "the read is for a start that waits")
        XCTAssertTrue(system.timerSeconds.isEmpty)
    }

    /// A server switch whose new start iOS ends at once: only the start's
    /// own connection posts it, before any post of the old tunnel's stop
    /// was read. It is read as that stop, and the check 2 seconds later
    /// finds the start down and files it.
    func testAStartEndedAtOnceDuringASwitchFailsAtTheCheck() throws {
        kept.wish = true
        system.onDemand = true
        system.status = .connected
        system.record = record(TunnelRecord.State.running, startId: TunnelRecord.nowMs() - 600_000)
        tunnel.launch()
        system.settle()
        try connect()
        system.status = .disconnected
        tunnel.apply(.disconnected, from: ours)
        system.settle()
        XCTAssertEqual(failures, [])
        system.fire()
        XCTAssertEqual(failures, ["failed:session:ended"])
        XCTAssertNotNil(takeFailure())
    }

    /// A "disconnected" for the start's manager after the start's
    /// .connecting, while the start's own connection says it is on its
    /// way. An older connection of the same manager can post it, when a
    /// reload gave the manager a new one. It goes to the check, the check
    /// leaves the start alone, and the start connects.
    func testADisconnectedTheStartsConnectionDoesNotSayIsLeftOut() throws {
        try launchAndConnect()
        system.status = .connecting
        tunnel.apply(.connecting, from: ours)
        tunnel.apply(.disconnected, from: ours)
        system.settle()
        XCTAssertEqual(failures, [])
        XCTAssertEqual(system.timerSeconds, [3, 2])
        system.fire()
        XCTAssertEqual(failures, [])

        let written = TunnelRecord.nowMs()
        system.status = .connected
        system.record = record(TunnelRecord.State.running, startId: written)
        tunnel.apply(.connected, from: ours)
        system.settle()
        XCTAssertEqual(lines, ["disconnected", "connecting", "connected"])
        XCTAssertTrue(system.onDemand)
    }

    /// The same "disconnected" when the start's own connection says down
    /// later: the check files the failure.
    func testADisconnectedTheStartsConnectionSaysLaterFailsAtTheCheck() throws {
        try launchAndConnect()
        system.status = .connecting
        tunnel.apply(.connecting, from: ours)
        tunnel.apply(.disconnected, from: ours)
        system.status = .disconnected
        system.fire()
        XCTAssertEqual(failures, ["failed:session:ended"])
    }

    /// After the start connects, Connect On Demand's save loads another
    /// manager object. A "disconnected" from another connection while the
    /// connection of the manager the app holds says up is not the tunnel's
    /// end. Once that one says down too, the end counts.
    func testADisconnectedFromAnotherConnectionAfterTheStartIsNotADrop() throws {
        try launchAndConnect()
        let written = TunnelRecord.nowMs()
        system.status = .connecting
        tunnel.apply(.connecting, from: ours)
        system.status = .connected
        system.record = record(TunnelRecord.State.running, startId: written)
        tunnel.apply(.connected, from: ours)
        system.settle()
        XCTAssertTrue(system.onDemand)

        tunnel.apply(.disconnected, from: other)
        system.settle()
        XCTAssertEqual(lines.last, "connected")
        XCTAssertTrue(tunnel.isUp)
        XCTAssertTrue(system.onDemand)

        system.status = .disconnected
        tunnel.apply(.disconnected, from: other)
        system.settle()
        XCTAssertEqual(lines.last, "disconnected:killed")
    }

    /// The tunnel is up after the app's start, and iOS ends the extension
    /// with no stop. Both the manager object the app holds and another one
    /// post the down, the other one first. Its down is the drop. The held
    /// object's repeat of it is no failed start, so Connect On Demand stays
    /// on and brings the tunnel back, and one drop goes out.
    func testTheSameDownFromTwoConnectionsIsOneDrop() throws {
        try launchAndConnect()
        let written = TunnelRecord.nowMs()
        system.status = .connecting
        system.record = record(TunnelRecord.State.starting, startId: written)
        tunnel.apply(.connecting, from: ours)
        system.status = .connected
        system.record = record(TunnelRecord.State.running, startId: written)
        tunnel.apply(.connected, from: ours)
        system.settle()
        XCTAssertTrue(system.onDemand)
        let saved = system.savedOnDemand
        XCTAssertEqual(saved.last, true)

        system.status = .disconnected
        tunnel.apply(.disconnected, from: other)
        tunnel.apply(.disconnected, from: ours)
        system.settle()
        XCTAssertEqual(lines.filter { $0.hasPrefix("disconnected:") }, ["disconnected:killed"])
        XCTAssertEqual(failures, [])
        XCTAssertTrue(system.onDemand)
        XCTAssertEqual(kept.wish, true)
        XCTAssertEqual(system.savedOnDemand, saved, "nothing saved at the drop")
    }

    /// The person's stop while up counts from any connection, as before.
    func testAStopThePersonMakesWhileUpIsTakenFromAnyConnection() throws {
        try launchAndConnect()
        system.status = .connected
        system.record = record(TunnelRecord.State.running, startId: TunnelRecord.nowMs())
        tunnel.apply(.connecting, from: ours)
        tunnel.apply(.connected, from: ours)
        system.settle()
        tunnel.disconnect(reason: .user) {}
        system.settle()
        system.status = .connected
        tunnel.apply(.disconnected, from: other)
        XCTAssertEqual(lines.last, "disconnected")
    }

    /// A start the app did not make, from Connect On Demand or Settings,
    /// that fails keeps no facts: Dart files no row for it.
    func testAStartFromOutsideTheAppKeepsNoFacts() throws {
        tunnel.launch()
        system.settle()
        system.status = .connecting
        tunnel.apply(.connecting, from: ours)
        system.status = .disconnected
        tunnel.apply(.disconnected, from: ours)
        system.settle()
        XCTAssertEqual(failures, ["failed:session:ended"])
        XCTAssertNil(takeFailure())
    }

    /// A connect drops the facts of the last failure before anything else,
    /// even when it fails before its start, as when iOS refuses the save.
    func testAConnectDropsTheFactsOfTheLastFailureBeforeItsStart() throws {
        try launchAndConnect()
        tunnel.apply(.connecting, from: ours)
        system.status = .disconnected
        tunnel.apply(.disconnected, from: ours)
        system.settle()
        XCTAssertEqual(failures.count, 1)
        system.saveError = NSError(domain: NEVPNErrorDomain, code: 5)
        var refused: FlutterError?
        tunnel.connect(try XCTUnwrap(TunnelPayload(arguments: dartConnectArguments()))) { refused = $0 }
        system.settle()
        XCTAssertNotNil(refused)
        XCTAssertEqual(system.starts, 1, "no second start")
        XCTAssertNil(takeFailure())
    }

    /// iOS refuses the start: the watch ends with it, so a start from
    /// Settings afterwards is heard from every connection.
    func testAStartIOSRefusesEndsTheWatch() throws {
        tunnel.launch()
        system.settle()
        system.startError = NSError(domain: NEVPNErrorDomain, code: 1)
        var refused: FlutterError?
        tunnel.connect(try XCTUnwrap(TunnelPayload(arguments: dartConnectArguments()))) { refused = $0 }
        system.settle()
        XCTAssertNotNil(refused)
        XCTAssertEqual(system.starts, 0)
        system.status = .connecting
        tunnel.apply(.connecting, from: other)
        XCTAssertEqual(lines.last, "connecting")
    }

    /// A check made for one start does nothing for the next one.
    func testACheckForAnEarlierStartLeavesTheNextOneAlone() throws {
        try launchAndConnect()
        system.status = .disconnected
        tunnel.apply(.disconnected, from: ours)
        var answered = false
        tunnel.connect(try XCTUnwrap(TunnelPayload(arguments: dartConnectArguments()))) { _ in answered = true }
        system.settle()
        XCTAssertTrue(answered)
        XCTAssertEqual(system.starts, 2)
        XCTAssertEqual(system.timerSeconds, [3, 2, 3], "the first start's read and check, the second start's read")
        // Only the first start's timers: its read and its check.
        system.fire(first: 2)
        XCTAssertEqual(failures, [])
    }

    /// The account is deleted while the start waits: the watch ends with
    /// it, so what iOS posts afterwards is heard from every connection.
    func testDeletingTheAccountDuringAStartEndsTheWatch() throws {
        try launchAndConnect()
        system.status = .connecting
        var done = false
        tunnel.forgetPayload { _ in done = true }
        system.settle()
        XCTAssertTrue(done)
        XCTAssertEqual(system.stops, 1)
        tunnel.apply(.connecting, from: other)
        XCTAssertEqual(lines.last, "connecting")
    }

    /// The app's save of Connect On Demand off before a connect fails, so
    /// the extension saves it off during the stop (stop 1). The connect
    /// then saves a copy loaded after that stop, which iOS takes.
    func testAConnectSavesACopyLoadedAfterTheStop() throws {
        try launchAndConnect()
        system.status = .connected
        system.onDemand = true
        extensionSavesDuringTheStop()
        var answer: FlutterError??
        tunnel.connect(try XCTUnwrap(TunnelPayload(arguments: dartConnectArguments()))) { answer = $0 }
        system.settle()
        XCTAssertEqual(system.stops, 1)
        XCTAssertEqual(answer.map { $0?.code }, .some(nil), "connected with no error")
        XCTAssertEqual(system.starts, 2)
    }

    /// The same for the account's deletion: the copy whose payload is taken
    /// out is loaded after the stop, so iOS takes it.
    func testDeletingTheAccountSavesACopyLoadedAfterTheStop() throws {
        try launchAndConnect()
        system.status = .connected
        system.onDemand = true
        extensionSavesDuringTheStop()
        var answer: FlutterError??
        tunnel.forgetPayload { answer = $0 }
        system.settle()
        XCTAssertEqual(system.stops, 1)
        XCTAssertEqual(answer.map { $0?.code }, .some(nil), "the payload is out of iOS's copy")
        let stored = (system.ours?.protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration
        XCTAssertTrue(stored?.isEmpty ?? true)
    }

    /// The app's save before the stop fails, the extension's save during it
    /// works, and iOS then refuses a save of any copy loaded before it.
    func extensionSavesDuringTheStop() {
        system.refusesStale = true
        system.saveError = NEVPNError(.configurationReadWriteFailed)
        system.duringStop = { [unowned system] in
            system.saveError = nil
            system.changeOutsideApp(onDemand: false)
        }
    }

    /// The app launches while a tunnel started from Settings is up, after
    /// its last decision was a disconnect: the extension turned Connect On
    /// Demand on at that start, and the app takes that as its wish.
    func testALaunchWithATunnelUpTakesTheSwitchFromIOS() {
        kept.wish = false
        system.onDemand = true
        system.status = .connected
        tunnel.launch()
        system.settle()
        XCTAssertEqual(kept.wish, true)
        XCTAssertEqual(system.savedOnDemand, [], "nothing saved")
    }

    /// A launch with the tunnel down after a save that failed keeps the
    /// app's wish: iOS never got it.
    func testALaunchAfterAFailedSaveKeepsTheWish() {
        kept.wish = true
        kept.saveError = NEVPNError.Code.configurationReadWriteFailed.rawValue
        system.onDemand = false
        system.status = .disconnected
        tunnel.launch()
        system.settle()
        XCTAssertEqual(kept.wish, true)
        XCTAssertEqual(kept.saveError, NEVPNError.Code.configurationReadWriteFailed.rawValue)
    }

    /// The app's save failed at a disconnect, and then a start from Control
    /// Center connected. That start is newer than the app's decision, so
    /// the launch takes the tunnel's wish, and the failed save no longer
    /// counts.
    func testALaunchWithATunnelUpDropsAnOlderFailedSave() {
        kept.wish = false
        kept.saveError = NEVPNError.Code.configurationReadWriteFailed.rawValue
        system.onDemand = true
        system.status = .connected
        tunnel.launch()
        system.settle()
        XCTAssertEqual(kept.wish, true)
        XCTAssertNil(kept.saveError)
        XCTAssertEqual(system.savedOnDemand, [])
    }

    /// The links the app matches a status's source by: a manager's
    /// connection names that manager, and stays the same object. This holds
    /// for a manager the app makes. Only a device can show it for managers
    /// iOS loads and saves, so the device test checks it.
    func testAConnectionNamesTheManagerItBelongsTo() {
        let manager = NETunnelProviderManager()
        XCTAssertTrue(manager.connection.manager === manager)
        XCTAssertTrue(manager.connection === manager.connection)
    }

    /// The words of the facts are the ones Dart lets through
    /// (startFailureFacts in lib/services/vpn_service.dart).
    func testTheFactsAreNumbersAndWords() {
        XCTAssertEqual(StartWatch.failureFacts(record: nil, since: 1_000)["start_record"] as? Int, 0)
        let facts = StartWatch.failureFacts(record: TunnelRecord(startId: 1_000, state: "running"), since: 1_000)
        XCTAssertEqual(facts["start_record"] as? Int, 1)
        XCTAssertEqual(facts["record_state"] as? String, "running")
        XCTAssertNotNil(TunnelIds.version.range(of: "^[0-9]{1,4}(\\.[0-9]{1,4}){0,2}\\+[0-9]{1,9}$",
                                                options: .regularExpression), "the core's build as Dart reads it")
    }
}

/// TunnelManager on a fake that loads as iOS does: each load gives a new
/// manager object, and iOS then posts the status of its connection. On
/// 2026-12-06 build 85 launched after a stop, took each such status as a
/// change, decided Connect On Demand again, loaded again, and ran about
/// 7,500 loads a second until iOS ended it at its Mach port limit.
final class TunnelManagerEchoTests: XCTestCase {
    let system = FakeSystem()
    let kept = MemoryOnDemand()
    var lines: [String] = []
    lazy var tunnel: TunnelManager = {
        let tunnel = TunnelManager(system: system,
                                   flow: StatusFlow(reported: MemoryReportedStart(), kept: MemoryKeptEnds()),
                                   onDemandKept: kept)
        tunnel.onLine = { [weak self] line in self?.lines.append(line) }
        return tunnel
    }()
    let start = TunnelRecord.nowMs() - 400_000

    override func setUp() {
        super.setUp()
        system.freshLoads = true
        system.posted = { [unowned self] manager in
            self.tunnel.apply(self.system.status, from: ObjectIdentifier(manager))
        }
    }

    func stopped(_ code: Int) -> TunnelRecord {
        var record = TunnelRecord(startId: start, state: TunnelRecord.State.stopped)
        record.updatedMs = start + 329_000
        record.stopCode = code
        record.stopReason = StopReason.word(rawValue: code)
        record.stoppedMs = start + 329_000
        return record
    }

    /// As on the iPhone on 12-06: the last tunnel was stopped (code 1, as
    /// the app's own stop and the switch in Settings both leave it), and
    /// the app launches with it down.
    func testALaunchAfterAStopLoadsAFewTimesOnly() {
        // As when the last connect turned Connect On Demand on.
        kept.wish = true
        system.onDemand = true
        system.status = .disconnected
        system.record = stopped(1)
        tunnel.launch()
        system.settle()
        XCTAssertFalse(system.loadLimitReached)
        // The launch, the sync of the launch's decision, and the sync after
        // the first post of the manager object the launch holds. The other
        // posts repeat what the app holds.
        XCTAssertEqual(system.loads, 3)
        XCTAssertEqual(system.savedOnDemand, [false])
        XCTAssertFalse(system.onDemand)
        XCTAssertEqual(lines, ["disconnected"])
    }

    /// The launch's load finds nothing, so the app holds no manager object,
    /// and a later read finds the configuration. Its post repeats a down.
    func testAReadAfterALaunchThatFoundNothingLoadsOnce() {
        let config = system.ours
        system.ours = nil
        system.status = .disconnected
        system.record = stopped(1)
        tunnel.launch()
        system.settle()
        system.ours = config
        let atLaunch = system.loads
        var word: String?
        tunnel.statusWord { word = $0 }
        system.settle()
        XCTAssertEqual(word, "disconnected")
        XCTAssertFalse(system.loadLimitReached)
        XCTAssertEqual(system.loads - atLaunch, 1)
    }

    /// "invalid" while the app holds "disconnected": both are down, so it is
    /// no change and decides nothing again.
    func testAnInvalidWhileTheAppHoldsDisconnectedIsLeftOut() {
        system.status = .disconnected
        system.record = stopped(1)
        tunnel.launch()
        system.settle()
        let before = system.loads
        system.status = .invalid
        tunnel.statusWord { _ in }
        system.settle()
        XCTAssertFalse(system.loadLimitReached)
        XCTAssertEqual(system.loads - before, 1)
    }

    /// With no record, or one of a failed start, each such status read as a
    /// change was a start from outside the app that failed: the same loop,
    /// set off by any read of the status, such as Dart's getStatus.
    func testAStatusReadWithTheTunnelDownLoadsOnce() {
        system.status = .disconnected
        system.record = nil
        tunnel.launch()
        system.settle()
        XCTAssertFalse(system.loadLimitReached)
        let atLaunch = system.loads
        var word: String?
        tunnel.statusWord { word = $0 }
        tunnel.vpnPermission { _ in }
        system.settle()
        XCTAssertEqual(word, "disconnected")
        XCTAssertFalse(system.loadLimitReached)
        XCTAssertEqual(system.loads - atLaunch, 2)
    }

    /// A status the app does not hold yet still counts from a manager object
    /// it does not hold: the tunnel was up, and the person stops it in
    /// Settings.
    func testAStopFromAnotherManagerObjectStillCounts() {
        kept.wish = true
        system.onDemand = true
        system.status = .connected
        system.record = TunnelRecord(startId: start, state: TunnelRecord.State.running)
        tunnel.launch()
        system.settle()
        XCTAssertEqual(lines.last, "connected")
        XCTAssertTrue(tunnel.isUp)

        system.status = .disconnected
        system.record = stopped(1)
        tunnel.apply(.disconnected, from: ObjectIdentifier(NETunnelProviderManager()))
        system.settle()
        XCTAssertFalse(tunnel.isUp)
        XCTAssertEqual(lines.filter { $0.hasPrefix("disconnected") }.count, 1)
        XCTAssertFalse(system.onDemand)
        XCTAssertFalse(system.loadLimitReached)
    }

    /// Dart's stop with the tunnel down already, as after a failed connect:
    /// the statuses of the loads it makes end, and the app holds down.
    func testAStopWithTheTunnelDownLoadsAFewTimesOnly() {
        system.status = .disconnected
        system.record = stopped(1)
        tunnel.launch()
        system.settle()
        XCTAssertFalse(system.loadLimitReached)
        XCTAssertEqual(system.loads, 3)
        let atLaunch = system.loads
        var stopped = false
        tunnel.disconnect(reason: .user) { stopped = true }
        system.settle()
        XCTAssertTrue(stopped)
        XCTAssertFalse(system.loadLimitReached)
        XCTAssertLessThanOrEqual(system.loads - atLaunch, 2)
        XCTAssertEqual(lines.last, "disconnected")
        XCTAssertFalse(tunnel.isUp)
        // The stop's "disconnected" from a load's new manager object was
        // taken as the stop, so a start from Settings that fails afterwards
        // is a failure, not that stop.
        tunnel.apply(.connecting)
        tunnel.apply(.disconnected)
        system.settle()
        XCTAssertEqual(lines.last, "failed:session:ended")
    }

    /// The app's stop with the tunnel up: the first post of the sync's load
    /// repeats "connected" before the stop. It is left out, so the stop's
    /// "disconnected" is still the app's own stop and not a drop.
    func testARepeatedConnectedDuringTheAppsStopIsLeftOut() {
        kept.wish = true
        system.onDemand = true
        system.status = .connected
        system.record = TunnelRecord(startId: start, state: TunnelRecord.State.running)
        tunnel.launch()
        system.settle()
        XCTAssertEqual(lines.last, "connected")
        tunnel.disconnect(reason: .user) {}
        system.settle()
        XCTAssertEqual(system.stops, 1)
        XCTAssertEqual(lines.last, "disconnected")
        XCTAssertFalse(tunnel.isUp)
        XCTAssertFalse(system.onDemand)
        XCTAssertFalse(system.loadLimitReached)
    }

    /// A connect while the tunnel is up: the stop of the tunnel it replaces
    /// comes from a load's new manager object after the app already holds
    /// "disconnected". It is taken as that stop, so a start that then fails
    /// is still a failure.
    func testTheStopBeforeANewStartIsTakenFromAnotherManagerObject() throws {
        kept.wish = true
        system.onDemand = true
        system.status = .connected
        system.record = TunnelRecord(startId: start, state: TunnelRecord.State.running)
        tunnel.launch()
        system.settle()
        tunnel.connect(try XCTUnwrap(TunnelPayload(arguments: dartConnectArguments()))) { XCTAssertNil($0) }
        system.settle()
        XCTAssertEqual(system.stops, 1)
        XCTAssertEqual(system.starts, 1)
        system.status = .connecting
        tunnel.apply(.connecting)
        system.status = .disconnected
        tunnel.apply(.disconnected)
        system.settle()
        XCTAssertEqual(lines.last, "failed:session:ended")
        XCTAssertFalse(system.loadLimitReached)
    }

    /// One run of the app on a fake of its own that loads as iOS does, for
    /// a test that tries both orders of the posts. With `afterReload`, an
    /// object the app reloads posts after that reload's answer, once the
    /// app can hold it (FakeSystem.postAfterReload); without it, before.
    /// With `atLoad`, each object posts the status iOS read for it at its
    /// load, which a stop made since has not reached.
    final class Run {
        let system = FakeSystem()
        let kept = MemoryOnDemand()
        var lines: [String] = []
        lazy var tunnel: TunnelManager = {
            let tunnel = TunnelManager(system: system,
                                       flow: StatusFlow(reported: MemoryReportedStart(), kept: MemoryKeptEnds()),
                                       onDemandKept: kept)
            tunnel.onLine = { [unowned self] line in self.lines.append(line) }
            return tunnel
        }()

        init(afterReload: Bool, atLoad: Bool = false) {
            system.freshLoads = true
            system.postAfterReload = afterReload
            system.posted = { [unowned self] manager in
                let status = atLoad ? self.system.statusAtLoad(of: manager) : self.system.status
                self.tunnel.apply(status, from: ObjectIdentifier(manager))
            }
        }
    }

    /// Connect On Demand is on, and iOS ended the tunnel while the app was
    /// away, with no stop: state.json still says running, or holds no
    /// record the app can read. The manager object the launch holds then
    /// posts that down. It repeats what the launch read, so it is no failed
    /// start, and Connect On Demand stays on to bring the tunnel back.
    func testALaunchAfterIOSEndedTheTunnelKeepsConnectOnDemandOn() {
        for afterReload in [false, true] {
            for record in [TunnelRecord(startId: start, state: TunnelRecord.State.running), nil] as [TunnelRecord?] {
                let name = "\(record?.state ?? "no record"), post after reload \(afterReload)"
                let run = Run(afterReload: afterReload)
                run.kept.wish = true
                run.system.onDemand = true
                run.system.status = .disconnected
                run.system.record = record
                run.tunnel.launch()
                run.system.settle()
                XCTAssertEqual(run.system.posts, 1, "the held object posted: \(name)")
                XCTAssertFalse(run.system.savedOnDemand.contains(false), name)
                XCTAssertTrue(run.system.onDemand, name)
                XCTAssertEqual(run.kept.wish, true, name)
                XCTAssertEqual(run.system.loads, 1, "nothing to save: \(name)")
                XCTAssertEqual(run.lines.first, record == nil ? "disconnected" : "disconnected:killed", name)
            }
        }
    }

    /// The rule for a failed start stays: after that launch, a start iOS
    /// made on demand ends before it connects, and state.json holds its
    /// newer record, which says failed. The app never saw its "connecting",
    /// and the held object posts only the down. Connect On Demand goes off,
    /// so iOS does not try that start over and over.
    func testAStartIOSMadeThatFailsUnseenStillTurnsConnectOnDemandOff() {
        for afterReload in [false, true] {
            let name = "post after reload \(afterReload)"
            let run = Run(afterReload: afterReload)
            run.kept.wish = true
            run.system.onDemand = true
            run.system.status = .disconnected
            run.system.record = TunnelRecord(startId: start, state: TunnelRecord.State.running)
            run.tunnel.launch()
            run.system.settle()
            XCTAssertTrue(run.system.onDemand, name)

            var failed = TunnelRecord(startId: start + 600_000, state: TunnelRecord.State.failed)
            failed.step = "core"
            failed.reason = "verify_failed"
            run.system.record = failed
            run.tunnel.apply(.disconnected, from: ObjectIdentifier(run.system.given[0]))
            run.system.settle()
            XCTAssertEqual(run.system.savedOnDemand, [false], name)
            XCTAssertFalse(run.system.onDemand, name)
            XCTAssertEqual(run.kept.wish, false, name)
            XCTAssertFalse(run.system.loadLimitReached, name)
        }
    }

    /// After that launch the app is suspended. iOS starts the tunnel on
    /// demand, it connects, and iOS ends it again with no stop: state.json
    /// holds its newer record, which still says running. The app comes to
    /// the front, and the held object posts the down. That start was up, so
    /// the down is no failed start, and Connect On Demand stays on to bring
    /// the tunnel back.
    func testAStartIOSMadeThatWasUpUnseenKeepsConnectOnDemandOn() {
        for afterReload in [false, true] {
            let name = "post after reload \(afterReload)"
            let run = Run(afterReload: afterReload)
            run.kept.wish = true
            run.system.onDemand = true
            run.system.status = .disconnected
            run.system.record = TunnelRecord(startId: start, state: TunnelRecord.State.running)
            run.tunnel.launch()
            run.system.settle()
            XCTAssertTrue(run.system.onDemand, name)

            run.system.record = TunnelRecord(startId: start + 300_000, state: TunnelRecord.State.running)
            run.tunnel.resumed()
            run.system.settle()
            run.tunnel.apply(.disconnected, from: ObjectIdentifier(run.system.given[0]))
            run.system.settle()
            XCTAssertFalse(run.system.savedOnDemand.contains(false), name)
            XCTAssertTrue(run.system.onDemand, name)
            XCTAssertEqual(run.kept.wish, true, name)
            XCTAssertFalse(run.system.loadLimitReached, name)
        }
    }

    /// The same start is still up when the app comes to the front, and no
    /// post tells the app of it, so the tracker never has it up. Later, with
    /// the app in front, iOS ends it with no stop, and the held object posts
    /// the down. Connect On Demand stays on.
    func testAStartIOSMadeThatEndsAfterTheAppResumedKeepsConnectOnDemandOn() {
        for afterReload in [false, true] {
            let name = "post after reload \(afterReload)"
            let run = Run(afterReload: afterReload)
            run.kept.wish = true
            run.system.onDemand = true
            run.system.status = .disconnected
            run.system.record = TunnelRecord(startId: start, state: TunnelRecord.State.running)
            run.tunnel.launch()
            run.system.settle()

            run.system.status = .connected
            run.system.record = TunnelRecord(startId: start + 300_000, state: TunnelRecord.State.running)
            run.tunnel.resumed()
            run.system.settle()
            run.system.status = .disconnected
            run.tunnel.apply(.disconnected, from: ObjectIdentifier(run.system.given[0]))
            run.system.settle()
            XCTAssertFalse(run.system.savedOnDemand.contains(false), name)
            XCTAssertTrue(run.system.onDemand, name)
            XCTAssertEqual(run.kept.wish, true, name)
            XCTAssertFalse(run.system.loadLimitReached, name)
        }
    }

    /// Only the start's own record says it was up. With the app in front,
    /// the tracker takes the "connecting" of a start iOS made on demand,
    /// and the start ends before the extension writes a record: state.json
    /// still holds the older tunnel's, which says running. That start was
    /// never up, so Connect On Demand goes off. Had the start written its
    /// own record, running, it was up, and Connect On Demand stays on.
    func testOnlyTheStartsOwnRecordSaysItWasUp() {
        for own in [false, true] {
            let name = own ? "the start's own record" : "the older record"
            let run = Run(afterReload: false)
            run.kept.wish = true
            run.system.onDemand = true
            run.system.status = .disconnected
            run.system.record = TunnelRecord(startId: start, state: TunnelRecord.State.running)
            run.tunnel.launch()
            run.system.settle()
            let held = ObjectIdentifier(run.system.given[0])

            run.system.status = .connecting
            run.tunnel.apply(.connecting, from: held)
            if own {
                run.system.record = TunnelRecord(startId: TunnelRecord.nowMs(), state: TunnelRecord.State.running)
            }
            run.system.status = .disconnected
            run.tunnel.apply(.disconnected, from: held)
            run.system.settle()
            XCTAssertEqual(run.system.onDemand, own, name)
            XCTAssertEqual(run.kept.wish, own, name)
            XCTAssertEqual(run.system.savedOnDemand, own ? [] : [false], name)
            XCTAssertFalse(run.system.loadLimitReached, name)
        }
    }

    /// The app stops the tunnel while it is up. The sync before the stop
    /// loads, saves, reloads and holds a new manager object, whose post
    /// says "connected", the status iOS read for it before the stop. Before
    /// the app holds it, that post repeats what the app holds and is left
    /// out; after, it is taken, and it must not end the app's stop. The
    /// stop's down is then the app's own stop, with no reason, and no drop.
    func testAConnectedFromTheHeldObjectDuringTheAppsStopIsNoDrop() {
        for afterReload in [false, true] {
            let name = "post after reload \(afterReload)"
            let run = Run(afterReload: afterReload, atLoad: true)
            run.kept.wish = true
            run.system.onDemand = true
            run.system.status = .connected
            run.system.record = TunnelRecord(startId: start, state: TunnelRecord.State.running)
            run.tunnel.launch()
            run.system.settle()
            XCTAssertEqual(run.lines, ["connected"], name)

            run.tunnel.disconnect(reason: .user) {}
            run.system.settle()
            XCTAssertEqual(run.system.stops, 1, name)
            // The stop's own down.
            run.tunnel.apply(.disconnected)
            run.system.settle()
            XCTAssertEqual(run.lines, ["connected", "disconnected"], name)
            var end: [String: Any]?
            run.tunnel.takeEnd { end = $0 }
            run.system.settle()
            XCTAssertEqual(end?["no_record"] as? String, "stopping", "no drop: \(name)")
            XCTAssertNil(end?["record_state"], "no drop: \(name)")
            XCTAssertFalse(run.system.onDemand, name)
            XCTAssertEqual(run.kept.wish, false, name)
        }
    }

    // The loads of the app's own paths. Each load is named in the test's
    // comment, so one more means a status was read as news.

    /// A connect that connects: Connect On Demand's sync before the start,
    /// the connect's own load, and the sync after it connects.
    func testAConnectThatConnectsLoadsThreeTimes() throws {
        system.status = .disconnected
        system.record = stopped(1)
        tunnel.launch()
        system.settle()
        let atLaunch = system.loads
        tunnel.connect(try XCTUnwrap(TunnelPayload(arguments: dartConnectArguments()))) { XCTAssertNil($0) }
        system.settle()
        XCTAssertEqual(system.starts, 1)
        let own = ObjectIdentifier(try XCTUnwrap(system.given.last))
        let written = TunnelRecord.nowMs()
        system.status = .connecting
        system.record = TunnelRecord(startId: written, state: TunnelRecord.State.starting)
        tunnel.apply(.connecting, from: own)
        system.status = .connected
        system.record = TunnelRecord(startId: written, state: TunnelRecord.State.running)
        tunnel.apply(.connected, from: own)
        system.settle()
        system.fire()
        XCTAssertEqual(Array(lines.suffix(2)), ["connecting", "connected"])
        XCTAssertTrue(system.onDemand)
        XCTAssertEqual(system.loads - atLaunch, 3)
    }

    /// The restart after a stop for an internal error: the read of Connect
    /// On Demand for the drop, the restart's own load after its wait, and
    /// the sync of Connect On Demand before its start.
    func testTheRestartAfterAnInternalErrorLoadsThreeTimes() {
        kept.wish = true
        system.onDemand = true
        system.status = .connected
        system.record = TunnelRecord(startId: start, state: TunnelRecord.State.running)
        tunnel.launch()
        system.settle()
        let atLaunch = system.loads
        system.status = .disconnected
        system.record = stopped(17)
        tunnel.apply(.disconnected, from: ObjectIdentifier(system.given[0]))
        system.settle()
        XCTAssertEqual(lines.last, "disconnected:killed")
        system.fire()
        XCTAssertEqual(system.starts, 1)
        system.status = .connecting
        tunnel.apply(.connecting)
        system.status = .connected
        system.record = TunnelRecord(startId: start + 400_000, state: TunnelRecord.State.running)
        tunnel.apply(.connected)
        system.settle()
        system.fire()
        XCTAssertEqual(lines.last, "connected")
        XCTAssertTrue(system.onDemand)
        XCTAssertEqual(kept.wish, true)
        XCTAssertEqual(system.loads - atLaunch, 3)
    }

    /// The account's deletion with the tunnel up: the sync of Connect On
    /// Demand before the stop, and the load the stop and the save of the
    /// configuration without its payload are made on.
    func testForgettingThePayloadLoadsTwice() {
        kept.wish = true
        system.onDemand = true
        system.status = .connected
        system.record = TunnelRecord(startId: start, state: TunnelRecord.State.running)
        tunnel.launch()
        system.settle()
        let atLaunch = system.loads
        var answer: FlutterError??
        tunnel.forgetPayload { answer = $0 }
        system.settle()
        XCTAssertEqual(answer.map { $0?.code }, .some(nil))
        XCTAssertEqual(system.stops, 1)
        XCTAssertEqual(lines.last, "disconnected")
        XCTAssertFalse(system.onDemand)
        XCTAssertEqual(system.loads - atLaunch, 2)
    }

    /// The app's stop with the tunnel up while iOS refuses every save: the
    /// sync of Connect On Demand, whose save fails, and the load the stop
    /// is made on. The failed save is kept for the next launch.
    func testAStopWhoseSaveFailsLoadsTwice() {
        kept.wish = true
        system.onDemand = true
        system.status = .connected
        system.record = TunnelRecord(startId: start, state: TunnelRecord.State.running)
        tunnel.launch()
        system.settle()
        let atLaunch = system.loads
        system.saveError = NEVPNError(.configurationReadWriteFailed)
        var stopped = false
        tunnel.disconnect(reason: .user) { stopped = true }
        system.settle()
        XCTAssertTrue(stopped)
        XCTAssertEqual(system.stops, 1)
        XCTAssertEqual(lines.last, "disconnected")
        XCTAssertEqual(kept.wish, false)
        XCTAssertEqual(kept.saveError, NEVPNError.Code.configurationReadWriteFailed.rawValue)
        XCTAssertEqual(system.loads - atLaunch, 2)
    }
}

final class ErrorCodeTests: XCTestCase {
    func testRefusingTheAlertIsPermissionDenied() {
        let denied = NSError(domain: NEVPNErrorDomain, code: NEVPNError.Code.configurationReadWriteFailed.rawValue,
                             userInfo: [NSLocalizedDescriptionKey: "permission denied"])
        XCTAssertEqual(TunnelErrors.code(for: denied, saving: true), "PERMISSION_DENIED")
        let blocked = NSError(domain: NEVPNErrorDomain, code: NEVPNError.Code.configurationReadWriteFailed.rawValue,
                              userInfo: [NSLocalizedDescriptionKey: "IPC failed"])
        XCTAssertEqual(TunnelErrors.code(for: blocked, saving: true), "PERMISSION_BLOCKED")
        XCTAssertEqual(TunnelErrors.code(for: denied, saving: false), "EXCEPTION")
        let other = NSError(domain: NEVPNErrorDomain, code: NEVPNError.Code.configurationInvalid.rawValue)
        XCTAssertEqual(TunnelErrors.code(for: other, saving: true), "EXCEPTION")
    }

    func testTheMessageNamesTheErrorAndNothingElse() {
        let error = NSError(domain: NEVPNErrorDomain, code: 1, userInfo: [NSLocalizedDescriptionKey: testLink])
        XCTAssertEqual(TunnelErrors.message(for: error), "[\(NEVPNErrorDomain)] code=1")
    }

    /// The error the channel sends has the code and the message above, also
    /// now that each one is written to the log as well.
    func testTheChannelErrorCarriesTheCodeAndTheMessage() {
        let denied = NSError(domain: NEVPNErrorDomain, code: NEVPNError.Code.configurationReadWriteFailed.rawValue,
                             userInfo: [NSLocalizedDescriptionKey: "permission denied"])
        let sent = TunnelErrors.flutter(denied, saving: true)
        XCTAssertEqual(sent.code, "PERMISSION_DENIED")
        XCTAssertEqual(sent.message, "[\(NEVPNErrorDomain)] code=5")
        XCTAssertNil(sent.details)
        let other = NSError(domain: NSURLErrorDomain, code: -1009, userInfo: [NSLocalizedDescriptionKey: testLink])
        XCTAssertEqual(TunnelErrors.flutter(other, saving: false).code, "EXCEPTION")
    }
}

// MARK: - The record in the app group

final class RecordTests: XCTestCase {
    func testTheRecordHoldsWordsAndNumbersOnly() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("state.json")

        var record = TunnelRecord(startId: 1_700_000_000_000, state: "failed")
        record.step = "core"
        record.reason = testLink // never a word: it must not reach the file
        record.stopReason = "Revoked By 192.0.2.1"
        record.footprintPeakMiB = 31.5
        XCTAssertTrue(TunnelRecordStore.write(record, to: url))

        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(text.contains("vless"))
        XCTAssertFalse(text.contains("192.0.2.1"))
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        for (key, value) in object {
            if let string = value as? String {
                XCTAssertNotNil(TunnelRecord.word(string), "\(key) holds more than a word")
            } else {
                XCTAssertTrue(value is NSNumber, "\(key) is neither a word nor a number")
            }
        }
        let back = try XCTUnwrap(TunnelRecordStore.read(from: url))
        XCTAssertEqual(back.step, "core")
        XCTAssertNil(back.reason)
        XCTAssertNil(back.stopReason)
        XCTAssertEqual(back.footprintPeakMiB, 31.5)
    }

    /// The core's crash summary goes into state.json with the crash, under
    /// snake_case keys, cut to 120 characters, and never without the crash.
    func testTheCrashSummaryIsKeptWithTheCrash() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("state.json")

        let fn = "github.com/xtls/xray-core/app/stats.(*Manager).RegisterCounter"
        var record = TunnelRecord(startId: 1_700_000_000_000, state: TunnelRecord.State.running)
        record.lastCrash = true
        record.lastCrashLine = "fatal error: " + String(repeating: "x", count: 200)
        record.lastCrashFunc = fn
        XCTAssertTrue(TunnelRecordStore.write(record, to: url))
        let text = try String(contentsOf: url, encoding: .utf8)
        for key in ["last_crash", "last_crash_line", "last_crash_func"] {
            XCTAssertTrue(text.contains("\"\(key)\""), key)
        }
        let back = try XCTUnwrap(TunnelRecordStore.read(from: url))
        XCTAssertEqual(back.lastCrashLine, "fatal error: " + String(repeating: "x", count: 107))
        XCTAssertEqual(back.lastCrashFunc, fn)

        // An empty part is none.
        record.lastCrashFunc = ""
        XCTAssertTrue(TunnelRecordStore.write(record, to: url))
        XCTAssertNil(try XCTUnwrap(TunnelRecordStore.read(from: url)).lastCrashFunc)

        // A record without the crash holds no summary.
        record.lastCrash = nil
        record.lastCrashFunc = fn
        XCTAssertTrue(TunnelRecordStore.write(record, to: url))
        let clean = try XCTUnwrap(TunnelRecordStore.read(from: url))
        XCTAssertNil(clean.lastCrashLine)
        XCTAssertNil(clean.lastCrashFunc)
        XCTAssertFalse(try String(contentsOf: url, encoding: .utf8).contains("last_crash_"))
    }

    /// The stop, the reading's time and pace, and the Go runtime's share go
    /// into state.json under snake_case keys and come back.
    func testTheEndsFactsAreKept() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("state.json")

        var record = TunnelRecord(startId: 1_700_000_000_000, state: TunnelRecord.State.stopped)
        record.stopCode = 15
        record.stoppedMs = 1_700_000_120_000
        record.footprintMiB = 33.2
        record.footprintMs = 1_700_000_119_500
        record.footprintEverySeconds = 1
        record.noteGoMemory(["heap_mib": 20.5, "go_mib": 26.0, "goroutines": 150])
        XCTAssertTrue(TunnelRecordStore.write(record, to: url))
        let text = try String(contentsOf: url, encoding: .utf8)
        for key in ["stop_code", "stopped_ms", "footprint_ms", "footprint_every_s", "go_mib"] {
            XCTAssertTrue(text.contains("\"\(key)\""), key)
        }
        let back = try XCTUnwrap(TunnelRecordStore.read(from: url))
        XCTAssertEqual(back.stoppedMs, 1_700_000_120_000)
        XCTAssertEqual(back.footprintMs, 1_700_000_119_500)
        XCTAssertEqual(back.footprintEverySeconds, 1)
        XCTAssertEqual(back.goMiB, 26.0)

        // A record an older build wrote, without the new keys, still reads.
        let old = #"{"v":1,"start_id":5,"state":"running","footprint_mib":20.5,"updated_ms":9}"#
        try Data(old.utf8).write(to: url)
        let older = try XCTUnwrap(TunnelRecordStore.read(from: url))
        XCTAssertNil(older.footprintMs)
        XCTAssertNil(older.stoppedMs)
    }

    /// What a drop carries: numbers and the state word, never the start id,
    /// with every age counted to when the app learned of the end.
    func testTheFactsOfAnEnd() throws {
        let start: Int64 = 1_700_000_000_000
        var killed = TunnelRecord(startId: start, state: TunnelRecord.State.running)
        killed.footprintMiB = 48.6
        killed.footprintPeakMiB = 48.6
        killed.footprintMs = start + 199_000
        killed.footprintEverySeconds = 1
        killed.noteGoMemory(["heap_mib": 39.3, "go_mib": 44.1, "goroutines": 366])
        killed.updatedMs = start + 199_000

        let facts = killed.endFacts(now: start + 200_200)
        XCTAssertEqual(Set(facts.keys), ["record_state", "ran_s", "alive_age_s", "footprint_age_s", "footprint_every_s",
                                          "footprint_mib", "footprint_peak_mib", "go_heap_mib", "go_heap_peak_mib",
                                          "go_mib", "goroutines"])
        XCTAssertEqual(facts["record_state"] as? String, "running")
        XCTAssertNil(facts["stop_code"], "no stop from iOS")
        XCTAssertEqual(facts["ran_s"] as? Double, 199)
        XCTAssertEqual(facts["alive_age_s"] as? Double, 1.2)
        XCTAssertEqual(facts["footprint_age_s"] as? Double, 1.2)
        XCTAssertEqual(facts["footprint_every_s"] as? Int, 1)
        XCTAssertEqual(facts["go_mib"] as? Double, 44.1)
        for (key, value) in facts {
            if key == "record_state" { continue }
            XCTAssertTrue(value is NSNumber, "\(key) is not a number")
            XCTAssertNotEqual((value as? NSNumber)?.int64Value, start, "\(key) holds the start id")
        }
        XCTAssertTrue(JSONSerialization.isValidJSONObject(facts))

        // Stopped by iOS: its number, and the session ends at the stop.
        var stopped = killed
        stopped.state = TunnelRecord.State.stopped
        stopped.stopReason = StopReason.word(rawValue: 15)
        stopped.stopCode = 15
        stopped.stoppedMs = start + 150_000
        let stop = stopped.endFacts(now: start + 151_000)
        XCTAssertEqual(stop["stop_code"] as? Int, 15)
        XCTAssertEqual(stop["record_state"] as? String, "stopped")
        XCTAssertEqual(stop["ran_s"] as? Double, 150)
        XCTAssertEqual(stop["alive_age_s"] as? Double, 1)

        // A clock moved back reads as no time, never as less.
        XCTAssertEqual(killed.endFacts(now: start)["alive_age_s"] as? Double, 0)
    }

    /// The extension asks the core to free memory above 42 MiB, then at
    /// most every 5 seconds while the readings stay above it (issue #524).
    func testTheCoreIsAskedToFreeMemoryNearTheLimit() {
        let now: Int64 = 1_700_000_000_000
        var trim = MemoryTrim()
        XCTAssertFalse(trim.due(41.9, now: now))
        XCTAssertFalse(trim.due(42.0, now: now), "passes 42, not at it")
        XCTAssertTrue(trim.due(42.1, now: now))
        XCTAssertFalse(trim.due(47.0, now: now + 1_000), "1 s later")
        XCTAssertFalse(trim.due(47.0, now: now + 4_999))
        XCTAssertFalse(trim.due(30.0, now: now + 5_000), "below the mark")
        XCTAssertTrue(trim.due(43.0, now: now + 5_000), "5 s later")
        XCTAssertTrue(trim.due(43.0, now: now + 2_000), "a clock that moved back does not hold it up")
        XCTAssertEqual(trim.lastMs, now + 2_000)
    }

    /// After a trim that closed nothing, the next waits 10 seconds instead
    /// of 5, unless more connections are open than at that trim.
    func testATrimThatClosedNothingWaitsLonger() {
        let now: Int64 = 1_700_000_000_000
        var trim = MemoryTrim()
        XCTAssertTrue(trim.due(43.0, open: 150, now: now))
        trim.took(closed: 0, open: 150)
        XCTAssertFalse(trim.due(43.0, open: 150, now: now + 5_000), "nothing closed, no more open")
        XCTAssertFalse(trim.due(43.0, open: 140, now: now + 9_999))
        XCTAssertTrue(trim.due(43.0, open: 150, now: now + 10_000))
        trim.took(closed: 0, open: 150)
        XCTAssertTrue(trim.due(43.0, open: 151, now: now + 15_000), "more open: 5 s again")
        trim.took(closed: 3, open: 151)
        XCTAssertTrue(trim.due(43.0, open: 120, now: now + 20_000), "it closed some: 5 s")
        trim.took(closed: 0, open: 120)
        XCTAssertTrue(trim.due(43.0, now: now + 25_000), "the count unknown: 5 s")
        XCTAssertTrue(trim.due(43.0, open: 120, now: now + 24_000), "a clock that moved back does not hold it up")
    }

    /// Trims that close nothing write no line, and the others at most one a
    /// minute and 10 a start, so 5 minutes above the mark leave the
    /// extension's other lines in its last 60 (issue #524).
    func testTrimsLeaveTheOtherLines() {
        let start: Int64 = 1_700_000_000_000
        var trim = MemoryTrim()
        var lines = TrimLines()
        var trims = 0, written = 0
        // 5 minutes of readings every second at 43 to 44.6 MiB, with busy
        // connections: no trim closes one.
        for second in 0..<300 {
            let now = start + Int64(second) * 1_000
            guard trim.due(43.0 + Double(second % 17) / 10, open: 180, now: now) else { continue }
            trims += 1
            trim.took(closed: 0, open: 180)
            if lines.writes(closed: 0, now: now) { written += 1 }
        }
        XCTAssertEqual(trims, 30, "every 10 s, not every 5")
        XCTAssertEqual(written, 0)

        // An hour of trims that each close some: one line a minute, 10 at most.
        for second in stride(from: 300, to: 3_900, by: 5) {
            if lines.writes(closed: 4, now: start + Int64(second) * 1_000) { written += 1 }
        }
        XCTAssertEqual(written, TrimLines.most)
        XCTAssertEqual(lines.written, 10)

        var fresh = TrimLines()
        XCTAssertTrue(fresh.writes(closed: 1, now: start))
        XCTAssertFalse(fresh.writes(closed: 9, now: start + 59_999))
        XCTAssertTrue(fresh.writes(closed: 1, now: start + 60_000))
        XCTAssertTrue(fresh.writes(closed: 1, now: start + 1_000), "a clock that moved back does not hold it up")
    }

    /// The record counts the trims and the connections they ended, and a
    /// drop carries both.
    func testTheRecordCountsTheTrims() throws {
        let start: Int64 = 1_700_000_000_000
        var record = TunnelRecord(startId: start, state: TunnelRecord.State.running)
        XCTAssertNil(record.memory)
        record.noteTrim(["closed": 40, "open": 200])
        record.noteTrim(nil)
        record.noteTrim(["closed": 16, "open": 160])
        XCTAssertEqual(record.trims, 3, "a failed call counts as a trim that ended nothing")
        XCTAssertEqual(record.trimClosed, 56)
        record.updatedMs = start + 60_000
        let facts = record.endFacts(now: start + 61_000)
        XCTAssertEqual(facts["trims"] as? Int, 3)
        XCTAssertEqual(facts["trim_closed"] as? Int, 56)
        XCTAssertEqual(record.memory?["trims"] as? Int, 3, "tunnelStats carries them too")

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("state.json")
        XCTAssertTrue(TunnelRecordStore.write(record, to: url))
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.contains("\"trims\""))
        XCTAssertTrue(text.contains("\"trim_closed\""))
        let back = try XCTUnwrap(TunnelRecordStore.read(from: url))
        XCTAssertEqual(back.trims, 3)
        XCTAssertEqual(back.trimClosed, 56)
    }

    /// The core's memory answer carries the TUN inbound's counts while a
    /// tunnel is up: the record keeps the last, a reading without them
    /// keeps them, and a drop carries them (issue #524).
    func testTheRecordKeepsTheTunnelsConnectionCounts() throws {
        let start: Int64 = 1_700_000_000_000
        var record = TunnelRecord(startId: start, state: TunnelRecord.State.running)
        record.noteGoMemory(["heap_mib": 20.0, "goroutines": 900, "tcp_open": 224, "syn_refused": 31, "limit_closed": 0])
        record.noteGoMemory(["heap_mib": 18.0, "goroutines": 700, "tcp_open": 180, "syn_refused": 33, "limit_closed": 44])
        record.noteGoMemory(["heap_mib": 6.0, "goroutines": 40])
        XCTAssertEqual(record.tcpOpen, 180)
        XCTAssertEqual(record.synRefused, 33)
        XCTAssertEqual(record.limitClosed, 44)
        XCTAssertEqual(record.goroutines, 40)
        XCTAssertEqual(record.memory?["syn_refused"] as? Int, 33, "tunnelStats carries them")
        record.updatedMs = start + 60_000
        let facts = record.endFacts(now: start + 61_000)
        XCTAssertEqual(facts["tcp_open"] as? Int, 180)
        XCTAssertEqual(facts["syn_refused"] as? Int, 33)
        XCTAssertEqual(facts["limit_closed"] as? Int, 44)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("state.json")
        XCTAssertTrue(TunnelRecordStore.write(record, to: url))
        let text = try String(contentsOf: url, encoding: .utf8)
        for key in ["tcp_open", "syn_refused", "limit_closed"] {
            XCTAssertTrue(text.contains("\"\(key)\""), key)
        }
        let back = try XCTUnwrap(TunnelRecordStore.read(from: url))
        XCTAssertEqual(back.synRefused, 33)
        XCTAssertEqual(back.limitClosed, 44)
        XCTAssertEqual(back.tcpOpen, 180)
    }

    /// Every 10 s, every second once the footprint passes 30 MiB, and back
    /// to 10 s only below 25 MiB.
    func testTheFootprintIsReadMoreOftenNearTheLimit() {
        var pace = FootprintPace()
        XCTAssertEqual(pace.every, 10)
        XCTAssertFalse(pace.note(29.9))
        XCTAssertFalse(pace.note(30.0), "passes 30, not at it")
        XCTAssertTrue(pace.note(30.1))
        XCTAssertEqual(pace.every, 1)
        XCTAssertFalse(pace.note(27.0), "between the two it stays")
        XCTAssertFalse(pace.note(25.0))
        XCTAssertTrue(pace.note(24.9))
        XCTAssertEqual(pace.every, 10)

        // At the slow pace the file gets a new peak or a reading 30 s on.
        XCTAssertTrue(pace.writes(newPeak: true, sinceWriteMs: 0))
        XCTAssertFalse(pace.writes(newPeak: false, sinceWriteMs: 29_999))
        XCTAssertTrue(pace.writes(newPeak: false, sinceWriteMs: 30_000))
        // At the fast pace every reading goes into it.
        _ = pace.note(41.0)
        XCTAssertTrue(pace.writes(newPeak: false, sinceWriteMs: 0))

        // Between 25 and 30 MiB the fast pace lasts a minute of readings,
        // and a reading above 30 MiB starts that minute again.
        for _ in 1..<FootprintPace.calmReadings { XCTAssertFalse(pace.note(28.0)) }
        XCTAssertFalse(pace.note(30.5))
        for _ in 1..<FootprintPace.calmReadings { XCTAssertFalse(pace.note(28.0)) }
        XCTAssertTrue(pace.note(28.0))
        XCTAssertEqual(pace.every, 10)
        XCTAssertFalse(pace.note(29.0), "at the slow pace it stays")
    }

    func testTheOldBuildsFilesAreDeleted() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["tunnel_debug.log", "xray.log", "state.json"] {
            try Data("x".utf8).write(to: folder.appendingPathComponent(name))
        }
        TunnelRecordStore.removeOldFiles(in: folder)
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(left, ["state.json"])
    }
}

// MARK: - Network facts

final class MemoryRecordTests: XCTestCase {
    /// The core's "memory" answer goes into the record with its peak, the
    /// record writes it under snake_case keys, and tunnelStats' block holds
    /// numbers only (design PR 14).
    func testTheGoHeapIsKeptWithItsPeak() throws {
        var record = TunnelRecord(startId: 1, state: TunnelRecord.State.running)
        XCTAssertNil(record.memory)
        XCTAssertTrue(record.noteGoMemory(["heap_mib": 6.5, "stacks_mib": 1.0, "go_mib": 12.0, "goroutines": 120]))
        XCTAssertFalse(record.noteGoMemory(["heap_mib": 5.0, "goroutines": 90]))
        XCTAssertFalse(record.noteGoMemory(["goroutines": 1]), "no heap, no reading")
        XCTAssertEqual(record.goHeapMiB, 5.0)
        XCTAssertEqual(record.goHeapPeakMiB, 6.5)
        XCTAssertEqual(record.goroutines, 90)
        record.footprintMiB = 20.1
        record.footprintPeakMiB = 22.4

        let memory = try XCTUnwrap(record.memory)
        XCTAssertEqual(Set(memory.keys), ["footprint_mib", "footprint_peak_mib", "go_heap_mib", "go_heap_peak_mib", "goroutines"])
        XCTAssertNil(record.goMiB, "the last answer had no go_mib")
        for (key, value) in memory {
            XCTAssertTrue(value is NSNumber, "\(key) is not a number")
        }

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("state.json")
        XCTAssertTrue(TunnelRecordStore.write(record, to: url))
        let text = try String(contentsOf: url, encoding: .utf8)
        for key in ["\"go_heap_mib\"", "\"go_heap_peak_mib\"", "\"goroutines\""] {
            XCTAssertTrue(text.contains(key), key)
        }
        let back = try XCTUnwrap(TunnelRecordStore.read(from: url))
        XCTAssertEqual(back.goHeapPeakMiB, 6.5)
        XCTAssertEqual(back.goroutines, 90)
    }
}

final class ThroughputSampleTests: XCTestCase {
    /// Android's shape: failed_bytes alone without headers; the status, the
    /// bytes and the time since the headers otherwise.
    func testTheAnswersShape() {
        let headers = Date(timeIntervalSince1970: 100)
        let none = ThroughputSample.result(status: nil, bytes: 0, headersAt: nil, now: headers)
        XCTAssertEqual(none as? [String: Int], ["failed_bytes": 0])
        let ok = ThroughputSample.result(status: 200, bytes: 65_536, headersAt: headers, now: headers.addingTimeInterval(1.5))
        XCTAssertEqual(ok["status"] as? Int, 200)
        XCTAssertEqual(ok["bytes"] as? Int, 65_536)
        XCTAssertEqual(ok["ms"] as? Int, 1500)
        let refused = ThroughputSample.result(status: 403, bytes: 0, headersAt: headers, now: headers)
        XCTAssertEqual(refused["status"] as? Int, 403)
        XCTAssertEqual(refused["ms"] as? Int, 1, "never 0 ms, which Dart reads as no reading")
    }

    /// A 200 body that stopped, with no byte for capMs, gives no reading, as
    /// Android's read timeout does, so the stall watch checks the tunnel on
    /// both (clients #781). It says in failed_bytes what had come (#591). A
    /// page that refused still says so.
    func testABodyThatStoppedGivesNoReading() {
        let headers = Date(timeIntervalSince1970: 100)
        let stopped = ThroughputSample.result(status: 200, bytes: 16_384, headersAt: headers,
                                              now: headers.addingTimeInterval(3.5), stalled: true)
        XCTAssertEqual(stopped as? [String: Int], ["failed_bytes": 16_384])
        let slow = ThroughputSample.result(status: 200, bytes: 20_480, headersAt: headers,
                                           now: headers.addingTimeInterval(2), stalled: false)
        XCTAssertEqual(slow["bytes"] as? Int, 20_480)
        let refused = ThroughputSample.result(status: 503, bytes: 1_000, headersAt: headers,
                                              now: headers.addingTimeInterval(4), stalled: true)
        XCTAssertEqual(refused["status"] as? Int, 503)
    }

    /// Only the session's idle limit is a stall. A connection lost part way
    /// answers with the bytes that came, as Android's read loop ends at the
    /// end of the stream.
    func testOnlyTheIdleLimitIsAStall() {
        XCTAssertTrue(ThroughputSample.stalled(by: URLError(.timedOut)))
        XCTAssertFalse(ThroughputSample.stalled(by: URLError(.networkConnectionLost)))
        XCTAssertFalse(ThroughputSample.stalled(by: URLError(.cancelled)))
        XCTAssertFalse(ThroughputSample.stalled(by: nil))
    }
}

final class NetworkFactTests: XCTestCase {
    /// What vpnInterfaceIsUp answers, and the counts of its log line: a
    /// name with tun, ipsec, ppp or tap in it is a VPN's, and the counts
    /// add up to the names.
    func testScopedInterfacesCountTheKindsOfTheVpnCheck() {
        let none = ScopedInterfaces(names: ["en0", "pdp_ip0"])
        XCTAssertFalse(none.vpnUp)
        XCTAssertEqual([none.tun, none.ipsec, none.ppp, none.tap, none.other], [0, 0, 0, 0, 2])
        let some = ScopedInterfaces(names: ["en0", "utun4", "ipsec0", "ppp0", "tap1", "utun5"])
        XCTAssertTrue(some.vpnUp)
        XCTAssertEqual([some.tun, some.ipsec, some.ppp, some.tap, some.other], [2, 1, 1, 1, 1])
        XCTAssertEqual([none.vpnCount, some.vpnCount], [0, 5])
        for name in ["utun3", "ipsec2", "ppp0", "tap0"] {
            XCTAssertTrue(ScopedInterfaces(names: [name]).vpnUp, name)
        }
        XCTAssertFalse(ScopedInterfaces(names: [String]()).vpnUp)
    }

    func testTheNat64PrefixIsReadFromASynthesizedAddress() {
        func bytes(_ text: String) -> [UInt8] {
            var raw = in6_addr()
            XCTAssertEqual(inet_pton(AF_INET6, text, &raw), 1)
            return withUnsafeBytes(of: &raw) { Array($0) }
        }
        // A /96 prefix: the address sits in the last four bytes.
        XCTAssertEqual(Nat64.prefix(of: bytes("2001:db8:64::c000:aa")), "2001:db8:64::/96")
        // A /64 prefix: the address sits in bytes 9 to 12.
        XCTAssertEqual(Nat64.prefix(of: bytes("2001:db8:1:2:c0:0:aa00:0")), "2001:db8:1:2::/64")
        // An IPv4-mapped answer means the network has IPv4.
        XCTAssertNil(Nat64.prefix(of: bytes("::ffff:192.0.0.170")))
        XCTAssertNil(Nat64.prefix(of: bytes("2001:db8::1")))
    }

    /// The same keys Android's NetworkKey makes from the same inputs, here
    /// the gateways alone, under the version word "ios1".
    func testTheNetworkKeyIsAndroidsHmac() throws {
        let inputs = try XCTUnwrap(NetworkFacts.canonical(gateways: ["2001:DB8::1", "192.0.2.1", "192.0.2.1"]))
        XCTAssertEqual(inputs, "ios1|gw=192.0.2.1,2001:db8::1")
        let salt = Array(0..<32).map(UInt8.init)
        let keys = NetworkFacts.keys(inputs: inputs, salt: salt, periodSeconds: 86_400, nowSeconds: 1_700_000_000)
        XCTAssertEqual(keys.local, "f4aa616f984953e6")
        XCTAssertEqual(keys.shared, "c23670d94179642a")
        XCTAssertNil(NetworkFacts.keys(inputs: inputs, salt: salt, periodSeconds: 0, nowSeconds: 1).shared)
        XCTAssertNil(NetworkFacts.canonical(gateways: []))
        XCTAssertNil(NetworkFacts.bytes(hex: "abc"))
        XCTAssertEqual(NetworkFacts.bytes(hex: "00ff"), [0, 255])
    }

    /// An IPv6-only network whose reading finds no prefix keeps translating
    /// IPv4 addresses: through the last prefix read, or the well-known one
    /// when none was read.
    func testAReadingWithoutAPrefixKeepsTranslationOn() {
        var memory = Nat64Memory()
        var params = memory.params(ipv6Only: true, read: [])
        XCTAssertEqual(params["ipv4"] as? Bool, false)
        XCTAssertEqual(params["prefixes"] as? [String], ["64:ff9b::/96"])
        XCTAssertTrue(memory.guessed)

        params = memory.params(ipv6Only: true, read: ["2001:db8:64::/96"])
        XCTAssertEqual(params["prefixes"] as? [String], ["2001:db8:64::/96"])
        XCTAssertFalse(memory.guessed)

        // The next network's reading finds none: the last one read.
        params = memory.params(ipv6Only: true, read: [])
        XCTAssertEqual(params["ipv4"] as? Bool, false)
        XCTAssertEqual(params["prefixes"] as? [String], ["2001:db8:64::/96"])
        XCTAssertTrue(memory.guessed)

        // A network with IPv4 needs no prefix, and the memory stays.
        params = memory.params(ipv6Only: false, read: [])
        XCTAssertEqual(params["ipv4"] as? Bool, true)
        XCTAssertEqual(params["prefixes"] as? [String], [])
        XCTAssertFalse(memory.guessed)
        XCTAssertEqual(memory.lastRead, ["2001:db8:64::/96"])

        // A path not known yet keeps IPv4.
        XCTAssertEqual(PhysicalPath.nat64Params(nil)["ipv4"] as? Bool, true)
    }

    func testTheFootprintIsRead() throws {
        let mib = try XCTUnwrap(Footprint.mib())
        XCTAssertGreaterThan(mib, 1)
    }
}

// MARK: - Which paths do the network-change work

final class PathKeyTests: XCTestCase {
    static let cellular = [PathKey.Interface(name: "pdp_ip0", type: .cellular)]
    static let wifi = [PathKey.Interface(name: "en0", type: .wifi)]

    static func bytes(_ text: String) -> [UInt8] {
        var v4 = in_addr()
        if inet_pton(AF_INET, text, &v4) == 1 { return withUnsafeBytes(of: &v4) { Array($0) } }
        var v6 = in6_addr()
        XCTAssertEqual(inet_pton(AF_INET6, text, &v6), 1, text)
        return withUnsafeBytes(of: &v6) { Array($0) }
    }

    /// A usable path on an IPv6-only mobile network, but for what is given.
    static func key(status: Network.NWPath.Status = .satisfied, interfaces: [PathKey.Interface] = PathKeyTests.cellular,
                    ipv4: Bool = false, ipv6: Bool = true, dns: Bool = true, expensive: Bool = true,
                    constrained: Bool = false, addresses: [String] = ["2001:db8:1::10", "fe80::1"]) -> PathKey {
        PathKey(status: status, interfaces: interfaces, supportsIPv4: ipv4, supportsIPv6: ipv6, supportsDNS: dns,
                isExpensive: expensive, isConstrained: constrained, addresses: addresses.map(bytes))
    }

    func testEqualKeysGiveNoChange() {
        XCTAssertEqual(Self.key().changes(from: Self.key()), [])
    }

    func testEachPartAloneGivesItsOwnWord() {
        let before = Self.key()
        XCTAssertEqual(Self.key(status: .unsatisfied).changes(from: before), ["status"])
        XCTAssertEqual(Self.key(status: .requiresConnection).changes(from: before), ["status"])
        XCTAssertEqual(Self.key(interfaces: Self.wifi).changes(from: before), ["interfaces"])
        XCTAssertEqual(Self.key(interfaces: [PathKey.Interface(name: "pdp_ip1", type: .cellular)]).changes(from: before),
                       ["interfaces"])
        XCTAssertEqual(Self.key(interfaces: Self.cellular + Self.wifi).changes(from: before), ["interfaces"])
        XCTAssertEqual(Self.key(addresses: ["2001:db8:1::11"]).changes(from: before), ["addresses"])
        XCTAssertEqual(Self.key(ipv4: true).changes(from: before), ["ipv4"])
        XCTAssertEqual(Self.key(ipv6: false).changes(from: before), ["ipv6"])
        XCTAssertEqual(Self.key(dns: false).changes(from: before), ["dns"])
        XCTAssertEqual(Self.key(expensive: false).changes(from: before), ["expensive"])
        XCTAssertEqual(Self.key(constrained: true).changes(from: before), ["constrained"])
        // Several at once come in the order of PathKey.words.
        XCTAssertEqual(Self.key(interfaces: Self.wifi, ipv4: true, expensive: false, addresses: ["192.0.2.10"])
                           .changes(from: before), ["interfaces", "addresses", "ipv4", "expensive"])
    }

    /// The interfaces keep the path's order, which says which one it
    /// prefers. The addresses are a set.
    func testTheOrderOfAddressesDoesNotMatter() {
        let before = Self.key(addresses: ["2001:db8:1::10", "192.0.2.10", "2001:db8:1::20"])
        XCTAssertEqual(Self.key(addresses: ["192.0.2.10", "2001:db8:1::20", "2001:db8:1::10"]).changes(from: before), [])
        XCTAssertEqual(Self.key(addresses: ["192.0.2.10", "2001:db8:1::10", "2001:db8:1::10", "2001:db8:1::20"])
                           .changes(from: before), [])
        XCTAssertEqual(Self.key(interfaces: Self.wifi + Self.cellular)
                           .changes(from: Self.key(interfaces: Self.cellular + Self.wifi)), ["interfaces"])
    }

    func testALinkLocalAddressDoesNotCount() {
        let before = Self.key(addresses: ["2001:db8:1::10"])
        XCTAssertEqual(Self.key(addresses: ["2001:db8:1::10", "fe80::2"]).changes(from: before), [])
        XCTAssertEqual(Self.key(addresses: ["2001:db8:1::10", "192.0.2.10"]).changes(from: before), ["addresses"])
        XCTAssertFalse(PathKey.counts(Self.bytes("fe80::1")))
        // The last address inside fe80::/10, and the first one past it.
        XCTAssertFalse(PathKey.counts([0xfe, 0xbf] + [UInt8](repeating: 0xff, count: 14)))
        XCTAssertTrue(PathKey.counts([0xfe, 0xc0] + [UInt8](repeating: 0, count: 14)))
        XCTAssertTrue(PathKey.counts(Self.bytes("2001:db8::1")))
        XCTAssertTrue(PathKey.counts(Self.bytes("198.51.100.1")))
        XCTAssertFalse(PathKey.counts([1, 2, 3]))
    }

    func testNoPreviousKeyGivesFirst() {
        XCTAssertEqual(Self.key().changes(from: nil), ["first"])
        XCTAssertEqual(Self.key(status: .unsatisfied, interfaces: []).changes(from: nil), ["first"])
    }

    /// The log line takes the words as a number, a bit for each word's
    /// place; ios/device-kit reads the same list.
    func testTheWordsAreBitsInTheLogLine() {
        XCTAssertEqual(PathKey.bits(["first"]), 1)
        XCTAssertEqual(PathKey.bits(["interfaces", "addresses"]), 12)
        XCTAssertEqual(PathKey.bits(["addresses", "back"]), 520)
        XCTAssertEqual(PathKey.bits([]), 0)
        XCTAssertEqual(PathKey.bits(PathKey.words), (1 << PathKey.words.count) - 1)
        XCTAssertEqual(PathKey.words.count, Set(PathKey.words).count)
    }

    /// The key of the simulator's own path, which stays the same network,
    /// and the addresses read from the interfaces.
    func testTheKeyOfARealPath() throws {
        let path = PhysicalPath(label: "test.path")
        defer { path.cancel() }
        let now = try XCTUnwrap(path.current(wait: 5))
        XCTAssertEqual(PathKey(now).changes(from: PathKey(now)), [])
        XCTAssertTrue(PathKey.addresses(on: ["lo0"]).contains([127, 0, 0, 1]))
        XCTAssertTrue(PathKey.addresses(on: ["lo0"]).contains(Self.bytes("::1")))
        XCTAssertEqual(PathKey.addresses(on: []), [])
    }
}

final class PathWorkTests: XCTestCase {
    let mobile = PathKeyTests.key()
    let wifi = PathKeyTests.key(interfaces: PathKeyTests.wifi, ipv4: true, expensive: false,
                                addresses: ["192.0.2.10", "2001:db8:2::10"])
    let none = PathKeyTests.key(status: .unsatisfied, interfaces: [], ipv6: false, dns: false, expensive: false,
                                addresses: [])

    func testNothingRunsWhileTheTunnelIsDown() {
        var work = PathWork(first: mobile)
        XCTAssertEqual(work.take(wifi, running: false), .nothing)
        XCTAssertEqual(work.take(mobile, running: false), .nothing)
        XCTAssertEqual(work.last, mobile)
        XCTAssertEqual(work.repeats, 0)
    }

    func testAPathThatIsNotUsableDoesNoWork() {
        var work = PathWork(first: mobile)
        XCTAssertEqual(work.take(none, running: true), .nothing)
        XCTAssertTrue(work.lost)
        XCTAssertEqual(work.last, mobile)
        XCTAssertEqual(work.repeats, 0)
    }

    func testTheSameNetworkIsOnlyCounted() {
        var work = PathWork(first: mobile)
        XCTAssertEqual(work.take(mobile, running: true), .repeated)
        XCTAssertEqual(work.take(PathKeyTests.key(addresses: ["fe80::9", "2001:db8:1::10"]), running: true), .repeated)
        XCTAssertEqual(work.repeats, 2)
        XCTAssertEqual(work.last, mobile)
    }

    func testAnotherNetworkDoesTheWork() {
        var work = PathWork(first: mobile)
        XCTAssertEqual(work.take(wifi, running: true), .work(["interfaces", "addresses", "ipv4", "expensive"]))
        XCTAssertEqual(work.last, wifi)
        XCTAssertEqual(work.take(wifi, running: true), .repeated)
        XCTAssertEqual(work.take(mobile, running: true), .work(["interfaces", "addresses", "ipv4", "expensive"]))
    }

    /// No path came within the start's wait: the first one does the work.
    func testNoPathAtStartMakesTheFirstOneWork() {
        var work = PathWork(first: nil)
        XCTAssertEqual(work.take(mobile, running: true), .work(["first"]))
        XCTAssertEqual(work.take(mobile, running: true), .repeated)
    }

    /// The same network back after a loss does the work again, so a door
    /// group measures its doors again.
    func testTheSameNetworkBackAfterALossDoesTheWork() {
        var work = PathWork(first: mobile)
        XCTAssertEqual(work.take(mobile, running: true), .repeated)
        XCTAssertEqual(work.take(none, running: true), .nothing)
        XCTAssertEqual(work.take(mobile, running: true), .work(["back"]))
        XCTAssertFalse(work.lost)
        XCTAssertEqual(work.take(mobile, running: true), .repeated)
        // Another network after a loss: what changed, and back.
        XCTAssertEqual(work.take(none, running: true), .nothing)
        XCTAssertEqual(work.take(wifi, running: true),
                       .work(["interfaces", "addresses", "ipv4", "expensive", "back"]))
        // A loss while the tunnel was down still counts once it is up.
        XCTAssertEqual(work.take(none, running: false), .nothing)
        XCTAssertEqual(work.take(wifi, running: false), .nothing)
        XCTAssertEqual(work.take(wifi, running: true), .work(["back"]))
    }

    func testTheRepeatsAreNotedAtMostOnceAMinute() {
        var work = PathWork(first: mobile)
        XCTAssertNil(work.repeatsToNote(nowMs: 0))
        _ = work.take(mobile, running: true)
        XCTAssertEqual(work.repeatsToNote(nowMs: 1_000), 1)
        _ = work.take(mobile, running: true)
        _ = work.take(mobile, running: true)
        XCTAssertNil(work.repeatsToNote(nowMs: 60_999))
        XCTAssertEqual(work.repeats, 2)
        _ = work.take(mobile, running: true)
        XCTAssertEqual(work.repeatsToNote(nowMs: 61_000), 3)
        XCTAssertEqual(work.repeats, 0)
        XCTAssertNil(work.repeatsToNote(nowMs: 500_000))
    }
}

/// The NAT64 prefix read again on a path of the same network, only while
/// the last reading guessed it (Nat64Memory.readAgain, clients #756).
final class Nat64ReadAgainTests: XCTestCase {
    static let read = "2001:db8:64::/96"

    /// A prefix that was read is not read again: no lookup, nothing sent.
    func testAPrefixThatWasReadIsNotReadAgain() {
        var memory = Nat64Memory()
        _ = memory.params(ipv6Only: true, read: [Self.read])
        var lookups = 0
        let again = memory.readAgain(ipv6Only: true, read: { lookups += 1; return ["2001:db8:65::/96"] }, sent: [Self.read])
        XCTAssertNil(again)
        XCTAssertEqual(lookups, 0)
    }

    /// A guessed prefix is read again, and a prefix found replaces it.
    func testAGuessedPrefixIsReadAgainAndTheFoundOneIsSent() {
        var memory = Nat64Memory()
        let sent = memory.params(ipv6Only: true, read: [])["prefixes"] as? [String] ?? []
        XCTAssertEqual(sent, [Nat64Memory.wellKnown])
        let again = memory.readAgain(ipv6Only: true, read: { [Self.read] }, sent: sent)
        XCTAssertEqual(again?["prefixes"] as? [String], [Self.read])
        XCTAssertEqual(again?["ipv4"] as? Bool, false)
        XCTAssertFalse(memory.guessed)
    }

    /// A reading that again finds nothing sends nothing, and the next path
    /// reads again.
    func testAReadingThatFindsNothingSendsNothingAndReadsAgainNextTime() {
        var memory = Nat64Memory()
        let sent = memory.params(ipv6Only: true, read: [])["prefixes"] as? [String] ?? []
        var lookups = 0
        for _ in 0..<3 {
            XCTAssertNil(memory.readAgain(ipv6Only: true, read: { lookups += 1; return [] }, sent: sent))
        }
        XCTAssertEqual(lookups, 3)
        XCTAssertTrue(memory.guessed)
    }

    /// A prefix found that is the one already sent sends nothing, and the
    /// prefix counts as read.
    func testAFoundPrefixAlreadySentSendsNothing() {
        var memory = Nat64Memory()
        _ = memory.params(ipv6Only: true, read: [Self.read])
        let sent = memory.params(ipv6Only: true, read: [])["prefixes"] as? [String] ?? []
        XCTAssertEqual(sent, [Self.read])
        XCTAssertNil(memory.readAgain(ipv6Only: true, read: { [Self.read] }, sent: sent))
        XCTAssertFalse(memory.guessed)
    }
}

// MARK: - The channel

final class ChannelTests: XCTestCase {
    func call(_ channel: TunnelChannel, _ method: String, _ args: Any?) -> Any? {
        let done = expectation(description: method)
        var answer: Any?
        var onMain = false
        channel.handle(method, args) { value in
            answer = value
            onMain = Thread.isMainThread
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        XCTAssertTrue(onMain, "\(method) answered off the main thread")
        return answer
    }

    /// FortivaCore's calls block for seconds, so the channel never makes one
    /// on the main thread, and still answers Flutter on it.
    func testTheCoreIsNeverCalledOnTheMainThread() {
        let core = FakeCore()
        core.answers["realPingDetail"] = CoreAnswer(ok: true, result: ["ms": 120, "elapsedMs": 130], code: nil, message: nil)
        core.answers["realPing"] = CoreAnswer(ok: true, result: 120, code: nil, message: nil)
        let tunnel = FakeTunnel()
        let channel = TunnelChannel(tunnel: tunnel, core: core, facts: FakeFacts())

        let detail = call(channel, "realPingDetail", ["link": testLink, "splitter": "x", "timeoutMs": 3000]) as? [String: Any]
        XCTAssertEqual(detail?["ms"] as? Int, 120)
        XCTAssertEqual(call(channel, "realPing", ["link": testLink]) as? Int, 120)
        XCTAssertNil(call(channel, "connect", dartConnectArguments()) as? FlutterError)
        XCTAssertEqual(tunnel.connected.first?.link, testLink)

        XCTAssertFalse(core.calls.isEmpty)
        for made in core.calls {
            XCTAssertFalse(made.onMain, "\(made.method) ran on the main thread")
        }
        XCTAssertTrue(core.methods.contains("setNat64"))
        XCTAssertTrue(core.methods.contains("checkLink"))
    }

    /// A door check hands FortivaCore what Android's check takes besides
    /// the link, as Dart sent it, and nothing else Dart sends.
    func testTheDoorCheckPassesTheArgumentsDartSends() {
        let core = FakeCore()
        core.answers["realPingDetail"] = CoreAnswer(ok: true, result: ["ms": 80, "elapsedMs": 90], code: nil, message: nil)
        core.answers["realPing"] = CoreAnswer(ok: true, result: 80, code: nil, message: nil)
        let channel = TunnelChannel(tunnel: FakeTunnel(), core: core, facts: FakeFacts())
        let outbound = #"{"outbound":{"tag":"proxy","protocol":"vless"},"helper_outbounds":[]}"#
        let args: [String: Any] = [
            "link": testLink, "doorOutbound": outbound, "splitter": "tlshello,10-20,1-2",
            "timeoutMs": 8000, "timed": true, "url": "https://example.net/generate_204",
        ]

        XCTAssertEqual((call(channel, "realPingDetail", args) as? [String: Any])?["ms"] as? Int, 80)
        XCTAssertEqual(call(channel, "realPing", args) as? Int, 80)
        for method in ["realPingDetail", "realPing"] {
            let sent = core.params(of: method).last ?? [:]
            XCTAssertEqual(Set(sent.keys), ["link", "doorOutbound", "splitter", "timeoutMs", "timed", "url"], method)
            XCTAssertEqual(sent["link"] as? String, testLink)
            XCTAssertEqual(sent["doorOutbound"] as? String, outbound)
            XCTAssertEqual(sent["splitter"] as? String, "tlshello,10-20,1-2")
            XCTAssertEqual(sent["timeoutMs"] as? Int, 8000)
            XCTAssertEqual(sent["timed"] as? Bool, true)
            XCTAssertEqual(sent["url"] as? String, "https://example.net/generate_204")
        }

        // What Dart leaves out or sends empty or false is left out.
        _ = call(channel, "realPing", ["link": testLink, "doorOutbound": "", "splitter": "", "timed": false, "url": ""])
        XCTAssertEqual(Set((core.params(of: "realPing").last ?? [:]).keys), ["link"])

        // No link, no check: nothing reaches the core.
        XCTAssertEqual(call(channel, "realPing", ["doorOutbound": outbound]) as? Int, -1)
        XCTAssertEqual(core.params(of: "realPing").count, 2)
    }

    /// A variant test's config check hands FortivaCore what Dart sent for
    /// it (PingService.readConfig) and nothing else, and answers with the
    /// core's map. Without a config, or when the core gives no map, the
    /// check is refused, which Dart reads as nothing to report.
    func testAConfigCheckPassesTheArgumentsDartSends() {
        let core = FakeCore()
        core.answers["realPingConfig"] = CoreAnswer(ok: true, result: ["ms": 70, "elapsedMs": 75, "timed": true], code: nil, message: nil)
        let channel = TunnelChannel(tunnel: FakeTunnel(), core: core, facts: FakeFacts())
        let config = #"{"outbounds":[{"tag":"proxy","protocol":"vless"}],"log":{"loglevel":"none"}}"#
        let args: [String: Any] = [
            "config": config, "url": "https://example.net/generate_204", "timeoutMs": 6000,
            "splitter": "tlshello,10-20,1-2", "timed": true, "link": testLink, "doorOutbound": "{}",
        ]
        let answer = call(channel, "realPingConfig", args) as? [String: Any]
        XCTAssertEqual(answer?["ms"] as? Int, 70)
        XCTAssertNil(answer?["refused"])
        let sent = core.params(of: "realPingConfig").last ?? [:]
        XCTAssertEqual(Set(sent.keys), ["config", "url", "timeoutMs", "splitter", "timed"])
        XCTAssertEqual(sent["config"] as? String, config)
        XCTAssertEqual(sent["url"] as? String, "https://example.net/generate_204")
        XCTAssertEqual(sent["timeoutMs"] as? Int, 6000)
        XCTAssertEqual(sent["splitter"] as? String, "tlshello,10-20,1-2")
        XCTAssertEqual(sent["timed"] as? Bool, true)
        // With the tunnel down the check reads the network's own NAT64 facts.
        XCTAssertEqual(core.params(of: "setNat64").last?["ipv4"] as? Bool, false)
        XCTAssertFalse(core.calls.contains { $0.onMain })

        // No config: refused, and the core is not asked.
        for missing: [String: Any] in [[:], ["config": ""], ["config": 3, "url": "https://example.net/"]] {
            let refused = call(channel, "realPingConfig", missing) as? [String: Any]
            XCTAssertEqual(refused?["refused"] as? Bool, true)
            XCTAssertEqual(refused?["ms"] as? Int, -1)
        }
        XCTAssertEqual((call(channel, "realPingConfig", nil) as? [String: Any])?["refused"] as? Bool, true)
        XCTAssertEqual(core.params(of: "realPingConfig").count, 1)

        // A core that answers with an error: refused too.
        core.answers["realPingConfig"] = CoreAnswer(ok: false, result: nil, code: "BAD_REQUEST", message: "params")
        let failed = call(channel, "realPingConfig", ["config": config]) as? [String: Any]
        XCTAssertEqual(failed?["refused"] as? Bool, true)
    }

    /// While our tunnel is up a config check runs only when the checks are
    /// bound around it, with the network's own NAT64 facts; otherwise it is
    /// refused and the core is not asked to check.
    func testAConfigCheckWhileUpRunsOnlyAroundTheTunnel() {
        let core = FakeCore()
        core.answers["realPingConfig"] = CoreAnswer(ok: true, result: ["ms": 60, "elapsedMs": 65], code: nil, message: nil)
        let tunnel = FakeTunnel()
        tunnel.isUp = true
        let facts = FakeFacts()
        let channel = TunnelChannel(tunnel: tunnel, core: core, facts: facts)
        let args: [String: Any] = ["config": "{}", "url": "https://example.net/generate_204", "timeoutMs": 6000]

        core.answers["bindChecks"] = CoreAnswer(ok: true, result: ["bound": true, "aroundTunnel": false], code: nil, message: nil)
        XCTAssertEqual((call(channel, "realPingConfig", args) as? [String: Any])?["refused"] as? Bool, true)
        XCTAssertTrue(core.params(of: "realPingConfig").isEmpty)

        core.answers["bindChecks"] = CoreAnswer(ok: false, result: nil, code: "BAD_REQUEST", message: "no")
        facts.interface = 7
        XCTAssertEqual((call(channel, "realPingConfig", args) as? [String: Any])?["refused"] as? Bool, true)
        XCTAssertTrue(core.params(of: "realPingConfig").isEmpty)

        facts.interface = nil
        XCTAssertEqual((call(channel, "realPingConfig", args) as? [String: Any])?["refused"] as? Bool, true)
        XCTAssertTrue(core.params(of: "realPingConfig").isEmpty)

        core.answers["bindChecks"] = CoreAnswer(ok: true, result: ["bound": true, "aroundTunnel": true], code: nil, message: nil)
        facts.interface = 5
        XCTAssertEqual((call(channel, "realPingConfig", args) as? [String: Any])?["ms"] as? Int, 60)
        XCTAssertEqual(core.params(of: "realPingConfig").count, 1)
        XCTAssertEqual(core.params(of: "bindChecks").last?["interface"] as? Int, 5)
        XCTAssertEqual(core.params(of: "setNat64").last?["ipv4"] as? Bool, false)
        let order = core.methods.filter { ["bindChecks", "setNat64", "realPingConfig"].contains($0) }
        XCTAssertEqual(Array(order.suffix(3)), ["bindChecks", "setNat64", "realPingConfig"])
    }

    /// Dart asks every platform with the core to prepare the timed check.
    /// On iOS nothing is left to do, and the answer says so at once.
    func testPrepareTimedChecksAnswersAtOnce() {
        let core = FakeCore()
        let channel = TunnelChannel(tunnel: FakeTunnel(), core: core, facts: FakeFacts())
        XCTAssertNil(call(channel, "prepareTimedChecks", nil))
    }

    /// The real bridge refuses the main thread rather than block it.
    func testTheBridgeRefusesTheMainThread() {
        XCTAssertTrue(Thread.isMainThread)
        let answer = FortivaCoreBridge.shared.call("hello", nil)
        XCTAssertFalse(answer.ok)
        XCTAssertEqual(answer.code, CoreCode.mainThread)
        XCTAssertEqual(FortivaCoreBridge.shared.initialize(["process": "tests"]).code, CoreCode.mainThread)
        XCTAssertEqual(FortivaCoreBridge.shared.attachTun(-1).code, CoreCode.mainThread)
    }

    func testConnectErrors() {
        let core = FakeCore()
        let channel = TunnelChannel(tunnel: FakeTunnel(), core: core, facts: FakeFacts())
        XCTAssertEqual((call(channel, "connect", ["dns": "1.1.1.1"]) as? FlutterError)?.code, "INVALID_ARGUMENT")
        core.answers["checkLink"] = CoreAnswer(ok: false, result: nil, code: "INVALID_LINK", message: "the link could not be read")
        let unreadable = call(channel, "connect", ["link": "vless://nothing"]) as? FlutterError
        XCTAssertEqual(unreadable?.code, "IMPORT_FAILED")
        XCTAssertFalse(unreadable?.message?.contains("vless") ?? true)
    }

    /// otherVpn and takeSlot are the tunnel's (TunnelManager.takeSlot).
    func testTheSlotIsAskedOfTheTunnel() {
        let tunnel = FakeTunnel()
        let channel = TunnelChannel(tunnel: tunnel, core: FakeCore(), facts: FakeFacts())
        XCTAssertEqual(call(channel, "otherVpn", nil) as? Bool, false)
        XCTAssertEqual(call(channel, "takeSlot", nil) as? Bool, false)
        tunnel.otherVpnHolds = true
        tunnel.takeAnswer = true
        XCTAssertEqual(call(channel, "otherVpn", nil) as? Bool, true)
        XCTAssertEqual(call(channel, "takeSlot", nil) as? Bool, true)
        XCTAssertEqual(tunnel.takes, 2)
    }

    /// The tests run in the simulator, which registers as a test device
    /// (lib/services/test_lab.dart).
    func testTheSimulatorIsATestDevice() {
        let channel = TunnelChannel(tunnel: FakeTunnel(), core: FakeCore(), facts: FakeFacts())
        XCTAssertEqual(call(channel, "isTestLab", nil) as? Bool, true)
        XCTAssertTrue(TunnelChannel.isSimulator)
    }

    func testTheAnswersAndroidsDartExpects() {
        let tunnel = FakeTunnel()
        let channel = TunnelChannel(tunnel: tunnel, core: FakeCore(), facts: FakeFacts())
        XCTAssertNil(call(channel, "otherVpnCount", nil))
        XCTAssertEqual(call(channel, "getStatus", nil) as? String, "disconnected")
        XCTAssertEqual(call(channel, "ipv6Route", nil) as? Bool, true)
        XCTAssertNil(call(channel, "prepareTimedChecks", nil))
        for missing in ["connectPsiphon", "forgetPsiphon", "testConnection", "localSocks"] {
            XCTAssertTrue((call(channel, missing, nil) as AnyObject) === FlutterMethodNotImplemented, missing)
        }
        // No answer from the extension is null, never zeros.
        XCTAssertNil(call(channel, "tunnelStats", ["beat": true]))
        tunnel.stats = CoreAnswer(ok: true, result: ["bytes_up": 10, "bytes_down": 20], code: nil, message: nil)
        let stats = call(channel, "tunnelStats", ["beat": true]) as? [String: Any]
        XCTAssertEqual(stats?["bytes_down"] as? Int, 20)
        XCTAssertEqual(stats?["network"] as? String, "wifi")
        XCTAssertEqual(stats?["metered"] as? Bool, false)
    }

    /// Each stop Dart makes on purpose reaches the tunnel with its reason,
    /// and a stop without a word this build knows is still a stop.
    func testADisconnectSaysWhy() {
        let tunnel = FakeTunnel()
        let channel = TunnelChannel(tunnel: tunnel, core: FakeCore(), facts: FakeFacts())
        for word in ["user", "allowance", "update", "account_deleted", "stalled", "failed", "restart"] {
            XCTAssertNil(call(channel, "disconnect", ["reason": word]))
        }
        XCTAssertNil(call(channel, "disconnect", nil))
        XCTAssertNil(call(channel, "disconnect", ["reason": "Something else"]))
        XCTAssertEqual(tunnel.stops, [.user, .allowance, .update, .accountDeleted, .stalled, .failed, .restart,
                                      .other, .other])
    }

    /// Dart sends the country picked, or nothing for off.
    func testTheDirectCountryReachesTheTunnel() {
        let tunnel = FakeTunnel()
        let channel = TunnelChannel(tunnel: tunnel, core: FakeCore(), facts: FakeFacts())
        XCTAssertNil(call(channel, "setDirectCountry", ["country": "tr"]))
        XCTAssertNil(call(channel, "setDirectCountry", ["country": NSNull()]))
        XCTAssertEqual(tunnel.directCountries, ["tr", nil])
    }

    /// After the account is deleted the app asks once; a failure reaches
    /// Dart as an error, which the deletion does not pass on.
    func testForgetLink() {
        let tunnel = FakeTunnel()
        let channel = TunnelChannel(tunnel: tunnel, core: FakeCore(), facts: FakeFacts())
        XCTAssertNil(call(channel, "forgetLink", nil))
        XCTAssertEqual(tunnel.forgets, 1)
        tunnel.forgetError = FlutterError(code: TunnelErrors.exception, message: "[NEVPNErrorDomain] code=5", details: nil)
        XCTAssertEqual((call(channel, "forgetLink", nil) as? FlutterError)?.code, "EXCEPTION")
        XCTAssertEqual(tunnel.forgets, 2)
    }

    /// While our tunnel is up the channel sends bindChecks with the phone's
    /// interface and that network's NAT64 facts before a check; once it is
    /// down it sends interface 0. bindChecks goes out only when the
    /// interface changes.
    func testChecksGoAroundTheTunnelWhileItIsUp() {
        let core = FakeCore()
        core.answers["bindChecks"] = CoreAnswer(ok: true, result: ["bound": true, "aroundTunnel": true], code: nil, message: nil)
        core.answers["realPing"] = CoreAnswer(ok: true, result: 90, code: nil, message: nil)
        let tunnel = FakeTunnel()
        let facts = FakeFacts()
        let channel = TunnelChannel(tunnel: tunnel, core: core, facts: facts)

        // Down: nothing to bind, and the network's own facts.
        XCTAssertEqual(call(channel, "realPing", ["link": testLink]) as? Int, 90)
        XCTAssertTrue(core.params(of: "bindChecks").isEmpty)
        XCTAssertEqual(core.params(of: "setNat64").last?["ipv4"] as? Bool, false)

        // Up: bound to the interface before the check, with the facts of
        // the network the check now reads.
        tunnel.isUp = true
        XCTAssertEqual(call(channel, "realPing", ["link": testLink]) as? Int, 90)
        XCTAssertEqual(core.params(of: "bindChecks").map { $0["interface"] as? Int }, [5])
        XCTAssertEqual(core.params(of: "setNat64").last?["ipv4"] as? Bool, false)
        let order = core.methods.filter { ["bindChecks", "setNat64", "realPing"].contains($0) }
        XCTAssertEqual(Array(order.suffix(3)), ["bindChecks", "setNat64", "realPing"])

        // The same interface again: no new bindChecks.
        _ = call(channel, "realPing", ["link": testLink])
        XCTAssertEqual(core.params(of: "bindChecks").count, 1)

        // Another network while up: bound again, to its interface.
        facts.interface = 9
        _ = call(channel, "realPing", ["link": testLink])
        XCTAssertEqual(core.params(of: "bindChecks").map { $0["interface"] as? Int }, [5, 9])

        // Down again: unbound.
        tunnel.isUp = false
        _ = call(channel, "realPing", ["link": testLink])
        XCTAssertEqual(core.params(of: "bindChecks").map { $0["interface"] as? Int }, [5, 9, 0])
    }

    /// Up with no interface to bind to, or a core that refuses the binding:
    /// setNat64 says the network has IPv4.
    func testUnboundChecksWhileUpKeepIPv4() {
        let core = FakeCore()
        core.answers["bindChecks"] = CoreAnswer(ok: false, result: nil, code: "BAD_REQUEST", message: "no")
        let tunnel = FakeTunnel()
        tunnel.isUp = true
        let facts = FakeFacts()
        let channel = TunnelChannel(tunnel: tunnel, core: core, facts: facts)
        _ = call(channel, "realPingDetail", ["link": testLink])
        XCTAssertEqual(core.params(of: "bindChecks").count, 1)
        XCTAssertEqual(core.params(of: "setNat64").last?["ipv4"] as? Bool, true)

        let none = FakeCore()
        facts.interface = nil
        let unbound = TunnelChannel(tunnel: tunnel, core: none, facts: facts)
        _ = call(unbound, "realPingDetail", ["link": testLink])
        XCTAssertTrue(none.params(of: "bindChecks").isEmpty)
        XCTAssertEqual(none.params(of: "setNat64").last?["ipv4"] as? Bool, true)
    }

    /// checksAroundTunnel is true only while our tunnel is up, bindChecks
    /// succeeded, and the core answered `aroundTunnel` true; it sends
    /// bindChecks afresh to ask.
    func testChecksAroundTunnel() {
        let core = FakeCore()
        let tunnel = FakeTunnel()
        let facts = FakeFacts()
        let channel = TunnelChannel(tunnel: tunnel, core: core, facts: facts)
        XCTAssertEqual(call(channel, "checksAroundTunnel", nil) as? Bool, false)
        XCTAssertTrue(core.params(of: "bindChecks").isEmpty)

        tunnel.isUp = true
        core.answers["bindChecks"] = CoreAnswer(ok: true, result: ["bound": true, "aroundTunnel": false], code: nil, message: nil)
        XCTAssertEqual(call(channel, "checksAroundTunnel", nil) as? Bool, false)
        core.answers["bindChecks"] = CoreAnswer(ok: true, result: ["bound": true, "aroundTunnel": true], code: nil, message: nil)
        XCTAssertEqual(call(channel, "checksAroundTunnel", nil) as? Bool, true)
        XCTAssertEqual(core.params(of: "bindChecks").count, 2, "asked afresh each time")

        facts.interface = nil
        core.answers["bindChecks"] = CoreAnswer(ok: true, result: ["bound": false, "aroundTunnel": false], code: nil, message: nil)
        XCTAssertEqual(call(channel, "checksAroundTunnel", nil) as? Bool, false)
    }

    /// The control fetch goes to FortivaCore only while our tunnel is up
    /// and the checks are bound around it, after bindChecks and the phone
    /// network's own NAT64 facts, with what Dart sent. Otherwise the answer
    /// is nil, and Dart makes the fetch itself.
    func testTheControlFetchGoesAroundTheTunnelWhileItIsUp() {
        let core = FakeCore()
        core.answers["bindChecks"] = CoreAnswer(ok: true, result: ["bound": true, "aroundTunnel": true], code: nil, message: nil)
        core.answers["reach"] = CoreAnswer(ok: true, result: ["ok": true, "ms": 40, "url": "http://example.net/generate_204"], code: nil, message: nil)
        let tunnel = FakeTunnel()
        let channel = TunnelChannel(tunnel: tunnel, core: core, facts: FakeFacts())
        let urls = ["http://example.net/generate_204", "http://example.com/generate_204"]
        let args: [String: Any] = ["urls": urls, "timeoutMs": 4000, "answer": "ok", "other": 1]

        // Down: Dart fetches, and the core is not asked.
        XCTAssertNil(call(channel, "reach", args))
        XCTAssertTrue(core.params(of: "reach").isEmpty)
        XCTAssertTrue(core.params(of: "bindChecks").isEmpty)

        tunnel.isUp = true
        let answer = call(channel, "reach", args) as? [String: Any]
        XCTAssertEqual(answer?["ok"] as? Bool, true)
        XCTAssertEqual(answer?["ms"] as? Int, 40)
        let sent = core.params(of: "reach").last ?? [:]
        XCTAssertEqual(Set(sent.keys), ["urls", "timeoutMs", "answer"])
        XCTAssertEqual(sent["urls"] as? [String], urls)
        XCTAssertEqual(sent["timeoutMs"] as? Int, 4000)
        XCTAssertEqual(sent["answer"] as? String, "ok")
        XCTAssertEqual(core.params(of: "bindChecks").map { $0["interface"] as? Int }, [5])
        XCTAssertEqual(core.params(of: "setNat64").last?["ipv4"] as? Bool, false)
        let order = core.methods.filter { ["bindChecks", "setNat64", "reach"].contains($0) }
        XCTAssertEqual(order, ["bindChecks", "setNat64", "reach"])

        // What Dart leaves out is left out.
        _ = call(channel, "reach", ["urls": urls, "answer": ""])
        XCTAssertEqual(Set((core.params(of: "reach").last ?? [:]).keys), ["urls"])

        // A core that refuses the fetch: Dart fetches.
        core.answers["reach"] = CoreAnswer(ok: false, result: nil, code: "BAD_REQUEST", message: "no")
        XCTAssertNil(call(channel, "reach", args))

        // No address: nothing reaches the core.
        let before = core.params(of: "reach").count
        XCTAssertNil(call(channel, "reach", ["urls": [String]()]))
        XCTAssertNil(call(channel, "reach", ["timeoutMs": 4000]))
        XCTAssertEqual(core.params(of: "reach").count, before)
    }

    /// Up, but the checks are not bound around the tunnel: a bound socket
    /// did not leave on the interface, the core refused the binding, or
    /// there is no interface. Dart makes the fetch itself.
    func testTheControlFetchStaysWithDartWhenTheChecksAreNotAround() {
        let tunnel = FakeTunnel()
        tunnel.isUp = true
        let cases: [(CoreAnswer, Int?)] = [
            (CoreAnswer(ok: true, result: ["bound": true, "aroundTunnel": false], code: nil, message: nil), 5),
            (CoreAnswer(ok: false, result: nil, code: "BAD_REQUEST", message: "no"), 5),
            (CoreAnswer(ok: true, result: ["bound": true, "aroundTunnel": true], code: nil, message: nil), nil),
        ]
        for (bind, interface) in cases {
            let core = FakeCore()
            core.answers["bindChecks"] = bind
            core.answers["reach"] = CoreAnswer(ok: true, result: ["ok": true, "ms": 1], code: nil, message: nil)
            let facts = FakeFacts()
            facts.interface = interface
            let channel = TunnelChannel(tunnel: tunnel, core: core, facts: facts)
            XCTAssertNil(call(channel, "reach", ["urls": ["http://example.net/generate_204"]]))
            XCTAssertTrue(core.params(of: "reach").isEmpty)
        }
    }

    /// The extension's memory readings reach Dart inside tunnelStats.
    func testTunnelStatsCarryTheMemoryReadings() {
        let tunnel = FakeTunnel()
        let channel = TunnelChannel(tunnel: tunnel, core: FakeCore(), facts: FakeFacts())
        tunnel.stats = CoreAnswer(ok: true, result: [
            "bytes_up": 1, "bytes_down": 2,
            "memory": ["footprint_mib": 21.5, "footprint_peak_mib": 24.0, "go_heap_mib": 6.1, "go_heap_peak_mib": 7.2, "goroutines": 140] as [String: Any],
        ], code: nil, message: nil)
        let stats = call(channel, "tunnelStats", nil) as? [String: Any]
        let memory = stats?["memory"] as? [String: Any]
        XCTAssertEqual(memory?["footprint_peak_mib"] as? Double, 24.0)
        XCTAssertEqual(memory?["go_heap_mib"] as? Double, 6.1)
        XCTAssertEqual(memory?["goroutines"] as? Int, 140)
    }

    /// The facts of an ended tunnel reach Dart once each, on the main
    /// thread, and nil when there is none.
    func testTheEndsOfTunnels() {
        let tunnel = FakeTunnel()
        let channel = TunnelChannel(tunnel: tunnel, core: FakeCore(), facts: FakeFacts())
        XCTAssertNil(call(channel, "tunnelEnd", nil))
        XCTAssertNil(call(channel, "tunnelEndAtLaunch", nil))

        var record = TunnelRecord(startId: 1_700_000_000_000, state: TunnelRecord.State.running)
        record.footprintMiB = 47.9
        record.updatedMs = 1_700_000_060_000
        _ = tunnel.flow.changed(to: .connected, record: nil, now: 1_700_000_000_500)
        _ = tunnel.flow.changed(to: .disconnected, record: record, now: 1_700_000_061_000)
        let seen = call(channel, "tunnelEnd", nil) as? [String: Any]
        XCTAssertEqual(seen?["footprint_mib"] as? Double, 47.9)
        XCTAssertEqual(seen?["alive_age_s"] as? Double, 1)
        XCTAssertNil(seen?["ended_ms"], "only a drop found at launch carries its time")
        XCTAssertNil(call(channel, "tunnelEnd", nil))

        // A drop with no record says why.
        _ = tunnel.flow.changed(to: .connected, record: nil, now: 1_700_000_062_000)
        _ = tunnel.flow.changed(to: .disconnected, record: nil, now: 1_700_000_063_000)
        XCTAssertEqual(call(channel, "tunnelEnd", nil) as? [String: String], ["no_record": "unreadable"])
        XCTAssertNil(call(channel, "tunnelEnd", nil))

        let away = TunnelRecord(startId: 1_700_001_000_000, state: TunnelRecord.State.running)
        tunnel.flow.noteLaunch(status: .disconnected, record: away, bootMs: nil)
        tunnel.launchNow = 1_700_001_600_000
        let found = call(channel, "tunnelEndAtLaunch", nil) as? [String: Any]
        XCTAssertEqual(found?["record_state"] as? String, "running")
        XCTAssertEqual(found?["alive_age_s"] as? Double, 600)
        XCTAssertEqual(found?["ended_ms"] as? Int64, 1_700_001_000_000)
        XCTAssertNil(call(channel, "tunnelEndAtLaunch", nil))
        XCTAssertEqual(tunnel.reported.startId, 1_700_000_000_000, "the drop seen while the app ran")
        XCTAssertNil(call(channel, "tunnelEndAtLaunchFiled", nil))
        XCTAssertEqual(tunnel.reported.startId, 1_700_001_000_000)
    }

    /// The verdict rules read vpn_permission; the core's error text never
    /// goes out, because it can name a host.
    func testDiagnostics() {
        let tunnel = FakeTunnel()
        let channel = TunnelChannel(tunnel: tunnel, core: FakeCore(), facts: FakeFacts())
        tunnel.stats = CoreAnswer(ok: true, result: [
            "core": "test", "state": "connected", "core_log": "a line",
            "failure_error": "dial tcp 192.0.2.1:443: refused",
        ], code: nil, message: nil)
        let report = call(channel, "diagnostics", nil) as? [String: Any]
        XCTAssertEqual(report?["vpn_permission"] as? Bool, true)
        XCTAssertEqual(report?["network"] as? String, "wifi")
        XCTAssertEqual(report?["state"] as? String, "connected")
        XCTAssertEqual(report?["core_log"] as? String, "a line")
        XCTAssertNil(report?["failure_error"])
    }
}

// MARK: - The real FortivaCore (its simulator slice)

/// The app's and the extension's paths through the real iOS binary: this
/// proves the cgo link, the toolchain and the iOS build of the core, which
/// the Go tests on the Mac do not.
final class CoreSliceTests: XCTestCase {
    let core = FortivaCoreBridge.shared

    func onBackground<T>(_ work: @escaping () -> T) -> T {
        var out: T?
        let done = expectation(description: "background")
        DispatchQueue.global().async {
            out = work()
            done.fulfill()
        }
        wait(for: [done], timeout: 90)
        return out!
    }

    func initCore(assets: Bool) -> CoreAnswer {
        let state = FileManager.default.temporaryDirectory.appendingPathComponent("fortiva-core-tests")
        var params: [String: Any] = ["process": "tests", "stateDir": state.path, "version": "test"]
        if assets, let plugins = Bundle.main.builtInPlugInsPath {
            // The extension's own resources: the routing data it ships.
            params["assetDir"] = plugins + "/tunnel-ext.appex"
        }
        return core.initialize(params)
    }

    func testTheCoreStartsAndAnswers() {
        let (initAnswer, hello) = onBackground { () -> (CoreAnswer, CoreAnswer) in
            (self.initCore(assets: false), self.core.call("hello", nil))
        }
        XCTAssertTrue(initAnswer.ok, initAnswer.message ?? "")
        XCTAssertTrue(hello.ok, hello.message ?? "")
        XCTAssertEqual(hello.map?["os"] as? String, "ios")
        XCTAssertEqual(hello.map?["protocol"] as? Int, 1)
    }

    func testTheAppsDoorCheck() {
        let (readable, unreadable, detail) = onBackground { () -> (CoreAnswer, CoreAnswer, CoreAnswer) in
            _ = self.initCore(assets: false)
            _ = self.core.call("setNat64", ["ipv4": true, "prefixes": [String]()])
            return (self.core.call("checkLink", ["link": testLink]),
                    self.core.call("checkLink", ["link": "vless://nothing"]),
                    self.core.call("realPingDetail", ["link": testLink]))
        }
        XCTAssertTrue(readable.ok, readable.message ?? "")
        XCTAssertEqual(unreadable.code, "INVALID_LINK")
        // Nothing answers on a documentation address: the check fails with
        // its reason, how long it took, and how a plain connection went.
        let map = detail.map ?? [:]
        XCTAssertEqual(map["ms"] as? Int, -1)
        XCTAssertNotNil(map["error"] as? String)
        XCTAssertNotNil(map["elapsedMs"] as? Int)
        XCTAssertNotNil(map["tcp"] as? String)
    }

    /// The real core's timed check, as Dart asks for it once the backend
    /// turns timed checks on: Android's timeline comes back. Nothing answers
    /// on a documentation address, so the check reads closed at its TCP
    /// connection, and its error names no address.
    func testTheAppsTimedDoorCheckGivesAndroidsTimeline() {
        let link = "vless://00000000-0000-4000-8000-000000000003@192.0.2.3:443?security=none&type=tcp&encryption=none#door"
        let detail = onBackground { () -> CoreAnswer in
            _ = self.initCore(assets: false)
            _ = self.core.call("setNat64", ["ipv4": true, "prefixes": [String]()])
            return self.core.call("realPingDetail", ["link": link, "timeoutMs": 1000, "timed": true])
        }
        XCTAssertTrue(detail.ok, detail.message ?? "")
        let map = detail.map ?? [:]
        XCTAssertEqual(map["ms"] as? Int, -1)
        XCTAssertEqual(map["timed"] as? Bool, true)
        XCTAssertEqual(map["phase"] as? String, "tcp")
        let dials = map["dials"] as? Int ?? 0
        XCTAssertGreaterThanOrEqual(dials, 1)
        XCTAssertEqual(map["dialFails"] as? Int, dials)
        XCTAssertNotNil(map["bootMs"] as? Int)
        XCTAssertNil(map["dialMs"])
        XCTAssertFalse((map["error"] as? String ?? "").contains("192.0.2"), map["error"] as? String ?? "")
    }

    /// The real core's control fetch, as the channel sends it: a site on
    /// this machine that answers 204 passes, nothing answers on a
    /// documentation address, and a request it cannot make is refused.
    func testTheAppsControlFetchInTheCore() throws {
        let site = try LocalSite()
        let port = site.start()
        XCTAssertNotEqual(port, 0, "the local site did not start")
        let local = "http://127.0.0.1:\(port)/generate_204"
        let nowhere = "http://192.0.2.4:9/generate_204"
        let (passed, failed, refused) = onBackground { () -> (CoreAnswer, CoreAnswer, CoreAnswer) in
            _ = self.initCore(assets: false)
            _ = self.core.call("setNat64", ["ipv4": true, "prefixes": [String]()])
            return (self.core.call("reach", ["urls": [nowhere, local], "timeoutMs": 3000, "answer": "204"]),
                    self.core.call("reach", ["urls": [nowhere], "timeoutMs": 1000]),
                    self.core.call("reach", ["urls": ["file:///etc/hosts"]]))
        }
        site.stop()
        XCTAssertTrue(passed.ok, passed.message ?? "")
        XCTAssertEqual(passed.map?["ok"] as? Bool, true)
        XCTAssertEqual(passed.map?["url"] as? String, local)
        XCTAssertTrue(failed.ok, failed.message ?? "")
        XCTAssertEqual(failed.map?["ok"] as? Bool, false)
        XCTAssertNotNil(failed.map?["ms"] as? Int)
        XCTAssertNil(failed.map?["url"])
        XCTAssertEqual(refused.code, "BAD_REQUEST")
    }

    /// The real core takes the check's arguments besides the link. Nothing
    /// answers on a documentation address, so the check fails with its
    /// reason; a parameter it did not know would fail the call instead.
    func testTheAppsDoorCheckTakesTheDoorsOutbound() {
        let outbound = #"{"outbound":{"tag":"proxy","protocol":"vless","settings":{"vnext":[{"address":"192.0.2.2","port":443,"users":[{"id":"00000000-0000-4000-8000-000000000002","encryption":"none"}]}]},"streamSettings":{"network":"tcp","security":"tls","tlsSettings":{"serverName":"example.net"},"sockopt":{"dialerProxy":"fragment"}}}}"#
        let detail = onBackground { () -> CoreAnswer in
            _ = self.initCore(assets: false)
            _ = self.core.call("setNat64", ["ipv4": true, "prefixes": [String]()])
            return self.core.call("realPingDetail", [
                "link": testLink, "doorOutbound": outbound,
                "splitter": "tlshello,10-20,1-2", "timeoutMs": 1000,
            ])
        }
        XCTAssertTrue(detail.ok, detail.message ?? "")
        let map = detail.map ?? [:]
        XCTAssertEqual(map["ms"] as? Int, -1)
        XCTAssertNotNil(map["error"] as? String)
        XCTAssertNotNil(map["elapsedMs"] as? Int)
    }

    /// The extension's call to free memory near iOS's limit (MemoryTrim):
    /// with no tunnel up the core ends nothing and answers in numbers.
    func testTheExtensionsTrimInTheCore() {
        let (trim, wrong) = onBackground { () -> (CoreAnswer, CoreAnswer) in
            _ = self.initCore(assets: false)
            return (self.core.call("trimMemory", nil), self.core.call("trimMemory", ["most": -1]))
        }
        XCTAssertTrue(trim.ok, trim.message ?? "")
        XCTAssertEqual(trim.map?["closed"] as? Int, 0)
        XCTAssertEqual(trim.map?["open"] as? Int, 0)
        var record = TunnelRecord(startId: 1_700_000_000_000, state: TunnelRecord.State.running)
        record.noteTrim(trim.map)
        XCTAssertEqual(record.trims, 1)
        XCTAssertEqual(record.trimClosed, 0)
        XCTAssertEqual(wrong.code, "BAD_REQUEST")
    }

    /// The real core answers the extension's timer call with words and
    /// numbers: with no tunnel up, "down", and a parameter it does not know
    /// is refused. Its cancel, which sleep() sends, finds no check.
    func testTheExtensionsSelfCheckInTheCore() {
        let (online, offline, misspelt) = onBackground { () -> (CoreAnswer, CoreAnswer, CoreAnswer) in
            _ = self.initCore(assets: false)
            return (self.core.call("selfCheck", ["online": true]),
                    self.core.call("selfCheck", ["online": false]),
                    self.core.call("selfCheck", ["onlne": true]))
        }
        XCTAssertFalse(SelfCheckTimer.endCheck(core, on: .global()))
        let cancel = onBackground { self.core.call("selfCheckCancel", nil) }
        XCTAssertTrue(cancel.ok, cancel.message ?? "")
        XCTAssertEqual(cancel.map?["cancelled"] as? Bool, false)
        for answer in [online, offline] {
            XCTAssertTrue(answer.ok, answer.message ?? "")
            XCTAssertEqual(answer.map?["result"] as? String, "down")
            let check = SelfCheckAnswer(answer.map)
            XCTAssertEqual(check?.fetched, false)
            for (key, value) in answer.map ?? [:] {
                if let word = value as? String {
                    XCTAssertNotNil(TunnelRecord.word(word), key)
                } else {
                    XCTAssertTrue(value is NSNumber, key)
                }
            }
        }
        XCTAssertEqual(misspelt.code, "BAD_REQUEST")
    }

    /// What the extension sends for an IPv6-only network whose reading found
    /// no prefix keeps translation on in the real core. The empty list sent
    /// before turned it off.
    func testAGuessedPrefixKeepsTranslationOnInTheCore() {
        var memory = Nat64Memory()
        let guessed = memory.params(ipv6Only: true, read: [])
        let (on, off, back) = onBackground { () -> (CoreAnswer, CoreAnswer, CoreAnswer) in
            _ = self.initCore(assets: false)
            let on = self.core.call("setNat64", guessed)
            let off = self.core.call("setNat64", ["ipv4": false, "prefixes": [String]()])
            return (on, off, self.core.call("setNat64", ["ipv4": true, "prefixes": [String]()]))
        }
        XCTAssertTrue(on.ok, on.message ?? "")
        XCTAssertEqual(on.map?["nat64"] as? Bool, true)
        XCTAssertEqual(off.map?["nat64"] as? Bool, false)
        XCTAssertEqual(back.map?["nat64"] as? Bool, false)
    }

    /// Every resolver text the payload drops, the real core refuses: alone
    /// in a start, it fails the start at its config, the failure the
    /// extension reports as failed:core:config_error. So the payload never
    /// sends one.
    func testTheCoreRefusesEachResolverThePayloadDrops() {
        let refused = PayloadTests.resolverCases.filter { !$0.1 && !$0.0.isEmpty }.map { $0.0 }
        let answers = onBackground { () -> [CoreAnswer] in
            _ = self.initCore(assets: true)
            return refused.map { text in
                let answer = self.core.call("prepare", ["link": testLink, "dns": [text]])
                _ = self.core.call("stop", nil)
                return answer
            }
        }
        XCTAssertEqual(answers.count, refused.count)
        for (text, answer) in zip(refused, answers) {
            XCTAssertTrue(answer.ok, "\(text): \(answer.code ?? "") \(answer.message ?? "")")
            XCTAssertEqual(answer.map?["state"] as? String, "failed", text)
            XCTAssertEqual(StartFailure.fromCore(reason: answer.map?["reason"] as? String), .configError, text)
        }
    }

    /// The extension's start up to the utun, with the request the payload
    /// builds from Dart's connect arguments: the core reads every field,
    /// builds its configuration with the shipped routing data, starts it,
    /// and reports that the connection could not be verified, the failure
    /// the extension turns into failed:core:verify_failed.
    func testTheExtensionsPrepare() throws {
        let payload = try XCTUnwrap(TunnelPayload(arguments: dartConnectArguments()))
        let (initAnswer, prepared, stopped) = onBackground { () -> (CoreAnswer, CoreAnswer, CoreAnswer) in
            let initAnswer = self.initCore(assets: true)
            let prepared = self.core.call("prepare", payload.coreRequest)
            return (initAnswer, prepared, self.core.call("stop", nil))
        }
        XCTAssertTrue(initAnswer.ok, initAnswer.message ?? "")
        XCTAssertEqual(initAnswer.map?["assets"] as? Bool, true)
        XCTAssertTrue(prepared.ok, "\(prepared.code ?? "") \(prepared.message ?? "")")
        XCTAssertEqual(prepared.map?["state"] as? String, "failed")
        XCTAssertEqual(StartFailure.fromCore(reason: prepared.map?["reason"] as? String), .verifyFailed)
        XCTAssertTrue(stopped.ok)
    }
}

// MARK: - The tunnel's own check (design PR 19)

/// The timer the extension calls the core's selfCheck with, as the
/// extension drives it: start once connected, pause in sleep(), resume in
/// wake(), stop with the tunnel. The intervals are cut to fractions of a
/// second; the extension uses SelfCheckTimer.every.
final class SelfCheckTimerTests: XCTestCase {
    let queue = DispatchQueue(label: "self-check-tests")
    let every: TimeInterval = 0.2

    /// Calls made, with the time each began.
    final class Calls {
        private let lock = NSLock()
        private var times: [Date] = []
        var count: Int { lock.lock(); defer { lock.unlock() }; return times.count }
        var all: [Date] { lock.lock(); defer { lock.unlock() }; return times }
        func add() { lock.lock(); times.append(Date()); lock.unlock() }
    }

    func timer(_ calls: Calls, during: (() -> Void)? = nil) -> SelfCheckTimer {
        let timer = SelfCheckTimer(queue: queue, every: every, leeway: .milliseconds(0))
        timer.onFire = {
            calls.add()
            during?()
        }
        return timer
    }

    func pass(_ seconds: TimeInterval) {
        let done = expectation(description: "time passes")
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { done.fulfill() }
        wait(for: [done], timeout: seconds + 5)
    }

    func testItCallsEveryIntervalWhileATunnelIsUp() {
        let calls = Calls()
        let timer = timer(calls)
        timer.start()
        XCTAssertEqual(calls.count, 0, "no call at the start itself")
        pass(every * 3.5)
        XCTAssertGreaterThanOrEqual(calls.count, 2)
        XCTAssertLessThanOrEqual(calls.count, 3)
        timer.stop()
        let stopped = calls.count
        pass(every * 3)
        XCTAssertEqual(calls.count, stopped, "a call after the stop")
        XCTAssertFalse(timer.waiting)
    }

    /// A call that takes long pushes the next one: two calls never begin
    /// closer than the interval plus the call's own time.
    func testTheNextCallIsTimedFromTheEndOfTheLast() {
        let calls = Calls()
        let timer = timer(calls) { Thread.sleep(forTimeInterval: 0.3) }
        timer.start()
        pass(every * 6)
        timer.stop()
        let times = calls.all
        XCTAssertGreaterThanOrEqual(times.count, 2)
        for (a, b) in zip(times, times.dropFirst()) {
            XCTAssertGreaterThanOrEqual(b.timeIntervalSince(a), every + 0.3 - 0.02)
        }
    }

    /// sleep(): the waiting call is dropped and none comes while the phone
    /// sleeps. wake(): the next call comes a whole interval later.
    func testSleepPausesTheCheckAndWakeResumesIt() {
        let calls = Calls()
        let timer = timer(calls)
        timer.start()
        timer.pause()
        XCTAssertFalse(timer.waiting)
        pass(every * 3)
        XCTAssertEqual(calls.count, 0, "a call while asleep")

        let woke = Date()
        timer.resume()
        XCTAssertTrue(timer.waiting)
        pass(every * 1.6)
        timer.stop()
        XCTAssertEqual(calls.count, 1)
        if let first = calls.all.first {
            XCTAssertGreaterThanOrEqual(first.timeIntervalSince(woke), every - 0.02)
        }
    }

    /// Sleep and wake around no tunnel, a wake with no sleep before it, and
    /// a second wake, start nothing and add no second timer.
    func testSleepAndWakeWithoutATunnelDoNothing() {
        let calls = Calls()
        let timer = timer(calls)
        timer.pause()
        timer.resume()
        XCTAssertFalse(timer.waiting, "a wake started a check with no tunnel")
        pass(every * 2)
        XCTAssertEqual(calls.count, 0)

        timer.start()
        timer.resume()
        timer.resume()
        pass(every * 1.5)
        timer.stop()
        XCTAssertEqual(calls.count, 1, "a wake with no sleep before it added a timer")

        // The tunnel stops while the phone sleeps: the wake starts nothing.
        timer.start()
        timer.pause()
        timer.stop()
        timer.resume()
        XCTAssertFalse(timer.waiting)
        pass(every * 2)
        XCTAssertEqual(calls.count, 1)
    }

    /// The phone sleeps and wakes, or the tunnel stops, while a call runs:
    /// at most one next call is timed, and none after a stop.
    func testASleepOrAStopDuringACall() {
        let calls = Calls()
        var timerRef: SelfCheckTimer?
        let timer = timer(calls) {
            if calls.count == 1 {
                timerRef?.pause()
                timerRef?.resume()
            } else if calls.count == 2 {
                timerRef?.stop()
            }
        }
        timerRef = timer
        timer.start()
        pass(every * 2.5)
        XCTAssertEqual(calls.count, 2, "sleep and wake during a call timed more than one next call")
        pass(every * 3)
        XCTAssertEqual(calls.count, 2, "a call after a stop made during a call")
        XCTAssertFalse(timer.waiting)
    }

    /// sleep() before the start, as when it comes during a connect: the
    /// start times no call until the wake, and a stop and a second start
    /// while the phone sleeps time none either.
    func testASleepBeforeTheStartHoldsTheFirstCallUntilTheWake() {
        let calls = Calls()
        let timer = timer(calls)
        timer.pause()
        timer.start()
        XCTAssertFalse(timer.waiting, "the start timed a call while asleep")
        timer.stop()
        timer.start()
        XCTAssertFalse(timer.waiting, "a second start timed a call while asleep")
        pass(every * 2.5)
        XCTAssertEqual(calls.count, 0, "a call while asleep")

        let woke = Date()
        timer.resume()
        XCTAssertTrue(timer.waiting)
        pass(every * 1.6)
        timer.stop()
        XCTAssertEqual(calls.count, 1)
        if let first = calls.all.first {
            XCTAssertGreaterThanOrEqual(first.timeIntervalSince(woke), every - 0.02)
        }
    }

    /// A core whose selfCheck blocks until its selfCheckCancel comes, or
    /// for `holds` seconds.
    final class BlockingCore: CoreCalling {
        let holds: TimeInterval = 5
        let entered = DispatchSemaphore(value: 0)
        private let released = DispatchSemaphore(value: 0)
        private let lock = NSLock()
        private var log: [(method: String, onMain: Bool)] = []
        private var held: TimeInterval = 0

        var methods: [String] { lock.lock(); defer { lock.unlock() }; return log.map { $0.method } }
        var anyOnMain: Bool { lock.lock(); defer { lock.unlock() }; return log.contains { $0.onMain } }
        /// How long the last selfCheck blocked.
        var heldFor: TimeInterval { lock.lock(); defer { lock.unlock() }; return held }

        func initialize(_ params: [String: Any]) -> CoreAnswer {
            CoreAnswer(ok: true, result: [String: Any](), code: nil, message: nil)
        }

        func call(_ method: String, _ params: [String: Any]?) -> CoreAnswer {
            lock.lock()
            log.append((method, Thread.isMainThread))
            lock.unlock()
            switch method {
            case "selfCheck":
                let began = Date()
                entered.signal()
                _ = released.wait(timeout: .now() + holds)
                lock.lock()
                held = Date().timeIntervalSince(began)
                lock.unlock()
                return CoreAnswer(ok: true, result: ["result": "stopped", "checks": 0, "stalls": 0], code: nil, message: nil)
            case "selfCheckCancel":
                released.signal()
                return CoreAnswer(ok: true, result: ["cancelled": true], code: nil, message: nil)
            default:
                return CoreAnswer(ok: true, result: nil, code: nil, message: nil)
            }
        }

        func attachTun(_ fd: Int32) -> CoreAnswer {
            CoreAnswer(ok: true, result: nil, code: nil, message: nil)
        }
    }

    /// sleep() while the core's selfCheck runs, as the extension wires it:
    /// the pause sends selfCheckCancel off the main thread, the check ends
    /// at once, and no call follows until the wake.
    func testASleepDuringACheckEndsItInTheCore() {
        let core = BlockingCore()
        let cancels = DispatchQueue(label: "self-check-tests.cancels", attributes: .concurrent)
        var ended: [Bool] = []
        let timer = SelfCheckTimer(queue: queue, every: every, leeway: .milliseconds(0))
        timer.onFire = { _ = core.call("selfCheck", ["online": true]) }
        timer.onCancel = { ended.append(SelfCheckTimer.endCheck(core, on: cancels)) }
        timer.start()
        XCTAssertEqual(core.entered.wait(timeout: .now() + every * 10), .success, "no check began")

        // XCTest runs this on the main thread, which FortivaCore refuses:
        // the cancel must still reach the core.
        timer.pause()
        XCTAssertEqual(ended, [true], "the pause did not end the check under way")
        XCTAssertEqual(core.methods, ["selfCheck", "selfCheckCancel"])
        XCTAssertFalse(core.anyOnMain)
        queue.sync {}
        XCTAssertLessThan(core.heldFor, 1, "the check ran on after the pause")
        XCTAssertFalse(timer.waiting)
        pass(every * 2.5)
        XCTAssertEqual(core.methods, ["selfCheck", "selfCheckCancel"], "a call while asleep")

        // A pause with no call under way sends nothing.
        timer.resume()
        timer.pause()
        XCTAssertEqual(ended, [true])
        XCTAssertEqual(core.methods, ["selfCheck", "selfCheckCancel"])
        timer.stop()
    }

    /// The cancel waits for the core a bounded time: a core that does not
    /// answer leaves the pause after `wait`, reporting no check ended.
    func testTheCancelWaitsForTheCoreABoundedTime() {
        final class SlowCore: CoreCalling {
            func initialize(_ params: [String: Any]) -> CoreAnswer { CoreAnswer(ok: true, result: nil, code: nil, message: nil) }
            func call(_ method: String, _ params: [String: Any]?) -> CoreAnswer {
                Thread.sleep(forTimeInterval: 1)
                return CoreAnswer(ok: true, result: ["cancelled": true], code: nil, message: nil)
            }
            func attachTun(_ fd: Int32) -> CoreAnswer { CoreAnswer(ok: true, result: nil, code: nil, message: nil) }
        }
        let began = Date()
        XCTAssertFalse(SelfCheckTimer.endCheck(SlowCore(), on: .global(), wait: 0.1))
        XCTAssertLessThan(Date().timeIntervalSince(began), 0.8)

        // No check under way: the core answers false.
        let idle = FakeCore()
        idle.answers["selfCheckCancel"] = CoreAnswer(ok: true, result: ["cancelled": false], code: nil, message: nil)
        XCTAssertFalse(SelfCheckTimer.endCheck(idle, on: .global()))
        XCTAssertEqual(idle.methods, ["selfCheckCancel"])
    }

    func testTheExtensionsIntervalIsTheCoresLeastGap() {
        // windows/core/internal/engine: SelfCheckEvery is 5 minutes.
        XCTAssertEqual(SelfCheckTimer.every, 300)
    }
}

final class SelfCheckRecordTests: XCTestCase {
    func testOnlyACheckThatFetchedChangesTheRecord() throws {
        var record = TunnelRecord(startId: 1_700_000_000_000, state: TunnelRecord.State.running)
        for word in ["early", "app", "offline", "idle", "carrying", "stopped", "down", "busy"] {
            let answer = try XCTUnwrap(SelfCheckAnswer(["result": word, "checks": 0, "stalls": 0]))
            XCTAssertFalse(answer.fetched, word)
            XCTAssertFalse(record.noteSelfCheck(answer, nowMs: 1), word)
        }
        XCTAssertNil(record.selfCheck)

        let stalled = try XCTUnwrap(SelfCheckAnswer([
            "result": "stalled", "checks": 3, "stalls": 2, "tries": 3, "kicked": true,
            "up": 4096, "down": 0, "failed": 3, "ms": 20000,
        ]))
        XCTAssertTrue(record.noteSelfCheck(stalled, nowMs: 1_700_000_300_000))
        XCTAssertEqual(record.selfCheck, "stalled")
        XCTAssertEqual(record.selfCheckMs, 1_700_000_300_000)
        XCTAssertEqual(record.selfChecks, 3)
        XCTAssertEqual(record.selfStalls, 2)
        XCTAssertEqual(stalled.tries, 3)
        XCTAssertTrue(stalled.kicked)

        let passed = try XCTUnwrap(SelfCheckAnswer(["result": "passed", "checks": 4, "stalls": 2, "tries": 1]))
        XCTAssertTrue(record.noteSelfCheck(passed, nowMs: 1_700_000_600_000))
        XCTAssertEqual(record.selfCheck, "passed")
        XCTAssertEqual(record.selfChecks, 4)
        XCTAssertEqual(record.selfStalls, 2)
    }

    func testAnAnswerThatIsNotAWordIsRefused() {
        XCTAssertNil(SelfCheckAnswer(nil))
        XCTAssertNil(SelfCheckAnswer(["checks": 1]))
        XCTAssertNil(SelfCheckAnswer(["result": "Stalled at 192.0.2.1"]))
        XCTAssertNil(SelfCheckAnswer(["result": testLink]))
    }

    /// The check's facts reach state.json under snake_case keys, as words
    /// and numbers, and come back; a result that is not a word does not.
    func testTheChecksFactsAreKeptInTheRecord() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("state.json")

        var record = TunnelRecord(startId: 1_700_000_000_000, state: TunnelRecord.State.running)
        record.selfCheck = "stalled"
        record.selfCheckMs = 1_700_000_300_000
        record.selfChecks = 2
        record.selfStalls = 1
        XCTAssertTrue(TunnelRecordStore.write(record, to: url))
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual(object["self_check"] as? String, "stalled")
        XCTAssertEqual(object["self_check_ms"] as? Int64, 1_700_000_300_000)
        XCTAssertEqual(object["self_checks"] as? Int, 2)
        XCTAssertEqual(object["self_stalls"] as? Int, 1)
        let back = try XCTUnwrap(TunnelRecordStore.read(from: url))
        XCTAssertEqual(back.selfCheck, "stalled")
        XCTAssertEqual(back.selfChecks, 2)

        record.selfCheck = "Stalled at 192.0.2.1"
        XCTAssertTrue(TunnelRecordStore.write(record, to: url))
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(text.contains("192.0.2.1"))
        XCTAssertNil(TunnelRecordStore.read(from: url)?.selfCheck)
    }
}

// MARK: - Logging without credentials (design section 2.18)

final class LoggingTests: XCTestCase {
    /// What may follow %{public}: a whole number or a decimal, such as the
    /// footprint in MiB or iOS's stop reason. A string or an object (%@, %s)
    /// could carry a link, a host or an address, so it never may.
    static let publicNumber = "%\\{public\\}(?:\\.[0-9])?(?:l{0,2}[diu]|f)"

    /// No Swift of the app or the extension logs a word or an object in
    /// public, or uses NSLog or print, which iOS keeps unredacted. Numbers
    /// may be public (ios/device-kit reads them).
    func testNoSwiftLogsAValue() throws {
        let ios = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        var checked = 0
        for folder in ["Runner", "Shared", "tunnel-ext"] {
            let url = ios.appendingPathComponent(folder)
            let files = try FileManager.default.contentsOfDirectory(atPath: url.path).filter { $0.hasSuffix(".swift") }
            for file in files {
                let text = try String(contentsOf: url.appendingPathComponent(file), encoding: .utf8)
                checked += 1
                let numbersRemoved = text.replacingOccurrences(of: Self.publicNumber, with: "", options: .regularExpression)
                XCTAssertFalse(numbersRemoved.contains("%{public}"), "\(file) logs a word or an object in public")
                // A call, not a name that ends in one (readFootprint).
                for call in ["NSLog", "print", "debugPrint", "dump"] {
                    XCTAssertNil(text.range(of: "(?<![A-Za-z0-9_])\(call)\\(", options: .regularExpression),
                                 "\(file) uses \(call)")
                }
            }
        }
        XCTAssertGreaterThanOrEqual(checked, 9)
    }

    /// The check above lets a public number through and nothing else.
    func testOnlyANumberMayBePublic() {
        func left(_ format: String) -> Bool {
            format.replacingOccurrences(of: Self.publicNumber, with: "", options: .regularExpression)
                .contains("%{public}")
        }
        for number in ["%{public}d", "%{public}ld", "%{public}lld", "%{public}u", "%{public}.1f", "%{public}f"] {
            XCTAssertFalse(left("footprint \(number) MiB"), number)
        }
        for word in ["%{public}@", "%{public}s", "%{public}x", "%{public}{bool}d", "%{public}"] {
            XCTAssertTrue(left("value \(word)"), word)
        }
    }
}

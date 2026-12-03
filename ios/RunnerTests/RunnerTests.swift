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
                                   "doorOutbounds", "ownDoors", "moveBackEverySec", "sessionSampleMs",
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
        XCTAssertNil(ends.takeSeen(), "no record, no facts")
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
        XCTAssertNil(stopped.takeSeen())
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
    func record(_ state: String, stopCode: Int? = nil) -> TunnelRecord {
        var record = TunnelRecord(startId: 1_700_000_000_000, state: state)
        record.stopCode = stopCode
        if let code = stopCode { record.stopReason = StopReason.word(rawValue: code) }
        return record
    }

    func testOnlyAStartTheAppMadeTurnsItOn() {
        XCTAssertEqual(OnDemand.wanted(after: .appStartConnected), true)
        XCTAssertEqual(OnDemand.event(for: .connected, record: nil, appStart: true, appStopping: false, wasUp: false),
                       .appStartConnected)
        // A start iOS made on demand, or the person in Settings: left as it is.
        XCTAssertNil(OnDemand.event(for: .connected, record: nil, appStart: false, appStopping: false, wasUp: false))
        for status in [NEVPNStatus.connecting, .reasserting, .disconnecting] {
            XCTAssertNil(OnDemand.event(for: status, record: nil, appStart: true, appStopping: false, wasUp: true))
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
                                    wasUp: true))
    }

    /// The person turned the VPN off in Settings (iOS's userInitiated, 1),
    /// with the app running or found at the next launch: off.
    func testTheSwitchInSettingsTurnsItOff() {
        let settings = record("stopped", stopCode: 1)
        let event = OnDemand.event(for: .disconnected, record: settings, appStart: false, appStopping: false,
                                   wasUp: true)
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
                                      appStopping: false, wasUp: true), .endedWithoutStop)
        XCTAssertEqual(OnDemand.event(for: .invalid, record: nil, appStart: false, appStopping: false, wasUp: true),
                       .endedWithoutStop)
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
                                      wasUp: false), .outsideStartFailed)
        XCTAssertEqual(OnDemand.wanted(after: .outsideStartFailed), false)
        XCTAssertNil(OnDemand.event(for: .disconnected, record: failed, appStart: true, appStopping: false,
                                    wasUp: false))
        XCTAssertEqual(OnDemand.launchEvent(status: .invalid, record: failed, enabled: true), .outsideStartFailed)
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
    /// Android's shape: nil without headers; the status, the bytes and the
    /// time since the headers otherwise.
    func testTheAnswersShape() {
        let headers = Date(timeIntervalSince1970: 100)
        XCTAssertNil(ThroughputSample.result(status: 200, bytes: 10, headersAt: nil, now: headers))
        let ok = ThroughputSample.result(status: 200, bytes: 65_536, headersAt: headers, now: headers.addingTimeInterval(1.5))
        XCTAssertEqual(ok?["status"] as? Int, 200)
        XCTAssertEqual(ok?["bytes"] as? Int, 65_536)
        XCTAssertEqual(ok?["ms"] as? Int, 1500)
        let refused = ThroughputSample.result(status: 403, bytes: 0, headersAt: headers, now: headers)
        XCTAssertEqual(refused?["status"] as? Int, 403)
        XCTAssertEqual(refused?["ms"] as? Int, 1, "never 0 ms, which Dart reads as no reading")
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
        XCTAssertEqual(call(channel, "takeSlot", nil) as? Bool, false)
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

    /// The real core answers the extension's timer call with words and
    /// numbers: with no tunnel up, "down", and a parameter it does not know
    /// is refused.
    func testTheExtensionsSelfCheckInTheCore() {
        let (online, offline, misspelt) = onBackground { () -> (CoreAnswer, CoreAnswer, CoreAnswer) in
            _ = self.initCore(assets: false)
            return (self.core.call("selfCheck", ["online": true]),
                    self.core.call("selfCheck", ["online": false]),
                    self.core.call("selfCheck", ["onlne": true]))
        }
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

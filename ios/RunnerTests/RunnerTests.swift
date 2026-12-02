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

final class FakeTunnel: TunnelControlling {
    var isUp = false
    var connected: [TunnelPayload] = []
    var stats: CoreAnswer?

    func connect(_ payload: TunnelPayload, completion: @escaping (FlutterError?) -> Void) {
        connected.append(payload)
        completion(nil)
    }

    func disconnect(completion: @escaping () -> Void) { completion() }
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

    /// The parts of the connect that name a door.
    let doorParts = [testLink, testAlternate, "192.0.2.1", "198.51.100.1", "00000000-0000-4000-8000-000000000001"]

    func testTheLinkIsTakenOutAndTheConfigurationStaysOurs() throws {
        let manager = try savedByAConnect()
        let before = try XCTUnwrap(manager.protocolConfiguration as? NETunnelProviderProtocol)
        XCTAssertEqual(TunnelPayload(providerConfiguration: before.providerConfiguration)?.link, testLink)

        XCTAssertTrue(TunnelManager.removePayload(from: manager))

        let config = try XCTUnwrap(manager.protocolConfiguration as? NETunnelProviderProtocol)
        XCTAssertNil(config.providerConfiguration)
        // What the extension reads at a start: nothing, so a start from
        // Settings fails rather than dial the old door.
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
        // The local networks enter too: no excluded route, no door route.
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

    /// Two launches, as TunnelManager.start makes them: the line from
    /// initialLine, then the start id reportedAtLaunch keeps.
    func launch(_ status: NEVPNStatus, _ record: TunnelRecord?, reported: inout Int64?) -> String {
        var tracker = StatusTracker()
        let line = tracker.initialLine(status: status, record: record, reportedStartId: reported)
        if let startId = StatusTracker.reportedAtLaunch(status: status, record: record) { reported = startId }
        return line
    }

    /// Connected at one launch, then ended by iOS while the app was closed:
    /// the next launch reports the kill.
    func testAKillAfterALaunchWhileConnectedIsReported() {
        let running = record("running")
        for up in [NEVPNStatus.connected, .reasserting, .connecting, .disconnecting] {
            var reported: Int64?
            _ = launch(up, running, reported: &reported)
            XCTAssertNil(reported, "\(up.rawValue)")
            XCTAssertEqual(launch(.disconnected, running, reported: &reported), "disconnected:killed")
            // Reported once: the launch after that says only disconnected.
            XCTAssertEqual(reported, now)
            XCTAssertEqual(launch(.disconnected, running, reported: &reported), "disconnected")
        }
        // A record that ended with a stop is reported at the launch that
        // finds the tunnel down.
        var reported: Int64?
        XCTAssertEqual(launch(.invalid, record("stopped", stop: "revoked"), reported: &reported), "disconnected")
        XCTAssertEqual(reported, now)
        XCTAssertEqual(launch(.disconnected, nil, reported: &reported), "disconnected")
        XCTAssertEqual(reported, now)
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
    /// IPv4 door addresses: through the last prefix read, or the well-known
    /// one when none was read.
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
        for missing in ["connectPsiphon", "forgetPsiphon", "realPingConfig", "testConnection", "localSocks"] {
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

    /// While our tunnel is up the app's door checks are bound to the
    /// phone's own interface and read that network's NAT64 facts; once it
    /// is down they are unbound. The core hears of the interface only when
    /// it changes (design PR 13).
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
    /// the checks go through the tunnel, which refuses IPv6, so the core is
    /// told the network has IPv4.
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

    /// checksAroundTunnel is true only while our tunnel is up, the checks
    /// are bound, and the core found a bound socket leaving on the
    /// interface; it binds afresh to ask.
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
    /// builds the door group with the shipped routing data, starts it, and
    /// reports that no door answered, the failure the extension turns into
    /// failed:core:verify_failed.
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

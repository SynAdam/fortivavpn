// Connect On Demand in our configuration, as the extension sets it: off at
// a stop the person made outside the app, on at a start made outside the
// app. Compiled into the app and the extension, so the app's tests drive
// each step with their own load and save.

import Foundation
import NetworkExtension

/// Sets Connect On Demand in our configuration. The app saves it around
/// its own starts and stops (OnDemand in TunnelManager). The extension
/// saves it only for starts and stops the app did not make, because iOS
/// does not run the app then:
///
/// - A stop the person made (the switch in Settings > VPN, Control Center,
///   Shortcuts) only pauses Connect On Demand, and on iOS 27 the pause ends
///   at once: the tunnel going down is a network change for iOS, which
///   resets Connect On Demand, and the next request of any app starts the
///   tunnel again in under half a second (the iPhone test of 2.5.0 on
///   2026-12-06, L7 in ios/DEVICE-TESTS.md). So the extension turns it off
///   before the stop ends (StopReason.turnsOnDemandOff).
/// - After such a stop it is off, and a start from the same places would
///   leave the tunnel with nothing to bring it back after a lost network
///   or an end for memory. So the extension turns it on once a start the
///   app did not make is connected (StartSource), as the app does after
///   its own.
///
/// Apple's forum answers of 2019 to 2023 say the configuration API does
/// not work in a provider. It does from iOS 17, which the app requires:
/// DuckDuckGo VPN has saved it from its extension since 2024, and the
/// iPhone test above saw the save reach iOS 40 ms after the stop.
enum OnDemandSwitch {
    /// What one save did. The extension writes a fixed line for each.
    enum Outcome: Equatable {
        /// Saved as asked.
        case changed
        /// It was so already, and nothing was saved.
        case alreadySet
        /// No configuration of ours is saved.
        case noConfiguration
        /// The start or stop it was for is over (a newer one came, or the
        /// stop ended before the load answered), and nothing was saved.
        case notCurrent
        /// iOS's error code of the load or the save.
        case loadFailed(code: Int)
        case saveFailed(code: Int)
    }

    /// Loads the configurations, and saves ours with Connect On Demand set
    /// to `on` unless it is so already. `isCurrent` is asked just before
    /// the save, so a load that answers late saves nothing over a newer
    /// decision. `done` is called once, with what happened.
    static func set(_ on: Bool,
                    load: (@escaping ([NETunnelProviderManager]?, Error?) -> Void) -> Void,
                    save: @escaping (NETunnelProviderManager, @escaping (Error?) -> Void) -> Void,
                    isCurrent: @escaping () -> Bool,
                    done: @escaping (Outcome) -> Void) {
        load { managers, error in
            if let error = error { return done(.loadFailed(code: (error as NSError).code)) }
            guard let ours = managers?.first(where: { TunnelIds.isOurs($0) }) else {
                return done(.noConfiguration)
            }
            guard differs(ours, from: on) else { return done(.alreadySet) }
            guard isCurrent() else { return done(.notCurrent) }
            apply(ours, on: on)
            save(ours) { error in
                if let error = error { return done(.saveFailed(code: (error as NSError).code)) }
                done(.changed)
            }
        }
    }

    /// Whether `manager` is not as `apply(_:on:)` would leave it.
    static func differs(_ manager: NEVPNManager, from on: Bool) -> Bool {
        if manager.isOnDemandEnabled != on { return true }
        guard on else { return false }
        let rules = manager.onDemandRules ?? []
        return rules.count != 1 || !(rules[0] is NEOnDemandRuleConnect) || rules[0].interfaceTypeMatch != .any
    }

    /// Sets the switch, and the one rule: connect on any network.
    static func apply(_ manager: NEVPNManager, on: Bool) {
        let rule = NEOnDemandRuleConnect()
        rule.interfaceTypeMatch = .any
        manager.onDemandRules = [rule]
        manager.isOnDemandEnabled = on
    }
}

/// Runs the extension's Connect On Demand saves one at a time, in the
/// order they were asked for. A start's save checks its turn before it
/// saves, and a stop can come right after that check. The stop's load then
/// waits here until that save has answered, so it reads Connect On Demand
/// as on and saves it off. Without the wait it could read off, save
/// nothing, and the start's save would leave it on after the stop.
final class OnDemandLine {
    private let queue = DispatchQueue(label: "com.example.fortivavpn.on-demand")
    /// How long one save may hold the line, so a load that never answers
    /// does not stop the saves after it.
    private let limit: TimeInterval

    init(limit: TimeInterval = 5) {
        self.limit = limit
    }

    /// Runs `job` once each job before it has called its `finished`, or
    /// held the line for `limit`. The line's queue waits while `job` runs,
    /// so `job` gets its answers on another queue, as NetworkExtension's
    /// come on the main thread.
    func run(_ job: @escaping (_ finished: @escaping () -> Void) -> Void) {
        let limit = self.limit
        queue.async {
            let answered = DispatchSemaphore(value: 0)
            job { answered.signal() }
            _ = answered.wait(timeout: .now() + limit)
        }
    }
}

/// Who made a start, as the extension reads it from the start's options.
enum StartSource {
    /// The key the app puts in the options of every start it makes
    /// (NetworkExtensionSystem.startTunnel). iOS's own starts carry no
    /// options (the switch in Settings, Control Center, Shortcuts) or
    /// `is-on-demand` (Connect On Demand). Apple documents neither, so the
    /// extension reads only the app's key.
    static let appKey = "fortiva-app-start"

    /// The options of a start the app makes.
    static let appOptions: [String: NSObject] = [appKey: NSNumber(value: true)]

    /// Whether the extension turns Connect On Demand on once this start is
    /// connected: any start the app did not make. The app turns it on after
    /// its own, and a save from the extension then would race the app's.
    /// A start Connect On Demand made finds it on, and saves nothing.
    static func turnsOnDemandOn(options: [String: NSObject]?) -> Bool {
        (options?[appKey] as? NSNumber)?.boolValue != true
    }
}

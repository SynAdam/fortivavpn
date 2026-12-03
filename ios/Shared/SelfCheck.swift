// The timer of the core's selfCheck call, and what the extension keeps of
// its answers (design PR 19). The core decides what a check does
// (windows/core/internal/engine/selfcheck.go); the extension only calls it
// every five minutes while a tunnel is up and the phone is awake. Compiled
// into the app and the extension, so the app's tests run it.

import Foundation

/// Calls `onFire` on `queue` every `every` seconds while it is started and
/// not paused. The next call is timed from the end of the last one, so two
/// calls are never closer than `every`, however long a call takes. A pause
/// (the phone goes to sleep) drops the call that was waiting, and a resume
/// (the phone wakes) times the next one from the resume.
final class SelfCheckTimer {
    /// The core's SelfCheckEvery: the core answers "early" to a call that
    /// comes sooner.
    static let every: TimeInterval = 300
    /// How late iOS may fire the timer, so it can fire it with other work
    /// and wake the phone less often.
    static let leeway = DispatchTimeInterval.seconds(30)

    private let queue: DispatchQueue
    private let every: TimeInterval
    private let leeway: DispatchTimeInterval

    private let lock = NSLock()
    private var fire: (() -> Void)?
    private var source: DispatchSourceTimer?
    private var started = false
    private var paused = false
    /// Moved on by every schedule, so a call that ends after a stop, a
    /// pause or a newer schedule does not schedule another.
    private var generation = 0

    init(queue: DispatchQueue,
         every: TimeInterval = SelfCheckTimer.every,
         leeway: DispatchTimeInterval = SelfCheckTimer.leeway) {
        self.queue = queue
        self.every = every
        self.leeway = leeway
    }

    /// What each call runs, on `queue`. Nil runs nothing.
    var onFire: (() -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return fire
        }
        set {
            lock.lock()
            fire = newValue
            lock.unlock()
        }
    }

    deinit { source?.cancel() }

    /// A tunnel is up: the first call comes `every` from now.
    func start() {
        lock.lock()
        defer { lock.unlock() }
        started = true
        paused = false
        scheduleLocked()
    }

    /// The tunnel is down: no more calls.
    func stop() {
        lock.lock()
        defer { lock.unlock() }
        started = false
        paused = false
        cancelLocked()
    }

    /// The phone goes to sleep: the waiting call is dropped.
    func pause() {
        lock.lock()
        defer { lock.unlock() }
        guard started else { return }
        paused = true
        cancelLocked()
    }

    /// The phone woke: the next call comes `every` from now.
    func resume() {
        lock.lock()
        defer { lock.unlock() }
        guard started, paused else { return }
        paused = false
        scheduleLocked()
    }

    /// Whether a call is waiting. For the tests.
    var waiting: Bool {
        lock.lock()
        defer { lock.unlock() }
        return source != nil
    }

    private func scheduleLocked() {
        cancelLocked()
        generation += 1
        let mine = generation
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + every, repeating: .never, leeway: leeway)
        timer.setEventHandler { [weak self] in self?.tick(mine) }
        source = timer
        timer.resume()
    }

    private func cancelLocked() {
        source?.cancel()
        source = nil
    }

    private func tick(_ mine: Int) {
        lock.lock()
        guard started, !paused, mine == generation else {
            lock.unlock()
            return
        }
        source = nil
        let call = fire
        lock.unlock()
        call?()
        lock.lock()
        defer { lock.unlock() }
        if started, !paused, mine == generation {
            scheduleLocked()
        }
    }
}

/// What the core's selfCheck answered, as the record keeps it: its result
/// word, and the counts of the checks that fetched and of the stalls among
/// them, for this tunnel.
struct SelfCheckAnswer: Equatable {
    let result: String
    let checks: Int
    let stalls: Int
    let tries: Int
    let kicked: Bool

    /// The results of a check that fetched through the door.
    static let passed = "passed"
    static let stalled = "stalled"

    init?(_ map: [String: Any]?) {
        guard let map = map, let result = map["result"] as? String, let word = TunnelRecord.word(result) else {
            return nil
        }
        self.result = word
        checks = (map["checks"] as? NSNumber)?.intValue ?? 0
        stalls = (map["stalls"] as? NSNumber)?.intValue ?? 0
        tries = (map["tries"] as? NSNumber)?.intValue ?? 0
        kicked = (map["kicked"] as? Bool) ?? false
    }

    /// Whether the check fetched through the door, which is what the record
    /// and the lines keep.
    var fetched: Bool { result == Self.passed || result == Self.stalled }
}

extension TunnelRecord {
    /// Takes a selfCheck answer made at `nowMs`. Answers whether the record
    /// changed: only a check that fetched changes it.
    @discardableResult
    mutating func noteSelfCheck(_ answer: SelfCheckAnswer, nowMs: Int64) -> Bool {
        guard answer.fetched else { return false }
        selfCheck = answer.result
        selfCheckMs = nowMs
        selfChecks = answer.checks
        selfStalls = answer.stalls
        return true
    }
}

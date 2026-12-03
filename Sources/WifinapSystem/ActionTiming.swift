import Foundation

/// Time limits for the switch calls (2 s from `WillSleep` to the acknowledgement).
enum TimeBudget {
    /// Longest wait for any adapter call.
    static let adapterLimit: TimeInterval = 2
    /// `muteAll`, all devices together, with or without `WillSleep`.
    static let muteLimit: TimeInterval = 0.3
    /// `setWiFi(false)` after `WillSleep` has arrived.
    static let wifiOffAfterWillSleep: TimeInterval = 0.7
    /// Each radio read of the hand-switch check. Reads normally take tens of milliseconds
    /// (measured); the check must not hold up a queued lid-open or wake, so both reads together
    /// stay near 1 s.
    static let handCheckReadLimit: TimeInterval = 0.5
    /// Deadline for the `WillSleep` acknowledgement.
    static let sleepDeadline: TimeInterval = 2
    /// Bluetooth "off" must end this long before the deadline.
    static let bluetoothMargin: TimeInterval = 0.1
    static let bluetoothMinimum: TimeInterval = 0.9
    // `bluetoothLimit` is the whole budget for one Bluetooth switch. `switchBluetooth` first reads
    // the permission and takes that time off this limit (floor 0.1 s), so the switch itself
    // can get less than `bluetoothMinimum`.

    /// `sinceWillSleep` is `nil` without a `WillSleep` (clamshell, Dark Wake).
    static func wifiLimit(switchingOn: Bool, sinceWillSleep: TimeInterval?) -> TimeInterval {
        guard !switchingOn, sinceWillSleep != nil else { return adapterLimit }
        return wifiOffAfterWillSleep
    }

    static func bluetoothLimit(switchingOn: Bool, sinceWillSleep: TimeInterval?) -> TimeInterval {
        guard !switchingOn, let since = sinceWillSleep else { return adapterLimit }
        return max(bluetoothMinimum, sleepDeadline - bluetoothMargin - since)
    }
}

/// Once-only hand-over between the helper thread and the timer.
private final class Gate<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    private let continuation: CheckedContinuation<T?, Never>

    init(_ continuation: CheckedContinuation<T?, Never>) {
        self.continuation = continuation
    }

    /// `true` when this call delivered the result.
    func finish(_ value: T?) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        continuation.resume(returning: value)
        return true
    }
}

/// Runs a blocking call on a helper thread and waits at most `limit`. `nil` on timeout; the
/// call then finishes on its helper thread and `late` receives its result. Never blocks the caller's thread.
func timedCall<T: Sendable>(limit: TimeInterval, late: (@Sendable (T) -> Void)? = nil,
                            _ body: @escaping @Sendable () -> T) async -> T? {
    await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
        let gate = Gate<T>(continuation)
        DispatchQueue.global().async {
            let value = body()
            if !gate.finish(value) { late?(value) }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + limit) {
            _ = gate.finish(nil)
        }
    }
}

/// Runs a blocking call that has its own time limit on a helper thread, without blocking the caller's thread.
func offload<T: Sendable>(_ body: @escaping @Sendable () -> T) async -> T {
    await withCheckedContinuation { (continuation: CheckedContinuation<T, Never>) in
        DispatchQueue.global().async { continuation.resume(returning: body()) }
    }
}

import Foundation

/// Whether a wake is one of the regular ones that cannot be switched off.
/// The verdict is computed when needed and never stored.
public enum WakeKind: Sendable, Equatable {
    case usual
    case unusual

    /// Wake type words as macOS reports them; they are stored as they are in `sleep.json`
    /// and shown in `status`, so they are strings and not an enum.
    public static let noType = "-"
    public static let hidActivity = "HID Activity"
    public static let maintenance = "Maintenance"
    public static let notification = "Notification"
    public static let userActivityAssertion = "UserActivity Assertion"

    /// A wake is usual if any rule matches. The list is the one place that decides.
    /// Measured on Apple silicon (macOS 15); on other Macs more wakes show as unusual.
    static let usualRules: [@Sendable (_ reason: String, _ type: String) -> Bool] = [
        // The low-power processor wakes the Mac about every 65 minutes. Once the wake
        // turns into a full wake (type changes), it is no longer this one.
        { reason, type in reason.contains("spu_queue_overflow_ep40") && type == noType },
        // Scheduled system maintenance; without a sender the line is not actionable.
        { _, type in type == maintenance },
        // Closing the lid of a Mac that is already asleep wakes it for a moment.
        { reason, type in hasLidWord(reason) && type == hidActivity },
    ]

    public static func classify(reason: String, type: String) -> WakeKind {
        usualRules.contains { $0(reason, type) } ? .usual : .unusual
    }

    public static func classify(_ wake: WakeRecord) -> WakeKind {
        classify(reason: wake.reason, type: wake.type)
    }

    /// Closed lid: does this wake mean the user is there? The `HID Activity` wake
    /// caused by closing the lid (reason with the word `lid`) does not.
    public static func endsSleepWithClosedLid(reason: String, type: String) -> Bool {
        type == userActivityAssertion || (type == hidActivity && !hasLidWord(reason))
    }

    /// Does a wake end the sleep? Always with the lid open (`nil`, a Mac without a lid, counts as
    /// open); with the lid closed only by `endsSleepWithClosedLid`, and not without a reading.
    public static func endsSleep(lidClosed: Bool?, reading: WakeReading?) -> Bool {
        guard lidClosed == true else { return true }
        return reading.map { endsSleepWithClosedLid(reason: $0.reason, type: $0.type) } ?? false
    }

    /// Kinds seen with a closed lid that are understood; anything else gets a notice line.
    static func isKnownClosedLidKind(_ r: WakeReading) -> Bool {
        switch r.type {
        case notification, maintenance, noType: return true
        case hidActivity: return hasLidWord(r.reason)
        default: return false
        }
    }

    /// The reason has the word `lid` between spaces (`lidX` and `Lid` do not count).
    static func hasLidWord(_ reason: String) -> Bool {
        reason.split(separator: " ").contains("lid")
    }
}

import Foundation

/// What to do with an open sleep phase found in the file when the service starts.
public enum SleepResume: Equatable, Sendable {
    /// The phase cannot be trusted; the reason goes into the log line.
    case drop(reason: String)
    /// The sleep may still be going on: continue it, marked as incomplete.
    case resume

    static let restarted = "the Mac restarted since it began"
    static let endedUnseen = "the sleep ended while the service was not running"

    /// Decides in this order: a restart since the phase began (`bootTime` newer than `start`)
    /// drops it; an open lid, or a closed lid with a wake that ends the sleep, drops it (the end
    /// was missed); anything else resumes. A missing boot time skips the first check, a missing
    /// reading with a closed lid resumes. `lidClosed == nil` (no lid) counts as open.
    public static func decide(phase: SleepRecord, bootTime: Date?, lidClosed: Bool?,
                              reading: WakeReading?) -> SleepResume {
        if let bootTime, bootTime > phase.start { return .drop(reason: restarted) }
        return WakeKind.endsSleep(lidClosed: lidClosed, reading: reading) ? .drop(reason: endedUnseen) : .resume
    }
}

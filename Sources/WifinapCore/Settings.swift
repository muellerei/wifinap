import Foundation

/// Whether switching off is paused (`wifinap pause`). Restoring never looks at it.
public enum Pause: Sendable, Equatable {
    case none
    /// Over once the clock reaches the date; compared at each event, no timer.
    case until(Date)
    case untilResume

    public func isActive(at now: Date) -> Bool {
        switch self {
        case .none: false
        case .until(let end): now < end
        case .untilResume: true
        }
    }
}

public struct Settings: Sendable, Equatable {
    /// Closing the lid with an external display and `causesSleep == false` switches nothing.
    public var exemptClamshell: Bool
    /// Opening the lid leaves the sound as it is.
    public var keepMuted: Bool
    /// Closing the lid on mains power switches nothing (`WillSleep` on mains neither).
    public var onlyOnBattery: Bool
    /// Set by `pause` and `resume` only; not a `wifinap config` key (those are true/false).
    public var pause: Pause

    public init(exemptClamshell: Bool = false, keepMuted: Bool = false, onlyOnBattery: Bool = false,
                pause: Pause = .none) {
        self.exemptClamshell = exemptClamshell
        self.keepMuted = keepMuted
        self.onlyOnBattery = onlyOnBattery
        self.pause = pause
    }
}

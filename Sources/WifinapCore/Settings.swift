public struct Settings: Sendable, Equatable {
    /// Closing the lid with an external display and `causesSleep == false` switches nothing.
    public var exemptClamshell: Bool
    /// Opening the lid leaves the sound as it is.
    public var keepMuted: Bool
    /// Closing the lid on mains power switches nothing (`WillSleep` on mains neither).
    public var onlyOnBattery: Bool

    public init(exemptClamshell: Bool = false, keepMuted: Bool = false, onlyOnBattery: Bool = false) {
        self.exemptClamshell = exemptClamshell
        self.keepMuted = keepMuted
        self.onlyOnBattery = onlyOnBattery
    }
}

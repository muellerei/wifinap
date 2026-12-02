public struct Settings: Sendable, Equatable {
    /// Closing the lid with an external display and `causesSleep == false` switches nothing.
    public var exemptClamshell: Bool
    /// Opening the lid leaves the sound as it is.
    public var keepMuted: Bool

    public init(exemptClamshell: Bool = false, keepMuted: Bool = false) {
        self.exemptClamshell = exemptClamshell
        self.keepMuted = keepMuted
    }
}

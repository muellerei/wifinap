import WifinapCore

/// Outcome of switching a radio: what the module reads back afterwards.
public struct SwitchResult: Sendable, Equatable {
    /// State read back after the last attempt.
    public var reading: RadioReading
    /// The read-back state equals the requested one.
    public var succeeded: Bool
    /// Why it failed, short enough for a log line; `nil` on success.
    public var error: String?
    /// Attempts made (2 when the switch-on needed a second try).
    public var attempts: Int
}

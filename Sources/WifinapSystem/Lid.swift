import Foundation

public struct LidState: Sendable, Equatable {
    public var closed: Bool
    /// `AppleClamshellCausesSleep`: false while the Mac stays awake with the lid closed (external display).
    public var causesSleep: Bool
}

public enum Lid {
    /// Reads `AppleClamshellState` and `AppleClamshellCausesSleep` from `IOPMrootDomain`.
    /// `nil` when the registry does not provide them (a Mac without a lid).
    public static func read() -> LidState? {
        guard let closed = RootDomain.property("AppleClamshellState") as? Bool,
              let causesSleep = RootDomain.property("AppleClamshellCausesSleep") as? Bool
        else { return nil }
        return LidState(closed: closed, causesSleep: causesSleep)
    }
}

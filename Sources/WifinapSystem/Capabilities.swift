import Foundation

public enum Capabilities {
    /// `kIOPMSystemCapabilityAudio` (IOPM.h).
    static let audioBit: UInt32 = 0x4

    /// `System Capabilities` of `IOPMrootDomain` (measured: 9 in a Dark Wake, 15 fully awake).
    public static func read() -> UInt32? {
        (RootDomain.property("System Capabilities") as? NSNumber)?.uint32Value
    }

    public static func audioAvailable(_ caps: UInt32) -> Bool { caps & audioBit != 0 }

    /// When the value cannot be read, assume audio is available.
    public static func audioAvailable() -> Bool {
        read().map(audioAvailable) ?? true
    }
}

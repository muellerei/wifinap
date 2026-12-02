import CoreGraphics

public enum Displays {
    /// Number of online displays that are not built in. With an external monitor and the
    /// lid closed the built-in display is absent; without a monitor it stays in the list.
    public static func externalCount() -> Int {
        var ids = [CGDirectDisplayID](repeating: 0, count: 32)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count) == .success else { return 0 }
        return ids.prefix(Int(count)).filter { CGDisplayIsBuiltin($0) == 0 }.count
    }
}

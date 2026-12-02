import Foundation

public enum Paths {
    /// `~/Library/Application Support/wifinap`, from `HOME` so tests can redirect it.
    public static func supportDirectory(home: String = ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()) -> URL {
        URL(fileURLWithPath: home, isDirectory: true)
            .appendingPathComponent("Library/Application Support/wifinap", isDirectory: true)
    }
}

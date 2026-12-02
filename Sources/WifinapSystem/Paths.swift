import Foundation

public enum Paths {
    /// The home directory, from `HOME` so tests can redirect it.
    public static func home() -> String {
        ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()
    }

    /// `~/Library/Application Support/wifinap`.
    public static func supportDirectory(home: String = Paths.home()) -> URL {
        URL(fileURLWithPath: home, isDirectory: true)
            .appendingPathComponent("Library/Application Support/wifinap", isDirectory: true)
    }

    /// The single-instance lock of `wifinap run`.
    public static func lockFile(in directory: URL) -> URL {
        directory.appendingPathComponent("run.lock")
    }
}

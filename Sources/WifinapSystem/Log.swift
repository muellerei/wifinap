import Foundation
import os

/// Subsystem for `os.Logger`; equals the bundle identifier in the embedded Info.plist.
public let logSubsystem = "net.muellerei.wifinap"

/// Where the service writes its protocol lines. Tests record them.
protocol RunLogger: Sendable {
    /// State changes (stored by the system, `log show` finds them later).
    func notice(_ text: String)
    /// Failures.
    func error(_ text: String)
}

enum Log {
    /// The system cuts dynamic log content at 256 bytes; cut earlier at a character boundary.
    static let maxBytes = 256

    static func truncated(_ text: String, maxBytes: Int = Log.maxBytes) -> String {
        guard text.utf8.count > maxBytes else { return text }
        var out = text
        while out.utf8.count > maxBytes - 3 { out.removeLast() }
        return out + "..."
    }
}

/// `os.Logger` with public content: values, times and error codes only, never device UIDs.
struct SystemRunLogger: RunLogger {
    private let logger = Logger(subsystem: logSubsystem, category: "run")

    func notice(_ text: String) {
        let line = Log.truncated(text)
        logger.notice("\(line, privacy: .public)")
    }

    func error(_ text: String) {
        let line = Log.truncated(text)
        logger.error("\(line, privacy: .public)")
    }
}

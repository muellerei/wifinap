import Foundation
import WifinapCore

enum LaunchAgentError: Error, CustomStringConvertible {
    case launchctl(command: String, status: Int32, output: String)

    var description: String {
        switch self {
        case .launchctl(let command, let status, let output):
            "launchctl \(command) failed (\(status)): \(output.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))"
        }
    }
}

/// The LaunchAgent that starts `wifinap run` at login. `launchctl` runs through `ProcessRunner`.
struct LaunchAgent: Sendable {
    static let label = bundleIdentifier
    /// `launchctl bootout` answers 3 ("No such process") when the service is not loaded.
    static let notLoaded: Int32 = 3

    let home: URL
    let uid: uid_t
    let runner: ProcessRunner

    var plistURL: URL {
        home.appendingPathComponent("Library/LaunchAgents/\(Self.label).plist")
    }

    private var domain: String { "gui/\(uid)" }

    static func plistData(programPath: String) throws -> Data {
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [programPath, "run"],
            "KeepAlive": true,
            "LimitLoadToSessionType": "Aqua",
            "ProcessType": "Interactive",
        ]
        return try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    }

    private func launchctl(_ arguments: [String]) -> ProcessResult {
        runner.run("/bin/launchctl", arguments)
    }

    /// Unloads the service; "not loaded" is no error.
    func bootout() throws {
        let result = launchctl(["bootout", "\(domain)/\(Self.label)"])
        guard result.status == 0 || result.status == Self.notLoaded else {
            throw LaunchAgentError.launchctl(command: "bootout", status: result.status, output: result.output)
        }
    }

    /// Writes the plist, unloads any loaded instance, then loads the new one. Repeatable.
    func install(programPath: String) throws {
        try FileManager.default.createDirectory(at: plistURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Self.plistData(programPath: programPath).write(to: plistURL, options: .atomic)
        try bootout()
        let result = launchctl(["bootstrap", domain, plistURL.path])
        guard result.status == 0 else {
            throw LaunchAgentError.launchctl(command: "bootstrap", status: result.status, output: result.output)
        }
    }

    func removePlist() throws {
        do {
            try FileManager.default.removeItem(at: plistURL)
        } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            return
        }
    }
}

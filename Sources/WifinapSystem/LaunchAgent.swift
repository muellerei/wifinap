import Foundation
import WifinapCore

enum LaunchAgentError: Error, CustomStringConvertible {
    case launchctl(command: String, status: Int32, output: String)
    /// The earlier agent is unloaded but its plist could not be removed.
    case legacyNotRemoved(String)

    var description: String {
        switch self {
        case .launchctl(let command, let status, let output):
            "launchctl \(command) failed (\(status)): \(output.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))"
        case .legacyNotRemoved(let reason):
            "old LaunchAgent unloaded but not removed: \(reason); run wifinap install again"
        }
    }
}

/// The LaunchAgent that starts `wifinap run` at login. `launchctl` runs through `ProcessRunner`.
/// The label defaults to the current identifier; `install` and `uninstall` also build one for
/// `legacyBundleIdentifier`, so the same unload and remove logic serves the earlier agent.
struct LaunchAgent: Sendable {
    var label: String = bundleIdentifier
    /// `launchctl bootout` answers 3 ("No such process") when the service is not loaded.
    static let notLoaded: Int32 = 3

    let home: URL
    let uid: uid_t
    let runner: ProcessRunner

    var plistURL: URL {
        home.appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    private var domain: String { "gui/\(uid)" }

    static func plistData(programPath: String, label: String = bundleIdentifier) throws -> Data {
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
        let result = launchctl(["bootout", "\(domain)/\(label)"])
        guard result.status == 0 || result.status == Self.notLoaded else {
            throw LaunchAgentError.launchctl(command: "bootout", status: result.status, output: result.output)
        }
    }

    /// Writes the plist, unloads any loaded instance, then loads the new one. Repeatable.
    func install(programPath: String) throws {
        try FileManager.default.createDirectory(at: plistURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Self.plistData(programPath: programPath, label: label).write(to: plistURL, options: .atomic)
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

extension LaunchAgent {
    /// The agent of the earlier identifier, for unloading and removing it. Stays after the
    /// options move is gone (see `performInstall`).
    static func legacy(home: URL, uid: uid_t = getuid(), runner: ProcessRunner = SystemProcessRunner()) -> LaunchAgent {
        LaunchAgent(label: legacyBundleIdentifier, home: home, uid: uid, runner: runner)
    }
}

/// Whether the LaunchAgent plist of the earlier identifier is still under `home`. Looks at the
/// file only, through the same path logic as `install` and `uninstall`. While it is there the
/// old service runs and reads the old domain, so `status` and `config` point at `install` and
/// the commands that write options refuse.
func legacyAgentPresent(home: URL) -> Bool {
    FileManager.default.fileExists(atPath: LaunchAgent.legacy(home: home).plistURL.path)
}

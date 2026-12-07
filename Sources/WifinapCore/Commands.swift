import Foundation

/// The options `wifinap config` knows; the raw value is the `UserDefaults` key.
public enum SettingKey: String, CaseIterable, Sendable {
    case exemptClamshell
    case keepMuted
    case onlyOnBattery
}

extension Settings {
    public subscript(key: SettingKey) -> Bool {
        get {
            switch key {
            case .exemptClamshell: exemptClamshell
            case .keepMuted: keepMuted
            case .onlyOnBattery: onlyOnBattery
            }
        }
        set {
            switch key {
            case .exemptClamshell: exemptClamshell = newValue
            case .keepMuted: keepMuted = newValue
            case .onlyOnBattery: onlyOnBattery = newValue
            }
        }
    }
}

/// What `wifinap config` was asked to do.
public enum ConfigCommand: Sendable, Equatable {
    case showAll
    case show(SettingKey)
    /// A write for exactly this key.
    case set(SettingKey, Bool)
}

public struct CommandError: Error, Sendable, Equatable {
    public var message: String
    public var exitCode: Int32

    public init(message: String, exitCode: Int32 = 2) {
        self.message = message
        self.exitCode = exitCode
    }
}

public enum Commands {
    public static var validKeys: String { SettingKey.allCases.map(\.rawValue).joined(separator: ", ") }

    /// Checks the arguments after `config`. Nothing is written for an error.
    public static func parseConfig(_ arguments: [String]) -> Result<ConfigCommand, CommandError> {
        guard arguments.count <= 2 else {
            return .failure(CommandError(message: "wifinap config: too many arguments (usage: wifinap config [<key> [<value>]])"))
        }
        guard let name = arguments.first else { return .success(.showAll) }
        guard let key = SettingKey(rawValue: name) else {
            return .failure(CommandError(message: "wifinap config: unknown key '\(name)' (valid keys: \(validKeys))"))
        }
        guard arguments.count == 2 else { return .success(.show(key)) }
        switch arguments[1] {
        case "true": return .success(.set(key, true))
        case "false": return .success(.set(key, false))
        default:
            return .failure(CommandError(message: "wifinap config: value for '\(name)' must be true or false, not '\(arguments[1])'"))
        }
    }

    /// One `key: value` line per key, in the order of `SettingKey.allCases`.
    public static func lines(_ settings: Settings, keys: [SettingKey] = SettingKey.allCases) -> [String] {
        keys.map { "\($0.rawValue): \(settings[$0])" }
    }

    /// `uninstall` takes nothing or `--purge`; the result says whether to purge the settings.
    public static func parseUninstall(_ arguments: [String]) -> Result<Bool, CommandError> {
        switch arguments {
        case []: .success(false)
        case ["--purge"]: .success(true)
        default: .failure(CommandError(message: "wifinap uninstall: usage: wifinap uninstall [--purge]"))
        }
    }

    /// `pause` takes nothing (until `resume`) or one duration: a whole number of 1 to 9999
    /// followed by `m`, `h` or `d`. Nothing is written for an error.
    public static func parsePause(_ arguments: [String], now: Date) -> Result<Pause, CommandError> {
        let usage = "wifinap pause: usage: wifinap pause [<number>m|<number>h|<number>d]"
        guard arguments.count <= 1 else { return .failure(CommandError(message: usage)) }
        guard let text = arguments.first else { return .success(.untilResume) }
        guard let unit = text.last, let factor = ["m": 60.0, "h": 3600.0, "d": 86400.0][String(unit)] else {
            return .failure(CommandError(message: "\(usage), not '\(text)'"))
        }
        let digits = text.dropLast()
        guard (1...4).contains(digits.count), digits.allSatisfy({ $0.isASCII && $0.isNumber }),
              let number = Int(digits), number > 0 else {
            return .failure(CommandError(message: "\(usage), not '\(text)'"))
        }
        return .success(.until(now.addingTimeInterval(Double(number) * factor)))
    }

    /// The line `pause` and `resume` print.
    public static func pauseConfirmation(_ pause: Pause, timeZone: TimeZone = .current) -> String {
        switch pause {
        case .none: "resumed"
        case .until(let end): "paused until \(time(end, timeZone))"
        case .untilResume: "paused until resume"
        }
    }

    /// `install`, `status` and `resume` take no arguments.
    public static func parseNoArguments(_ command: Subcommand, _ arguments: [String]) -> Result<Void, CommandError> {
        arguments.isEmpty ? .success(())
            : .failure(CommandError(message: "wifinap \(command.rawValue): takes no arguments"))
    }

    /// The line `wifinap --version` prints; `nil` when the program carries no version.
    public static func versionLine(_ version: String?) -> String {
        "wifinap \(version ?? "unknown")"
    }

    /// `--version` takes no arguments.
    public static func parseVersion(_ arguments: [String]) -> Result<Void, CommandError> {
        arguments.isEmpty ? .success(())
            : .failure(CommandError(message: "wifinap --version: takes no arguments"))
    }

    // MARK: status

    public static let logPredicate = "subsystem == \"\(bundleIdentifier)\""

    /// The last `count` protocol lines of `log show` output, without its header lines.
    public static func logTail(_ output: String, count: Int = 10) -> [String] {
        let lines = output.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            .filter { !$0.hasPrefix("Filtering the log data") && !$0.hasPrefix("Timestamp ") }
        return Array(lines.suffix(count))
    }

    /// The line that says an install of the earlier identifier is still there. Shown in `status`
    /// and `config`, and given as the reason when `config <key> <value>`, `pause` and `resume` refuse.
    public static var legacyInstallLine: String {
        "old install: \(legacyBundleIdentifier) LaunchAgent still present, run wifinap install"
    }

    /// Text for `wifinap status`: one `key: value` line per item (`last sleep` has a space in
    /// its key, `unusual wake` can repeat), an empty line, then the protocol lines (or the hint
    /// when the log cannot be read).
    public static func statusText(_ status: StatusSnapshot, log: LogOutcome, timeZone: TimeZone = .current) -> String {
        var out = [
            "version: \(status.version)",
            "service: \(status.serviceRunning ? "running" : "not running")",
        ]
        if status.legacyAgentPresent { out.append(legacyInstallLine) }
        out += [
            "lid: \(status.lid.rawValue)",
            "wifi: \(word(status.wifi))\(wifiNote(status))",
            bluetoothLine(status),
            "saved: \(describe(status.saved, timeZone))",
            "paused: \(pauseWord(status.settings.pause, now: status.now, timeZone))",
        ]
        out += sleepLines(status.lastSleep, timeZone)
        out += Commands.lines(status.settings)
        out.append("")
        switch log {
        case .lines(let entries):
            out += entries.isEmpty ? ["(no protocol lines in the last 24 hours)"] : entries
        case .unavailable:
            out.append("protocol lines unavailable; read them with administrator rights:")
            out.append("  sudo /usr/bin/log show --predicate '\(logPredicate)' --last 24h")
        }
        return out.joined(separator: "\n")
    }

    /// The part of `wifi:` in brackets: why switching may not work, and the last error code.
    private static func wifiNote(_ status: StatusSnapshot) -> String {
        var notes: [String] = []
        if status.wifiNeedsAdministrator { notes.append("switching needs an administrator password") }
        if let failure = status.wifiLastFailure { notes.append("last switch failed: \(failure)") }
        return notes.isEmpty ? "" : " (\(notes.joined(separator: ", ")))"
    }

    /// `<domain> <code>` of the failed `setPower` behind the newest Wi-Fi switch attempt in `log show`
    /// output; `nil` when that attempt succeeded, failed without a code, or there was none.
    /// An attempt ends in `wifi on|off: read back ...` (success) or `wifi on|off failed: ...`.
    public static func lastWifiFailure(_ output: String) -> String? {
        var found: String?
        for line in output.split(separator: "\n") {
            let succeeded = line.contains(" wifi on: read back ") || line.contains(" wifi off: read back ")
            let failed = line.contains(" wifi on failed: ") || line.contains(" wifi off failed: ")
            guard succeeded || failed else { continue }
            found = nil
            if failed, let marker = line.range(of: "setPower failed: ", options: .backwards) {
                let parts = line[marker.upperBound...].split(separator: " ")
                if parts.count == 2, Int(parts[1]) != nil { found = "\(parts[0]) \(parts[1])" }
            }
        }
        return found
    }

    private static func bluetoothLine(_ status: StatusSnapshot) -> String {
        if status.bluetoothAuthorization.blocksSwitching {
            return "bluetooth: not authorized (\(status.bluetoothAuthorization.word)), "
                + "allow it in System Settings > Privacy & Security > Bluetooth"
        }
        return "bluetooth: \(word(status.bluetooth))\(missingNote(status.bluetooth, status.bluetoothMissingReason))"
    }

    private static func missingNote(_ reading: RadioReading, _ reason: BluetoothMissingReason?) -> String {
        guard reading == .missing, let reason else { return "" }
        switch reason {
        case .functionNotFound: return " (control function not found)"
        case .unexpectedAnswer: return " (unexpected answer from control function)"
        }
    }

    private static func word(_ reading: RadioReading) -> String {
        switch reading {
        case .on: "on"
        case .off: "off"
        case .missing: "missing"
        case .unreadable: "unreadable"
        }
    }

    private static func pauseWord(_ pause: Pause, now: Date, _ timeZone: TimeZone) -> String {
        switch pause {
        case .until(let end) where end > now: "until \(time(end, timeZone))"
        case .untilResume: "until resume"
        default: "no"
        }
    }

    /// ISO 8601 in the given time zone (the user's by default), e.g. `2026-12-03T17:01:06+0100`.
    private static func time(_ date: Date, _ timeZone: TimeZone) -> String {
        date.formatted(Date.ISO8601FormatStyle(timeZone: timeZone))
    }

    /// At most this many `unusual wake:` lines; the rest is counted in one more line.
    private static let maxStatusUnusualLines = 5

    private static func sleepLines(_ sleep: SleepStatus, _ timeZone: TimeZone) -> [String] {
        switch sleep {
        case .none: return ["last sleep: none recorded"]
        case .unreadable: return ["last sleep: unreadable (the file is damaged or from another version)"]
        case .recorded(let record):
            // Judged now, not read from the file.
            let unusual = record.wakes.filter { WakeKind.classify($0) == .unusual }.sorted { $0.time < $1.time }
            let wakes = record.droppedWakes > 0 ? "\(SleepTracker.maxWakes)+" : String(record.wakes.count)
            var first = "last sleep: \(time(record.start, timeZone))"
            if let end = record.end {
                // Elapsed time between the two instants, so a change of summer time does not matter.
                let minutes = Int((end.timeIntervalSince(record.start) / 60).rounded())
                first += " to \(time(end, timeZone)) (\(minutes / 60) h \(minutes % 60) min)"
            }
            first += ", wakes: \(wakes), unusual: \(unusual.count)"
            if record.gap { first += ", incomplete (the service did not see all of it)" }
            var lines = [first]
            for wake in unusual.prefix(maxStatusUnusualLines) {
                lines.append("unusual wake: \(time(wake.time, timeZone)) \(wake.type) (\(wake.reason))")
            }
            if unusual.count > maxStatusUnusualLines { lines.append("unusual wake: … and \(unusual.count - maxStatusUnusualLines) more") }
            return lines
        }
    }

    private static func describe(_ saved: SavedStatus, _ timeZone: TimeZone) -> String {
        switch saved {
        case .none: return "none"
        case .unreadable: return "unreadable (the file is damaged or from another version)"
        case .state(let active, let since, let openAudio):
            return "\(active ? "active" : "inactive") since \(time(since, timeZone)), open audio entries: \(openAudio)"
        }
    }
}

public enum LidReading: String, Sendable {
    case open, closed, unknown
}

public enum SavedStatus: Sendable, Equatable {
    case none
    /// The file exists but cannot be used.
    case unreadable
    /// `since` is `savedAt` for an active state, `restoredAt` otherwise.
    case state(active: Bool, since: Date, openAudio: Int)
}

/// The last long sleep phase, as `status` shows it.
public enum SleepStatus: Sendable, Equatable {
    case none
    /// The file exists but cannot be used.
    case unreadable
    case recorded(SleepRecord)
}

/// Why Bluetooth reads as `missing`.
public enum BluetoothMissingReason: Sendable, Equatable {
    case functionNotFound, unexpectedAnswer
}

public struct StatusSnapshot: Sendable, Equatable {
    /// The program's version, or `unknown`.
    public var version: String
    public var serviceRunning: Bool
    public var lid: LidReading
    public var wifi: RadioReading
    public var bluetooth: RadioReading
    public var bluetoothMissingReason: BluetoothMissingReason?
    public var bluetoothAuthorization: BluetoothAuthorization
    /// The system asks for an administrator password to switch Wi-Fi.
    public var wifiNeedsAdministrator: Bool
    /// `<domain> <code>` of the last failed Wi-Fi switch in the log, if any.
    public var wifiLastFailure: String?
    public var saved: SavedStatus
    public var settings: Settings
    /// For judging whether a pause is still on.
    public var now: Date
    public var lastSleep: SleepStatus
    /// The LaunchAgent plist of the earlier identifier is still there.
    public var legacyAgentPresent: Bool

    public init(version: String = "unknown", serviceRunning: Bool, lid: LidReading, wifi: RadioReading, bluetooth: RadioReading,
                bluetoothMissingReason: BluetoothMissingReason?,
                bluetoothAuthorization: BluetoothAuthorization = .allowedAlways,
                wifiNeedsAdministrator: Bool = false, wifiLastFailure: String? = nil,
                saved: SavedStatus, settings: Settings, now: Date = Date(),
                lastSleep: SleepStatus = .none, legacyAgentPresent: Bool = false) {
        self.version = version
        self.serviceRunning = serviceRunning
        self.lid = lid
        self.wifi = wifi
        self.bluetooth = bluetooth
        self.bluetoothMissingReason = bluetoothMissingReason
        self.bluetoothAuthorization = bluetoothAuthorization
        self.wifiNeedsAdministrator = wifiNeedsAdministrator
        self.wifiLastFailure = wifiLastFailure
        self.saved = saved
        self.settings = settings
        self.now = now
        self.lastSleep = lastSleep
        self.legacyAgentPresent = legacyAgentPresent
    }
}

public enum LogOutcome: Sendable, Equatable {
    case lines([String])
    /// `log show` failed (for example without administrator rights).
    case unavailable
}

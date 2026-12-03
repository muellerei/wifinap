import Foundation

/// The options `wifinap config` knows; the raw value is the `UserDefaults` key.
public enum SettingKey: String, CaseIterable, Sendable {
    case exemptClamshell
    case keepMuted
}

extension Settings {
    public subscript(key: SettingKey) -> Bool {
        get {
            switch key {
            case .exemptClamshell: exemptClamshell
            case .keepMuted: keepMuted
            }
        }
        set {
            switch key {
            case .exemptClamshell: exemptClamshell = newValue
            case .keepMuted: keepMuted = newValue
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

    /// `install` and `status` take no arguments.
    public static func parseNoArguments(_ command: Subcommand, _ arguments: [String]) -> Result<Void, CommandError> {
        arguments.isEmpty ? .success(())
            : .failure(CommandError(message: "wifinap \(command.rawValue): takes no arguments"))
    }

    // MARK: status

    public static let logPredicate = "subsystem == \"\(bundleIdentifier)\""

    /// The last `count` protocol lines of `log show` output, without its header lines.
    public static func logTail(_ output: String, count: Int = 10) -> [String] {
        let lines = output.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            .filter { !$0.hasPrefix("Filtering the log data") && !$0.hasPrefix("Timestamp ") }
        return Array(lines.suffix(count))
    }

    /// Text for `wifinap status`: one `key: value` line per item, an empty line, then the
    /// protocol lines (or the hint when the log cannot be read).
    public static func statusText(_ status: StatusSnapshot, log: LogOutcome) -> String {
        var out = [
            "service: \(status.serviceRunning ? "running" : "not running")",
            "lid: \(status.lid.rawValue)",
            "wifi: \(word(status.wifi))",
            bluetoothLine(status),
            "saved: \(describe(status.saved))",
        ]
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

    private static func describe(_ saved: SavedStatus) -> String {
        switch saved {
        case .none: return "none"
        case .unreadable: return "unreadable (the file is damaged or from another version)"
        case .state(let active, let since, let openAudio):
            let time = since.formatted(.iso8601)
            return "\(active ? "active" : "inactive") since \(time), open audio entries: \(openAudio)"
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

/// Why Bluetooth reads as `missing`.
public enum BluetoothMissingReason: Sendable, Equatable {
    case functionNotFound, unexpectedAnswer
}

public struct StatusSnapshot: Sendable, Equatable {
    public var serviceRunning: Bool
    public var lid: LidReading
    public var wifi: RadioReading
    public var bluetooth: RadioReading
    public var bluetoothMissingReason: BluetoothMissingReason?
    public var bluetoothAuthorization: BluetoothAuthorization
    public var saved: SavedStatus
    public var settings: Settings

    public init(serviceRunning: Bool, lid: LidReading, wifi: RadioReading, bluetooth: RadioReading,
                bluetoothMissingReason: BluetoothMissingReason?,
                bluetoothAuthorization: BluetoothAuthorization = .allowedAlways,
                saved: SavedStatus, settings: Settings) {
        self.serviceRunning = serviceRunning
        self.lid = lid
        self.wifi = wifi
        self.bluetooth = bluetooth
        self.bluetoothMissingReason = bluetoothMissingReason
        self.bluetoothAuthorization = bluetoothAuthorization
        self.saved = saved
        self.settings = settings
    }
}

public enum LogOutcome: Sendable, Equatable {
    case lines([String])
    /// `log show` failed (for example without administrator rights).
    case unavailable
}

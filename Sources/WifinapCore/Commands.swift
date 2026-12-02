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
}

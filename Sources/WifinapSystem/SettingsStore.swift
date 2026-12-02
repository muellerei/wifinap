import Foundation
import WifinapCore

/// The options in `UserDefaults`. The caller passes the instance: the program uses
/// `UserDefaults.standard` (the domain is then the bundle ID of the embedded Info.plist,
/// so `defaults read net.muellerei.wifinap` works); tests use their own suite. Never
/// `UserDefaults(suiteName:)` with the bundle ID itself.
/// `UserDefaults` is documented as thread-safe, so the unchecked conformance holds.
public struct SettingsStore: @unchecked Sendable {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// Unset keys read as `false`.
    public func read() -> Settings {
        var settings = Settings()
        for key in SettingKey.allCases { settings[key] = defaults.bool(forKey: key.rawValue) }
        return settings
    }

    public func write(_ key: SettingKey, _ value: Bool) {
        defaults.set(value, forKey: key.rawValue)
    }

    /// Removes the stored options (`uninstall --purge`).
    public func purge() {
        for key in SettingKey.allCases { defaults.removeObject(forKey: key.rawValue) }
    }
}

import Foundation
import WifinapCore

/// The options in `UserDefaults`. The caller passes the instance: the program uses
/// `UserDefaults.standard` (the domain is then the bundle ID of the embedded Info.plist,
/// so `defaults read <bundle ID>` works); tests use their own suite. Never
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
        // A date far in the future stands for "until resume"; anything but a date is no pause.
        if let end = defaults.object(forKey: Self.pauseKey) as? Date {
            settings.pause = end == .distantFuture ? .untilResume : .until(end)
        }
        return settings
    }

    public func write(_ key: SettingKey, _ value: Bool) {
        defaults.set(value, forKey: key.rawValue)
    }

    static let pauseKey = "pausedUntil"

    /// Every key the program stores: the options and the pause. `purge()` and the move
    /// from the legacy domain both walk this one list.
    static let keys: [String] = SettingKey.allCases.map(\.rawValue) + [pauseKey]

    public func writePause(_ pause: Pause) {
        switch pause {
        case .none: defaults.removeObject(forKey: Self.pauseKey)
        case .until(let end): defaults.set(end, forKey: Self.pauseKey)
        case .untilResume: defaults.set(Date.distantFuture, forKey: Self.pauseKey)
        }
    }

    /// Removes the stored options (`uninstall --purge`).
    public func purge() {
        for key in Self.keys { defaults.removeObject(forKey: key) }
    }
}

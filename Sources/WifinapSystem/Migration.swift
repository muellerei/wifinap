import Foundation
import WifinapCore

/// Moves the options of the earlier bundle identifier (`legacyBundleIdentifier`) into the
/// current domain. Runs in `wifinap run` once the lock is held. A key already set in the
/// current domain wins. The old domain is removed afterwards through `removeOld`.
/// The move can go with 0.2.0 at the earliest.
func migrateSettings(from old: UserDefaults, to new: UserDefaults, removeOld: () -> Void) {
    for key in SettingsStore.keys where new.object(forKey: key) == nil {
        if let value = old.object(forKey: key) { new.set(value, forKey: key) }
    }
    removeOld()
}

/// Fixes the order of `wifinap run`'s start: the single-instance lock first, then the
/// move of the options. Whoever holds the lock knows no other service still reads the
/// old domain. Returns what `acquireLock` returned, so the caller can keep it alive.
func prepareRun<Lock>(acquireLock: () throws -> Lock, migrate: () -> Void) rethrows -> Lock {
    let lock = try acquireLock()
    migrate()
    return lock
}

/// The domain `status` and `config` read from. Between `brew upgrade` and `wifinap install` the
/// service of the earlier identifier still runs and reads its own domain, so the values it uses
/// are the ones to show: while its plist is there and its domain still holds a key of
/// `SettingsStore`, that domain; otherwise the current one (the move in `wifinap run` empties
/// the old domain). Display only, writes always go to the current domain.
/// Goes with the move of the options, 0.2.0 at the earliest.
func displayDefaults(legacyPresent: Bool, legacy: UserDefaults?, current: UserDefaults) -> UserDefaults {
    guard legacyPresent, let legacy,
          SettingsStore.keys.contains(where: { legacy.object(forKey: $0) != nil }) else { return current }
    return legacy
}

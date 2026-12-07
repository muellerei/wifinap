import Foundation
import Testing
import WifinapCore
@testable import WifinapSystem

/// Every domain here is a suite of its own; the real domains of the program (current and
/// legacy bundle identifier) are never touched, because cfprefsd ignores `$HOME`.
@Suite struct MigrationTests {
    func makeDefaults() throws -> (UserDefaults, String) {
        let name = "wifinap-test-\(UUID().uuidString)"
        return (try #require(UserDefaults(suiteName: name)), name)
    }

    @Test func movesAllKeysWithTheirTypeAndRemovesTheOldDomainOnce() throws {
        let (old, oldName) = try makeDefaults()
        let (new, newName) = try makeDefaults()
        defer { old.removePersistentDomain(forName: oldName); new.removePersistentDomain(forName: newName) }
        old.set(false, forKey: "onlyOnBattery")
        old.set(true, forKey: "keepMuted")
        old.set(Date.distantFuture, forKey: "pausedUntil")
        var removed = 0
        migrateSettings(from: old, to: new) { removed += 1 }
        #expect(new.object(forKey: "onlyOnBattery") as? Bool == false)
        #expect(new.object(forKey: "keepMuted") as? Bool == true)
        #expect(new.object(forKey: "pausedUntil") as? Date == .distantFuture)
        #expect(removed == 1)
        // Second run changes nothing.
        migrateSettings(from: old, to: new) { }
        #expect(new.object(forKey: "onlyOnBattery") as? Bool == false)
        #expect(new.object(forKey: "keepMuted") as? Bool == true)
        #expect(new.object(forKey: "pausedUntil") as? Date == .distantFuture)
    }

    @Test func aKeyAlreadySetInTheNewDomainWins() throws {
        let (old, oldName) = try makeDefaults()
        let (new, newName) = try makeDefaults()
        defer { old.removePersistentDomain(forName: oldName); new.removePersistentDomain(forName: newName) }
        new.set(false, forKey: "keepMuted")
        old.set(true, forKey: "keepMuted")
        migrateSettings(from: old, to: new) { }
        #expect(new.object(forKey: "keepMuted") as? Bool == false)
    }

    @Test func emptyOldDomainLeavesTheNewOneAloneButStillRemoves() throws {
        let (old, oldName) = try makeDefaults()
        let (new, newName) = try makeDefaults()
        defer { old.removePersistentDomain(forName: oldName); new.removePersistentDomain(forName: newName) }
        var removed = 0
        migrateSettings(from: old, to: new) { removed += 1 }
        #expect(SettingsStore.keys.allSatisfy { new.object(forKey: $0) == nil })
        #expect(removed == 1)
    }

    @Test func keysListHasEveryOptionAndThePause() {
        #expect(Set(SettingsStore.keys) == Set(SettingKey.allCases.map(\.rawValue) + ["pausedUntil"]))
    }

    @Test func purgeRemovesEveryKeyOfTheList() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        for key in SettingsStore.keys { defaults.set(true, forKey: key) }
        SettingsStore(defaults: defaults).purge()
        #expect(SettingsStore.keys.allSatisfy { defaults.object(forKey: $0) == nil })
    }

    @Test func prepareRunTakesTheLockBeforeTheMigration() throws {
        var order: [String] = []
        let lock = prepareRun(acquireLock: { order.append("lock"); return 42 }, migrate: { order.append("migrate") })
        #expect(order == ["lock", "migrate"])
        #expect(lock == 42)
    }

    @Test func prepareRunSkipsTheMigrationWhenTheLockFails() {
        struct Failure: Error {}
        var migrated = false
        #expect(throws: Failure.self) {
            try prepareRun(acquireLock: { throw Failure() }, migrate: { migrated = true })
        }
        #expect(!migrated)
    }
}

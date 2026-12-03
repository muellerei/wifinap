import Foundation
import Testing
import WifinapCore
@testable import WifinapSystem

@Suite struct SettingsStoreTests {
    /// A suite of its own; the real domain of the program is never touched.
    func makeDefaults() throws -> (UserDefaults, String) {
        let name = "wifinap-test-\(UUID().uuidString)"
        return (try #require(UserDefaults(suiteName: name)), name)
    }

    @Test func unsetValuesReadAsDefaults() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(SettingsStore(defaults: defaults).read() == Settings())
    }

    @Test func readsBackWhatItWrites() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults)
        store.write(.keepMuted, true)
        #expect(store.read() == Settings(exemptClamshell: false, keepMuted: true))
        store.write(.exemptClamshell, true)
        store.write(.keepMuted, false)
        #expect(store.read() == Settings(exemptClamshell: true, keepMuted: false))
        store.write(.onlyOnBattery, true)
        #expect(store.read() == Settings(exemptClamshell: true, keepMuted: false, onlyOnBattery: true))
        #expect(defaults.object(forKey: "onlyOnBattery") as? Bool == true)
    }

    @Test func writesUnderTheKeyNamesOfTheDocumentedDomain() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        SettingsStore(defaults: defaults).write(.keepMuted, true)
        #expect(defaults.object(forKey: "keepMuted") as? Bool == true)
    }

    @Test func aSecondReaderOnTheSameDomainSeesALaterWrite() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let reader = SettingsStore(defaults: defaults)
        #expect(reader.read().exemptClamshell == false)
        SettingsStore(defaults: try #require(UserDefaults(suiteName: name))).write(.exemptClamshell, true)
        #expect(reader.read().exemptClamshell == true)
    }

    @Test func pauseRoundTripsAndIsRemovedByNone() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults)
        #expect(store.read().pause == .none)
        let end = Date(timeIntervalSince1970: 1_796_000_000)
        store.writePause(.until(end))
        #expect(store.read().pause == .until(end))
        #expect(defaults.object(forKey: "pausedUntil") as? Date == end)
        store.writePause(.untilResume)
        #expect(store.read().pause == .untilResume)
        store.writePause(.none)
        #expect(store.read().pause == .none)
        #expect(defaults.object(forKey: "pausedUntil") == nil)
    }

    @Test func purgeRemovesThePause() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults)
        store.writePause(.untilResume)
        store.purge()
        #expect(store.read() == Settings())
        #expect(defaults.object(forKey: "pausedUntil") == nil)
    }

    @Test func aWrongTypeUnderThePauseKeyReadsAsNoPause() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("tomorrow", forKey: "pausedUntil")
        #expect(SettingsStore(defaults: defaults).read().pause == .none)
    }
}

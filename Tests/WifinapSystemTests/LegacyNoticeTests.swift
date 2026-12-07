import Foundation
import Testing
import WifinapCore
@testable import WifinapSystem

/// Every domain is a suite of its own and every home a temp directory: the real domains of the
/// program are never touched.
@Suite struct LegacyNoticeTests {
    let line = "old install: \(legacyBundleIdentifier) LaunchAgent still present, run wifinap install"

    func makeDefaults() throws -> (UserDefaults, String) {
        let name = "wifinap-test-\(UUID().uuidString)"
        return (try #require(UserDefaults(suiteName: name)), name)
    }

    /// A home with (or without) the plist of the earlier identifier.
    func home(legacyPlist: Bool) throws -> URL {
        let home = try tempHome()
        if legacyPlist {
            let plist = LaunchAgent(label: legacyBundleIdentifier, home: home, uid: 501, runner: FakeRunner()).plistURL
            try FileManager.default.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: plist)
        }
        return home
    }

    @Test func presenceFollowsTheOldPlistFileOnly() throws {
        #expect(legacyAgentPresent(home: try home(legacyPlist: true)))
        #expect(!legacyAgentPresent(home: try home(legacyPlist: false)))
        // The plist of the current identifier does not count.
        let other = try tempHome()
        let current = LaunchAgent(home: other, uid: 501, runner: FakeRunner()).plistURL
        try FileManager.default.createDirectory(at: current.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: current)
        #expect(!legacyAgentPresent(home: other))
    }

    @Test func configSetRefusesWritesNothingAndExitsWith1() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let result = performConfig(.set(.keepMuted, true), defaults: defaults, home: try home(legacyPlist: true))
        #expect(result.code == 1)
        #expect(result.err == line)
        #expect(result.out == "")
        #expect(defaults.object(forKey: "keepMuted") == nil)
    }

    @Test func pauseAndResumeRefuseAndWriteNothing() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let home = try home(legacyPlist: true)
        for pause in [Pause.untilResume, .until(Date(timeIntervalSinceNow: 600)), .none] {
            let result = performSetPause(pause, defaults: defaults, home: home)
            #expect(result.code == 1)
            #expect(result.err == line)
            #expect(result.out == "")
        }
        #expect(defaults.object(forKey: "pausedUntil") == nil)
        // A pause already stored stays, `resume` does not remove it.
        defaults.set(Date.distantFuture, forKey: "pausedUntil")
        _ = performSetPause(.none, defaults: defaults, home: home)
        #expect(defaults.object(forKey: "pausedUntil") as? Date == .distantFuture)
    }

    @Test func configReadingGivesTheLineOnStderrAndTheValuesOnStdout() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: "keepMuted")
        let home = try home(legacyPlist: true)
        for config in [ConfigCommand.showAll, .show(.keepMuted)] {
            let result = performConfig(config, defaults: defaults, home: home)
            #expect(result.code == 0)
            #expect(result.err == line)
            #expect(result.out.contains("keepMuted: true"))
            #expect(!result.out.contains("old install"))
        }
    }

    @Test func withoutTheOldPlistEverythingWorksAsBefore() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let home = try home(legacyPlist: false)
        let set = performConfig(.set(.keepMuted, true), defaults: defaults, home: home)
        #expect(set.code == 0 && set.err == "" && set.out == "keepMuted: true")
        #expect(defaults.object(forKey: "keepMuted") as? Bool == true)
        let shown = performConfig(.showAll, defaults: defaults, home: home)
        #expect(shown.code == 0 && shown.err == "")
        #expect(shown.out == Commands.lines(SettingsStore(defaults: defaults).read()).joined(separator: "\n"))
        let paused = performSetPause(.untilResume, defaults: defaults, home: home)
        #expect(paused.code == 0 && paused.err == "" && paused.out == "paused until resume")
        #expect(defaults.object(forKey: "pausedUntil") as? Date == .distantFuture)
        let resumed = performSetPause(.none, defaults: defaults, home: home)
        #expect(resumed.code == 0 && resumed.out == "resumed")
        #expect(defaults.object(forKey: "pausedUntil") == nil)
    }

    @Test func statusReaderShowsTheLineOnlyWithTheOldPlist() throws {
        let dir = Paths.supportDirectory(home: try tempHome().path)
        func text(_ present: Bool) -> String {
            var reader = StatusReader(directory: dir, runner: FakeRunner(), settings: { Settings() },
                                      lid: { .open }, wifi: { .on }, bluetooth: { (.off, nil) },
                                      now: { Date(timeIntervalSince1970: 1_796_000_000) }, version: "1")
            reader.legacyAgentPresent = { present }
            return reader.text()
        }
        let lines = text(true).split(separator: "\n").map(String.init)
        #expect(lines[1].hasPrefix("service:") && lines[2] == line)
        #expect(!text(false).contains("old install"))
    }

    // MARK: Display domain while the old service still runs

    @Test func displayDomainIsTheOldOneWhilePlistAndOldKeysAreThere() throws {
        let (old, oldName) = try makeDefaults()
        let (current, currentName) = try makeDefaults()
        defer { old.removePersistentDomain(forName: oldName); current.removePersistentDomain(forName: currentName) }
        old.set(true, forKey: "keepMuted")
        #expect(displayDefaults(legacyPresent: true, legacy: old, current: current) === old)
        // The pause alone counts as well.
        let (pausedOnly, pausedName) = try makeDefaults()
        defer { pausedOnly.removePersistentDomain(forName: pausedName) }
        pausedOnly.set(Date.distantFuture, forKey: "pausedUntil")
        #expect(displayDefaults(legacyPresent: true, legacy: pausedOnly, current: current) === pausedOnly)
    }

    @Test func displayDomainIsTheCurrentOneInEveryOtherCase() throws {
        let (old, oldName) = try makeDefaults()
        let (current, currentName) = try makeDefaults()
        defer { old.removePersistentDomain(forName: oldName); current.removePersistentDomain(forName: currentName) }
        // No old plist: the move already ran or never was needed.
        old.set(true, forKey: "keepMuted")
        #expect(displayDefaults(legacyPresent: false, legacy: old, current: current) === current)
        // Old plist, but the old domain holds none of the keys.
        let (empty, emptyName) = try makeDefaults()
        defer { empty.removePersistentDomain(forName: emptyName) }
        #expect(displayDefaults(legacyPresent: true, legacy: empty, current: current) === current)
        #expect(displayDefaults(legacyPresent: true, legacy: nil, current: current) === current)
    }

    @Test func configReadingShowsTheValuesTheOldServiceUses() throws {
        let (old, oldName) = try makeDefaults()
        let (current, currentName) = try makeDefaults()
        defer { old.removePersistentDomain(forName: oldName); current.removePersistentDomain(forName: currentName) }
        old.set(true, forKey: "keepMuted")
        let home = try home(legacyPlist: true)
        for config in [ConfigCommand.showAll, .show(.keepMuted)] {
            let result = performConfig(config, defaults: current, legacyDefaults: old, home: home)
            #expect(result.out.contains("keepMuted: true"))
            #expect(result.err == line)
        }
        // A write is still refused and touches neither domain.
        let set = performConfig(.set(.keepMuted, false), defaults: current, legacyDefaults: old, home: home)
        #expect(set.code == 1)
        #expect(old.object(forKey: "keepMuted") as? Bool == true)
        #expect(current.object(forKey: "keepMuted") == nil)
    }
}

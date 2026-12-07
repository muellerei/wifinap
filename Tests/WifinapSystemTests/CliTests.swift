import Foundation
import Testing
import WifinapCore
@testable import WifinapSystem

/// Records every call and answers from a table; nothing starts a real process.
final class FakeRunner: ProcessRunner, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [String] = []
    var results: [String: ProcessResult] = [:]

    var calls: [String] { lock.lock(); defer { lock.unlock() }; return _calls }

    func run(_ executable: String, _ arguments: [String]) -> ProcessResult {
        let line = ([executable] + arguments).joined(separator: " ")
        lock.lock(); _calls.append(line); lock.unlock()
        return results.first { line.contains($0.key) }?.value ?? ProcessResult(status: 0, output: "")
    }
}

extension LaunchAgent {
    /// The agent of the earlier identifier, in the same home and with the same runner.
    var legacyTwin: LaunchAgent {
        LaunchAgent(label: legacyBundleIdentifier, home: home, uid: uid, runner: runner)
    }
}

/// Answers every call with success and runs `hook` with the call line first.
final class HookRunner: ProcessRunner, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [String] = []
    var results: [String: ProcessResult] = [:]
    let hook: @Sendable (String) -> Void

    init(hook: @escaping @Sendable (String) -> Void) { self.hook = hook }

    var calls: [String] { lock.lock(); defer { lock.unlock() }; return _calls }

    func run(_ executable: String, _ arguments: [String]) -> ProcessResult {
        let line = ([executable] + arguments).joined(separator: " ")
        lock.lock(); _calls.append(line); lock.unlock()
        hook(line)
        return results.first { line.contains($0.key) }?.value ?? ProcessResult(status: 0, output: "")
    }
}

func tempHome() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("wifinap-cli-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Suite struct LaunchAgentTests {
    func agent(_ runner: FakeRunner, home: URL) -> LaunchAgent {
        LaunchAgent(home: home, uid: 501, runner: runner)
    }

    @Test func plistHasTheDocumentedKeys() throws {
        let data = try LaunchAgent.plistData(programPath: "/Users/x/bin/wifinap")
        let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(plist["Label"] as? String == "io.github.muellerei.wifinap")
        #expect(plist["ProgramArguments"] as? [String] == ["/Users/x/bin/wifinap", "run"])
        #expect(plist["KeepAlive"] as? Bool == true)
        #expect(plist["LimitLoadToSessionType"] as? String == "Aqua")
        #expect(plist["ProcessType"] as? String == "Interactive")
    }

    @Test func installWritesThePlistUnloadsThenLoads() throws {
        let home = try tempHome()
        let runner = FakeRunner()
        try agent(runner, home: home).install(programPath: "/abs/wifinap")
        #expect(runner.calls == [
            "/bin/launchctl bootout gui/501/io.github.muellerei.wifinap",
            "/bin/launchctl bootstrap gui/501 \(home.path)/Library/LaunchAgents/io.github.muellerei.wifinap.plist",
        ])
        #expect(FileManager.default.fileExists(atPath: home.appendingPathComponent("Library/LaunchAgents/io.github.muellerei.wifinap.plist").path))
    }

    @Test func bootoutAnswer3NotLoadedIsNoError() throws {
        let runner = FakeRunner()
        runner.results["bootout"] = ProcessResult(status: 3, output: "No such process")
        try agent(runner, home: try tempHome()).install(programPath: "/abs/wifinap")
        #expect(runner.calls.count == 2)
    }

    @Test func installTwiceSucceedsBothTimes() throws {
        let runner = FakeRunner()
        let a = agent(runner, home: try tempHome())
        try a.install(programPath: "/abs/wifinap")
        try a.install(programPath: "/abs/wifinap")
        #expect(runner.calls.filter { $0.contains("bootout") }.count == 2)
        #expect(runner.calls.filter { $0.contains("bootstrap") }.count == 2)
    }

    @Test func otherBootoutFailureStopsBeforeLoading() throws {
        let runner = FakeRunner()
        runner.results["bootout"] = ProcessResult(status: 5, output: "Input/output error")
        #expect(throws: LaunchAgentError.self) { try agent(runner, home: try tempHome()).install(programPath: "/abs/wifinap") }
        #expect(!runner.calls.contains { $0.contains("bootstrap") })
    }

    @Test func failingBootstrapIsAnError() throws {
        let runner = FakeRunner()
        runner.results["bootstrap"] = ProcessResult(status: 5, output: "Bootstrap failed")
        #expect(throws: LaunchAgentError.self) { try agent(runner, home: try tempHome()).install(programPath: "/abs/wifinap") }
    }

    @Test func removePlistIsRepeatable() throws {
        let a = agent(FakeRunner(), home: try tempHome())
        try a.install(programPath: "/abs/wifinap")
        try a.removePlist()
        try a.removePlist()
        #expect(!FileManager.default.fileExists(atPath: a.plistURL.path))
    }
}

@Suite struct InstallMovesTheOldAgentTests {
    let oldLabel = legacyBundleIdentifier
    let newLabel = bundleIdentifier

    func agents(_ runner: ProcessRunner, home: URL) -> (agent: LaunchAgent, legacy: LaunchAgent) {
        let agent = LaunchAgent(home: home, uid: 501, runner: runner)
        return (agent, agent.legacyTwin)
    }

    func placeOldPlist(_ legacy: LaunchAgent) throws {
        try FileManager.default.createDirectory(at: legacy.plistURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data("old".utf8).write(to: legacy.plistURL)
    }

    @Test func plistDataCarriesTheGivenLabelAndTheCurrentOneByDefault() throws {
        let custom = try PropertyListSerialization.propertyList(
            from: LaunchAgent.plistData(programPath: "/p", label: "x.y"), format: nil) as? [String: Any]
        #expect(custom?["Label"] as? String == "x.y")
        let standard = try PropertyListSerialization.propertyList(
            from: LaunchAgent.plistData(programPath: "/p"), format: nil) as? [String: Any]
        #expect(standard?["Label"] as? String == newLabel)
    }

    @Test func anAgentWithAnotherLabelUsesItForPlistAndBootout() throws {
        let runner = FakeRunner()
        let legacy = agents(runner, home: try tempHome()).legacy
        #expect(legacy.plistURL.lastPathComponent == "\(oldLabel).plist")
        try legacy.bootout()
        #expect(runner.calls == ["/bin/launchctl bootout gui/501/\(oldLabel)"])
    }

    @Test func unloadsAndRemovesTheOldAgentBeforeLoadingTheNewOne() throws {
        let home = try tempHome()
        let probe = Probe()
        let runner = HookRunner { line in
            // The old plist must be gone by the time the new agent is touched.
            if line.hasSuffix("bootout gui/501/\(bundleIdentifier)") {
                probe.record(!FileManager.default.fileExists(atPath:
                    home.appendingPathComponent("Library/LaunchAgents/\(legacyBundleIdentifier).plist").path))
            }
        }
        let (agent, legacy) = agents(runner, home: home)
        try placeOldPlist(legacy)
        let hadLegacy = try performInstall(agent: agent, legacy: legacy, programPath: "/abs/wifinap")
        #expect(hadLegacy)
        #expect(runner.calls == [
            "/bin/launchctl bootout gui/501/\(oldLabel)",
            "/bin/launchctl bootout gui/501/\(newLabel)",
            "/bin/launchctl bootstrap gui/501 \(agent.plistURL.path)",
        ])
        #expect(probe.values == [true])
        #expect(!FileManager.default.fileExists(atPath: legacy.plistURL.path))
        #expect(FileManager.default.fileExists(atPath: agent.plistURL.path))
    }

    @Test func withoutAnOldPlistNotLoadedIsNoErrorAndNothingWasThere() throws {
        let runner = FakeRunner()
        runner.results["bootout gui/501/\(oldLabel)"] = ProcessResult(status: 3, output: "No such process")
        let (agent, legacy) = agents(runner, home: try tempHome())
        let hadLegacy = try performInstall(agent: agent, legacy: legacy, programPath: "/abs/wifinap")
        #expect(!hadLegacy)
        #expect(runner.calls.contains { $0.contains("bootstrap") })
    }

    @Test func anotherStatusFromTheOldBootoutThrowsBeforeLoading() throws {
        let runner = FakeRunner()
        runner.results["bootout gui/501/\(oldLabel)"] = ProcessResult(status: 5, output: "Input/output error")
        let (agent, legacy) = agents(runner, home: try tempHome())
        try placeOldPlist(legacy)
        #expect(throws: LaunchAgentError.self) {
            try performInstall(agent: agent, legacy: legacy, programPath: "/abs/wifinap")
        }
        #expect(!runner.calls.contains { $0.contains("bootstrap") })
        #expect(!FileManager.default.fileExists(atPath: agent.plistURL.path))
    }

    @Test func aFailedRemovalAfterTheBootoutSaysToRunInstallAgain() throws {
        let runner = FakeRunner()
        let (agent, legacy) = agents(runner, home: try tempHome())
        try placeOldPlist(legacy)
        let directory = legacy.plistURL.deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path) }
        do {
            _ = try performInstall(agent: agent, legacy: legacy, programPath: "/abs/wifinap")
            Issue.record("expected an error")
        } catch {
            let text = "\(error)"
            #expect(text.hasPrefix("old LaunchAgent unloaded but not removed: "))
            #expect(text.hasSuffix("; run wifinap install again"))
        }
        #expect(!runner.calls.contains { $0.contains("bootstrap") })
    }
}

final class Probe: @unchecked Sendable {
    private let lock = NSLock()
    private var _values: [Bool] = []
    var values: [Bool] { lock.lock(); defer { lock.unlock() }; return _values }
    func record(_ value: Bool) { lock.lock(); _values.append(value); lock.unlock() }
}

@MainActor
@Suite struct UninstallBothAgentsTests {
    func environment() -> RunEnvironment {
        RunEnvironment(lid: { LidState(closed: false, causesSleep: true) }, externalDisplays: { 0 },
                       audioAvailable: { true }, now: { Date(timeIntervalSince1970: 1_796_000_000) },
                       uptime: { 0 }, settings: { Settings() })
    }

    func suite() throws -> (store: SettingsStore, defaults: UserDefaults, name: String) {
        let name = "wifinap-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        return (SettingsStore(defaults: defaults), defaults, name)
    }

    @Test func unloadsBothLabelsWhileTheLockIsStillFreeThenRemovesBothPlistsAndPurgesBothDomains() async throws {
        let home = try tempHome()
        let dir = Paths.supportDirectory(home: home.path)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let lockPath = Paths.lockFile(in: dir).path
        let probe = Probe()
        let runner = HookRunner { line in
            guard line.contains(" bootout ") else { return }
            // A running instance holds the lock; here the lock must still be free at every bootout.
            let lock = try? RunLock.tryAcquire(path: lockPath)
            probe.record(lock != nil)
        }
        let agent = LaunchAgent(home: home, uid: 501, runner: runner)
        let legacy = agent.legacyTwin
        try agent.install(programPath: "/abs/wifinap")
        try FileManager.default.createDirectory(at: legacy.plistURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data("old".utf8).write(to: legacy.plistURL)
        let current = try suite()
        let old = try suite()
        defer {
            current.defaults.removePersistentDomain(forName: current.name)
            old.defaults.removePersistentDomain(forName: old.name)
        }
        current.store.write(.keepMuted, true)
        old.store.write(.keepMuted, true)
        old.store.writePause(.untilResume)
        let before = runner.calls.count

        try await performUninstall(directory: dir, agent: agent, legacy: legacy, purge: current.store,
                                   purgeLegacy: old.store, radios: FakeRadios(wifi: true, bluetooth: true),
                                   audio: FakeAudio(), environment: environment(), log: RecordingLog(), onWait: {})

        let calls = Array(runner.calls.dropFirst(before))
        #expect(calls == ["/bin/launchctl bootout gui/501/\(bundleIdentifier)",
                          "/bin/launchctl bootout gui/501/\(legacyBundleIdentifier)"])
        #expect(probe.values.suffix(2) == [true, true])
        #expect(!FileManager.default.fileExists(atPath: agent.plistURL.path))
        #expect(!FileManager.default.fileExists(atPath: legacy.plistURL.path))
        #expect(current.store.read() == Settings())
        #expect(old.store.read() == Settings())
    }

    @Test func withoutPurgeBothDomainsStay() async throws {
        let home = try tempHome()
        let dir = Paths.supportDirectory(home: home.path)
        let agent = LaunchAgent(home: home, uid: 501, runner: FakeRunner())
        let current = try suite()
        let old = try suite()
        defer {
            current.defaults.removePersistentDomain(forName: current.name)
            old.defaults.removePersistentDomain(forName: old.name)
        }
        current.store.write(.keepMuted, true)
        old.store.write(.keepMuted, true)
        try await performUninstall(directory: dir, agent: agent, legacy: agent.legacyTwin, purge: nil,
                                   purgeLegacy: nil, radios: FakeRadios(wifi: true, bluetooth: true),
                                   audio: FakeAudio(), environment: environment(), log: RecordingLog(), onWait: {})
        #expect(current.store.read().keepMuted)
        #expect(old.store.read().keepMuted)
    }

    @Test func aFailingBootoutOfTheOldLabelStopsBeforeTheLock() async throws {
        let home = try tempHome()
        let dir = Paths.supportDirectory(home: home.path)
        let runner = FakeRunner()
        runner.results["bootout gui/501/\(legacyBundleIdentifier)"] = ProcessResult(status: 5, output: "boom")
        let agent = LaunchAgent(home: home, uid: 501, runner: runner)
        await #expect(throws: LaunchAgentError.self) {
            try await performUninstall(directory: dir, agent: agent, legacy: agent.legacyTwin, purge: nil,
                                       purgeLegacy: nil, radios: FakeRadios(wifi: true, bluetooth: true),
                                       audio: FakeAudio(), environment: environment(), log: RecordingLog(), onWait: {})
        }
        #expect(!FileManager.default.fileExists(atPath: Paths.lockFile(in: dir).path))
    }
}

@MainActor
@Suite struct UninstallTests {
    let state = SavedState(active: true, savedAt: Date(timeIntervalSince1970: 1_795_000_000), restoredAt: nil,
                           wifi: RadioEntry(wasOn: true), bluetooth: RadioEntry(wasOn: true), audio: [])

    func environment(lidClosed: Bool) -> RunEnvironment {
        RunEnvironment(lid: { LidState(closed: lidClosed, causesSleep: true) }, externalDisplays: { 0 },
                       audioAvailable: { true }, now: { Date(timeIntervalSince1970: 1_796_000_000) },
                       uptime: { 0 }, settings: { Settings() })
    }

    func setup(_ saved: SavedState?) throws -> (dir: URL, agent: LaunchAgent, runner: FakeRunner) {
        let home = try tempHome()
        let dir = Paths.supportDirectory(home: home.path)
        let runner = FakeRunner()
        let agent = LaunchAgent(home: home, uid: 501, runner: runner)
        try agent.install(programPath: "/abs/wifinap")
        if let saved { try StateStore(directory: dir).write(saved) }
        return (dir, agent, runner)
    }

    @Test func restoresThenRemovesPlistAndSavedStateEvenWithTheLidClosed() async throws {
        let (dir, agent, runner) = try setup(state)
        let radios = FakeRadios(wifi: false, bluetooth: false)
        let log = RecordingLog()
        let restored = try await performUninstall(directory: dir, agent: agent, legacy: agent.legacyTwin, purge: nil, purgeLegacy: nil, radios: radios, audio: FakeAudio(),
                                   environment: environment(lidClosed: true), log: log, onWait: {})
        #expect(restored)
        #expect(radios.calls == ["wifi on", "bluetooth on"])
        #expect(radios.state == (true, true))
        #expect(!FileManager.default.fileExists(atPath: StateStore(directory: dir).fileURL.path))
        #expect(!FileManager.default.fileExists(atPath: agent.plistURL.path))
        #expect(runner.calls.suffix(2) == ["/bin/launchctl bootout gui/501/io.github.muellerei.wifinap",
                                           "/bin/launchctl bootout gui/501/\(legacyBundleIdentifier)"])
    }

    /// A damaged file restores nothing, so uninstall must not claim it did.
    @Test func aDamagedStateFileCountsAsNothingRestored() async throws {
        let (dir, agent, _) = try setup(nil)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{not json".utf8).write(to: StateStore(directory: dir).fileURL)
        let radios = FakeRadios(wifi: false, bluetooth: false)
        let restored = try await performUninstall(directory: dir, agent: agent, legacy: agent.legacyTwin, purge: nil, purgeLegacy: nil, radios: radios, audio: FakeAudio(),
                                   environment: environment(lidClosed: false), log: RecordingLog(), onWait: {})
        #expect(!restored)
        #expect(radios.calls.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: StateStore(directory: dir).fileURL.path))
    }

    @Test func uninstallRemovesTheSleepFileEvenWhenItIsDamaged() async throws {
        let (dir, agent, _) = try setup(nil)
        let sleepStore = FileSleepStore(directory: dir)
        try sleepStore.write(SleepFile(current: SleepRecord(start: Date(timeIntervalSince1970: 1_796_000_000)), last: nil))
        let log = RecordingLog()
        try await performUninstall(directory: dir, agent: agent, legacy: agent.legacyTwin, purge: nil, purgeLegacy: nil, radios: FakeRadios(wifi: true, bluetooth: true),
                                   audio: FakeAudio(), environment: environment(lidClosed: false), log: log, onWait: {})
        #expect(!FileManager.default.fileExists(atPath: sleepStore.fileURL.path))
        #expect(!log.contains("sleep record"))

        let (dir2, agent2, _) = try setup(nil)
        try FileManager.default.createDirectory(at: dir2, withIntermediateDirectories: true)
        try Data("{broken".utf8).write(to: FileSleepStore(directory: dir2).fileURL)
        try await performUninstall(directory: dir2, agent: agent2, legacy: agent2.legacyTwin, purge: nil, purgeLegacy: nil, radios: FakeRadios(wifi: true, bluetooth: true),
                                   audio: FakeAudio(), environment: environment(lidClosed: false), log: log, onWait: {})
        #expect(!FileManager.default.fileExists(atPath: FileSleepStore(directory: dir2).fileURL.path))
    }

    @Test func uninstallWithoutASleepFileCreatesNone() async throws {
        let (dir, agent, _) = try setup(nil)
        try await performUninstall(directory: dir, agent: agent, legacy: agent.legacyTwin, purge: nil, purgeLegacy: nil, radios: FakeRadios(wifi: true, bluetooth: true),
                                   audio: FakeAudio(), environment: environment(lidClosed: false), log: RecordingLog(), onWait: {})
        #expect(!FileManager.default.fileExists(atPath: FileSleepStore(directory: dir).fileURL.path))
    }

    @Test func nothingIsSwitchedOffAndAnUnsavedStateStillCleansUp() async throws {
        let (dir, agent, _) = try setup(nil)
        let radios = FakeRadios(wifi: true, bluetooth: false)
        let restored = try await performUninstall(directory: dir, agent: agent, legacy: agent.legacyTwin, purge: nil, purgeLegacy: nil, radios: radios, audio: FakeAudio(),
                                   environment: environment(lidClosed: false), log: RecordingLog(), onWait: {})
        #expect(!restored)
        #expect(radios.calls.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: agent.plistURL.path))
    }

    @Test func settingsStayWithoutPurgeAndGoWithIt() async throws {
        let name = "wifinap-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults)
        store.write(.keepMuted, true)
        store.writePause(.untilResume)

        let first = try setup(nil)
        try await performUninstall(directory: first.dir, agent: first.agent, legacy: first.agent.legacyTwin, purge: nil, purgeLegacy: nil, radios: FakeRadios(wifi: true, bluetooth: true),
                                   audio: FakeAudio(), environment: environment(lidClosed: false), log: RecordingLog(), onWait: {})
        #expect(store.read().keepMuted == true)
        #expect(store.read().pause == .untilResume)

        let second = try setup(nil)
        try await performUninstall(directory: second.dir, agent: second.agent, legacy: second.agent.legacyTwin, purge: store, purgeLegacy: nil, radios: FakeRadios(wifi: true, bluetooth: true),
                                   audio: FakeAudio(), environment: environment(lidClosed: false), log: RecordingLog(), onWait: {})
        #expect(store.read() == Settings())
    }

    @Test func aFailingBootoutStopsEverything() async throws {
        let (dir, agent, runner) = try setup(state)
        runner.results["bootout"] = ProcessResult(status: 5, output: "boom")
        let radios = FakeRadios(wifi: false, bluetooth: false)
        await #expect(throws: LaunchAgentError.self) {
            try await performUninstall(directory: dir, agent: agent, legacy: agent.legacyTwin, purge: nil, purgeLegacy: nil, radios: radios, audio: FakeAudio(),
                                       environment: environment(lidClosed: true), log: RecordingLog(), onWait: {})
        }
        #expect(radios.calls.isEmpty)
        #expect(FileManager.default.fileExists(atPath: agent.plistURL.path))
    }

    @Test func waitsForTheLockOfARunningInstance() async throws {
        let (dir, agent, _) = try setup(state)
        let waited = LockedFlag()
        let radios = FakeRadios(wifi: false, bluetooth: false)
        // Free the lock once the uninstall reports that it waits (the holder is the only reference).
        let holder = Holder(try #require(try RunLock.tryAcquire(path: dir.appendingPathComponent("run.lock").path)))
        try await performUninstall(directory: dir, agent: agent, legacy: agent.legacyTwin, purge: nil, purgeLegacy: nil, radios: radios, audio: FakeAudio(),
                                   environment: environment(lidClosed: false), log: RecordingLog(),
                                   onWait: { waited.set(true); holder.release() })
        #expect(waited.value)
        #expect(radios.state == (true, true))
    }
}

final class Holder: @unchecked Sendable {
    private var lock: RunLock?
    init(_ lock: RunLock) { self.lock = lock }
    func release() { lock = nil }
}

@Suite struct StatusReaderTests {
    func reader(dir: URL, runner: FakeRunner, now: Date = Date(timeIntervalSince1970: 1_796_000_000)) -> StatusReader {
        StatusReader(directory: dir, runner: runner, settings: { Settings(exemptClamshell: false, keepMuted: true, onlyOnBattery: true) },
                     lid: { .open }, wifi: { .on }, bluetooth: { (.off, nil) }, now: { now }, version: "9.8.7")
    }

    @Test func showsServiceNotRunningWithoutALockHolder() throws {
        let dir = Paths.supportDirectory(home: try tempHome().path)
        let text = reader(dir: dir, runner: FakeRunner()).text()
        #expect(text.hasPrefix("version: 9.8.7\nservice: not running\nlid: open\nwifi: on\nbluetooth: off\nsaved: none\n"))
        #expect(text.contains("keepMuted: true"))
        #expect(text.contains("onlyOnBattery: true"))
    }

    @Test func showsAdministratorNoteAndLastWifiFailureFromTheWholeLog() throws {
        let dir = Paths.supportDirectory(home: try tempHome().path)
        let runner = FakeRunner()
        // The failing line is older than the last ten lines that are printed.
        let filler = (1...12).map { "2026-12-03 05:00:\(String(format: "%02d", $0)).000 Df wifinap[1:2] [x:run] event \($0)" }
        runner.results["log"] = ProcessResult(status: 0, output:
            (["2026-12-03 01:00:00.000 Ef wifinap[1:2] [x:run] wifi off failed: read back on, setPower failed: NSPOSIXErrorDomain 1"]
             + filler).joined(separator: "\n") + "\n")
        var r = reader(dir: dir, runner: runner)
        r.wifiNeedsAdministrator = { true }
        let text = r.text()
        #expect(text.contains("\nwifi: on (switching needs an administrator password, last switch failed: NSPOSIXErrorDomain 1)\n"))
        #expect(!text.contains("setPower failed"))
    }

    @Test func showsWhyBluetoothIsMissing() throws {
        let dir = Paths.supportDirectory(home: try tempHome().path)
        var r = reader(dir: dir, runner: FakeRunner())
        r.bluetooth = { (.missing, .unexpectedAnswer) }
        #expect(r.text().contains("\nbluetooth: missing (unexpected answer from control function)\n"))
    }

    @Test func showsServiceRunningWhileTheLockIsHeld() throws {
        let dir = Paths.supportDirectory(home: try tempHome().path)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let held = try RunLock.tryAcquire(path: dir.appendingPathComponent("run.lock").path)
        #expect(reader(dir: dir, runner: FakeRunner()).text().hasPrefix("version: 9.8.7\nservice: running\n"))
        withExtendedLifetime(held) {}
        #expect(reader(dir: dir, runner: FakeRunner()).text().hasPrefix("version: 9.8.7\nservice: running\n"))
    }

    @Test func freeLockMeansNotRunningAndIsLeftFree() throws {
        let dir = Paths.supportDirectory(home: try tempHome().path)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let path = dir.appendingPathComponent("run.lock").path
        try RunLock.tryAcquire(path: path).map { _ in }
        #expect(reader(dir: dir, runner: FakeRunner()).text().contains("\nservice: not running\n"))
        #expect(try RunLock.tryAcquire(path: path) != nil)
    }

    @Test func readsTheSavedStateAtEveryCall() throws {
        let dir = Paths.supportDirectory(home: try tempHome().path)
        var r = reader(dir: dir, runner: FakeRunner())
        r.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        #expect(r.text().contains("saved: none"))
        try StateStore(directory: dir).write(SavedState(
            active: true, savedAt: Date(timeIntervalSince1970: 1_796_000_000), restoredAt: nil,
            wifi: RadioEntry(wasOn: true), bluetooth: nil,
            audio: [AudioEntry(uid: "a", muted: false, volume: 0.5, restored: false)]))
        #expect(r.text().contains("saved: active since 2026-11-30T09:53:20+0900, open audio entries: 1"))
    }

    @Test func damagedSavedStateIsReportedNotThrown() throws {
        let dir = Paths.supportDirectory(home: try tempHome().path)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{".utf8).write(to: StateStore(directory: dir).fileURL)
        #expect(reader(dir: dir, runner: FakeRunner()).text().contains("saved: unreadable"))
    }

    @Test func readsTheLastSleepFromTheSleepFile() throws {
        let dir = Paths.supportDirectory(home: try tempHome().path)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var r = reader(dir: dir, runner: FakeRunner())
        r.timeZone = .gmt
        #expect(r.text().contains("\nlast sleep: none recorded\n"))
        let last = SleepRecord(start: Date(timeIntervalSince1970: 1_796_000_000), end: Date(timeIntervalSince1970: 1_796_003_600),
                               wakes: [WakeRecord(time: Date(timeIntervalSince1970: 1_796_001_000), reason: "x", type: "Notification")])
        let open = SleepRecord(start: Date(timeIntervalSince1970: 1_796_010_000))
        try FileSleepStore(directory: dir).write(SleepFile(current: open, last: last))
        let text = r.text()
        #expect(text.contains("\nlast sleep: 2026-11-30T00:53:20Z to 2026-11-30T01:53:20Z (1 h 0 min), wakes: 1, unusual: 1\n"))
        #expect(text.contains("\nunusual wake: 2026-11-30T01:10:00Z Notification (x)\n"))
    }

    @Test func aSleepFileWithoutALastPhaseReadsAsNoneRecorded() throws {
        let dir = Paths.supportDirectory(home: try tempHome().path)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileSleepStore(directory: dir).write(SleepFile(current: SleepRecord(start: Date()), last: nil))
        #expect(reader(dir: dir, runner: FakeRunner()).text().contains("\nlast sleep: none recorded\n"))
    }

    @Test func aDamagedOrForeignSleepFileIsReportedNotThrown() throws {
        let dir = Paths.supportDirectory(home: try tempHome().path)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = FileSleepStore(directory: dir).fileURL
        try Data("{".utf8).write(to: file)
        let expected = "\nlast sleep: unreadable (the file is damaged or from another version)\n"
        #expect(reader(dir: dir, runner: FakeRunner()).text().contains(expected))
        try Data(#"{"version": 99, "current": null, "last": null}"#.utf8).write(to: file)
        #expect(reader(dir: dir, runner: FakeRunner()).text().contains(expected))
    }

    @Test func protocolLinesComeFromLogShowAndFailureGivesTheHint() throws {
        let dir = Paths.supportDirectory(home: try tempHome().path)
        let runner = FakeRunner()
        runner.results["log"] = ProcessResult(status: 0, output: "Filtering the log data using x\nTimestamp  Ty\n2026 N wifi off\n")
        let ok = reader(dir: dir, runner: runner).text()
        #expect(ok.hasSuffix("\n\n2026 N wifi off"))
        #expect(runner.calls == ["/usr/bin/log show --predicate subsystem == \"io.github.muellerei.wifinap\" --last 24h --style compact"])

        runner.results["log"] = ProcessResult(status: 1, output: "log: Cannot run while sandboxed")
        #expect(reader(dir: dir, runner: runner).text().contains("protocol lines unavailable"))
    }
}

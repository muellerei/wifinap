import Foundation
import WifinapCore

// The program's work for `install`, `uninstall` and `status` is split into parts so tests can
// drive each with stand-ins for `launchctl`, `log show`, the radios and the home directory.

/// Removes what wifinap switched off and what it installed. Order: unload the service (it ends,
/// the lock is free), take the lock here, restore through the same action queue as the service
/// (`decide(.uninstall)`), then remove the LaunchAgent plist, the saved state and the sleep record.
/// Returns whether a readable saved state was there to restore from. A damaged file restores
/// nothing, so it counts as none.
@MainActor @discardableResult
func performUninstall(directory: URL, agent: LaunchAgent, purge: SettingsStore?, radios: RadioControl,
                      audio: AudioControl, environment: RunEnvironment, log: RunLogger,
                      onWait: () -> Void) async throws -> Bool {
    try agent.bootout()
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let lock = try RunLock.acquire(path: Paths.lockFile(in: directory).path, onWait: onWait)
    let store = StateStore(directory: directory)
    let hadSaved = (try? store.read()) != nil
    let service = RunService(radios: radios, audio: audio, store: store, environment: environment, log: log)
    service.startUninstall()
    await service.waitUntilIdle()
    // Also when the queue gave up on a slow call: the saved state goes either way.
    try store.delete()
    try FileSleepStore(directory: directory).delete()
    try agent.removePlist()
    purge?.purge()
    withExtendedLifetime(lock) {}
    return hadSaved
}

/// Collects the state for `status`; every call reads it anew.
struct StatusReader: Sendable {
    var directory: URL
    var runner: ProcessRunner
    var settings: @Sendable () -> Settings
    var lid: @Sendable () -> LidReading
    var wifi: @Sendable () -> RadioReading
    var bluetooth: @Sendable () -> (reading: RadioReading, reason: BluetoothMissingReason?)
    var bluetoothAuthorization: @Sendable () -> BluetoothAuthorization = { .allowedAlways }
    var wifiNeedsAdministrator: @Sendable () -> Bool = { false }
    var now: @Sendable () -> Date
    var timeZone: TimeZone = .current
    var version: String = "unknown"

    /// A running instance holds `run.lock`; a free lock means none runs.
    private func serviceRunning() -> Bool {
        let path = Paths.lockFile(in: directory).path
        guard FileManager.default.fileExists(atPath: path) else { return false }
        do {
            let lock = try RunLock.tryAcquire(path: path)
            withExtendedLifetime(lock) {}
            return lock == nil
        } catch {
            return false
        }
    }

    private func saved() -> SavedStatus {
        do {
            guard let state = try StateStore(directory: directory).read() else { return .none }
            let since = state.active ? state.savedAt : (state.restoredAt ?? state.savedAt)
            return .state(active: state.active, since: since, openAudio: state.openAudio(now: now()).count)
        } catch {
            return .unreadable
        }
    }

    private func lastSleep() -> SleepStatus {
        do {
            guard let record = try FileSleepStore(directory: directory).read()?.last else { return .none }
            return .recorded(record)
        } catch {
            return .unreadable
        }
    }

    /// The printed tail and the last Wi-Fi switch failure, which can lie before that tail.
    private func log() -> (outcome: LogOutcome, wifiFailure: String?) {
        let result = runner.run("/usr/bin/log", ["show", "--predicate", Commands.logPredicate,
                                                 "--last", "24h", "--style", "compact"])
        guard result.status == 0 else { return (.unavailable, nil) }
        return (.lines(Commands.logTail(result.output)), Commands.lastWifiFailure(result.output))
    }

    func text() -> String {
        let bluetooth = bluetooth()
        let log = log()
        let snapshot = StatusSnapshot(version: version, serviceRunning: serviceRunning(), lid: lid(), wifi: wifi(),
                                      bluetooth: bluetooth.reading, bluetoothMissingReason: bluetooth.reason,
                                      bluetoothAuthorization: bluetoothAuthorization(),
                                      wifiNeedsAdministrator: wifiNeedsAdministrator(),
                                      wifiLastFailure: log.wifiFailure,
                                      saved: saved(), settings: settings(), now: now(),
                                      lastSleep: lastSleep())
        return Commands.statusText(snapshot, log: log.outcome, timeZone: timeZone)
    }
}

/// Entry points for `main`, wired to the real system.
public enum Cli {
    private static func fail(_ text: String) -> Int32 {
        FileHandle.standardError.write(Data((text + "\n").utf8))
        return 1
    }

    private static var agent: LaunchAgent {
        LaunchAgent(home: URL(fileURLWithPath: Paths.home()),
                    uid: getuid(), runner: SystemProcessRunner())
    }

    public static func install(programPath: String) -> Int32 {
        do {
            try agent.install(programPath: programPath)
            print("installed \(agent.plistURL.path) (runs `\(programPath) run`)")
            return 0
        } catch {
            return fail("wifinap install: \(error)")
        }
    }

    @MainActor
    public static func uninstall(purge: Bool) async -> Int32 {
        do {
            let restored = try await performUninstall(
                directory: Paths.supportDirectory(), agent: agent,
                purge: purge ? SettingsStore(defaults: .standard) : nil,
                radios: SystemRadios(), audio: CoreAudioOutputs(), environment: .system,
                log: SystemRunLogger(), onWait: { print("waiting for running instance") })
            print("uninstalled; " + (restored ? "restored what was saved, LaunchAgent and saved state removed"
                                              : "nothing saved to restore, LaunchAgent removed")
                  + (purge ? ", settings removed" : ""))
            return 0
        } catch {
            return fail("wifinap uninstall: \(error)")
        }
    }

    /// Writes the pause (`.none` is `resume`) and prints what it did.
    public static func setPause(_ pause: Pause) -> Int32 {
        SettingsStore(defaults: .standard).writePause(pause)
        print(Commands.pauseConfirmation(pause))
        return 0
    }

    /// Prints the status; the exit code is always 0.
    public static func status() -> Int32 {
        let bluetooth = Bluetooth()
        let reader = StatusReader(
            directory: Paths.supportDirectory(), runner: SystemProcessRunner(),
            settings: { SettingsStore(defaults: .standard).read() },
            lid: { Lid.read().map { $0.closed ? .closed : .open } ?? .unknown },
            wifi: { WiFi.read() }, bluetooth: { bluetooth.readWithReason() },
            bluetoothAuthorization: { bluetooth.authorization() },
            wifiNeedsAdministrator: { WiFi.requiresAdministratorForPower() }, now: { Date() },
            version: ProgramVersion.current ?? "unknown")
        print(reader.text())
        return 0
    }
}

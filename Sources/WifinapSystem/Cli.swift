import Foundation
import WifinapCore

// The program's work for `install`, `uninstall` and `status` is split into parts so tests can
// drive each with stand-ins for `launchctl`, `log show`, the radios and the home directory.

/// Installs the LaunchAgent and moves an install of the earlier identifier out of the way: unload
/// the old agent, remove its plist, then write and load the new one. Unloading first lets the new
/// service wait only briefly for the lock the old process holds. Returns whether the old plist was
/// there. Stays after the options move is gone: without it `uninstall` and `install` would leave
/// a service under the old label running.
func performInstall(agent: LaunchAgent, legacy: LaunchAgent, programPath: String) throws -> Bool {
    let hadLegacy = FileManager.default.fileExists(atPath: legacy.plistURL.path)
    try legacy.bootout()
    do {
        try legacy.removePlist()
    } catch {
        throw LaunchAgentError.legacyNotRemoved("\(error)")
    }
    try agent.install(programPath: programPath)
    return hadLegacy
}

/// Removes what wifinap switched off and what it installed. Order: unload the service under both
/// labels (it ends, the lock is free; a service under the old label holds the lock too, and
/// unloading only the new label would leave `acquire` waiting for good), take the lock here,
/// restore through the same action queue as the service (`decide(.uninstall)`), then remove both
/// LaunchAgent plists, the saved state and the sleep record.
/// Returns whether a readable saved state was there to restore from. A damaged file restores
/// nothing, so it counts as none.
@MainActor @discardableResult
func performUninstall(directory: URL, agent: LaunchAgent, legacy: LaunchAgent, purge: SettingsStore?,
                      purgeLegacy: SettingsStore?, radios: RadioControl,
                      audio: AudioControl, environment: RunEnvironment, log: RunLogger,
                      onWait: () -> Void) async throws -> Bool {
    try agent.bootout()
    try legacy.bootout()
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
    try legacy.removePlist()
    purge?.purge()
    purgeLegacy?.purge()
    withExtendedLifetime(lock) {}
    return hadSaved
}

/// What a command prints and how it ends; `Cli` writes `out` to stdout and `err` to stderr.
struct CommandResult: Equatable {
    var code: Int32 = 0
    var out: String = ""
    var err: String = ""
}

/// `wifinap config`. While the plist of the earlier identifier is there, the old service reads the
/// old domain: a read adds the notice on stderr (the values do not hold for that service), a write
/// is refused and writes nothing. A read shows what the old service uses (`displayDefaults`).
func performConfig(_ config: ConfigCommand, defaults: UserDefaults, legacyDefaults: UserDefaults? = nil,
                   home: URL) -> CommandResult {
    let present = legacyAgentPresent(home: home)
    let notice = present ? Commands.legacyInstallLine : ""
    let store = SettingsStore(defaults: defaults)
    let shown = SettingsStore(defaults: displayDefaults(legacyPresent: present, legacy: legacyDefaults,
                                                        current: defaults))
    switch config {
    case .showAll:
        return CommandResult(out: Commands.lines(shown.read()).joined(separator: "\n"), err: notice)
    case .show(let key):
        return CommandResult(out: Commands.lines(shown.read(), keys: [key]).joined(separator: "\n"), err: notice)
    case .set(let key, let value):
        if !notice.isEmpty { return CommandResult(code: 1, err: notice) }
        store.write(key, value)
        return CommandResult(out: Commands.lines(store.read(), keys: [key]).joined(separator: "\n"))
    }
}

/// `wifinap pause` and `resume` (`.none`). Refused while the plist of the earlier identifier is
/// there, for the same reason as `config <key> <value>`.
func performSetPause(_ pause: Pause, defaults: UserDefaults, home: URL) -> CommandResult {
    if legacyAgentPresent(home: home) { return CommandResult(code: 1, err: Commands.legacyInstallLine) }
    SettingsStore(defaults: defaults).writePause(pause)
    return CommandResult(out: Commands.pauseConfirmation(pause))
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
    var legacyAgentPresent: @Sendable () -> Bool = { false }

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
                                      lastSleep: lastSleep(), legacyAgentPresent: legacyAgentPresent())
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
        LaunchAgent(home: home,
                    uid: getuid(), runner: SystemProcessRunner())
    }

    private static var home: URL { URL(fileURLWithPath: Paths.home()) }

    private static var legacyDefaults: UserDefaults? { UserDefaults(suiteName: legacyBundleIdentifier) }

    private static var legacyAgent: LaunchAgent {
        LaunchAgent.legacy(home: home)
    }

    public static func install(programPath: String) -> Int32 {
        do {
            if try performInstall(agent: agent, legacy: legacyAgent, programPath: programPath) {
                print("removed old LaunchAgent \(legacyBundleIdentifier)")
            }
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
                directory: Paths.supportDirectory(), agent: agent, legacy: legacyAgent,
                purge: purge ? SettingsStore(defaults: .standard) : nil,
                purgeLegacy: purge ? UserDefaults(suiteName: legacyBundleIdentifier).map { SettingsStore(defaults: $0) } : nil,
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

    private static func emit(_ result: CommandResult) -> Int32 {
        if !result.err.isEmpty { FileHandle.standardError.write(Data((result.err + "\n").utf8)) }
        if result.code == 0 { print(result.out) }
        return result.code
    }

    /// Runs `config` with the parsed command.
    public static func config(_ config: ConfigCommand) -> Int32 {
        emit(performConfig(config, defaults: .standard, legacyDefaults: legacyDefaults, home: home))
    }

    /// Writes the pause (`.none` is `resume`) and prints what it did.
    public static func setPause(_ pause: Pause) -> Int32 {
        emit(performSetPause(pause, defaults: .standard, home: home))
    }

    /// Prints the status; the exit code is always 0.
    public static func status() -> Int32 {
        let bluetooth = Bluetooth()
        let reader = StatusReader(
            directory: Paths.supportDirectory(), runner: SystemProcessRunner(),
            settings: {
                SettingsStore(defaults: displayDefaults(legacyPresent: legacyAgentPresent(home: home),
                                                        legacy: legacyDefaults, current: .standard)).read()
            },
            lid: { Lid.read().map { $0.closed ? .closed : .open } ?? .unknown },
            wifi: { WiFi.read() }, bluetooth: { bluetooth.readWithReason() },
            bluetoothAuthorization: { bluetooth.authorization() },
            wifiNeedsAdministrator: { WiFi.requiresAdministratorForPower() }, now: { Date() },
            version: ProgramVersion.current ?? "unknown",
            legacyAgentPresent: { legacyAgentPresent(home: home) })
        print(reader.text())
        return 0
    }
}

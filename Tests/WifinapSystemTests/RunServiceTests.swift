import Foundation
import Testing
import WifinapCore
@testable import WifinapSystem

/// Radios that exist only in memory; nothing here touches the real Wi-Fi or Bluetooth.
final class FakeRadios: RadioControl, @unchecked Sendable {
    private let lock = NSLock()
    private var wifiOn: Bool
    private var bluetoothOn: Bool
    private var _calls: [String] = []
    private var _readTimes: [TimeInterval] = []
    /// Seconds each `set` call blocks before it takes effect.
    var bluetoothDelay: TimeInterval = 0
    var wifiDelay: TimeInterval = 0
    /// Seconds the very first `set` call blocks before it is recorded (a slow machine starting up).
    var firstCallDelay: TimeInterval = 0
    /// Attempts a switch-on reports (a cold start needs a second one).
    var bluetoothOnAttempts = 1
    /// Wi-Fi switch-on calls that leave the radio off (the read-back shows `off`) before one takes.
    var wifiOnFailures = 0
    /// The Wi-Fi switch-off leaves the radio on (the read-back shows `on`).
    var wifiOffFails = false
    /// Seconds each read blocks.
    var readDelay: TimeInterval = 0
    /// Extra seconds a Wi-Fi read blocks (a hanging CoreWLAN call).
    var wifiReadDelay: TimeInterval = 0
    /// What the system says about the Bluetooth grant; changes between events like the real one.
    var authorization: BluetoothAuthorization = .allowedAlways

    init(wifi: Bool, bluetooth: Bool) {
        wifiOn = wifi
        bluetoothOn = bluetooth
    }

    var calls: [String] { lock.lock(); defer { lock.unlock() }; return _calls }
    var state: (wifi: Bool, bluetooth: Bool) { lock.lock(); defer { lock.unlock() }; return (wifiOn, bluetoothOn) }

    private var firstCallPending = true
    private func record(_ call: String) {
        lock.lock()
        let slow = firstCallPending && firstCallDelay > 0
        firstCallPending = false
        lock.unlock()
        if slow { Thread.sleep(forTimeInterval: firstCallDelay) }
        lock.lock(); _calls.append(call); lock.unlock()
    }
    private func update(_ body: () -> Void) { lock.lock(); body(); lock.unlock() }

    /// Uptime of every read, to tell the reads of a poll from the reads of a close.
    var readTimes: [TimeInterval] { lock.lock(); defer { lock.unlock() }; return _readTimes }

    /// The user switches a radio by hand: no call is recorded.
    func switchByHand(wifi: Bool? = nil, bluetooth: Bool? = nil) {
        update {
            if let wifi { wifiOn = wifi }
            if let bluetooth { bluetoothOn = bluetooth }
        }
    }

    func readWiFi() -> RadioReading {
        lock.lock(); _readTimes.append(ProcessInfo.processInfo.systemUptime); let on = wifiOn; lock.unlock()
        if readDelay > 0 { Thread.sleep(forTimeInterval: readDelay) }
        if wifiReadDelay > 0 { Thread.sleep(forTimeInterval: wifiReadDelay) }
        return on ? .on : .off
    }
    func readBluetooth(timeout: TimeInterval) -> RadioReading {
        lock.lock(); _readTimes.append(ProcessInfo.processInfo.systemUptime); let on = bluetoothOn; lock.unlock()
        if readDelay > 0 { Thread.sleep(forTimeInterval: readDelay) }
        return on ? .on : .off
    }

    func bluetoothAuthorization(timeout: TimeInterval) -> BluetoothAuthorization {
        lock.lock(); defer { lock.unlock() }
        return authorization
    }

    func setWiFi(_ on: Bool) -> SwitchResult {
        record("wifi \(on ? "on" : "off")")
        if wifiDelay > 0 { Thread.sleep(forTimeInterval: wifiDelay) }
        var failing = false
        update {
            if !on && wifiOffFails {
                failing = true
            } else if on && wifiOnFailures > 0 {
                wifiOnFailures -= 1
                failing = true
            } else {
                wifiOn = on
            }
        }
        if failing {
            return SwitchResult(reading: on ? .off : .on, succeeded: false,
                                error: "read back \(on ? "off" : "on"), wanted \(on ? "on" : "off")", attempts: 1)
        }
        return SwitchResult(reading: on ? .on : .off, succeeded: true, error: nil, attempts: 1)
    }

    func setBluetooth(_ on: Bool, timeout: TimeInterval) -> SwitchResult {
        record("bluetooth \(on ? "on" : "off")")
        if bluetoothDelay > 0 { Thread.sleep(forTimeInterval: bluetoothDelay) }
        update { bluetoothOn = on }
        return SwitchResult(reading: on ? .on : .off, succeeded: true, error: nil,
                            attempts: on ? bluetoothOnAttempts : 1)
    }
}

/// Output devices that exist only in memory; the real sound is never touched.
final class FakeAudio: AudioControl, @unchecked Sendable {
    private let lock = NSLock()
    private var _devices: [AudioDevice]
    private var _muteCount = 0
    private var _restored: [[String]] = []
    var muteDelay: TimeInterval = 0
    var restoreDelay: TimeInterval = 0
    private var _restoreStarts = 0
    /// Restores that have begun, also those still inside their delay.
    var restoreStarts: Int { lock.lock(); defer { lock.unlock() }; return _restoreStarts }

    init(devices: [AudioDevice] = []) { _devices = devices }

    var devices: [AudioDevice] {
        get { lock.lock(); defer { lock.unlock() }; return _devices }
        set { lock.lock(); _devices = newValue; lock.unlock() }
    }
    var muteCount: Int { lock.lock(); defer { lock.unlock() }; return _muteCount }
    var restoredCalls: [[String]] { lock.lock(); defer { lock.unlock() }; return _restored }

    func outputDevices() -> [AudioDevice] { devices }

    func muteAll() -> AudioMuteReport {
        lock.lock(); _muteCount += 1; lock.unlock()
        if muteDelay > 0 { Thread.sleep(forTimeInterval: muteDelay) }
        let all = devices
        devices = all.map { AudioDevice(uid: $0.uid, muted: true, volume: $0.volume) }
        return AudioMuteReport(muted: all.count, failed: 0)
    }

    func restore(_ entries: [AudioEntry]) -> Set<String> {
        lock.lock(); _restoreStarts += 1; lock.unlock()
        if restoreDelay > 0 { Thread.sleep(forTimeInterval: restoreDelay) }
        let present = Set(devices.map(\.uid))
        let done = entries.filter { present.contains($0.uid) }
        lock.lock(); _restored.append(entries.map(\.uid)); lock.unlock()
        devices = devices.map { d in
            done.first { $0.uid == d.uid }.map { AudioDevice(uid: d.uid, muted: $0.muted, volume: $0.volume) } ?? d
        }
        return Set(done.map(\.uid))
    }
}

final class RecordingLog: RunLogger, @unchecked Sendable {
    private let lock = NSLock()
    private var _lines: [String] = []
    var lines: [String] { lock.lock(); defer { lock.unlock() }; return _lines }
    /// Called with every line after it is recorded, on the thread that logged it.
    var onLine: (@Sendable (String) -> Void)?
    func notice(_ text: String) { add("N " + text) }
    func error(_ text: String) { add("E " + text) }
    private func add(_ line: String) {
        lock.lock(); _lines.append(line); lock.unlock()
        onLine?(line)
    }
    func contains(_ part: String) -> Bool { lines.contains { $0.contains(part) } }
}

final class FakeLid: @unchecked Sendable {
    private let lock = NSLock()
    private var _closed = false
    private var _onMains = false
    var onMains: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _onMains }
        set { lock.lock(); _onMains = newValue; lock.unlock() }
    }
    private var _audioAvailable = true
    var audioAvailable: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _audioAvailable }
        set { lock.lock(); _audioAvailable = newValue; lock.unlock() }
    }
    var closed: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _closed }
        set { lock.lock(); _closed = newValue; lock.unlock() }
    }
}

final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var _date = Date(timeIntervalSince1970: 1_796_000_000)
    var date: Date {
        get { lock.lock(); defer { lock.unlock() }; return _date }
        set { lock.lock(); _date = newValue; lock.unlock() }
    }
}

/// Wake values the test sets; nothing reads the system.
final class FakeWake: WakeReadingSource, @unchecked Sendable {
    private let lock = NSLock()
    private var _reading: WakeReading?
    private var _boot: Date? = Date(timeIntervalSince1970: 1_795_000_000)
    var reading: WakeReading? {
        get { lock.lock(); defer { lock.unlock() }; return _reading }
        set { lock.lock(); _reading = newValue; lock.unlock() }
    }
    private var _reads = 0
    var reads: Int { lock.lock(); defer { lock.unlock() }; return _reads }
    func read() -> WakeReading? { lock.lock(); _reads += 1; lock.unlock(); return reading }
    var boot: Date? {
        get { lock.lock(); defer { lock.unlock() }; return _boot }
        set { lock.lock(); _boot = newValue; lock.unlock() }
    }
    func bootTime() -> Date? { boot }
}

/// Every write waits until `release()`; tells when one has started and how many finished.
final class BlockingSleepStore: SleepStore, @unchecked Sendable {
    private let lock = NSLock()
    private let gate = DispatchSemaphore(value: 0)
    private var _started = false
    private var _finished = 0
    var started: Bool { lock.lock(); defer { lock.unlock() }; return _started }
    var finished: Int { lock.lock(); defer { lock.unlock() }; return _finished }
    func release() { gate.signal() }
    func read() throws -> SleepFile? { nil }
    func write(_ file: SleepFile) throws {
        lock.lock(); _started = true; lock.unlock()
        gate.wait()
        lock.lock(); _finished += 1; lock.unlock()
    }
    func delete() throws {}
}

/// Every write fails.
final class FailingSleepStore: SleepStore, @unchecked Sendable {
    func read() throws -> SleepFile? { nil }
    func write(_ file: SleepFile) throws { throw SleepStoreError.writeFailed("disk full") }
    func delete() throws {}
}

struct WaitTimeout: Error, CustomStringConvertible {
    let what: String
    let seconds: TimeInterval
    var description: String { "timed out after \(seconds) s waiting for \(what)" }
}

@MainActor
final class Harness {
    let dir: URL
    let radios: FakeRadios
    let audio = FakeAudio()
    let log = RecordingLog()
    let lid = FakeLid()
    let clock = TestClock()
    let wake = FakeWake()
    let service: RunService
    var acknowledgements = 0

    init(wifi: Bool = true, bluetooth: Bool = true, sleepDeadline: TimeInterval = 2, keepMuted: Bool = false, onlyOnBattery: Bool = false, pause: Pause = .none,
         wifiRetryDelay: TimeInterval = 0.05, takeOverFirstDelay: TimeInterval = 0.4, takeOverInterval: TimeInterval = 0.1,
         sleepStore: (any SleepStore)? = nil, prepare: (URL) throws -> Void = { _ in }) throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wifinap-run-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try prepare(dir)
        radios = FakeRadios(wifi: wifi, bluetooth: bluetooth)
        let lid = self.lid
        let clock = self.clock
        let env = RunEnvironment(
            lid: { LidState(closed: lid.closed, causesSleep: true) },
            externalDisplays: { 0 }, audioAvailable: { lid.audioAvailable },
            now: { clock.date },
            uptime: { ProcessInfo.processInfo.systemUptime },
            settings: { Settings(keepMuted: keepMuted, onlyOnBattery: onlyOnBattery, pause: pause) },
            onMains: { lid.onMains })
        service = RunService(radios: radios, audio: audio, store: StateStore(directory: dir), environment: env, log: log,
                             sleepDeadline: sleepDeadline, wifiRetryDelay: wifiRetryDelay,
                             takeOverFirstDelay: takeOverFirstDelay, takeOverInterval: takeOverInterval,
                             wakeSource: wake, sleepStore: sleepStore)
        service.acknowledgeWillSleep = { [weak self] in self?.acknowledgements += 1 }
    }

    var store: StateStore { StateStore(directory: dir) }

    func send(_ events: Event...) {
        for event in events { service.handle(event) }
    }

    /// Waits for `count` more radio reads, i.e. that many polls of the hand-switch check.
    func waitForReads(_ count: Int, seconds: TimeInterval = 3) async -> Bool {
        let before = radios.readTimes.count
        return await wait(seconds: seconds) { radios.readTimes.count >= before + count }
    }

    /// Waits until `condition` holds and fails the test with `what` after `seconds`. Tests that must hit a
    /// window inside the restore wait for its first sign instead of a fixed time: a slow machine starts later.
    func waitFor(_ what: String, seconds: TimeInterval = 5, until condition: () -> Bool) async throws {
        if await !wait(seconds: seconds, until: condition) { throw WaitTimeout(what: what, seconds: seconds) }
    }

    /// Waits until `condition` holds; false after `seconds`.
    func wait(seconds: TimeInterval = 3, until condition: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !condition() {
            if Date() > end { return false }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return true
    }
}

@MainActor
@Suite struct RunServiceTests {
    @Test func lidCloseSwitchesBothOffAndOpenRestoresThem() async throws {
        let h = try Harness()
        h.lid.closed = true
        h.send(.lidClosed(causesSleep: true))
        await h.service.waitUntilIdle()
        #expect(h.radios.calls == ["wifi off", "bluetooth off"])
        #expect(try h.store.read()?.active == true)
        #expect(try h.store.read()?.wifi == RadioEntry(wasOn: true))

        h.lid.closed = false
        h.send(.lidOpened)
        await h.service.waitUntilIdle()
        #expect(h.radios.calls == ["wifi off", "bluetooth off", "wifi on", "bluetooth on"])
        #expect(h.radios.state == (true, true))
        #expect(try h.store.read() == nil)
        #expect(h.log.contains("wifi off: read back off"))
        #expect(h.log.contains("bluetooth on: read back on"))
    }

    @Test(arguments: [BluetoothAuthorization.denied, .restricted])
    func refusedBluetoothIsNotSwitchedButWiFiAndSoundAre(auth: BluetoothAuthorization) async throws {
        let h = try Harness()
        h.radios.authorization = auth
        h.lid.closed = true
        h.send(.lidClosed(causesSleep: true))
        await h.service.waitUntilIdle()
        #expect(h.radios.calls == ["wifi off"])
        #expect(h.audio.muteCount == 1)
        #expect(h.log.contains("bluetooth not authorized: \(auth.word)"))

        h.lid.closed = false
        h.send(.lidOpened)
        await h.service.waitUntilIdle()
        #expect(h.radios.calls == ["wifi off", "wifi on"])
    }

    @Test(arguments: [BluetoothAuthorization.notDetermined, .allowedAlways, .unknown])
    func otherGrantStatesSwitchBluetoothAsBefore(auth: BluetoothAuthorization) async throws {
        let h = try Harness()
        h.radios.authorization = auth
        h.lid.closed = true
        h.send(.lidClosed(causesSleep: true))
        await h.service.waitUntilIdle()
        #expect(h.radios.calls == ["wifi off", "bluetooth off"])
        #expect(!h.log.contains("not authorized"))
    }

    @Test func theGrantIsReadAgainAtEverySwitch() async throws {
        let h = try Harness()
        h.radios.authorization = .denied
        h.lid.closed = true
        h.send(.lidClosed(causesSleep: true))
        await h.service.waitUntilIdle()
        h.radios.authorization = .allowedAlways
        h.lid.closed = false
        h.send(.lidOpened)
        await h.service.waitUntilIdle()
        #expect(h.radios.calls == ["wifi off", "wifi on", "bluetooth on"])
    }

    @Test func startLogsTheGrantOnce() async throws {
        let h = try Harness()
        h.radios.authorization = .notDetermined
        h.service.start()
        await h.service.waitUntilIdle()
        #expect(h.log.lines.filter { $0.contains("bluetooth authorization: notDetermined") }.count == 1)
    }

    @Test func radioOffBeforeStaysOffAfterRestore() async throws {
        let h = try Harness(wifi: false, bluetooth: true)
        h.lid.closed = true
        h.send(.lidClosed(causesSleep: true))
        await h.service.waitUntilIdle()
        h.lid.closed = false
        h.send(.lidOpened)
        await h.service.waitUntilIdle()
        #expect(h.radios.calls == ["wifi off", "bluetooth off", "bluetooth on"])
        #expect(h.radios.state == (false, true))
    }

    @Test func saveFailureStillSwitchesAndRestoresFromMemory() async throws {
        let h = try Harness()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: h.dir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: h.dir.path) }
        h.lid.closed = true
        h.send(.lidClosed(causesSleep: true))
        await h.service.waitUntilIdle()
        #expect(h.radios.calls == ["wifi off", "bluetooth off"])
        #expect(h.log.lines.contains { $0.hasPrefix("E ") && $0.contains("save failed") })

        h.lid.closed = false
        h.send(.lidOpened)
        await h.service.waitUntilIdle()
        #expect(h.radios.state == (true, true))
        #expect(h.service.saved == nil)
    }

    @Test func startWithOpenLidAndActiveSavedStateRestores() async throws {
        let state = SavedState(active: true, savedAt: Date(timeIntervalSince1970: 1_795_000_000), restoredAt: nil,
                               wifi: RadioEntry(wasOn: true), bluetooth: RadioEntry(wasOn: true), audio: [])
        let h = try Harness(wifi: false, bluetooth: false) { try StateStore(directory: $0).write(state) }
        h.service.start()
        await h.service.waitUntilIdle()
        #expect(h.radios.state == (true, true))
        #expect(try h.store.read() == nil)
    }

    @Test func unknownBluetoothIsLeftOffWithANotice() async throws {
        let state = SavedState(active: true, savedAt: Date(timeIntervalSince1970: 1_795_000_000), restoredAt: nil,
                               wifi: RadioEntry(wasOn: true), bluetooth: RadioEntry(wasOn: nil), audio: [])
        let h = try Harness(wifi: false, bluetooth: false) { try StateStore(directory: $0).write(state) }
        h.service.start()
        await h.service.waitUntilIdle()
        #expect(h.radios.calls == ["wifi on"])
        #expect(h.log.lines.contains("N bluetooth state unknown at lid close, left off"))
    }

    @Test func corruptSavedStateIsLoggedKeptAndTreatedAsNone() async throws {
        let h = try Harness(wifi: false, bluetooth: false) {
            try Data("{ nope".utf8).write(to: StateStore(directory: $0).fileURL)
        }
        h.service.start()
        await h.service.waitUntilIdle()
        #expect(h.radios.calls.isEmpty)
        #expect(h.log.lines.contains { $0.hasPrefix("E ") && $0.contains("unusable") })
        #expect(FileManager.default.fileExists(atPath: h.store.fileURL.path))

        // The next lid close overwrites it.
        h.lid.closed = true
        h.send(.lidClosed(causesSleep: true))
        await h.service.waitUntilIdle()
        #expect(try h.store.read()?.active == true)
    }

    @Test func willSleepIsConfirmedAsSoonAsTheQueueIsEmpty() async throws {
        let h = try Harness()
        h.lid.closed = true
        h.send(.willSleep)
        await h.service.waitUntilIdle()
        #expect(h.radios.calls == ["wifi off", "bluetooth off"])
        #expect(h.acknowledgements == 1)
    }

    @Test func willSleepWithOpenLidIsConfirmedWithoutSwitching() async throws {
        let h = try Harness()
        h.send(.willSleep)
        await h.service.waitUntilIdle()
        #expect(h.radios.calls.isEmpty)
        #expect(h.acknowledgements == 1)
    }

    @Test func willSleepIsConfirmedAtTheDeadlineEvenWhileBluetoothHangs() async throws {
        let h = try Harness(sleepDeadline: 0.3)
        h.radios.bluetoothDelay = 1.2
        h.lid.closed = true
        h.send(.willSleep)
        try await Task.sleep(nanoseconds: 700_000_000)
        #expect(h.acknowledgements == 1)
        #expect(h.radios.calls.contains("bluetooth off"))
        await h.service.waitUntilIdle()
    }

    @Test func hangingBluetoothIsAbandonedAfterItsLimitAndTheLogSaysSo() async throws {
        let h = try Harness()
        h.radios.bluetoothDelay = 6
        h.lid.closed = true
        h.send(.lidClosed(causesSleep: true))
        let started = Date()
        await h.service.waitUntilIdle()
        let took = Date().timeIntervalSince(started)
        #expect(took < 4)
        #expect(h.log.lines.contains { $0.hasPrefix("E ") && $0.contains("bluetooth off: no answer") })
        #expect(try h.store.read()?.active == true)
    }

    @Test func willSleepBehindRunningRestoreCutsItShortAndSwitchesOffWithoutNewSave() async throws {
        let state = Self.cutShortState
        let h = try Harness(wifi: false, bluetooth: false) { try StateStore(directory: $0).write(state) }
        try await cutShortRestore(h)
        #expect(h.radios.calls == ["wifi on", "bluetooth on", "wifi off", "bluetooth off"])
        #expect(h.radios.state == (false, false))
        // finishRadios did not run: the saved state is still the original one.
        #expect(try h.store.read() == state)
        #expect(h.service.saved == state)
        #expect(h.log.contains("restore cut short"))
        #expect(h.audio.muteCount == 1) // sound first, then the radios
    }

    private static let cutShortState = SavedState(
        active: true, savedAt: Date(timeIntervalSince1970: 1_795_999_000), restoredAt: nil,
        wifi: RadioEntry(wasOn: true), bluetooth: RadioEntry(wasOn: true), audio: [])

    /// The restore (started by `start()`) is inside "bluetooth on" when the lid closes and the Mac sleeps.
    private func cutShortRestore(_ h: Harness) async throws {
        h.radios.bluetoothDelay = 0.5
        h.service.start()
        // "bluetooth on" is recorded when the call begins; it then blocks for the delay above.
        try await h.waitFor("the restore to reach bluetooth on") { h.radios.calls.contains("bluetooth on") }
        h.lid.closed = true
        h.send(.willSleep)
        await h.service.waitUntilIdle()
    }

    @Test func aRestoreCutShortIsFoundEvenWhenTheRestoreStartsSlowly() async throws {
        let h = try Harness(wifi: false, bluetooth: false) { try StateStore(directory: $0).write(Self.cutShortState) }
        h.radios.firstCallDelay = 0.6 // longer than any fixed wait before the sleep
        try await cutShortRestore(h)
        #expect(h.radios.calls == ["wifi on", "bluetooth on", "wifi off", "bluetooth off"])
        #expect(h.log.contains("restore cut short"))
    }

    @Test func aRestoreCutShortAfterTheSoundIsRestoredKeepsTheSoundRestorableForTheNextOpen() async throws {
        let speaker = AudioDevice(uid: "speaker", muted: false, volume: 0.25)
        let entry = AudioEntry(uid: "speaker", muted: false, volume: 0.25, restored: false)
        let state = SavedState(active: true, savedAt: Date(timeIntervalSince1970: 1_795_999_000), restoredAt: nil,
                               wifi: RadioEntry(wasOn: true), bluetooth: RadioEntry(wasOn: true), audio: [entry])
        let h = try Harness(wifi: false, bluetooth: false) { try StateStore(directory: $0).write(state) }
        h.audio.devices = [AudioDevice(uid: "speaker", muted: true, volume: 0.25)]
        // The sound restore is the slow step: the sleep arrives while it runs, so the restore is cut
        // short right after it, before the radios are finished.
        h.audio.restoreDelay = 0.5
        h.service.start()
        try await h.waitFor("the sound restore to begin") { h.audio.restoreStarts > 0 }
        h.lid.closed = true
        h.send(.willSleep)
        await h.service.waitUntilIdle()
        #expect(h.log.contains("restore cut short"))
        #expect(h.audio.muteCount == 1)
        #expect(h.audio.devices.first?.muted == true)
        // The sound is muted again, so its entry is open again, in memory and on disk.
        #expect(h.service.saved?.audio == [entry])
        #expect(try h.store.read()?.audio == [entry])

        h.audio.restoreDelay = 0
        h.lid.closed = false
        h.send(.lidOpened)
        await h.service.waitUntilIdle()
        #expect(h.audio.restoredCalls.last == ["speaker"])
        #expect(h.audio.devices == [speaker])
        #expect(try h.store.read() == nil)
    }

    @Test func aRestoreCutShortDuringAPauseLeavesTheRestoredSoundEntryRestored() async throws {
        let entry = AudioEntry(uid: "speaker", muted: false, volume: 0.25, restored: false)
        let state = SavedState(active: true, savedAt: Date(timeIntervalSince1970: 1_795_999_000), restoredAt: nil,
                               wifi: RadioEntry(wasOn: true), bluetooth: RadioEntry(wasOn: true), audio: [entry])
        let h = try Harness(wifi: false, bluetooth: false, pause: .untilResume) { try StateStore(directory: $0).write(state) }
        h.audio.devices = [AudioDevice(uid: "speaker", muted: true, volume: 0.25)]
        h.audio.restoreDelay = 0.5
        h.service.start()
        try await h.waitFor("the sound restore to begin") { h.audio.restoreStarts > 0 }
        h.lid.closed = true
        h.send(.willSleep)
        await h.service.waitUntilIdle()
        #expect(h.log.contains("restore cut short"))
        #expect(h.audio.muteCount == 0)
        // Nothing was muted again, so the sound stays as restored.
        #expect(h.audio.devices.first?.muted == false)
        #expect(try h.store.read()?.audio.map(\.restored) == [true])
    }

    @Test func aRestoreCutShortDoesNotSwitchOffARadioTheUserTookOver() async throws {
        // Wi-Fi was switched on by hand in the clamshell (taken over: wasOn false); Bluetooth is still ours.
        let state = SavedState(active: true, savedAt: Date(timeIntervalSince1970: 1_795_999_000), restoredAt: nil,
                               wifi: RadioEntry(wasOn: false), bluetooth: RadioEntry(wasOn: true), audio: [])
        let h = try Harness(wifi: true, bluetooth: false) { try StateStore(directory: $0).write(state) }
        try await cutShortRestore(h)
        #expect(h.log.contains("restore cut short"))
        #expect(!h.radios.calls.contains("wifi off"))
        #expect(h.radios.calls.contains("bluetooth off"))
        #expect(h.radios.state.0 == true)
    }

    @Test func aRestoreCutShortOnMainsWithOnlyOnBatteryDoesNotSwitchOffAgain() async throws {
        let h = try Harness(wifi: false, bluetooth: false, onlyOnBattery: true) { try StateStore(directory: $0).write(Self.cutShortState) }
        h.lid.onMains = true
        try await cutShortRestore(h)
        #expect(h.radios.calls == ["wifi on", "bluetooth on"])
        #expect(h.audio.muteCount == 0)
        #expect(h.log.contains("restore cut short"))
    }

    @Test func aRestoreCutShortDuringAnActivePauseDoesNotSwitchOffAgain() async throws {
        let h = try Harness(wifi: false, bluetooth: false, pause: .untilResume) { try StateStore(directory: $0).write(Self.cutShortState) }
        try await cutShortRestore(h)
        #expect(h.radios.calls == ["wifi on", "bluetooth on"])
        #expect(h.audio.muteCount == 0)
        #expect(h.log.contains("restore cut short"))
    }

    @Test func restoreWaitsForTheWholeBluetoothSwitchOnIncludingItsSecondAttempt() async throws {
        let state = SavedState(active: true, savedAt: Date(timeIntervalSince1970: 1_795_000_000), restoredAt: nil,
                               wifi: nil, bluetooth: RadioEntry(wasOn: true), audio: [])
        let h = try Harness(wifi: false, bluetooth: false) { try StateStore(directory: $0).write(state) }
        h.radios.bluetoothDelay = 2.4 // longer than the limit for one attempt
        h.radios.bluetoothOnAttempts = 2
        h.service.start()
        await h.service.waitUntilIdle()
        #expect(h.log.contains("bluetooth on: read back on (2 attempts)"))
        #expect(!h.log.contains("no answer"))
        // finishRadios and deleteSaved ran only after the switch-on ended.
        #expect(h.service.saved == nil)
        #expect(try h.store.read() == nil)
    }

    private let speaker = AudioDevice(uid: "speaker", muted: false, volume: 0.25)
    private let headphones = AudioDevice(uid: "headphones", muted: false, volume: 0.5)

    @Test func closingMutesBeforeTheRadiosAndRestoreBringsTheSoundBack() async throws {
        let h = try Harness()
        h.audio.devices = [speaker]
        h.lid.closed = true
        h.send(.lidClosed(causesSleep: true))
        await h.service.waitUntilIdle()
        #expect(h.audio.muteCount == 1)
        let lines = h.log.lines
        let mute = try #require(lines.firstIndex { $0.contains("audio muted: 1") })
        let wifi = try #require(lines.firstIndex { $0.contains("wifi off: read back") })
        #expect(mute < wifi)
        #expect(try h.store.read()?.audio == [AudioEntry(uid: "speaker", muted: false, volume: 0.25, restored: false)])

        h.lid.closed = false
        h.send(.lidOpened)
        await h.service.waitUntilIdle()
        #expect(h.audio.restoredCalls == [["speaker"]])
        #expect(h.audio.devices == [speaker])
        #expect(try h.store.read() == nil)
    }

    @Test func closingWithoutAudioAvailableSkipsTheSound() async throws {
        let h = try Harness()
        h.audio.devices = [speaker]
        h.lid.audioAvailable = false
        h.lid.closed = true
        h.send(.lidClosed(causesSleep: true))
        await h.service.waitUntilIdle()
        #expect(h.audio.muteCount == 0)
        #expect(h.log.contains("audio skipped"))
        #expect(h.radios.calls == ["wifi off", "bluetooth off"])
        #expect(try h.store.read()?.audio == [])
    }

    @Test func headphonesThatReturnLaterGetTheirSoundBack() async throws {
        let h = try Harness()
        h.audio.devices = [speaker, headphones]
        h.lid.closed = true
        h.send(.lidClosed(causesSleep: true))
        await h.service.waitUntilIdle()
        h.audio.devices = [speaker] // the headphones are gone while the lid is closed
        h.lid.closed = false
        h.send(.lidOpened)
        await h.service.waitUntilIdle()
        // Radios are done, the headphones' entry stays open.
        let left = try #require(try h.store.read())
        #expect(left.active == false && left.wifi == nil && left.bluetooth == nil)
        #expect(left.audio.map(\.restored) == [true, false])

        h.audio.devices = [speaker, AudioDevice(uid: "headphones", muted: true, volume: 0)]
        h.send(.audioDeviceAdded(uid: "headphones"))
        await h.service.waitUntilIdle()
        #expect(h.audio.restoredCalls == [["speaker"], ["headphones"]])
        #expect(h.audio.devices.last == headphones)
        #expect(try h.store.read() == nil)
    }

    @Test func slowMuteIsAbandonedAfter300MillisecondsAndTheRadiosStillGoOff() async throws {
        let h = try Harness()
        h.audio.devices = [speaker]
        // The mute hangs for 3 s; finishing well under that shows the 300 ms limit cut it off.
        // The 2 s bound leaves room for slow CI runners (0.91 s was measured on an Intel runner).
        h.audio.muteDelay = 3
        h.lid.closed = true
        h.send(.lidClosed(causesSleep: true))
        let started = Date()
        await h.service.waitUntilIdle()
        #expect(Date().timeIntervalSince(started) < 2)
        #expect(h.log.lines.contains { $0.hasPrefix("E ") && $0.contains("audio mute: no answer") })
        #expect(h.radios.calls == ["wifi off", "bluetooth off"])
    }

    @Test func keepMutedMutesButNeverRemembersOrRestores() async throws {
        let h = try Harness(keepMuted: true)
        h.audio.devices = [speaker]
        h.lid.closed = true
        h.send(.lidClosed(causesSleep: true))
        await h.service.waitUntilIdle()
        #expect(h.audio.muteCount == 1)
        #expect(try h.store.read()?.audio == [])
        h.lid.closed = false
        h.send(.lidOpened)
        await h.service.waitUntilIdle()
        #expect(h.audio.restoredCalls.isEmpty)
    }

    @Test func anActivePauseKeepsTheRadiosAloneButARestoreStillRuns() async throws {
        // The Harness clock stands at 1_796_000_000.
        let h = try Harness(pause: .until(Date(timeIntervalSince1970: 1_796_000_060)))
        h.lid.closed = true
        h.send(.lidClosed(causesSleep: true), .willSleep)
        await h.service.waitUntilIdle()
        #expect(h.radios.calls.isEmpty)
        #expect(try h.store.read() == nil)

        let r = try Harness(wifi: false, bluetooth: false, pause: .untilResume) { try StateStore(directory: $0).write(Self.cutShortState) }
        r.send(.hasPoweredOn)
        await r.service.waitUntilIdle()
        #expect(r.radios.calls == ["wifi on", "bluetooth on"])
    }

    @Test func anExpiredPauseClosesAsUsual() async throws {
        let h = try Harness(pause: .until(Date(timeIntervalSince1970: 1_795_999_999)))
        h.lid.closed = true
        h.send(.lidClosed(causesSleep: true))
        await h.service.waitUntilIdle()
        #expect(h.radios.calls == ["wifi off", "bluetooth off"])
    }

    @Test func onlyOnBatterySwitchesNothingOnMainsUntilTheMacSleepsOnBattery() async throws {
        let h = try Harness(onlyOnBattery: true)
        h.lid.onMains = true
        h.lid.closed = true
        h.send(.lidClosed(causesSleep: true))
        await h.service.waitUntilIdle()
        #expect(h.radios.calls.isEmpty)
        #expect(try h.store.read() == nil)
        h.send(.willSleep)
        await h.service.waitUntilIdle()
        #expect(h.radios.calls.isEmpty)
        // Plug pulled with the lid closed, then the Mac sleeps: switch off.
        h.lid.onMains = false
        h.send(.willSleep)
        await h.service.waitUntilIdle()
        #expect(h.radios.calls == ["wifi off", "bluetooth off"])
        // Restore does not depend on the power source.
        h.lid.onMains = true
        h.lid.closed = false
        h.send(.hasPoweredOn)
        await h.service.waitUntilIdle()
        #expect(h.radios.calls.suffix(2) == ["wifi on", "bluetooth on"])
    }

    @Test func quickCloseAndOpenRunsOneAfterTheOtherAndEndsAsItStarted() async throws {
        let h = try Harness()
        h.radios.wifiDelay = 0.05
        h.radios.bluetoothDelay = 0.05
        for _ in 0..<5 {
            h.lid.closed = true
            h.send(.lidClosed(causesSleep: true))
            h.lid.closed = false
            h.send(.lidOpened)
        }
        await h.service.waitUntilIdle()
        let expected = ["wifi off", "bluetooth off", "wifi on", "bluetooth on"]
        #expect(h.radios.calls == Array(repeating: expected, count: 5).flatMap { $0 })
        #expect(h.radios.state == (true, true))
        #expect(try h.store.read() == nil)
    }

    @Test func repeatedLidClosedDoesNotSwitchOrSaveAgain() async throws {
        let h = try Harness()
        h.lid.closed = true
        h.send(.lidClosed(causesSleep: true))
        await h.service.waitUntilIdle()
        _ = h.radios.setBluetooth(true, timeout: 1) // user switches Bluetooth on in clamshell
        h.send(.lidClosed(causesSleep: true))
        await h.service.waitUntilIdle()
        #expect(h.radios.calls == ["wifi off", "bluetooth off", "bluetooth on"])
        #expect(try h.store.read()?.bluetooth == RadioEntry(wasOn: true))
    }

    @Test func wifiSwitchOnGetsASecondAttemptWhenTheFirstReadsOff() async throws {
        let state = SavedState(active: true, savedAt: Date(timeIntervalSince1970: 1_795_000_000), restoredAt: nil,
                               wifi: RadioEntry(wasOn: true), bluetooth: nil, audio: [])
        let h = try Harness(wifi: false, bluetooth: false) { try StateStore(directory: $0).write(state) }
        h.radios.wifiOnFailures = 1
        h.service.start()
        await h.service.waitUntilIdle()
        #expect(h.radios.calls == ["wifi on", "wifi on"])
        #expect(h.radios.state.wifi == true)
        #expect(h.log.contains("wifi on: read back on (2 attempts)"))
        #expect(h.service.saved == nil)
        #expect(try h.store.read() == nil)
    }

    @Test func wifiSwitchOnThatFailsTwiceIsLoggedAndTheRestoreStillFinishes() async throws {
        let state = SavedState(active: true, savedAt: Date(timeIntervalSince1970: 1_795_000_000), restoredAt: nil,
                               wifi: RadioEntry(wasOn: true), bluetooth: nil, audio: [])
        let h = try Harness(wifi: false, bluetooth: false) { try StateStore(directory: $0).write(state) }
        h.radios.wifiOnFailures = 5
        h.service.start()
        await h.service.waitUntilIdle()
        #expect(h.radios.calls == ["wifi on", "wifi on"])
        #expect(h.log.lines.contains { $0.hasPrefix("E ") && $0.contains("wifi on failed") })
        #expect(h.service.saved == nil)
        #expect(try h.store.read() == nil)
    }

    @Test func wifiSwitchOffIsASingleAttempt() async throws {
        let h = try Harness()
        h.lid.closed = true
        h.send(.lidClosed(causesSleep: true))
        await h.service.waitUntilIdle()
        #expect(h.radios.calls == ["wifi off", "bluetooth off"])
    }

    @Test func budgetOfAWillSleepEndsWithItsConfirmation() async throws {
        let h = try Harness()
        h.send(.willSleep) // lid open: confirmed at once, nothing to do
        await h.service.waitUntilIdle()
        #expect(h.acknowledgements == 1)
        // A dark wake gives no `hasPoweredOn`; a later close has the full 2 s, not the 0.7 s of a pending sleep.
        h.radios.wifiDelay = 1.0
        h.lid.closed = true
        h.send(.lidClosed(causesSleep: true))
        await h.service.waitUntilIdle()
        #expect(h.log.contains("wifi off: read back off"))
        #expect(!h.log.contains("no answer"))
    }

    @Test func willSleepAfterFinishRadiosSavesAgainAndSwitchesOff() async throws {
        // Bluetooth was unknown at close: `finishRadios` logs a notice, and the sleep arrives right then.
        let state = SavedState(active: true, savedAt: Date(timeIntervalSince1970: 1_795_000_000), restoredAt: nil,
                               wifi: RadioEntry(wasOn: true), bluetooth: RadioEntry(wasOn: nil), audio: [])
        let h = try Harness(wifi: false, bluetooth: false) { try StateStore(directory: $0).write(state) }
        let lid = h.lid
        let service = h.service
        h.log.onLine = { line in
            guard line.contains("bluetooth state unknown") else { return }
            MainActor.assumeIsolated {
                lid.closed = true
                service.handle(.willSleep)
            }
        }
        h.service.start()
        await h.service.waitUntilIdle()
        #expect(h.radios.calls == ["wifi on", "wifi off", "bluetooth off"])
        #expect(try h.store.read()?.active == true)
        #expect(try h.store.read()?.wifi == RadioEntry(wasOn: true))

        h.log.onLine = nil
        h.lid.closed = false
        h.send(.hasPoweredOn)
        await h.service.waitUntilIdle()
        #expect(h.radios.state.wifi == true)
        #expect(try h.store.read() == nil)
    }

    @Test func sleepDuringTheWaitBeforeTheSecondWifiAttemptSkipsIt() async throws {
        let state = SavedState(active: true, savedAt: Date(timeIntervalSince1970: 1_795_000_000), restoredAt: nil,
                               wifi: RadioEntry(wasOn: true), bluetooth: nil, audio: [])
        let h = try Harness(wifi: false, bluetooth: false, wifiRetryDelay: 0.5) { try StateStore(directory: $0).write(state) }
        h.radios.wifiOnFailures = 1
        h.service.start()
        // first attempt done, waiting to retry
        try await h.waitFor("the first Wi-Fi attempt") { h.radios.calls == ["wifi on"] }
        h.lid.closed = true
        h.send(.willSleep)
        await h.service.waitUntilIdle()
        #expect(h.radios.calls == ["wifi on", "wifi off", "bluetooth off"])
        #expect(h.radios.state == (false, false))
        #expect(h.log.contains("second attempt skipped"))
    }

    // MARK: - Hand switching in clamshell mode

    @Test func aRadioSwitchedOnByHandWhileClosedIsNotSwitchedOnByTheRestore() async throws {
        let h = try Harness()
        h.lid.closed = true
        h.send(.lidClosed(causesSleep: false))
        await h.service.waitUntilIdle()
        #expect(h.radios.calls == ["wifi off", "bluetooth off"])

        h.radios.switchByHand(wifi: true)
        #expect(await h.wait { h.log.contains("wifi taken over by hand") }) // logged after the file is written
        #expect(h.service.saved?.wifi == RadioEntry(wasOn: false))
        #expect(!h.log.contains("bluetooth taken over by hand"))
        #expect(try h.store.read()?.wifi == RadioEntry(wasOn: false))
        #expect(try h.store.read()?.bluetooth == RadioEntry(wasOn: true))

        h.radios.switchByHand(wifi: false) // the user switches it off again
        h.lid.closed = false
        h.send(.lidOpened)
        await h.service.waitUntilIdle()
        #expect(h.radios.calls == ["wifi off", "bluetooth off", "bluetooth on"])
        #expect(h.radios.state == (false, true))
    }

    @Test func bluetoothSwitchedOnByHandIsTakenOverToo() async throws {
        let h = try Harness()
        h.lid.closed = true
        h.send(.lidClosed(causesSleep: false))
        await h.service.waitUntilIdle()
        h.radios.switchByHand(bluetooth: true)
        #expect(await h.wait { h.log.contains("bluetooth taken over by hand") })
        #expect(h.service.saved?.bluetooth == RadioEntry(wasOn: false))
        #expect(h.service.saved?.wifi == RadioEntry(wasOn: true))
    }

    @Test func radiosThatStayOffChangeNothingWhileClosed() async throws {
        let h = try Harness()
        h.lid.closed = true
        h.send(.lidClosed(causesSleep: false))
        await h.service.waitUntilIdle()
        let saved = h.service.saved
        #expect(await h.waitForReads(4, seconds: 1)) // the poll runs
        #expect(h.service.saved == saved)
        #expect(!h.log.contains("taken over"))
    }

    @Test func theFirstPollWaitsTheFullDelayAfterTheCloseHasFinished() async throws {
        // A slow Bluetooth switch-off: the timer must start when the close is done, not when it began.
        let h = try Harness(takeOverFirstDelay: 0.3)
        h.radios.bluetoothDelay = 0.3
        h.lid.closed = true
        h.send(.lidClosed(causesSleep: false))
        await h.service.waitUntilIdle()
        let closeDone = ProcessInfo.processInfo.systemUptime
        let readsInClose = h.radios.readTimes.count
        #expect(await h.wait { h.radios.readTimes.count > readsInClose })
        let first = try #require(h.radios.readTimes.dropFirst(readsInClose).first)
        #expect(first - closeDone >= 0.3 - 0.05)
    }

    @Test func aHangingReadInTheCheckDoesNotHoldUpAWaitingLidOpen() async throws {
        let h = try Harness(takeOverFirstDelay: 0.2)
        h.lid.closed = true
        h.send(.lidClosed(causesSleep: false))
        await h.service.waitUntilIdle()
        h.radios.wifiReadDelay = 3 // longer than any limit; the call finishes on its helper thread
        let before = h.radios.readTimes.count
        #expect(await h.wait { h.radios.readTimes.count > before }) // the check is stuck in the read
        h.lid.closed = false
        let opened = ProcessInfo.processInfo.systemUptime
        h.send(.lidOpened)
        #expect(await h.wait(seconds: 3) { h.radios.calls.contains("wifi on") })
        let waited = ProcessInfo.processInfo.systemUptime - opened
        #expect(waited < TimeBudget.handCheckReadLimit * 2 + 0.4) // two reads, plus tolerance
        #expect(!h.log.contains("taken over"))
    }

    @Test func noPollAfterWillSleep() async throws {
        let h = try Harness(takeOverFirstDelay: 0.2)
        h.lid.closed = true
        h.send(.lidClosed(causesSleep: false))
        await h.service.waitUntilIdle()
        h.send(.willSleep)
        await h.service.waitUntilIdle()
        let reads = h.radios.readTimes.count
        h.radios.switchByHand(wifi: true)
        try await Task.sleep(nanoseconds: 700_000_000)
        #expect(h.radios.readTimes.count == reads)
        #expect(h.service.saved?.wifi == RadioEntry(wasOn: true))
    }

    @Test func noPollAfterTheRestoreOrWithAnOpenLid() async throws {
        let h = try Harness(takeOverFirstDelay: 0.2)
        h.lid.closed = true
        h.send(.lidClosed(causesSleep: false))
        await h.service.waitUntilIdle()
        h.lid.closed = false
        h.send(.lidOpened)
        await h.service.waitUntilIdle()
        let reads = h.radios.readTimes.count
        try await Task.sleep(nanoseconds: 700_000_000)
        #expect(h.radios.readTimes.count == reads)
    }

    @Test func noReadWhenTheRegistryShowsAnOpenLidBeforeTheEventArrives() async throws {
        let h = try Harness(takeOverFirstDelay: 0.2)
        h.lid.closed = true
        h.send(.lidClosed(causesSleep: false))
        await h.service.waitUntilIdle()
        h.lid.closed = false // opened, the event is still on its way
        let reads = h.radios.readTimes.count
        h.radios.switchByHand(wifi: true)
        try await Task.sleep(nanoseconds: 700_000_000)
        #expect(h.radios.readTimes.count == reads)
        #expect(h.service.saved?.wifi == RadioEntry(wasOn: true))
    }

    @Test func aWillSleepInTheMiddleOfAReadWritesNothingAndStartsNoFurtherCheck() async throws {
        let h = try Harness(takeOverFirstDelay: 0.2)
        h.lid.closed = true
        h.send(.lidClosed(causesSleep: false))
        await h.service.waitUntilIdle()
        let saved = h.service.saved
        h.radios.switchByHand(wifi: true)
        h.radios.readDelay = 0.4
        let before = h.radios.readTimes.count
        #expect(await h.wait { h.radios.readTimes.count > before }) // the check is reading now
        h.send(.willSleep)
        await h.service.waitUntilIdle()
        #expect(h.service.saved == saved)
        #expect(try h.store.read() == saved)
        #expect(!h.log.contains("taken over"))
        let reads = h.radios.readTimes.count
        try await Task.sleep(nanoseconds: 700_000_000)
        #expect(h.radios.readTimes.count == reads)
    }

    @Test func afterACutShortRestoreTheWakeWithAClosedLidPollsAgainButADarkWakeDoesNot() async throws {
        let state = Self.cutShortState
        let h = try Harness(wifi: false, bluetooth: false, takeOverFirstDelay: 0.2) { try StateStore(directory: $0).write(state) }
        try await cutShortRestore(h)
        #expect(h.log.contains("restore cut short"))
        #expect(h.service.saved == state) // still active, wasOn true
        // Dark wake: no `HasPoweredOn`, so no read.
        let reads = h.radios.readTimes.count
        h.radios.switchByHand(wifi: true)
        try await Task.sleep(nanoseconds: 600_000_000)
        #expect(h.radios.readTimes.count == reads)
        #expect(h.service.saved == state)
        // Full wake with the lid still closed: the poll runs and sees the hand switch.
        h.send(.hasPoweredOn)
        #expect(await h.wait { h.log.contains("wifi taken over by hand") })
        #expect(h.service.saved?.wifi == RadioEntry(wasOn: false))
    }

    @Test func aRadioThatWifinapFailedToSwitchOffIsNotMistakenForAHandSwitch() async throws {
        let h = try Harness(takeOverFirstDelay: 0.2)
        h.radios.wifiOffFails = true
        h.radios.authorization = .denied // Bluetooth is skipped and stays on
        h.lid.closed = true
        h.send(.lidClosed(causesSleep: false))
        await h.service.waitUntilIdle()
        #expect(h.radios.state == (true, true))
        #expect(await h.waitForReads(4)) // several polls read "on"
        #expect(!h.log.contains("taken over"))
        #expect(h.service.saved?.wifi == RadioEntry(wasOn: true))
        #expect(h.service.saved?.bluetooth == RadioEntry(wasOn: true))
        // The user switches Wi-Fi off, which a later poll sees; switching it on again is a takeover.
        h.radios.switchByHand(wifi: false)
        #expect(await h.waitForReads(2))
        h.radios.switchByHand(wifi: true)
        #expect(await h.wait { h.service.saved?.wifi == RadioEntry(wasOn: false) })
        #expect(h.service.saved?.bluetooth == RadioEntry(wasOn: true)) // never seen off
    }

    @Test func theSeenOffMemoryStartsOverWithEveryClose() async throws {
        let h = try Harness(takeOverFirstDelay: 0.2)
        h.lid.closed = true
        h.send(.lidClosed(causesSleep: false))
        await h.service.waitUntilIdle()
        #expect(await h.waitForReads(2)) // both radios seen off
        h.lid.closed = false
        h.send(.lidOpened)
        await h.service.waitUntilIdle()
        // Second close: the switch-off of Wi-Fi fails now, so it reads "on" and was never seen off.
        h.radios.wifiOffFails = true
        h.lid.closed = true
        h.send(.lidClosed(causesSleep: false))
        await h.service.waitUntilIdle()
        #expect(await h.waitForReads(4))
        #expect(!h.log.contains("taken over"))
        #expect(h.service.saved?.wifi == RadioEntry(wasOn: true))
    }

    @Test func aPauseDoesNotStopTheTakeOver() async throws {
        // An active state from before the pause began, lid closed, Mac awake.
        let h = try Harness(wifi: false, bluetooth: false, pause: .untilResume, takeOverFirstDelay: 0.2) { try StateStore(directory: $0).write(Self.cutShortState) }
        h.lid.closed = true
        h.service.start()
        await h.service.waitUntilIdle()
        // After a restart of the service nothing is known yet: the first poll has to see the radio off.
        #expect(await h.waitForReads(2))
        h.radios.switchByHand(wifi: true)
        #expect(await h.wait { h.service.saved?.wifi == RadioEntry(wasOn: false) })
    }

    @Test func eventDescriptionLeavesOutTheDeviceUID() {
        let uid = "AA-BB-CC-DD-EE-FF:output"
        let text = RunService.describe(.audioDeviceAdded(uid: uid))
        #expect(text == "audioDeviceAdded")
        #expect(!text.contains(uid))
        #expect(RunService.describe(.lidClosed(causesSleep: true)) == "lidClosed(causesSleep: true)")
    }

    @Test func eventLogLineLeavesOutTheDeviceUID() async throws {
        let uid = "AA-BB-CC-DD-EE-FF:output"
        let h = try Harness()
        h.service.start()
        await h.service.waitUntilIdle()
        h.send(.audioDeviceAdded(uid: uid))
        await h.service.waitUntilIdle()
        #expect(h.log.contains("event audioDeviceAdded:"))
        #expect(!h.log.lines.contains { $0.contains(uid) })
    }
}

@MainActor
@Suite struct SleepCaptureTests {
    static let base = 1_796_000_000.0
    static let ep40 = "AOP.OutboxNotEmpty spu_queue_overflow_ep40"

    static func reading(_ offset: Double, _ reason: String, _ type: String) -> WakeReading {
        WakeReading(time: Date(timeIntervalSince1970: base + offset), reason: reason, type: type)
    }

    func fileStore(_ h: Harness) -> FileSleepStore { FileSleepStore(directory: h.dir) }

    func read(_ h: Harness) async throws -> SleepFile {
        await h.service.waitForSleepWrites()
        return try #require(try fileStore(h).read())
    }

    /// A night in miniature: begin, a usual wake, an unusual one, the lid opens.
    @Test func aNightIsWrittenAndTheOpeningWakeIsLeftOut() async throws {
        let h = try Harness()
        h.service.handleRaw(.willSleep)
        #expect(try await read(h).current?.start == h.clock.date)

        h.lid.closed = true
        h.wake.reading = Self.reading(100.123, Self.ep40, "-")
        h.service.handleRaw(.clamshell(closed: true))
        h.wake.reading = Self.reading(100.123, Self.ep40, "Notification")
        h.service.handleRaw(.willPowerOn)
        h.wake.reading = Self.reading(14_400, "MTP.DOCK.CHANNELS.AP0.IRQ", "-")
        h.service.handleRaw(.clamshell(closed: false))
        h.lid.closed = false
        h.clock.date = Date(timeIntervalSince1970: Self.base + 14_401)
        h.send(.lidOpened)
        await h.service.waitUntilIdle()

        let file = try await read(h)
        #expect(file.current == nil)
        let last = try #require(file.last)
        #expect(last.wakes.count == 1)
        #expect(last.wakes[0].type == "Notification")
        #expect(last.end == h.clock.date)
        // One line for the unusual wake; the opening wake never got one.
        #expect(h.log.lines.filter { $0.contains("unusual wake") } == ["N unusual wake: Notification (\(Self.ep40))"])
    }

    @Test func aPowerOnWithTheLidOpenEndsThePhase() async throws {
        let h = try Harness()
        h.service.handleRaw(.willSleep)
        h.clock.date = Date(timeIntervalSince1970: Self.base + 20_000)
        h.wake.reading = Self.reading(20_000, "smc.70070000 lid", "UserActivity Assertion")
        h.service.handleRaw(.hasPoweredOn)
        let file = try await read(h)
        #expect(file.current == nil)
        #expect(file.last?.end == h.clock.date)
    }

    @Test func unknownKindWithTheLidClosedGetsOneNoticeLine() async throws {
        let h = try Harness()
        h.service.handleRaw(.willSleep)
        h.lid.closed = true
        h.wake.reading = Self.reading(50, "XHC1", "Other")
        h.service.handleRaw(.hasPoweredOn)
        h.wake.reading = Self.reading(60, "XHC1", "Other")
        h.service.handleRaw(.hasPoweredOn)
        #expect(h.log.lines.filter { $0.contains("did not end the sleep") } == ["N wake with the lid closed did not end the sleep: Other (XHC1)"])
    }

    @Test func anUnreadableWakeTimeLogsOneErrorAndMarksTheGap() async throws {
        let h = try Harness()
        h.service.handleRaw(.willSleep)
        h.wake.reading = nil
        h.service.handleRaw(.clamshell(closed: true))
        h.service.handleRaw(.willPowerOn)
        #expect(h.log.lines.filter { $0.hasPrefix("E ") }.count == 1)
        #expect(try await read(h).current?.gap == true)
    }

    @Test func recordingIgnoresPauseAndOptions() async throws {
        let h = try Harness(keepMuted: true, onlyOnBattery: true, pause: .untilResume)
        h.service.handleRaw(.willSleep)
        #expect(try await read(h).current != nil)
    }

    @Test func messagesWithoutAPhaseReadNothingAndWriteNothing() async throws {
        let h = try Harness()
        h.wake.reading = Self.reading(10, "x", "Notification")
        h.service.handleRaw(.clamshell(closed: true))
        h.service.handleRaw(.hasPoweredOn)
        await h.service.waitForSleepWrites()
        #expect(try fileStore(h).read() == nil)
        #expect(h.log.lines.isEmpty)
        #expect(h.wake.reads == 0)
    }

    /// The order is the proof, not the clock: the confirmation is there while the write still waits.
    @Test func confirmingWillSleepDoesNotWaitForTheSleepFile() async throws {
        let store = BlockingSleepStore()
        defer { store.release() }
        // A long deadline, so only the end of the queue can confirm.
        let h = try Harness(sleepDeadline: 60, sleepStore: store)
        h.service.handleRaw(.willSleep)
        h.send(.willSleep)
        #expect(await h.wait { h.acknowledgements >= 1 })
        #expect(await h.wait { store.started })
        #expect(store.finished == 0)
        store.release()
        await h.service.waitForSleepWrites()
        #expect(store.finished == 1)
    }

    @Test func aWriteFailureLogsOneErrorPerPhaseAndKeepsGoing() async throws {
        let h = try Harness(sleepStore: FailingSleepStore())
        h.service.handleRaw(.willSleep)
        h.wake.reading = Self.reading(100, "x", "Notification")
        h.service.handleRaw(.clamshell(closed: true))
        h.wake.reading = Self.reading(200, "x", "Notification")
        h.service.handleRaw(.willPowerOn)
        await h.service.waitForSleepWrites()
        #expect(h.log.lines.filter { $0.hasPrefix("E ") && $0.contains("sleep record") }.count == 1)

        // The next phase may report once more.
        h.lid.closed = false
        h.wake.reading = Self.reading(300, "x", "Notification")
        h.service.handleRaw(.hasPoweredOn)
        h.service.handleRaw(.willSleep)
        await h.service.waitForSleepWrites()
        #expect(h.log.lines.filter { $0.hasPrefix("E ") && $0.contains("sleep record") }.count == 2)
    }

    // MARK: Start with a file

    func sleepFile(_ h: Harness) -> URL { fileStore(h).fileURL }

    @Test func constructingTheServiceDoesNotTouchTheSleepFile() throws {
        let junk = Data("{broken".utf8)
        let h = try Harness { try junk.write(to: FileSleepStore(directory: $0).fileURL) }
        #expect(try Data(contentsOf: sleepFile(h)) == junk)
        #expect(h.log.lines.isEmpty)
    }

    func openFile(_ phase: SleepRecord, last: SleepRecord? = nil) -> (URL) throws -> Void {
        { try FileSleepStore(directory: $0).write(SleepFile(current: phase, last: last)) }
    }

    static let sleepStart = Date(timeIntervalSince1970: base - 1000)
    static let longLast = SleepRecord(start: Date(timeIntervalSince1970: base - 90000),
                                      end: Date(timeIntervalSince1970: base - 50000))

    @Test func aRestartOfTheMacDropsThePhaseAndKeepsLast() async throws {
        let h = try Harness(prepare: openFile(SleepRecord(start: Self.sleepStart), last: Self.longLast))
        h.lid.closed = true
        h.wake.boot = Date(timeIntervalSince1970: Self.base - 500)
        h.service.loadSleepRecord()
        let file = try await read(h)
        #expect(file.current == nil)
        #expect(file.last == Self.longLast)
        #expect(h.log.lines.filter { $0.contains("sleep record dropped") } == ["N sleep record dropped: the Mac restarted since it began"])
    }

    @Test func anOpenLidDropsThePhase() async throws {
        let h = try Harness(prepare: openFile(SleepRecord(start: Self.sleepStart), last: Self.longLast))
        h.lid.closed = false
        h.service.loadSleepRecord()
        let file = try await read(h)
        #expect(file.current == nil)
        #expect(file.last == Self.longLast)
        #expect(h.log.contains("sleep record dropped: the sleep ended while the service was not running"))
    }

    @Test func aClosedLidWithAnEndingWakeDropsThePhase() async throws {
        let h = try Harness(prepare: openFile(SleepRecord(start: Self.sleepStart), last: Self.longLast))
        h.lid.closed = true
        h.wake.reading = Self.reading(-100, "usb", "UserActivity Assertion")
        h.service.loadSleepRecord()
        let file = try await read(h)
        #expect(file.current == nil)
        #expect(file.last == Self.longLast)
        #expect(h.log.contains("sleep record dropped: the sleep ended while the service was not running"))
    }

    @Test func aClosedLidResumesTheSleepWithAGap() async throws {
        let h = try Harness(prepare: openFile(SleepRecord(start: Self.sleepStart), last: Self.longLast))
        h.lid.closed = true
        h.wake.reading = Self.reading(-900, Self.ep40, "-")
        h.service.loadSleepRecord()
        let file = try await read(h)
        #expect(file.current?.start == Self.sleepStart)
        #expect(file.current?.gap == true)
        #expect(file.last == Self.longLast)
        #expect(!h.log.contains("dropped"))
        // The loaded phase is the one that continues: its next wake lands in it.
        h.wake.reading = Self.reading(-500, Self.ep40, "-")
        h.service.handleRaw(.clamshell(closed: true))
        let next = try await read(h)
        #expect(next.current?.wakes.count == 1)
        #expect(next.current?.gap == true)
    }

    @Test func aResumedPhaseDoesNotCountItsLastWakeAgain() async throws {
        let wake = WakeRecord(time: Date(timeIntervalSince1970: Self.base - 600), reason: Self.ep40, type: "-")
        let h = try Harness(prepare: openFile(SleepRecord(start: Self.sleepStart, wakes: [wake])))
        h.lid.closed = true
        h.wake.reading = Self.reading(-600, Self.ep40, "-")
        h.service.loadSleepRecord()
        h.service.handleRaw(.canSystemSleep)
        let file = try await read(h)
        #expect(file.current?.wakes.count == 1)
    }

    @Test func anUnreadableWakeTimeStillResumesWithAGap() async throws {
        let h = try Harness(prepare: openFile(SleepRecord(start: Self.sleepStart)))
        h.lid.closed = true
        h.wake.reading = nil
        h.service.loadSleepRecord()
        let file = try await read(h)
        #expect(file.current?.gap == true)
    }

    @Test func aMissingBootTimeSkipsTheRestartCheck() async throws {
        let h = try Harness(prepare: openFile(SleepRecord(start: Self.sleepStart)))
        h.lid.closed = true
        h.wake.boot = nil
        h.service.loadSleepRecord()
        let file = try await read(h)
        #expect(file.current?.gap == true)
    }

    @Test(arguments: [#"{not json"#, #"{"version": 9, "current": null, "last": null}"#])
    func anUnusableFileStartsEmptyAndTheNextPhaseReplacesIt(content: String) async throws {
        let h = try Harness { try Data(content.utf8).write(to: FileSleepStore(directory: $0).fileURL) }
        h.service.loadSleepRecord()
        #expect(h.log.lines.filter { $0.hasPrefix("E ") && $0.contains("sleep record") }.count == 1)
        #expect(try Data(contentsOf: sleepFile(h)) == Data(content.utf8))
        h.service.handleRaw(.willSleep)
        let file = try await read(h)
        #expect(file.current != nil)
        #expect(file.last == nil)
    }
}

@Suite struct RawPowerMessageTests {
    @Test func powerCodesMapToTheirMessages() {
        #expect(PowerEvents.rawMessage(power: 0xe000_0270) == .canSystemSleep)
        #expect(PowerEvents.rawMessage(power: 0xe000_0280) == .willSleep)
        #expect(PowerEvents.rawMessage(power: 0xe000_0320) == .willPowerOn)
        #expect(PowerEvents.rawMessage(power: 0xe000_0300) == .hasPoweredOn)
        #expect(PowerEvents.rawMessage(power: 0xe000_0310) == nil)
    }

    @Test func clamshellBitsMapToClosedAndOpen() {
        #expect(PowerEvents.rawMessage(clamshellType: 0xe003_4100, bits: 0b11) == .clamshell(closed: true))
        #expect(PowerEvents.rawMessage(clamshellType: 0xe003_4100, bits: 0b10) == .clamshell(closed: false))
        #expect(PowerEvents.rawMessage(clamshellType: 0xe003_4101, bits: 0b11) == nil)
    }
}

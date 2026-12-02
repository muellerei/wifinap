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
    /// Seconds each `set` call blocks before it takes effect.
    var bluetoothDelay: TimeInterval = 0
    var wifiDelay: TimeInterval = 0
    /// Attempts a switch-on reports (a cold start needs a second one).
    var bluetoothOnAttempts = 1

    init(wifi: Bool, bluetooth: Bool) {
        wifiOn = wifi
        bluetoothOn = bluetooth
    }

    var calls: [String] { lock.lock(); defer { lock.unlock() }; return _calls }
    var state: (wifi: Bool, bluetooth: Bool) { lock.lock(); defer { lock.unlock() }; return (wifiOn, bluetoothOn) }

    private func record(_ call: String) { lock.lock(); _calls.append(call); lock.unlock() }
    private func update(_ body: () -> Void) { lock.lock(); body(); lock.unlock() }

    func readWiFi() -> RadioReading { lock.lock(); defer { lock.unlock() }; return wifiOn ? .on : .off }
    func readBluetooth(timeout: TimeInterval) -> RadioReading {
        lock.lock(); defer { lock.unlock() }
        return bluetoothOn ? .on : .off
    }

    func setWiFi(_ on: Bool) -> SwitchResult {
        record("wifi \(on ? "on" : "off")")
        if wifiDelay > 0 { Thread.sleep(forTimeInterval: wifiDelay) }
        update { wifiOn = on }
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

final class RecordingLog: RunLogger, @unchecked Sendable {
    private let lock = NSLock()
    private var _lines: [String] = []
    var lines: [String] { lock.lock(); defer { lock.unlock() }; return _lines }
    func notice(_ text: String) { add("N " + text) }
    func error(_ text: String) { add("E " + text) }
    private func add(_ line: String) { lock.lock(); _lines.append(line); lock.unlock() }
    func contains(_ part: String) -> Bool { lines.contains { $0.contains(part) } }
}

final class FakeLid: @unchecked Sendable {
    private let lock = NSLock()
    private var _closed = false
    var closed: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _closed }
        set { lock.lock(); _closed = newValue; lock.unlock() }
    }
}

@MainActor
final class Harness {
    let dir: URL
    let radios: FakeRadios
    let log = RecordingLog()
    let lid = FakeLid()
    let service: RunService
    var acknowledgements = 0

    init(wifi: Bool = true, bluetooth: Bool = true, sleepDeadline: TimeInterval = 2,
         prepare: (URL) throws -> Void = { _ in }) throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wifinap-run-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try prepare(dir)
        radios = FakeRadios(wifi: wifi, bluetooth: bluetooth)
        let lid = self.lid
        let env = RunEnvironment(
            lid: { LidState(closed: lid.closed, causesSleep: true) },
            externalDisplays: { 0 }, audioAvailable: { true },
            now: { Date(timeIntervalSince1970: 1_796_000_000) },
            uptime: { ProcessInfo.processInfo.systemUptime },
            settings: { Settings() })
        service = RunService(radios: radios, store: StateStore(directory: dir), environment: env, log: log,
                             sleepDeadline: sleepDeadline)
        service.acknowledgeWillSleep = { [unowned self] in acknowledgements += 1 }
    }

    var store: StateStore { StateStore(directory: dir) }

    func send(_ events: Event...) {
        for event in events { service.handle(event) }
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
        h.radios.bluetoothDelay = 3
        h.lid.closed = true
        h.send(.lidClosed(causesSleep: true))
        let started = Date()
        await h.service.waitUntilIdle()
        let took = Date().timeIntervalSince(started)
        #expect(took < 2.8)
        #expect(h.log.lines.contains { $0.hasPrefix("E ") && $0.contains("bluetooth off: no answer") })
        #expect(try h.store.read()?.active == true)
    }

    @Test func willSleepBehindRunningRestoreCutsItShortAndSwitchesOffWithoutNewSave() async throws {
        let state = SavedState(active: true, savedAt: Date(timeIntervalSince1970: 1_795_000_000), restoredAt: nil,
                               wifi: RadioEntry(wasOn: true), bluetooth: RadioEntry(wasOn: true), audio: [])
        let h = try Harness(wifi: false, bluetooth: false) { try StateStore(directory: $0).write(state) }
        h.radios.bluetoothDelay = 0.5
        h.service.start()
        try await Task.sleep(nanoseconds: 250_000_000) // restore is inside "bluetooth on"
        h.lid.closed = true
        h.send(.willSleep)
        await h.service.waitUntilIdle()
        #expect(h.radios.calls == ["wifi on", "bluetooth on", "wifi off", "bluetooth off"])
        #expect(h.radios.state == (false, false))
        // finishRadios did not run: the saved state is still the original one.
        #expect(try h.store.read() == state)
        #expect(h.service.saved == state)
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
}

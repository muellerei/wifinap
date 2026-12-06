import Foundation
import Testing
import WifinapCore
@testable import WifinapSystem

/// A controller whose state changes only some time after the set call, like the real one.
final class FakeController: @unchecked Sendable {
    private let lock = NSLock()
    private var state: Int32
    private var pending: (value: Int32, at: Date)?
    private var setCalls = 0
    private let delay: TimeInterval
    private let ignoreFirstSet: Bool
    private let neverApplies: Bool
    private let getDelay: TimeInterval

    init(state: Int32, delay: TimeInterval = 0, ignoreFirstSet: Bool = false,
         neverApplies: Bool = false, getDelay: TimeInterval = 0) {
        self.state = state
        self.delay = delay
        self.ignoreFirstSet = ignoreFirstSet
        self.neverApplies = neverApplies
        self.getDelay = getDelay
    }

    var calls: Int { lock.lock(); defer { lock.unlock() }; return setCalls }

    func set(_ value: Int32) {
        lock.lock(); defer { lock.unlock() }
        setCalls += 1
        if neverApplies || (ignoreFirstSet && setCalls == 1) { return }
        pending = (value, Date().addingTimeInterval(delay))
    }

    func get() -> Int32 {
        if getDelay > 0 { Thread.sleep(forTimeInterval: getDelay) }
        lock.lock(); defer { lock.unlock() }
        if let pending, Date() >= pending.at { state = pending.value; self.pending = nil }
        return state
    }

    func bluetooth() -> Bluetooth {
        Bluetooth(get: { self.get() }, set: { self.set($0) })
    }
}

@Suite struct BluetoothTests {
    @Test func authorizationPassesTheSystemValueThrough() {
        let b = Bluetooth(get: { 1 }, set: { _ in }, authorization: { .denied })
        #expect(b.authorization() == .denied)
    }

    @Test func authorizationThatHangsIsUnknown() {
        let b = Bluetooth(get: { 1 }, set: { _ in }, authorization: {
            Thread.sleep(forTimeInterval: 0.6)
            return .denied
        })
        #expect(b.authorization(timeout: 0.1) == .unknown)
    }

    @Test func switchingOffThatTakesEffectLaterSucceedsInOneAttempt() {
        let fake = FakeController(state: 1, delay: 0.2)
        let result = fake.bluetooth().set(false, timeout: 0.8, retryDelay: 0.01)
        #expect(result.succeeded)
        #expect(result.reading == .off)
        #expect(result.attempts == 1)
        #expect(result.error == nil)
        #expect(fake.calls == 1)
    }

    @Test func stateThatNeverChangesFailsWithReadBackAfterAboutTheTimeout() {
        let fake = FakeController(state: 1, neverApplies: true)
        let start = Date()
        let result = fake.bluetooth().set(false, timeout: 0.3, retryDelay: 0.01)
        let elapsed = Date().timeIntervalSince(start)
        #expect(!result.succeeded)
        #expect(result.error == "read back on, wanted off")
        #expect(result.attempts == 1)
        // The upper bound catches the default limit (2 s) being used instead of the 0.3 s passed in.
        // It leaves room for a busy machine: up to 0.53 s was measured locally, too close to 0.6 s.
        #expect(elapsed >= 0.3 && elapsed < 1.5)
    }

    @Test func hangingGetFailsWithTimedOut() {
        let fake = FakeController(state: 1, getDelay: 1.0)
        let result = fake.bluetooth().set(false, timeout: 0.2, retryDelay: 0.01)
        #expect(!result.succeeded)
        #expect(result.error == "timed out after 0.2 s")
        #expect(result.reading == .unreadable)
    }

    @Test func switchingOnGetsASecondAttempt() {
        let fake = FakeController(state: 0, ignoreFirstSet: true)
        let result = fake.bluetooth().set(true, timeout: 0.2, retryDelay: 0.01)
        #expect(result.succeeded)
        #expect(result.attempts == 2)
        #expect(fake.calls == 2)
    }

    @Test func switchingOffIsNotRetried() {
        let fake = FakeController(state: 1, neverApplies: true)
        let result = fake.bluetooth().set(false, timeout: 0.1, retryDelay: 0.01)
        #expect(result.attempts == 1)
        #expect(fake.calls == 1)
    }

    // MARK: readWithReason

    @Test func readWithReasonWithoutGetFunctionIsMissingFunctionNotFound() {
        let result = Bluetooth(get: nil, set: { _ in }).readWithReason()
        #expect(result.reading == .missing)
        #expect(result.reason == .functionNotFound)
    }

    @Test func readWithReasonOnUnknownAnswerIsMissingUnexpectedAnswer() {
        let bluetooth = Bluetooth(get: { 2 }, set: nil)
        let result = bluetooth.readWithReason()
        #expect(result.reading == .missing)
        #expect(result.reason == .unexpectedAnswer)
        #expect(bluetooth.read() == .missing)
    }

    @Test func readWithReasonOnKnownAnswersHasNoReason() {
        let on = Bluetooth(get: { 1 }, set: nil)
        #expect(on.readWithReason().reading == .on)
        #expect(on.readWithReason().reason == nil)
        #expect(on.read() == .on)
        let off = Bluetooth(get: { 0 }, set: nil)
        #expect(off.readWithReason().reading == .off)
        #expect(off.readWithReason().reason == nil)
        #expect(off.read() == .off)
    }

    @Test func readWithReasonOnTimeoutIsUnreadableWithoutReason() {
        let bluetooth = FakeController(state: 1, getDelay: 0.5).bluetooth()
        let result = bluetooth.readWithReason(timeout: 0.1)
        #expect(result.reading == .unreadable)
        #expect(result.reason == nil)
        #expect(bluetooth.read(timeout: 0.1) == .unreadable)
    }

    @Test func switchingWithUnknownAnswerStaysMissing() {
        let result = Bluetooth(get: { 2 }, set: { _ in }).set(false, timeout: 0.1, retryDelay: 0.01)
        #expect(!result.succeeded)
        #expect(result.reading == .missing)
    }

    // MARK: check

    @Test func checkFindsBothDefaultSymbolsLocally() {
        let found = Bluetooth.check()
        #expect(found.get && found.set)
    }

    @Test func checkReportsTheMissingSymbolOnly() {
        let noGet = Bluetooth.check(getSymbol: "NopeNotThere")
        #expect(!noGet.get && noGet.set)
        let noSet = Bluetooth.check(setSymbol: "NopeNotThere")
        #expect(noSet.get && !noSet.set)
    }

    @Test func checkLineFormatsAllFourCombinations() {
        let cases: [(Bool, Bool, String, Int32)] = [
            (true, true, "bluetooth check: get=found set=found", 0),
            (false, true, "bluetooth check: get=missing set=found", 1),
            (true, false, "bluetooth check: get=found set=missing", 1),
            (false, false, "bluetooth check: get=missing set=missing", 1),
        ]
        for (get, set, text, code) in cases {
            let line = Bluetooth.checkLine(get: get, set: set)
            #expect(line.text == text)
            #expect(line.exitCode == code)
        }
    }
}

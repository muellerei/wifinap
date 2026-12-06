import Foundation
import Testing
@testable import WifinapCore

@Suite struct SleepTrackerTests {
    static let ep40 = "AOP.OutboxNotEmpty spu_queue_overflow_ep40"
    static let lid = "smc.70070000 lid MTP.DOCK.CHANNELS.AP0.IRQ"

    /// 2026-12-05 in UTC, plus h:m:s and milliseconds.
    func at(_ h: Int, _ m: Int, _ s: Int, ms: Int = 0, day: Int = 5) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let base = cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m, second: s))!
        return base.addingTimeInterval(Double(ms) / 1000)
    }

    func reading(_ t: Date, _ reason: String = SleepTrackerTests.ep40, _ type: String = "-") -> WakeReading {
        WakeReading(time: t, reason: reason, type: type)
    }

    func notices(_ out: SleepTrackerOutput) -> [String] {
        out.lines.filter { $0.level == .notice }.map(\.text)
    }

    /// Runs one event and returns the output.
    @discardableResult
    func feed(_ t: inout SleepTracker, _ e: TrackerEvent, _ r: WakeReading? = nil,
              closed: Bool? = true, now: Date) -> SleepTrackerOutput {
        t.handle(e, reading: r, lidClosed: closed, now: now)
    }

    // MARK: Night fixture

    @Test func nightFixtureGivesNineWakesOneUnusual() {
        var t = SleepTracker()
        var lines: [String] = []
        func go(_ e: TrackerEvent, _ r: WakeReading?, closed: Bool? = true, now: Date) {
            lines += notices(feed(&t, e, r, closed: closed, now: now))
        }
        go(.willSleep, nil, closed: false, now: at(1, 21, 4))
        // Closing the lid of a sleeping Mac wakes it fully; this must not end the phase.
        let w1 = at(1, 21, 13, ms: 959)
        go(.clamshell(closed: true), reading(w1, Self.lid, "HID Activity"), now: w1.addingTimeInterval(0.01))
        go(.willPowerOn, reading(w1, Self.lid, "HID Activity"), now: at(1, 21, 14, ms: 49))
        go(.hasPoweredOn, reading(w1, Self.lid, "HID Activity"), now: at(1, 21, 14, ms: 166))
        #expect(t.current != nil)
        go(.willSleep, reading(w1, Self.lid, "HID Activity"), now: at(1, 21, 15, ms: 880))
        for (h, m, s, ms) in [(2, 26, 7, 420), (3, 31, 7, 100), (4, 36, 7, 200), (5, 42, 7, 300)] {
            let w = at(h, m, s, ms: ms)
            go(.clamshell(closed: true), reading(w), now: w.addingTimeInterval(0.01))
        }
        let maint = at(5, 47, 5, ms: 135)
        go(.clamshell(closed: true), reading(maint, "rtc/Maintenance", "Maintenance"), now: maint.addingTimeInterval(0.01))
        for (h, m, s, ms) in [(6, 52, 7, 500), (7, 57, 7, 600)] {
            let w = at(h, m, s, ms: ms)
            go(.clamshell(closed: true), reading(w), now: w.addingTimeInterval(0.01))
        }
        let w9 = at(9, 2, 59, ms: 31)
        go(.clamshell(closed: true), reading(w9, Self.ep40, "-"), now: at(9, 2, 59, ms: 40))
        go(.willPowerOn, reading(w9, Self.ep40, "Notification"), now: at(9, 3, 0))
        go(.hasPoweredOn, reading(w9, Self.ep40, "Notification"), now: at(9, 3, 1))
        go(.willSleep, reading(w9, Self.ep40, "Notification"), now: at(9, 3, 5))
        // Opening the lid: the first message still shows `-`, the second the user wake.
        let dock = "MTP.DOCK.CHANNELS.AP0.IRQ"
        let w10 = at(10, 7, 28, ms: 276)
        go(.clamshell(closed: true), reading(w10, dock, "-"), now: at(10, 7, 28, ms: 291))
        go(.clamshell(closed: false), reading(w10, dock, "UserActivity Assertion"), closed: false, now: at(10, 7, 28, ms: 361))
        go(.lidOpened, reading(w10, dock, "UserActivity Assertion"), closed: false, now: at(10, 7, 28, ms: 600))
        go(.hasPoweredOn, reading(w10, dock, "UserActivity Assertion"), closed: false, now: at(10, 7, 28, ms: 927))

        #expect(t.current == nil)
        let last = try! #require(t.last)
        #expect(last.wakes.count == 9)
        #expect(last.wakes.filter { WakeKind.classify($0) == .unusual }.map { Int(($0.time.timeIntervalSince1970 * 1000).rounded()) } == [Int((w9.timeIntervalSince1970 * 1000).rounded())])
        #expect(last.start == at(1, 21, 4))
        #expect(last.end == at(10, 7, 28, ms: 600))
        #expect(last.gap == false)
        #expect(lines == ["unusual wake: Notification (\(Self.ep40))"])
    }

    // MARK: End conditions

    /// Starts a phase, then delivers one HasPoweredOn with the given lid state.
    func endsPhase(closed: Bool?, reason: String, type: String) -> Bool {
        var t = SleepTracker()
        feed(&t, .willSleep, nil, closed: false, now: at(1, 0, 0))
        feed(&t, .hasPoweredOn, reading(at(5, 0, 0), reason, type), closed: closed, now: at(5, 0, 1))
        return t.current == nil
    }

    @Test func closedLidEndsOnlyForUserActivityOrHIDWithoutLid() {
        #expect(endsPhase(closed: true, reason: "EC.LidOpen", type: "UserActivity Assertion"))
        #expect(endsPhase(closed: true, reason: "XHC1", type: "HID Activity"))
        #expect(!endsPhase(closed: true, reason: Self.ep40, type: "Notification"))
        #expect(!endsPhase(closed: true, reason: Self.ep40, type: "-"))
        #expect(!endsPhase(closed: true, reason: Self.lid, type: "HID Activity"))
    }

    @Test func openLidAlwaysEnds() {
        #expect(endsPhase(closed: false, reason: Self.ep40, type: "Notification"))
        #expect(endsPhase(closed: false, reason: Self.ep40, type: "-"))
    }

    @Test func missingLidCountsAsOpen() {
        #expect(endsPhase(closed: nil, reason: Self.ep40, type: "-"))
    }

    @Test func unreadableValuesWithClosedLidDoNotEnd() {
        var t = SleepTracker()
        feed(&t, .willSleep, nil, now: at(1, 0, 0))
        feed(&t, .hasPoweredOn, nil, closed: true, now: at(5, 0, 1))
        #expect(t.current != nil)
    }

    @Test func alDenteSequence() {
        var t = SleepTracker()
        let w = at(1, 0, 0)
        feed(&t, .willSleep, reading(w), closed: false, now: at(1, 0, 0))
        feed(&t, .lidOpened, reading(w), closed: false, now: at(1, 0, 5))
        #expect(t.current == nil)
        #expect(t.last == nil) // under three hours
        let late = feed(&t, .hasPoweredOn, reading(w), closed: false, now: at(1, 0, 37))
        #expect(t.current == nil)
        #expect(!late.needsWrite)
        feed(&t, .willSleep, reading(w), closed: false, now: at(1, 0, 40))
        #expect(t.current?.start == at(1, 0, 40))
    }

    @Test func willSleepWithOpenPhaseChangesNothing() {
        var t = SleepTracker()
        feed(&t, .willSleep, nil, now: at(1, 0, 0))
        let before = t.current
        let out = feed(&t, .willSleep, reading(at(0, 59, 0)), now: at(2, 0, 0))
        #expect(t.current == before)
        #expect(!out.needsWrite)
    }

    // MARK: Capturing

    @Test func sameWakeTimeIsOneWake() {
        var t = SleepTracker()
        feed(&t, .willSleep, nil, now: at(1, 0, 0))
        let w = at(2, 0, 0, ms: 123)
        feed(&t, .clamshell(closed: true), reading(w), now: at(2, 0, 1))
        let out = feed(&t, .canSystemSleep, reading(w), now: at(2, 0, 2))
        #expect(t.current?.wakes.count == 1)
        #expect(!out.needsWrite)
    }

    @Test func microsecondsRoundToMilliseconds() {
        var t = SleepTracker()
        feed(&t, .willSleep, nil, now: at(1, 0, 0))
        let w = at(2, 0, 0, ms: 123)
        feed(&t, .clamshell(closed: true), reading(w.addingTimeInterval(0.0000004)), now: at(2, 0, 1))
        feed(&t, .canSystemSleep, reading(w.addingTimeInterval(-0.0000004)), now: at(2, 0, 2))
        #expect(t.current?.wakes.count == 1)
    }

    @Test func dashIsReplacedByRealTypeButNotBack() {
        var t = SleepTracker()
        feed(&t, .willSleep, nil, now: at(1, 0, 0))
        let w = at(2, 0, 0)
        feed(&t, .clamshell(closed: true), reading(w, Self.ep40, "-"), now: at(2, 0, 1))
        let up = feed(&t, .willPowerOn, reading(w, Self.ep40, "Notification"), now: at(2, 0, 2))
        #expect(t.current?.wakes.map(\.type) == ["Notification"])
        #expect(up.needsWrite)
        let down = feed(&t, .canSystemSleep, reading(w, Self.ep40, "-"), now: at(2, 0, 3))
        #expect(t.current?.wakes.map(\.type) == ["Notification"])
        #expect(!down.needsWrite)
        #expect(t.current?.wakes.count == 1)
    }

    @Test func latestRealTypeWins() {
        var t = SleepTracker()
        feed(&t, .willSleep, nil, now: at(1, 0, 0))
        let w = at(2, 0, 0)
        feed(&t, .clamshell(closed: true), reading(w, "r", "Maintenance"), now: at(2, 0, 1))
        feed(&t, .willPowerOn, reading(w, "r", "Notification"), now: at(2, 0, 2))
        #expect(t.current?.wakes.map(\.type) == ["Notification"])
    }

    @Test func olderWakeTimeIsANewWake() {
        var t = SleepTracker()
        feed(&t, .willSleep, nil, now: at(1, 0, 0))
        feed(&t, .clamshell(closed: true), reading(at(3, 0, 0)), now: at(3, 0, 1))
        feed(&t, .clamshell(closed: true), reading(at(2, 0, 0)), now: at(3, 0, 2))
        #expect(t.current?.wakes.count == 2)
    }

    @Test func readingFromBeforeThePhaseIsNotAWake() {
        var t = SleepTracker()
        let old = at(0, 30, 0)
        feed(&t, .willSleep, reading(old), now: at(1, 0, 0))
        feed(&t, .canSystemSleep, reading(old), now: at(1, 0, 1))
        feed(&t, .willPowerOn, reading(old), now: at(1, 0, 2))
        #expect(t.current?.wakes.isEmpty == true)
    }

    @Test func eventsWithoutPhaseDoNothing() {
        var t = SleepTracker()
        for e: TrackerEvent in [.canSystemSleep, .willPowerOn, .hasPoweredOn, .clamshell(closed: true), .lidOpened] {
            let out = feed(&t, e, reading(at(2, 0, 0)), now: at(2, 0, 1))
            #expect(!out.needsWrite)
            #expect(out.lines.isEmpty)
        }
        #expect(t.current == nil)
    }

    // MARK: Ending wake

    @Test func endingWakeIsRemovedWhenHasPoweredOnComesFirst() {
        var t = SleepTracker()
        feed(&t, .willSleep, nil, now: at(1, 0, 0))
        feed(&t, .clamshell(closed: true), reading(at(2, 0, 0)), now: at(2, 0, 1))
        let open = at(6, 0, 0, ms: 276)
        feed(&t, .clamshell(closed: true), reading(open, Self.ep40, "-"), now: at(6, 0, 0, ms: 290))
        feed(&t, .hasPoweredOn, reading(open, Self.ep40, "UserActivity Assertion"), closed: false, now: at(6, 0, 0, ms: 600))
        feed(&t, .lidOpened, reading(open, Self.ep40, "UserActivity Assertion"), closed: false, now: at(6, 0, 0, ms: 650))
        #expect(t.last?.wakes.count == 1)
    }

    @Test func endingWakeIsRemovedWhenLidOpenedComesFirst() {
        var t = SleepTracker()
        feed(&t, .willSleep, nil, now: at(1, 0, 0))
        feed(&t, .clamshell(closed: true), reading(at(2, 0, 0)), now: at(2, 0, 1))
        let open = at(6, 0, 0, ms: 276)
        feed(&t, .clamshell(closed: true), reading(open, Self.ep40, "-"), now: at(6, 0, 0, ms: 290))
        feed(&t, .lidOpened, reading(open, Self.ep40, "-"), closed: false, now: at(6, 0, 0, ms: 300))
        feed(&t, .hasPoweredOn, reading(open, Self.ep40, "UserActivity Assertion"), closed: false, now: at(6, 0, 0, ms: 927))
        #expect(t.last?.wakes.count == 1)
        #expect(t.last?.end == at(6, 0, 0, ms: 300))
    }

    @Test func endingWakeThatWasNeverCapturedLeavesOthers() {
        var t = SleepTracker()
        feed(&t, .willSleep, nil, now: at(1, 0, 0))
        feed(&t, .clamshell(closed: true), reading(at(2, 0, 0)), now: at(2, 0, 1))
        feed(&t, .lidOpened, reading(at(6, 0, 0)), closed: false, now: at(6, 0, 1))
        #expect(t.last?.wakes.count == 1)
    }

    // MARK: Three hour threshold

    @Test func shortPhaseKeepsLast() {
        let old = SleepRecord(start: at(1, 0, 0, day: 3), end: at(9, 0, 0, day: 3))
        var t = SleepTracker(last: old)
        feed(&t, .willSleep, nil, now: at(13, 0, 0))
        let out = feed(&t, .lidOpened, nil, closed: false, now: at(15, 59, 59))
        #expect(t.last == old)
        #expect(t.current == nil)
        #expect(out.needsWrite)
    }

    @Test func longPhaseReplacesLast() {
        let old = SleepRecord(start: at(1, 0, 0, day: 3), end: at(9, 0, 0, day: 3))
        var t = SleepTracker(last: old)
        feed(&t, .willSleep, nil, now: at(13, 0, 0))
        feed(&t, .lidOpened, nil, closed: false, now: at(16, 0, 0))
        #expect(t.last?.start == at(13, 0, 0))
        #expect(t.last?.end == at(16, 0, 0))
    }

    // MARK: Log lines

    @Test func oneLinePerUnusualNoneForUsual() {
        var t = SleepTracker()
        feed(&t, .willSleep, nil, now: at(1, 0, 0))
        let usual = feed(&t, .clamshell(closed: true), reading(at(2, 0, 0)), now: at(2, 0, 1))
        #expect(usual.lines.isEmpty)
        let odd = feed(&t, .clamshell(closed: true), reading(at(3, 0, 0), "EC.Foo", "Notification"), now: at(3, 0, 1))
        #expect(odd.lines == [TrackerLine(.notice, "unusual wake: Notification (EC.Foo)")])
        let again = feed(&t, .canSystemSleep, reading(at(3, 0, 0), "EC.Foo", "Notification"), now: at(3, 0, 2))
        #expect(again.lines.isEmpty)
    }

    @Test func upgradeToNotificationLogsOnceButNotAgain() {
        var t = SleepTracker()
        feed(&t, .willSleep, nil, now: at(1, 0, 0))
        let w = at(2, 0, 0)
        feed(&t, .clamshell(closed: true), reading(w, Self.ep40, "-"), now: at(2, 0, 1))
        let up = feed(&t, .willPowerOn, reading(w, Self.ep40, "Notification"), now: at(2, 0, 2))
        #expect(up.lines.count == 1)
        let again = feed(&t, .hasPoweredOn, reading(w, Self.ep40, "Maintenance2"), now: at(2, 0, 3))
        #expect(notices(again).filter { $0.hasPrefix("unusual wake") }.isEmpty) // unusual before and after
    }

    @Test func fiveUnusualWakesGiveThreeLinesAndOneNotice() {
        var t = SleepTracker()
        feed(&t, .willSleep, nil, now: at(1, 0, 0))
        var all: [String] = []
        for i in 0..<5 {
            let out = feed(&t, .clamshell(closed: true), reading(at(2, i, 0), "EC.Foo\(i)", "Notification"), now: at(2, i, 1))
            all += notices(out)
        }
        #expect(all == [
            "unusual wake: Notification (EC.Foo0)",
            "unusual wake: Notification (EC.Foo1)",
            "unusual wake: Notification (EC.Foo2)",
            "further unusual wakes in this sleep are not logged",
        ])
        #expect(t.current?.wakes.count == 5)
    }

    @Test func unusualLineBudgetResetsWithNextPhase() {
        var t = SleepTracker()
        for round in 0..<2 {
            feed(&t, .willSleep, nil, closed: false, now: at(1, 0, 0, day: 5 + round))
            var count = 0
            for i in 0..<4 {
                let w = at(2, i, 0, day: 5 + round)
                count += notices(feed(&t, .clamshell(closed: true), reading(w, "EC.\(i)", "Notification"), now: w)).count
            }
            #expect(count == 4)
            feed(&t, .lidOpened, nil, closed: false, now: at(23, 0, 0, day: 5 + round))
        }
    }

    @Test func unknownKindWithClosedLidLogsANoticeOncePerPhase() {
        var t = SleepTracker()
        feed(&t, .willSleep, nil, now: at(1, 0, 0))
        let w = at(2, 0, 0)
        feed(&t, .clamshell(closed: true), reading(w, "XHC1", "-"), now: at(2, 0, 0))
        let first = feed(&t, .hasPoweredOn, reading(w, "XHC1", "Other"), now: at(2, 0, 1))
        #expect(first.lines.contains(TrackerLine(.notice, "wake with the lid closed did not end the sleep: Other (XHC1)")))
        let second = feed(&t, .hasPoweredOn, reading(w, "XHC1", "Other"), now: at(2, 0, 2))
        #expect(second.lines.filter { $0.text.contains("did not end the sleep") }.isEmpty)
        #expect(t.current != nil)
    }

    @Test func knownKindsWithClosedLidLogNoInfo() {
        for (reason, type) in [(Self.ep40, "Notification"), ("rtc/Maintenance", "Maintenance"),
                               (Self.ep40, "-"), (Self.lid, "HID Activity")] {
            var t = SleepTracker()
            feed(&t, .willSleep, nil, now: at(1, 0, 0))
            let out = feed(&t, .hasPoweredOn, reading(at(2, 0, 0), reason, type), now: at(2, 0, 1))
            #expect(out.lines.filter { $0.text.contains("did not end the sleep") }.isEmpty, "\(type)")
        }
    }

    @Test func infoLineIsNotWrittenWhenLidOpen() {
        var t = SleepTracker()
        feed(&t, .willSleep, nil, now: at(1, 0, 0))
        let out = feed(&t, .hasPoweredOn, reading(at(2, 0, 0), "x", "Other"), closed: false, now: at(2, 0, 1))
        #expect(out.lines.isEmpty)
    }

    // MARK: Held-back lines

    @Test func dashWakeWithUnknownReasonIsLoggedWhenTheNextWakeComes() {
        var t = SleepTracker()
        feed(&t, .willSleep, nil, now: at(1, 0, 0))
        let first = feed(&t, .clamshell(closed: true), reading(at(2, 0, 0), "EC.Foo", "-"), now: at(2, 0, 1))
        #expect(first.lines.isEmpty)
        let second = feed(&t, .clamshell(closed: true), reading(at(3, 0, 0), "EC.Bar", "Notification"), now: at(3, 0, 1))
        #expect(second.lines.map(\.text) == ["unusual wake: - (EC.Foo)", "unusual wake: Notification (EC.Bar)"])
    }

    @Test func heldBackLineUsesTheTypeAtThatTime() {
        var t = SleepTracker()
        feed(&t, .willSleep, nil, now: at(1, 0, 0))
        let w = at(2, 0, 0)
        feed(&t, .clamshell(closed: true), reading(w, Self.lid, "-"), now: at(2, 0, 1))
        feed(&t, .willPowerOn, reading(w, Self.lid, "HID Activity"), now: at(2, 0, 2)) // now usual
        let next = feed(&t, .clamshell(closed: true), reading(at(3, 0, 0), Self.ep40, "-"), now: at(3, 0, 1))
        #expect(next.lines.isEmpty)
    }

    @Test func heldBackLineComesAtTheEndWhenTheEndingWakeIsAnotherOne() {
        var t = SleepTracker()
        feed(&t, .willSleep, nil, now: at(1, 0, 0))
        feed(&t, .clamshell(closed: true), reading(at(2, 0, 0), "EC.Foo", "-"), now: at(2, 0, 1))
        let end = feed(&t, .lidOpened, reading(at(9, 0, 0), "EC.Open", "UserActivity Assertion"), closed: false, now: at(9, 0, 1))
        #expect(end.lines.map(\.text) == ["unusual wake: - (EC.Foo)"])
    }

    @Test func heldBackLineIsDroppedWhenTheEndingWakeIsTheSameOne() {
        var t = SleepTracker()
        feed(&t, .willSleep, nil, now: at(1, 0, 0))
        let w = at(9, 0, 0)
        feed(&t, .clamshell(closed: true), reading(w, "EC.Open", "-"), now: at(9, 0, 1))
        let end = feed(&t, .lidOpened, reading(w, "EC.Open", "UserActivity Assertion"), closed: false, now: at(9, 0, 2))
        #expect(end.lines.isEmpty)
    }

    // MARK: Caps

    @Test func capsAtTwoHundredWakesAndCountsTheRest() {
        var t = SleepTracker()
        feed(&t, .willSleep, nil, now: at(1, 0, 0))
        let base = at(2, 0, 0)
        for i in 0..<205 {
            let w = base.addingTimeInterval(Double(i))
            feed(&t, .clamshell(closed: true), reading(w), now: w)
        }
        #expect(t.current?.wakes.count == 200)
        #expect(t.current?.droppedWakes == 5)
    }

    @Test func endingWakeBeyondTheCapReducesDroppedCount() {
        var t = SleepTracker()
        feed(&t, .willSleep, nil, now: at(1, 0, 0))
        let base = at(2, 0, 0)
        for i in 0..<201 {
            let w = base.addingTimeInterval(Double(i))
            feed(&t, .clamshell(closed: true), reading(w), now: w)
        }
        feed(&t, .lidOpened, reading(base.addingTimeInterval(200)), closed: false, now: at(20, 0, 0))
        #expect(t.last?.wakes.count == 200)
        #expect(t.last?.droppedWakes == 0)
    }

    @Test func truncatesReasonAndTypeTo120Characters() {
        var t = SleepTracker()
        feed(&t, .willSleep, nil, now: at(1, 0, 0))
        let long = String(repeating: "ä", count: 300)
        feed(&t, .clamshell(closed: true), reading(at(2, 0, 0), long, long), now: at(2, 0, 1))
        let w = try! #require(t.current?.wakes.first)
        #expect(w.reason.count == 120)
        #expect(w.type.count == 120)
    }

    // MARK: Unreadable wake time

    @Test func unreadableTimeMarksGapAndLogsErrorOncePerPhase() {
        var t = SleepTracker()
        feed(&t, .willSleep, nil, now: at(1, 0, 0))
        let first = feed(&t, .clamshell(closed: true), nil, now: at(2, 0, 0))
        #expect(t.current?.gap == true)
        #expect(t.current?.wakes.isEmpty == true)
        #expect(first.lines.filter { $0.level == .error }.count == 1)
        #expect(first.needsWrite)
        let second = feed(&t, .canSystemSleep, nil, now: at(2, 0, 1))
        #expect(second.lines.isEmpty)
        #expect(!second.needsWrite)
    }

    // MARK: Start values

    @Test func resumedPhaseDoesNotCountLastWakeTwice() {
        let w = at(2, 0, 0, ms: 123)
        let rec = SleepRecord(start: at(1, 0, 0), wakes: [WakeRecord(time: w, reason: "r", type: "-")])
        var t = SleepTracker(current: rec)
        feed(&t, .canSystemSleep, reading(w.addingTimeInterval(0.0000003), "r", "-"), now: at(2, 0, 5))
        #expect(t.current?.wakes.count == 1)
    }

    // MARK: Codable

    @Test func fileRoundTripsAndWritesExplicitNulls() throws {
        let rec = SleepRecord(start: at(1, 0, 0), end: at(10, 0, 0, ms: 5), gap: true, droppedWakes: 2,
                              wakes: [WakeRecord(time: at(2, 0, 0, ms: 123), reason: "r", type: "t")])
        let file = SleepFile(current: nil, last: rec)
        let data = try JSONEncoder().encode(file)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("\"current\":null"))
        #expect(text.contains("\"version\":1"))
        #expect(try JSONDecoder().decode(SleepFile.self, from: data) == file)
    }

    @Test func openRecordOmitsEnd() throws {
        let data = try JSONEncoder().encode(SleepRecord(start: at(1, 0, 0)))
        #expect(!String(decoding: data, as: UTF8.self).contains("\"end\""))
    }
}

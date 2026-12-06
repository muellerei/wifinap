import Foundation
import Testing
@testable import WifinapCore

@Suite struct SleepResumeTests {
    let start = Date(timeIntervalSince1970: 1_796_000_000)
    var phase: SleepRecord { SleepRecord(start: start) }

    func reading(_ reason: String, _ type: String) -> WakeReading {
        WakeReading(time: start.addingTimeInterval(60), reason: reason, type: type)
    }

    @Test func restartSinceTheStartDropsEvenWithAClosedLid() {
        let d = SleepResume.decide(phase: phase, bootTime: start.addingTimeInterval(10), lidClosed: true, reading: nil)
        #expect(d == .drop(reason: "the Mac restarted since it began"))
    }

    @Test func bootBeforeTheStartDoesNotDrop() {
        let d = SleepResume.decide(phase: phase, bootTime: start.addingTimeInterval(-10), lidClosed: true, reading: nil)
        #expect(d == .resume)
    }

    @Test func missingBootTimeSkipsTheRestartCheck() {
        #expect(SleepResume.decide(phase: phase, bootTime: nil, lidClosed: true, reading: nil) == .resume)
        #expect(SleepResume.decide(phase: phase, bootTime: nil, lidClosed: false, reading: nil)
            == .drop(reason: "the sleep ended while the service was not running"))
    }

    @Test(arguments: [false as Bool?, nil])
    func openLidDrops(lid: Bool?) {
        let d = SleepResume.decide(phase: phase, bootTime: nil, lidClosed: lid, reading: nil)
        #expect(d == .drop(reason: "the sleep ended while the service was not running"))
    }

    @Test func closedLidWithoutAWakeKindResumes() {
        #expect(SleepResume.decide(phase: phase, bootTime: nil, lidClosed: true, reading: reading("r", "-")) == .resume)
    }

    @Test func closedLidWithoutAReadingResumes() {
        #expect(SleepResume.decide(phase: phase, bootTime: nil, lidClosed: true, reading: nil) == .resume)
    }

    @Test func closedLidWithUserActivityDrops() {
        let d = SleepResume.decide(phase: phase, bootTime: nil, lidClosed: true,
                                   reading: reading("r", "UserActivity Assertion"))
        #expect(d == .drop(reason: "the sleep ended while the service was not running"))
    }

    @Test func closedLidWithHIDActivityDropsUnlessItIsTheLidWake() {
        #expect(SleepResume.decide(phase: phase, bootTime: nil, lidClosed: true, reading: reading("usb key", "HID Activity"))
            != .resume)
        #expect(SleepResume.decide(phase: phase, bootTime: nil, lidClosed: true,
                                   reading: reading("smc.70070000 lid", "HID Activity")) == .resume)
    }
}

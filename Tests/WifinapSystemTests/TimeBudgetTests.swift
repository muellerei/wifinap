import Foundation
import Testing
@testable import WifinapSystem

@Suite struct TimeBudgetTests {
    @Test func withoutWillSleepEveryCallGetsTwoSeconds() {
        #expect(TimeBudget.wifiLimit(switchingOn: false, sinceWillSleep: nil) == 2)
        #expect(TimeBudget.bluetoothLimit(switchingOn: false, sinceWillSleep: nil) == 2)
    }

    @Test func wifiOffAfterWillSleepGetsSevenHundredMilliseconds() {
        #expect(TimeBudget.wifiLimit(switchingOn: false, sinceWillSleep: 0.3) == 0.7)
    }

    @Test func switchingOnKeepsTwoSecondsEvenAfterWillSleep() {
        #expect(TimeBudget.wifiLimit(switchingOn: true, sinceWillSleep: 0.3) == 2)
        #expect(TimeBudget.bluetoothLimit(switchingOn: true, sinceWillSleep: 0.3) == 2)
    }

    @Test func bluetoothOffGetsTheRestUntilHundredMillisecondsBeforeTheDeadline() {
        #expect(abs(TimeBudget.bluetoothLimit(switchingOn: false, sinceWillSleep: 0.5) - 1.4) < 1e-9)
        #expect(abs(TimeBudget.bluetoothLimit(switchingOn: false, sinceWillSleep: 0) - 1.9) < 1e-9)
    }

    @Test func bluetoothOffNeverGetsLessThanNineHundredMilliseconds() {
        #expect(TimeBudget.bluetoothLimit(switchingOn: false, sinceWillSleep: 1.5) == 0.9)
        #expect(TimeBudget.bluetoothLimit(switchingOn: false, sinceWillSleep: 5) == 0.9)
    }
}

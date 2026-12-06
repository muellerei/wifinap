import Testing
@testable import WifinapCore

@Suite struct WakeKindTests {
    func kind(_ reason: String, _ type: String) -> WakeKind {
        WakeKind.classify(reason: reason, type: type)
    }

    // Rule: the regular low-power wake, only while the type is still `-`.
    @Test func ep40WithDashIsUsual() {
        #expect(kind("AOP.OutboxNotEmpty spu_queue_overflow_ep40", "-") == .usual)
    }

    @Test func ep40WithNotificationIsUnusual() {
        #expect(kind("AOP.OutboxNotEmpty spu_queue_overflow_ep40", "Notification") == .unusual)
    }

    @Test func ep41WithDashIsUnusual() {
        #expect(kind("AOP.OutboxNotEmpty spu_queue_overflow_ep41", "-") == .unusual)
    }

    // Rule: maintenance wakes, whatever the reason.
    @Test func maintenanceIsUsual() {
        #expect(kind("rtc/Maintenance", "Maintenance") == .usual)
        #expect(kind("AOP.OutboxNotEmpty spu_queue_overflow_ep40", "Maintenance") == .usual)
        #expect(kind("something else", "Maintenance") == .usual)
    }

    @Test func maintenanceMustMatchExactly() {
        #expect(kind("rtc", "Maintenance2") == .unusual)
        #expect(kind("rtc", "maintenance") == .unusual)
    }

    // Rule: closing the lid of a sleeping Mac.
    @Test func lidWithHIDActivityIsUsual() {
        #expect(kind("smc.70070000 lid MTP.DOCK.CHANNELS.AP0.IRQ", "HID Activity") == .usual)
    }

    @Test func lidWordNeedsExactCase() {
        #expect(kind("smc.70070000 Lid MTP.DOCK", "HID Activity") == .unusual)
    }

    @Test func lidWordNeedsWholeWord() {
        #expect(kind("smc.70070000 lidX MTP.DOCK", "HID Activity") == .unusual)
    }

    @Test func lidNeedsHIDActivity() {
        #expect(kind("smc.70070000 lid MTP.DOCK", "Notification") == .unusual)
        #expect(kind("smc.70070000 lid MTP.DOCK", "-") == .unusual)
    }

    @Test func fullWakeIsUnusual() {
        #expect(kind("EC.LidOpen", "UserActivity Assertion") == .unusual)
    }

    @Test func classifiesAWakeRecord() {
        let w = WakeRecord(time: .init(timeIntervalSince1970: 0), reason: "rtc/Maintenance", type: "Maintenance")
        #expect(WakeKind.classify(w) == .usual)
    }
}

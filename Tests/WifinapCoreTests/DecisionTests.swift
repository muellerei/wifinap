import Foundation
import Testing
@testable import WifinapCore

private let now = Date(timeIntervalSince1970: 1_796_000_000)

private func activeState(wifi: Bool? = true, bluetooth: Bool?? = .some(true)) -> SavedState {
    SavedState(active: true, savedAt: now.addingTimeInterval(-60), restoredAt: nil,
               wifi: RadioEntry(wasOn: wifi),
               bluetooth: bluetooth.map { RadioEntry(wasOn: $0) },
               audio: [])
}

private func makeSituation(
    lidClosed: Bool = false, causesSleep: Bool = true, awake: Bool = true,
    externalDisplays: Int = 0, settings: Settings = Settings(),
    saved: SavedState? = nil,
    wifi: RadioReading = .on, bluetooth: RadioReading = .on
) -> Situation {
    Situation(lidClosed: lidClosed, causesSleep: causesSleep, awake: awake,
              audioAvailable: true, externalDisplays: externalDisplays, now: now,
              settings: settings, saved: saved,
              current: RadioState(wifi: wifi, bluetooth: bluetooth))
}

private func closing(wifi: RadioEntry? = RadioEntry(wasOn: true),
                     bluetooth: RadioEntry? = RadioEntry(wasOn: true)) -> [Action] {
    [.save(SavedState(active: true, savedAt: now, restoredAt: nil, wifi: wifi, bluetooth: bluetooth, audio: [])),
     .setWiFi(false), .setBluetooth(false)]
}

@Suite struct DecisionTests {
    // MARK: lid closed

    @Test func lidClosedWithoutSavedStateCloses() {
        #expect(decide(.lidClosed(causesSleep: true), makeSituation(lidClosed: true)) == closing())
    }

    @Test(arguments: [RadioReading.on, .off, .unreadable, .missing])
    func lidClosedWithActiveStateDoesNothing(bluetooth: RadioReading) {
        let s = makeSituation(lidClosed: true, saved: activeState(), bluetooth: bluetooth)
        #expect(decide(.lidClosed(causesSleep: true), s).isEmpty)
    }

    @Test func lidClosedWithActiveStateWithoutBluetoothEntryDoesNothing() {
        let s = makeSituation(lidClosed: true, saved: activeState(bluetooth: .none), bluetooth: .on)
        #expect(decide(.lidClosed(causesSleep: true), s).isEmpty)
    }

    @Test func inactiveSavedStateDoesNotCountAsActive() {
        var old = activeState()
        old.active = false
        let s = makeSituation(lidClosed: true, saved: old)
        #expect(decide(.lidClosed(causesSleep: true), s) == closing())
    }

    // MARK: exemptClamshell

    @Test(arguments: [
        (1, false, true),   // display, no sleep: exempt
        (0, false, false),  // no display
        (1, true, false),   // causes sleep
    ])
    func exemptClamshellOnLidClosed(displays: Int, causesSleep: Bool, exempt: Bool) {
        let s = makeSituation(lidClosed: true, causesSleep: causesSleep, externalDisplays: displays,
                          settings: Settings(exemptClamshell: true))
        let actions = decide(.lidClosed(causesSleep: causesSleep), s)
        #expect(actions.isEmpty == exempt)
        if !exempt { #expect(actions == closing()) }
    }

    @Test func lidClosedUsesCauseSleepFromEventNotSituation() {
        let exempt = Settings(exemptClamshell: true)
        // Event says no sleep, registry (situation) says sleep: event wins, exempt.
        let a = makeSituation(lidClosed: true, causesSleep: true, externalDisplays: 1, settings: exempt)
        #expect(decide(.lidClosed(causesSleep: false), a).isEmpty)
        // Event says sleep, situation says no sleep: event wins, closes.
        let b = makeSituation(lidClosed: true, causesSleep: false, externalDisplays: 1, settings: exempt)
        #expect(decide(.lidClosed(causesSleep: true), b) == closing())
    }

    @Test func exemptClamshellOptionOffClosesWithDisplay() {
        let s = makeSituation(lidClosed: true, causesSleep: false, externalDisplays: 1)
        #expect(decide(.lidClosed(causesSleep: false), s) == closing())
    }

    @Test func willSleepAfterExemptClamshellCloses() {
        let s = makeSituation(lidClosed: true, causesSleep: false, externalDisplays: 1,
                          settings: Settings(exemptClamshell: true))
        #expect(decide(.willSleep, s) == closing())
    }

    @Test(arguments: [(1, false, true), (0, false, false), (1, true, false)])
    func startedWithLidClosed(displays: Int, causesSleep: Bool, exempt: Bool) {
        let s = makeSituation(lidClosed: true, causesSleep: causesSleep, externalDisplays: displays,
                          settings: Settings(exemptClamshell: true))
        #expect(decide(.started, s).isEmpty == exempt)
    }

    @Test func startedWithLidClosedAndActiveStateDoesNothing() {
        let s = makeSituation(lidClosed: true, saved: activeState())
        #expect(decide(.started, s).isEmpty)
    }

    // MARK: sleep events

    @Test func canSystemSleepNeverActs() {
        #expect(decide(.canSystemSleep, makeSituation(lidClosed: true)).isEmpty)
        #expect(decide(.canSystemSleep, makeSituation(lidClosed: false)).isEmpty)
    }

    @Test func willSleepWithLidOpenDoesNothing() {
        #expect(decide(.willSleep, makeSituation(lidClosed: false)).isEmpty)
        #expect(decide(.willSleep, makeSituation(lidClosed: false, saved: activeState())).isEmpty)
    }

    @Test func willSleepWithLidClosedClosesOnlyWithoutActiveState() {
        #expect(decide(.willSleep, makeSituation(lidClosed: true)) == closing())
        #expect(decide(.willSleep, makeSituation(lidClosed: true, saved: activeState())).isEmpty)
    }

    // MARK: restoring

    @Test func lidOpenedWhileAwakeRestores() {
        let s = makeSituation(awake: true, saved: activeState(), wifi: .off, bluetooth: .off)
        #expect(decide(.lidOpened, s) == [.setWiFi(true), .setBluetooth(true), .finishRadios(restoredAt: now), .deleteSaved])
    }

    @Test func lidOpenedWhileAsleepDoesNothingThenPoweredOnRestores() {
        let s = makeSituation(awake: false, saved: activeState())
        #expect(decide(.lidOpened, s).isEmpty)
        #expect(decide(.hasPoweredOn, s) == [.setWiFi(true), .setBluetooth(true), .finishRadios(restoredAt: now), .deleteSaved])
    }

    @Test func lidOpenedWithoutActiveStateDoesNothing() {
        #expect(decide(.lidOpened, makeSituation(awake: true)).isEmpty)
    }

    @Test func hasPoweredOnWithLidClosedSwitchesNothingOn() {
        #expect(decide(.hasPoweredOn, makeSituation(lidClosed: true, saved: activeState())).isEmpty)
    }

    @Test func startedWithLidOpenAndActiveStateRestores() {
        let s = makeSituation(saved: activeState())
        #expect(decide(.started, s) == [.setWiFi(true), .setBluetooth(true), .finishRadios(restoredAt: now), .deleteSaved])
    }

    @Test(arguments: [
        (false as Bool?, false as Bool?),
        (nil, nil),
        (true, false),
        (false, true),
        (nil, true),
    ])
    func onlyWasOnTrueSwitchesOn(wifi: Bool?, bluetooth: Bool?) {
        let s = makeSituation(saved: activeState(wifi: wifi, bluetooth: .some(bluetooth)))
        var expected: [Action] = []
        if wifi == true { expected.append(.setWiFi(true)) }
        if bluetooth == true { expected.append(.setBluetooth(true)) }
        expected += [.finishRadios(restoredAt: now), .deleteSaved]
        #expect(decide(.hasPoweredOn, s) == expected)
    }

    @Test func missingBluetoothEntrySwitchesNothing() {
        let s = makeSituation(saved: activeState(bluetooth: .none))
        #expect(decide(.hasPoweredOn, s) == [.setWiFi(true), .finishRadios(restoredAt: now), .deleteSaved])
    }

    // MARK: uninstall

    @Test(arguments: [(true, true), (true, false), (false, true), (false, false)])
    func uninstallRestoresRegardlessOfLidAndAwake(lidClosed: Bool, awake: Bool) {
        let s = makeSituation(lidClosed: lidClosed, awake: awake, saved: activeState())
        #expect(decide(.uninstall, s) == [.setWiFi(true), .setBluetooth(true), .finishRadios(restoredAt: now), .deleteSaved])
    }

    @Test func uninstallWithoutActiveStateOnlyDeletes() {
        #expect(decide(.uninstall, makeSituation(lidClosed: true)) == [.deleteSaved])
    }

    @Test func uninstallEndsWithExactlyOneDeleteSaved() {
        let actions = decide(.uninstall, makeSituation(saved: activeState()))
        #expect(actions.last == .deleteSaved)
        #expect(actions.filter { $0 == .deleteSaved }.count == 1)
    }

    @Test func noRestorePathSwitchesAnythingOff() {
        let events: [Event] = [.lidOpened, .hasPoweredOn, .started, .uninstall]
        for event in events {
            for lidClosed in [true, false] {
                for awake in [true, false] {
                    let s = makeSituation(lidClosed: lidClosed, awake: awake, saved: activeState())
                    let actions = decide(event, s)
                    #expect(!actions.contains(.setWiFi(false)))
                    #expect(!actions.contains(.setBluetooth(false)))
                }
            }
        }
    }

    // MARK: saving

    @Test(arguments: [
        (RadioReading.on, RadioEntry(wasOn: true) as RadioEntry?),
        (.off, RadioEntry(wasOn: false) as RadioEntry?),
        (.unreadable, RadioEntry(wasOn: nil) as RadioEntry?),
        (.missing, nil as RadioEntry?),
    ])
    func saveReflectsBluetoothReading(reading: RadioReading, entry: RadioEntry?) {
        let s = makeSituation(lidClosed: true, bluetooth: reading)
        #expect(decide(.lidClosed(causesSleep: true), s) == closing(bluetooth: entry))
    }

    @Test(arguments: [RadioReading.on, .off, .unreadable, .missing])
    func saveReflectsWifiReading(reading: RadioReading) {
        let entry: RadioEntry? = switch reading {
        case .on: RadioEntry(wasOn: true)
        case .off: RadioEntry(wasOn: false)
        case .unreadable: RadioEntry(wasOn: nil)
        case .missing: nil
        }
        let s = makeSituation(lidClosed: true, wifi: reading)
        #expect(decide(.lidClosed(causesSleep: true), s) == closing(wifi: entry))
    }

    @Test func unreadableBluetoothIsSwitchedOffButNeverBackOn() {
        let s = makeSituation(lidClosed: true, bluetooth: .unreadable)
        let actions = decide(.lidClosed(causesSleep: true), s)
        #expect(actions.contains(.setBluetooth(false)))
        guard case .save(let saved) = actions[0] else { Issue.record("no save"); return }
        #expect(saved.bluetooth == RadioEntry(wasOn: nil))
        let restore = decide(.hasPoweredOn, makeSituation(saved: saved))
        #expect(!restore.contains(.setBluetooth(true)))
    }

    @Test func alreadyOffRadiosAreStillSwitchedOff() {
        let s = makeSituation(lidClosed: true, wifi: .off, bluetooth: .off)
        let actions = decide(.lidClosed(causesSleep: true), s)
        #expect(actions.contains(.setWiFi(false)))
        #expect(actions.contains(.setBluetooth(false)))
    }

    // MARK: cycles

    /// Applies actions the way the service does, to follow state across events.
    private struct World {
        var saved: SavedState?
        var wifi: RadioReading = .on
        var bluetooth: RadioReading = .on
        mutating func apply(_ actions: [Action]) {
            for action in actions {
                switch action {
                case .save(let s): saved = s
                case .setWiFi(let on): wifi = on ? .on : .off
                case .setBluetooth(let on): bluetooth = on ? .on : .off
                case .finishRadios(let at): saved = saved?.afterRestoringRadios(at: at)
                case .deleteSaved: saved = nil
                }
            }
        }
        func current(lidClosed: Bool) -> Situation {
            makeSituation(lidClosed: lidClosed, saved: saved, wifi: wifi, bluetooth: bluetooth)
        }
    }

    @Test func wifiTurnedOffByHandStaysOffOverTwoCycles() {
        var w = World()
        w.apply(decide(.lidClosed(causesSleep: true), w.current(lidClosed: true)))
        #expect(w.wifi == .off)
        w.apply(decide(.lidOpened, w.current(lidClosed: false)))
        #expect(w.wifi == .on)
        #expect(w.saved == nil)

        w.wifi = .off // user turns Wi-Fi off by hand
        w.apply(decide(.lidClosed(causesSleep: true), w.current(lidClosed: true)))
        let restore = decide(.lidOpened, w.current(lidClosed: false))
        #expect(!restore.contains(.setWiFi(true)))
        w.apply(restore)
        #expect(w.wifi == .off)
        #expect(w.bluetooth == .on)
    }

    @Test func staleRadioEntryNeverSteersLaterOpen() {
        var w = World()
        w.apply(decide(.lidClosed(causesSleep: true), w.current(lidClosed: true)))
        w.apply(decide(.hasPoweredOn, w.current(lidClosed: false)))
        // second open event after restoring: nothing left to restore
        w.wifi = .off
        #expect(decide(.hasPoweredOn, w.current(lidClosed: false)).isEmpty)
    }
}

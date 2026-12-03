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
    wifi: RadioReading = .on, bluetooth: RadioReading = .on,
    audioAvailable: Bool = true, audio: [AudioDevice] = [], onMains: Bool = false, at time: Date = now
) -> Situation {
    Situation(lidClosed: lidClosed, causesSleep: causesSleep, awake: awake,
              audioAvailable: audioAvailable, externalDisplays: externalDisplays, now: time,
              settings: settings, saved: saved,
              current: RadioState(wifi: wifi, bluetooth: bluetooth, audio: audio), onMains: onMains)
}

private func closing(wifi: RadioEntry? = RadioEntry(wasOn: true),
                     bluetooth: RadioEntry? = RadioEntry(wasOn: true),
                     audio: [AudioEntry] = [], mute: Bool = true) -> [Action] {
    [.save(SavedState(active: true, savedAt: now, restoredAt: nil, wifi: wifi, bluetooth: bluetooth, audio: audio))]
        + (mute ? [.muteAll] : []) + [.setWiFi(false), .setBluetooth(false)]
}

private let speaker = AudioDevice(uid: "speaker", muted: false, volume: 0.25)
private let headphones = AudioDevice(uid: "headphones", muted: true, volume: 0.5)

private func entry(_ d: AudioDevice, restored: Bool = false) -> AudioEntry {
    AudioEntry(uid: d.uid, muted: d.muted, volume: d.volume, restored: restored)
}

/// Radios restored at `restoredAt`, with the given audio entries.
private func restoredState(audio: [AudioEntry], restoredAt: Date) -> SavedState {
    SavedState(active: false, savedAt: restoredAt.addingTimeInterval(-60), restoredAt: restoredAt,
               wifi: nil, bluetooth: nil, audio: audio)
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

    // MARK: pause

    private func paused(_ pause: Pause) -> Settings { Settings(pause: pause) }

    @Test(arguments: [Pause.until(now.addingTimeInterval(60)), .untilResume])
    func activePauseSwitchesNothingOnLidClosedWillSleepAndStart(pause: Pause) {
        let s = makeSituation(lidClosed: true, settings: paused(pause))
        #expect(decide(.lidClosed(causesSleep: true), s).isEmpty)
        #expect(decide(.willSleep, s).isEmpty)
        #expect(decide(.started, s).isEmpty)
    }

    @Test func expiredPauseCloses() {
        let s = makeSituation(lidClosed: true, settings: paused(.until(now.addingTimeInterval(-1))))
        #expect(decide(.lidClosed(causesSleep: true), s) == closing())
        #expect(decide(.willSleep, s) == closing())
    }

    @Test func pauseEndingExactlyNowIsOver() {
        let s = makeSituation(lidClosed: true, settings: paused(.until(now)))
        #expect(decide(.lidClosed(causesSleep: true), s) == closing())
    }

    @Test func restoreAndUninstallRunDuringPause() {
        let restore = [Action.setWiFi(true), .setBluetooth(true), .finishRadios(restoredAt: now), .deleteSaved]
        let s = makeSituation(settings: paused(.untilResume), saved: activeState())
        #expect(decide(.hasPoweredOn, s) == restore)
        #expect(decide(.lidOpened, s) == restore)
        #expect(decide(.started, s) == restore)
        let closed = makeSituation(lidClosed: true, settings: paused(.untilResume), saved: activeState())
        #expect(decide(.uninstall, closed) == [.setWiFi(true), .setBluetooth(true),
                                               .finishRadios(restoredAt: now), .deleteSaved])
    }

    // MARK: onlyOnBattery

    private let batteryOnly = Settings(onlyOnBattery: true)

    @Test func mainsWithOptionLidClosedSwitchesNothing() {
        let s = makeSituation(lidClosed: true, settings: batteryOnly, onMains: true)
        #expect(decide(.lidClosed(causesSleep: true), s).isEmpty)
    }

    @Test func batteryWithOptionLidClosedCloses() {
        let s = makeSituation(lidClosed: true, settings: batteryOnly, onMains: false)
        #expect(decide(.lidClosed(causesSleep: true), s) == closing())
    }

    @Test func mainsWithoutOptionLidClosedCloses() {
        let s = makeSituation(lidClosed: true, onMains: true)
        #expect(decide(.lidClosed(causesSleep: true), s) == closing())
    }

    @Test func mainsWithOptionWillSleepSwitchesNothing() {
        let s = makeSituation(lidClosed: true, settings: batteryOnly, onMains: true)
        #expect(decide(.willSleep, s).isEmpty)
    }

    @Test func willSleepAfterUnplugClosesEvenThoughTheLidMessageWasIgnored() {
        // Lid closed on mains (nothing switched), then unplugged; the Mac sleeps.
        let s = makeSituation(lidClosed: true, settings: batteryOnly, onMains: false)
        #expect(decide(.willSleep, s) == closing())
    }

    @Test func restoreIgnoresThePowerSource() {
        let state = activeState()
        for onMains in [true, false] {
            let s = makeSituation(settings: batteryOnly, saved: state, onMains: onMains)
            #expect(decide(.hasPoweredOn, s) == [.setWiFi(true), .setBluetooth(true),
                                                 .finishRadios(restoredAt: now), .deleteSaved])
        }
    }

    @Test func startedWithLidClosedOnMainsWithOptionSwitchesNothing() {
        let s = makeSituation(lidClosed: true, settings: batteryOnly, onMains: true)
        #expect(decide(.started, s).isEmpty)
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

    @Test func lidOpenedDuringWakeDoesNothingThenPoweredOnRestores() {
        let s = makeSituation(awake: false, saved: activeState(), audioAvailable: false)
        #expect(decide(.lidOpened, s).isEmpty)
        #expect(decide(.hasPoweredOn, s) == [.setWiFi(true), .setBluetooth(true), .finishRadios(restoredAt: now), .deleteSaved])
    }

    @Test func lidOpenedAfterWillSleepWithoutSleepRestores() {
        let s = makeSituation(awake: false, saved: activeState(), wifi: .off, bluetooth: .off, audioAvailable: true)
        #expect(decide(.lidOpened, s) == [.setWiFi(true), .setBluetooth(true), .finishRadios(restoredAt: now), .deleteSaved])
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

    // MARK: audio

    @Test func closingSavesOneEntryPerDeviceAndMutesBeforeTheRadios() {
        let s = makeSituation(lidClosed: true, audio: [speaker, headphones])
        #expect(decide(.lidClosed(causesSleep: true), s)
            == closing(audio: [entry(speaker), entry(headphones)]))
    }

    @Test func closingWithKeepMutedMutesButSavesNoAudio() {
        let s = makeSituation(lidClosed: true, settings: Settings(keepMuted: true), audio: [speaker])
        #expect(decide(.lidClosed(causesSleep: true), s) == closing(audio: []))
    }

    @Test func closingWithoutAudioAvailableSkipsSound() {
        let s = makeSituation(lidClosed: true, audioAvailable: false, audio: [speaker])
        #expect(decide(.lidClosed(causesSleep: true), s) == closing(audio: [], mute: false))
    }

    @Test func newSaveDropsOpenAudioOfAnOldInactiveState() {
        let old = restoredState(audio: [entry(headphones)], restoredAt: now.addingTimeInterval(-30))
        let s = makeSituation(lidClosed: true, saved: old, audio: [speaker])
        #expect(decide(.lidClosed(causesSleep: true), s) == closing(audio: [entry(speaker)]))
    }

    @Test func restoreBringsBackPresentDevicesBetweenRadiosAndFinish() {
        var state = activeState()
        state.audio = [entry(speaker), entry(headphones)]
        let s = makeSituation(saved: state, audio: [speaker])
        #expect(decide(.lidOpened, s)
            == [.setWiFi(true), .setBluetooth(true), .restoreAudio([entry(speaker)]), .finishRadios(restoredAt: now)])
    }

    @Test func restoreWithAllDevicesPresentEndsWithDeleteSaved() {
        var state = activeState()
        state.audio = [entry(speaker)]
        let s = makeSituation(saved: state, audio: [speaker])
        #expect(decide(.lidOpened, s)
            == [.setWiFi(true), .setBluetooth(true), .restoreAudio([entry(speaker)]),
                .finishRadios(restoredAt: now), .deleteSaved])
    }

    @Test func restoreWithKeepMutedTouchesNoAudio() {
        var state = activeState()
        state.audio = [entry(speaker)]
        let s = makeSituation(settings: Settings(keepMuted: true), saved: state, audio: [speaker])
        #expect(decide(.lidOpened, s)
            == [.setWiFi(true), .setBluetooth(true), .finishRadios(restoredAt: now), .deleteSaved])
    }

    @Test func missingAudioDeviceKeepsRadiosClearedAndEntryOpenThenWifiOffByHandStaysOff() {
        var w = World()
        var state = activeState()
        state.audio = [entry(headphones)]
        w.saved = state
        w.wifi = .off; w.bluetooth = .off
        w.apply(decide(.lidOpened, w.current(lidClosed: false)))
        #expect(w.saved?.active == false)
        #expect(w.saved?.wifi == nil && w.saved?.bluetooth == nil)
        #expect(w.saved?.audio == [entry(headphones)])

        w.wifi = .off // user turns Wi-Fi off by hand
        w.bluetooth = .on
        let close = decide(.lidClosed(causesSleep: true), w.current(lidClosed: true))
        guard case .save(let saved) = close[0] else { Issue.record("no save"); return }
        #expect(saved.wifi == RadioEntry(wasOn: false))
        w.apply(close)
        let restore = decide(.lidOpened, w.current(lidClosed: false))
        #expect(!restore.contains(.setWiFi(true)))
    }

    @Test func deviceAddedRestoresOnlyThatDeviceThenDeletes() {
        let state = restoredState(audio: [entry(headphones)], restoredAt: now.addingTimeInterval(-60))
        let s = makeSituation(saved: state)
        #expect(decide(.audioDeviceAdded(uid: "headphones"), s)
            == [.restoreAudio([entry(headphones)]), .deleteSaved])
    }

    @Test func deviceAddedWithOtherEntriesStillOpenKeepsTheFile() {
        let state = restoredState(audio: [entry(headphones), entry(speaker)], restoredAt: now.addingTimeInterval(-60))
        #expect(decide(.audioDeviceAdded(uid: "headphones"), makeSituation(saved: state))
            == [.restoreAudio([entry(headphones)])])
    }

    @Test func deviceAddedWithoutActionCases() {
        let fresh = restoredState(audio: [entry(headphones)], restoredAt: now.addingTimeInterval(-60))
        let expired = restoredState(audio: [entry(headphones)], restoredAt: now.addingTimeInterval(-601))
        var active = activeState()
        active.audio = [entry(headphones)]
        let done = restoredState(audio: [entry(headphones, restored: true)], restoredAt: now.addingTimeInterval(-60))
        let uid = Event.audioDeviceAdded(uid: "headphones")
        #expect(decide(uid, makeSituation(saved: active)).isEmpty)
        #expect(decide(uid, makeSituation(saved: expired)).isEmpty)
        #expect(decide(uid, makeSituation(saved: done)).isEmpty)
        #expect(decide(uid, makeSituation(saved: nil)).isEmpty)
        #expect(decide(.audioDeviceAdded(uid: "other"), makeSituation(saved: fresh)).isEmpty)
        #expect(decide(uid, makeSituation(settings: Settings(keepMuted: true), saved: fresh)).isEmpty)
    }

    @Test func uninstallWithInactiveStateRestoresOpenAudioThenDeletes() {
        let state = restoredState(audio: [entry(headphones)], restoredAt: now.addingTimeInterval(-60))
        #expect(decide(.uninstall, makeSituation(saved: state))
            == [.restoreAudio([entry(headphones)]), .deleteSaved])
    }

    @Test func uninstallWithActiveStateRestoresAudioBetweenRadiosAndFinish() {
        var state = activeState()
        state.audio = [entry(headphones)]
        #expect(decide(.uninstall, makeSituation(saved: state))
            == [.setWiFi(true), .setBluetooth(true), .restoreAudio([entry(headphones)]),
                .finishRadios(restoredAt: now), .deleteSaved])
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
                case .muteAll: break
                case .restoreAudio(let entries):
                    saved = saved?.markingAudioRestored(uids: Set(entries.map(\.uid)))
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

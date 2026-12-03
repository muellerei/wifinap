import Foundation

public enum Event: Sendable, Equatable {
    case lidClosed(causesSleep: Bool)
    case lidOpened
    case canSystemSleep
    case willSleep
    case hasPoweredOn
    case started
    /// A new output device appeared in the CoreAudio device list.
    case audioDeviceAdded(uid: String)
    case uninstall
}

public struct Situation: Sendable {
    /// From the registry, not from the event.
    public var lidClosed: Bool
    /// `AppleClamshellCausesSleep` from the registry (used for `.started`).
    public var causesSleep: Bool
    /// `HasPoweredOn` has arrived since the last `WillSleep` (true at start).
    public var awake: Bool
    public var audioAvailable: Bool
    public var externalDisplays: Int
    /// The raw reading: the Mac is powered from the mains (an unreadable source counts as battery).
    /// `closingSuppressed` decides whether it matters (only with `onlyOnBattery`).
    public var onMains: Bool
    public var now: Date
    public var settings: Settings
    public var saved: SavedState?
    public var current: RadioState

    public init(lidClosed: Bool, causesSleep: Bool, awake: Bool, audioAvailable: Bool,
                externalDisplays: Int, now: Date, settings: Settings,
                saved: SavedState?, current: RadioState, onMains: Bool = false) {
        self.lidClosed = lidClosed
        self.causesSleep = causesSleep
        self.awake = awake
        self.audioAvailable = audioAvailable
        self.externalDisplays = externalDisplays
        self.onMains = onMains
        self.now = now
        self.settings = settings
        self.saved = saved
        self.current = current
    }
}

public enum Action: Sendable, Equatable {
    case save(SavedState)
    /// Mute all physical output devices (one time limit for all together).
    case muteAll
    case setWiFi(Bool)
    case setBluetooth(Bool)
    /// Put mute and volume back; the entries are `restored: true` afterwards.
    case restoreAudio([AudioEntry])
    /// Mark the radios as restored: inactive, no radio entries, `restoredAt` set.
    case finishRadios(restoredAt: Date)
    case deleteSaved
}

public func decide(_ event: Event, _ s: Situation) -> [Action] {
    let active = s.saved?.active == true
    switch event {
    case .lidClosed(let causesSleep):
        return closeUnlessExempt(s, causesSleep: causesSleep)
    case .canSystemSleep:
        return []
    case .willSleep:
        // Also with `exemptClamshell`: the Mac sleeps anyway, and this catches missed lid messages.
        // Also with `onlyOnBattery` after the plug was pulled; on mains with the option it stays out.
        return s.lidClosed && !active && !closingSuppressed(s) ? closing(s) : []
    case .lidOpened:
        // Without `HasPoweredOn` since `WillSleep`, a lid opened during a real wake still reports
        // reduced capabilities (no audio; `HasPoweredOn` follows about 0.2 s later). Full
        // capabilities mean the Mac never went to sleep: restore now, since `HasPoweredOn` may
        // only come after a sleep that another program delays (measured: 32 s).
        return s.awake || s.audioAvailable ? restoring(s) : []
    case .hasPoweredOn:
        return !s.lidClosed ? restoring(s) : []
    case .started:
        return s.lidClosed ? closeUnlessExempt(s, causesSleep: s.causesSleep) : restoring(s)
    case .audioDeviceAdded(let uid):
        guard !active, let entry = openAudio(s).first(where: { $0.uid == uid }) else { return [] }
        let remaining = openAudio(s).filter { $0.uid != entry.uid }
        return [.restoreAudio([entry])] + (remaining.isEmpty ? [.deleteSaved] : [])
    case .uninstall:
        // Restores whatever is saved, never switches anything off; the single
        // `deleteSaved` replaces the conditional one of a normal restore.
        let restore = active ? restoring(s, allOpenAudio: true).filter { $0 != .deleteSaved }
            : (openAudio(s).isEmpty ? [] : [.restoreAudio(openAudio(s))])
        return restore + [.deleteSaved]
    }
}

private func closeUnlessExempt(_ s: Situation, causesSleep: Bool) -> [Action] {
    if s.saved?.active == true || closingSuppressed(s) { return [] }
    if s.settings.exemptClamshell, s.externalDisplays > 0, !causesSleep { return [] }
    return closing(s)
}

/// Closing paths only; every restore ignores both exemptions. Also used by the caller that
/// switches off again after a cut-short restore, so the rule exists once. `onMains` is the raw
/// reading; it only counts with `onlyOnBattery`, which is decided here and nowhere else.
public func closingSuppressed(settings: Settings, onMains: Bool, now: Date) -> Bool {
    (settings.onlyOnBattery && onMains) || settings.pause.isActive(at: now)
}

private func closingSuppressed(_ s: Situation) -> Bool {
    closingSuppressed(settings: s.settings, onMains: s.onMains, now: s.now)
}

private func entry(_ reading: RadioReading) -> RadioEntry? {
    switch reading {
    case .on: RadioEntry(wasOn: true)
    case .off: RadioEntry(wasOn: false)
    case .unreadable: RadioEntry(wasOn: nil)
    case .missing: nil
    }
}

/// Audio entries that still need restoring; none with `keepMuted` (the sound stays as it is).
private func openAudio(_ s: Situation) -> [AudioEntry] {
    guard let saved = s.saved, !s.settings.keepMuted else { return [] }
    return saved.openAudio(now: s.now)
}

/// Both switch actions always follow, even for radios that read as off or unreadable.
/// Closing the lid always mutes (when audio is available); `keepMuted` only stops remembering.
private func closing(_ s: Situation) -> [Action] {
    let audio = s.audioAvailable && !s.settings.keepMuted
        ? s.current.audio.map { AudioEntry(uid: $0.uid, muted: $0.muted, volume: $0.volume, restored: false) }
        : []
    let state = SavedState(active: true, savedAt: s.now, restoredAt: nil,
                           wifi: entry(s.current.wifi), bluetooth: entry(s.current.bluetooth), audio: audio)
    return [.save(state)] + (s.audioAvailable ? [.muteAll] : []) + [.setWiFi(false), .setBluetooth(false)]
}

/// Only switches on what was saved as on; never switches anything off. Sound goes back for
/// devices that are present (`allOpenAudio`: all open entries, for uninstall).
private func restoring(_ s: Situation, allOpenAudio: Bool = false) -> [Action] {
    guard let saved = s.saved, saved.active else { return [] }
    var actions: [Action] = []
    if saved.wifi?.wasOn == true { actions.append(.setWiFi(true)) }
    if saved.bluetooth?.wasOn == true { actions.append(.setBluetooth(true)) }
    let open = openAudio(s)
    let present = Set(s.current.audio.map(\.uid))
    let restorable = allOpenAudio ? open : open.filter { present.contains($0.uid) }
    if !restorable.isEmpty { actions.append(.restoreAudio(restorable)) }
    actions.append(.finishRadios(restoredAt: s.now))
    if open.count == restorable.count { actions.append(.deleteSaved) }
    return actions
}

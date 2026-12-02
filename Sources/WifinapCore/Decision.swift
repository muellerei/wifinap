import Foundation

public enum Event: Sendable, Equatable {
    case lidClosed(causesSleep: Bool)
    case lidOpened
    case canSystemSleep
    case willSleep
    case hasPoweredOn
    case started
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
    public var now: Date
    public var settings: Settings
    public var saved: SavedState?
    public var current: RadioState

    public init(lidClosed: Bool, causesSleep: Bool, awake: Bool, audioAvailable: Bool,
                externalDisplays: Int, now: Date, settings: Settings,
                saved: SavedState?, current: RadioState) {
        self.lidClosed = lidClosed
        self.causesSleep = causesSleep
        self.awake = awake
        self.audioAvailable = audioAvailable
        self.externalDisplays = externalDisplays
        self.now = now
        self.settings = settings
        self.saved = saved
        self.current = current
    }
}

public enum Action: Sendable, Equatable {
    case save(SavedState)
    case setWiFi(Bool)
    case setBluetooth(Bool)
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
        return s.lidClosed && !active ? closing(s) : []
    case .lidOpened:
        return s.awake ? restoring(s) : []
    case .hasPoweredOn:
        return !s.lidClosed ? restoring(s) : []
    case .started:
        return s.lidClosed ? closeUnlessExempt(s, causesSleep: s.causesSleep) : restoring(s)
    case .uninstall:
        // Restores whatever is saved, never switches anything off; the single
        // `deleteSaved` replaces the conditional one of a normal restore.
        return restoring(s).filter { $0 != .deleteSaved } + [.deleteSaved]
    }
}

private func closeUnlessExempt(_ s: Situation, causesSleep: Bool) -> [Action] {
    if s.saved?.active == true { return [] }
    if s.settings.exemptClamshell, s.externalDisplays > 0, !causesSleep { return [] }
    return closing(s)
}

private func entry(_ reading: RadioReading) -> RadioEntry? {
    switch reading {
    case .on: RadioEntry(wasOn: true)
    case .off: RadioEntry(wasOn: false)
    case .unreadable: RadioEntry(wasOn: nil)
    case .missing: nil
    }
}

/// Both switch actions always follow, even for radios that read as off or unreadable.
private func closing(_ s: Situation) -> [Action] {
    let state = SavedState(active: true, savedAt: s.now, restoredAt: nil,
                           wifi: entry(s.current.wifi), bluetooth: entry(s.current.bluetooth), audio: [])
    return [.save(state), .setWiFi(false), .setBluetooth(false)]
}

/// Only switches on what was saved as on; never switches anything off.
private func restoring(_ s: Situation) -> [Action] {
    guard let saved = s.saved, saved.active else { return [] }
    var actions: [Action] = []
    if saved.wifi?.wasOn == true { actions.append(.setWiFi(true)) }
    if saved.bluetooth?.wasOn == true { actions.append(.setBluetooth(true)) }
    actions.append(.finishRadios(restoredAt: s.now))
    if saved.afterRestoringRadios(at: s.now).openAudio(now: s.now).isEmpty {
        actions.append(.deleteSaved)
    }
    return actions
}

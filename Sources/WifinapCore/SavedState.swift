import Foundation

/// State of one radio before the lid closed. `wasOn == nil` means unknown
/// (the module could not be read); it is written as an explicit `null`.
public struct RadioEntry: Codable, Sendable, Equatable {
    public var wasOn: Bool?

    public init(wasOn: Bool?) {
        self.wasOn = wasOn
    }

    private enum CodingKeys: String, CodingKey { case wasOn }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        wasOn = try c.decodeIfPresent(Bool.self, forKey: .wasOn)
    }

    // Synthesized Codable would omit the key for nil and write `{}`.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if let wasOn {
            try c.encode(wasOn, forKey: .wasOn)
        } else {
            try c.encodeNil(forKey: .wasOn)
        }
    }
}

public struct AudioEntry: Codable, Sendable, Equatable {
    public var uid: String
    public var muted: Bool
    public var volume: Double
    public var restored: Bool

    public init(uid: String, muted: Bool, volume: Double, restored: Bool) {
        self.uid = uid
        self.muted = muted
        self.volume = volume
        self.restored = restored
    }
}

public struct SavedState: Codable, Sendable, Equatable {
    public static let currentVersion = 1
    /// How long audio entries stay open after the radios were restored.
    public static let audioWindow: TimeInterval = 10 * 60

    public var version: Int
    public var active: Bool
    public var savedAt: Date
    public var restoredAt: Date?
    /// Absent when the module is missing.
    public var wifi: RadioEntry?
    public var bluetooth: RadioEntry?
    public var audio: [AudioEntry]

    public init(version: Int = SavedState.currentVersion, active: Bool, savedAt: Date,
                restoredAt: Date?, wifi: RadioEntry?, bluetooth: RadioEntry?, audio: [AudioEntry]) {
        self.version = version
        self.active = active
        self.savedAt = savedAt
        self.restoredAt = restoredAt
        self.wifi = wifi
        self.bluetooth = bluetooth
        self.audio = audio
    }

    private enum CodingKeys: String, CodingKey {
        case version, active, savedAt, restoredAt, wifi, bluetooth, audio
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        active = try c.decode(Bool.self, forKey: .active)
        savedAt = try c.decode(Date.self, forKey: .savedAt)
        restoredAt = try c.decodeIfPresent(Date.self, forKey: .restoredAt)
        wifi = try c.decodeIfPresent(RadioEntry.self, forKey: .wifi)
        bluetooth = try c.decodeIfPresent(RadioEntry.self, forKey: .bluetooth)
        audio = try c.decode([AudioEntry].self, forKey: .audio)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        try c.encode(active, forKey: .active)
        try c.encode(savedAt, forKey: .savedAt)
        if let restoredAt {
            try c.encode(restoredAt, forKey: .restoredAt)
        } else {
            try c.encodeNil(forKey: .restoredAt)
        }
        try c.encodeIfPresent(wifi, forKey: .wifi)
        try c.encodeIfPresent(bluetooth, forKey: .bluetooth)
        try c.encode(audio, forKey: .audio)
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    public static func decode(from data: Data) throws -> SavedState {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(SavedState.self, from: data)
    }

    /// Audio entries that still need restoring: not restored yet, and the radios were
    /// restored at most ten minutes ago (or not at all yet).
    public func openAudio(now: Date) -> [AudioEntry] {
        if let restoredAt, now.timeIntervalSince(restoredAt) > SavedState.audioWindow {
            return []
        }
        return audio.filter { !$0.restored }
    }

    /// The same state with the audio entries of these devices marked as restored.
    public func markingAudioRestored(uids: Set<String>) -> SavedState {
        var copy = self
        copy.audio = audio.map { entry in
            var e = entry
            if uids.contains(e.uid) { e.restored = true }
            return e
        }
        return copy
    }

    /// The same state with every audio entry open again: the sound was muted again after a restore
    /// had already marked its entries, so the next restore has to bring it back.
    public func reopeningAudio() -> SavedState {
        var copy = self
        copy.audio = audio.map { entry in
            var e = entry
            e.restored = false
            return e
        }
        return copy
    }

    /// State after the radios were restored: inactive, no radio entries, audio kept.
    public func afterRestoringRadios(at date: Date) -> SavedState {
        var copy = self
        copy.active = false
        copy.wifi = nil
        copy.bluetooth = nil
        copy.restoredAt = date
        return copy
    }
}

/// The result of `takeOver`: the new saved state and which radios the user took over.
public struct TakeOver: Sendable, Equatable {
    public var state: SavedState
    public var wifi: Bool
    public var bluetooth: Bool
}

/// Which radios have read "off" since the lid closed (after wifinap's own switch-off, or in an
/// earlier check). Only a radio that was seen off can have been switched on by hand: one that
/// never read "off" still reads "on" because wifinap's own switch-off failed or was skipped.
public struct SeenOff: Sendable, Equatable {
    public var wifi: Bool
    public var bluetooth: Bool

    public init(wifi: Bool = false, bluetooth: Bool = false) {
        self.wifi = wifi
        self.bluetooth = bluetooth
    }

    /// Adds the radios that read "off" in `state`; a radio once seen off stays seen off.
    public func noting(_ state: RadioState) -> SeenOff {
        SeenOff(wifi: wifi || state.wifi == .off, bluetooth: bluetooth || state.bluetooth == .off)
    }
}

/// The user switched a radio on by hand while it was off by wifinap's doing: it reads "on" but the
/// saved state says it was on before the lid closed, and it was seen off since. The radio then
/// belongs to the user, so its `wasOn` becomes `false` and a restore leaves it alone. Only a clear
/// "on" counts; unreadable or missing readings change nothing. `nil` when nothing was taken over
/// (or the state is not active).
public func takeOver(_ saved: SavedState, current: RadioState, seenOff: SeenOff) -> TakeOver? {
    guard saved.active else { return nil }
    var next = saved
    let wifi = saved.wifi?.wasOn == true && current.wifi == .on && seenOff.wifi
    let bluetooth = saved.bluetooth?.wasOn == true && current.bluetooth == .on && seenOff.bluetooth
    if wifi { next.wifi = RadioEntry(wasOn: false) }
    if bluetooth { next.bluetooth = RadioEntry(wasOn: false) }
    return wifi || bluetooth ? TakeOver(state: next, wifi: wifi, bluetooth: bluetooth) : nil
}

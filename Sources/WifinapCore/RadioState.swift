public enum RadioReading: Sendable, Equatable {
    case on, off
    /// The module does not exist (or its control function is absent).
    case missing
    /// The module exists but could not be read.
    case unreadable
}

public struct AudioDevice: Sendable, Equatable {
    public var uid: String
    public var muted: Bool
    public var volume: Double

    public init(uid: String, muted: Bool, volume: Double) {
        self.uid = uid
        self.muted = muted
        self.volume = volume
    }
}

public struct RadioState: Sendable, Equatable {
    public var wifi: RadioReading
    public var bluetooth: RadioReading
    public var audio: [AudioDevice]

    public init(wifi: RadioReading, bluetooth: RadioReading, audio: [AudioDevice] = []) {
        self.wifi = wifi
        self.bluetooth = bluetooth
        self.audio = audio
    }
}

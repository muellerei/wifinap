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

/// What the system says about this program's right to use Bluetooth (`CBManager.authorization`).
public enum BluetoothAuthorization: Sendable, Equatable {
    case notDetermined, restricted, denied, allowedAlways
    /// Not read in time, or a value this version does not know.
    case unknown

    /// Only an explicit refusal stops the switching. `notDetermined` does not: on macOS 15 the
    /// private switch function works without any grant, and blocking would leave Bluetooth on.
    public var blocksSwitching: Bool { self == .denied || self == .restricted }

    public var word: String {
        switch self {
        case .notDetermined: "notDetermined"
        case .restricted: "restricted"
        case .denied: "denied"
        case .allowedAlways: "allowedAlways"
        case .unknown: "unknown"
        }
    }
}

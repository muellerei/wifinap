import Foundation

/// One wake inside a sleep phase, as read from the system when it happened.
public struct WakeRecord: Codable, Sendable, Equatable {
    public var time: Date
    public var reason: String
    public var type: String

    public init(time: Date, reason: String, type: String) {
        self.time = time
        self.reason = reason
        self.type = type
    }
}

/// One sleep phase: from the first `WillSleep` to the lid opening or a user wake.
/// `end == nil` means the phase is still open.
public struct SleepRecord: Codable, Sendable, Equatable {
    public var start: Date
    public var end: Date?
    /// The service did not see all of the phase (restart, unreadable wake time).
    public var gap: Bool
    /// Wakes beyond the cap; counted, not stored.
    public var droppedWakes: Int
    public var wakes: [WakeRecord]

    public init(start: Date, end: Date? = nil, gap: Bool = false, droppedWakes: Int = 0, wakes: [WakeRecord] = []) {
        self.start = start
        self.end = end
        self.gap = gap
        self.droppedWakes = droppedWakes
        self.wakes = wakes
    }
}

/// Content of the sleep file: the open phase and the last long one.
/// The date encoding is chosen by whoever reads and writes the file.
public struct SleepFile: Codable, Sendable, Equatable {
    public static let currentVersion = 1

    public var version: Int
    public var current: SleepRecord?
    public var last: SleepRecord?

    public init(version: Int = SleepFile.currentVersion, current: SleepRecord?, last: SleepRecord?) {
        self.version = version
        self.current = current
        self.last = last
    }

    private enum CodingKeys: String, CodingKey { case version, current, last }

    // Synthesized Codable would omit the keys for nil.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        if let current { try c.encode(current, forKey: .current) } else { try c.encodeNil(forKey: .current) }
        if let last { try c.encode(last, forKey: .last) } else { try c.encodeNil(forKey: .last) }
    }
}

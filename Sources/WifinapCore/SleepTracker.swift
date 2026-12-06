import Foundation

/// Value read from the system at a power or clamshell message.
public struct WakeReading: Equatable, Sendable {
    /// `kern.waketime`
    public var time: Date
    /// `kern.wakereason`, empty if there is none
    public var reason: String
    /// `"Wake Type"`, `-` if empty or unreadable
    public var type: String

    public init(time: Date, reason: String, type: String) {
        self.time = time
        self.reason = reason
        self.type = type
    }
}

/// Raw messages the tracker takes: before any debouncing or acknowledging.
/// `lidOpened` is the debounced "lid open" message.
public enum TrackerEvent: Equatable, Sendable {
    case canSystemSleep
    case willSleep
    case willPowerOn
    case hasPoweredOn
    case clamshell(closed: Bool)
    case lidOpened
}

public enum TrackerLogLevel: Equatable, Sendable {
    case notice
    case error
}

public struct TrackerLine: Equatable, Sendable {
    public var level: TrackerLogLevel
    public var text: String

    public init(_ level: TrackerLogLevel, _ text: String) {
        self.level = level
        self.text = text
    }
}

public struct SleepTrackerOutput: Equatable, Sendable {
    /// The file content changed (`current` or `last`).
    public var needsWrite = false
    public var lines: [TrackerLine] = []

    public init() {}
}

/// Pure state machine: turns power messages, wake readings and the lid state into
/// sleep phases. No system access; the caller reads the values and stores the result.
public struct SleepTracker: Sendable {
    /// A finished phase replaces `last` only from this length on.
    public static let minimumDuration: TimeInterval = 3 * 60 * 60
    public static let maxWakes = 200
    public static let maxTextLength = 120
    public static let maxLoggedUnusualWakes = 3

    public private(set) var current: SleepRecord?
    public private(set) var last: SleepRecord?

    /// `kern.waketime` of the last wake seen, in milliseconds.
    private var lastSeen: Int64?
    /// The last wake seen is in `current.wakes` (not dropped by the cap).
    private var lastStored = false
    private var unusualLogged = 0
    private var furtherLogged = false
    private var infoLogged = false
    /// An unusual wake seen with type `-` waits for its line: the type may still arrive, and the
    /// wake that ends the phase is removed later. Released by the next new wake or the end.
    private var held: WakeRecord?

    /// A resumed `current` continues where its last stored wake left off.
    public init(current: SleepRecord? = nil, last: SleepRecord? = nil) {
        self.current = current
        self.last = last
        if let w = current?.wakes.last {
            lastSeen = Self.millis(w.time)
            lastStored = current?.droppedWakes == 0
        }
    }

    /// `lidClosed == nil` (a Mac without a lid) counts as open.
    public mutating func handle(_ event: TrackerEvent, reading: WakeReading?, lidClosed: Bool?,
                                now: Date) -> SleepTrackerOutput {
        var out = SleepTrackerOutput()
        guard current != nil else {
            if event == .willSleep { begin(now, &out) }
            return out
        }
        let closed = lidClosed ?? false
        let ends: Bool
        switch event {
        case .lidOpened:
            ends = true
        case .hasPoweredOn:
            ends = WakeKind.endsSleep(lidClosed: lidClosed, reading: reading)
        default:
            ends = false
        }
        if ends {
            if reading == nil { noteUnreadable(&out) }
            finish(reading, now, &out)
            return out
        }
        capture(reading, &out)
        if event == .hasPoweredOn, closed, let r = reading, !WakeKind.isKnownClosedLidKind(r) {
            if !infoLogged {
                infoLogged = true
                out.lines.append(TrackerLine(.notice,
                    "wake with the lid closed did not end the sleep: \(Self.cut(r.type)) (\(Self.cut(r.reason)))"))
            }
        }
        return out
    }

    // MARK: Phase

    private mutating func begin(_ now: Date, _ out: inout SleepTrackerOutput) {
        current = SleepRecord(start: now)
        lastSeen = nil
        lastStored = false
        unusualLogged = 0
        furtherLogged = false
        infoLogged = false
        held = nil
        out.needsWrite = true
    }

    private mutating func finish(_ reading: WakeReading?, _ now: Date, _ out: inout SleepTrackerOutput) {
        guard var record = current else { return }
        // The wake that ends the phase is the user opening the lid, not a wake of the night.
        if let reading {
            let ms = Self.millis(reading.time)
            let before = record.wakes.count
            record.wakes.removeAll { Self.millis($0.time) == ms }
            if record.wakes.count == before, lastSeen == ms, record.droppedWakes > 0 {
                record.droppedWakes -= 1
            }
            if let h = held, Self.millis(h.time) == ms { held = nil }
        }
        current = record
        releaseHeld(&out)
        record.end = now
        if now.timeIntervalSince(record.start) >= Self.minimumDuration {
            last = record
        }
        current = nil
        out.needsWrite = true
    }

    // MARK: Capturing

    private mutating func capture(_ reading: WakeReading?, _ out: inout SleepTrackerOutput) {
        guard let reading else {
            noteUnreadable(&out)
            return
        }
        guard var record = current else { return }
        let ms = Self.millis(reading.time)
        let wake = WakeRecord(time: Self.date(ms), reason: Self.cut(reading.reason), type: Self.cut(reading.type))

        if lastSeen == ms {
            // Same wake; a real type replaces the stored one, a `-` never does.
            if wake.type != WakeKind.noType, lastStored, let i = record.wakes.indices.last, record.wakes[i].type != wake.type {
                let before = WakeKind.classify(record.wakes[i])
                record.wakes[i].type = wake.type
                current = record
                out.needsWrite = true
                if before == .usual, WakeKind.classify(record.wakes[i]) == .unusual {
                    logUnusual(record.wakes[i], &out)
                }
            }
            return
        }
        if lastSeen == nil, wake.time < record.start {
            // Reading from before the phase: the wake that preceded it, not one of its wakes.
            lastSeen = ms
            return
        }
        releaseHeld(&out)
        lastSeen = ms
        if record.wakes.count < Self.maxWakes {
            record.wakes.append(wake)
            lastStored = true
        } else {
            record.droppedWakes += 1
            lastStored = false
        }
        current = record
        out.needsWrite = true
        if WakeKind.classify(wake) == .unusual {
            if wake.type == WakeKind.noType { held = wake } else { logUnusual(wake, &out) }
        }
    }

    /// Logs the held wake with its current classification (a later type may have made it usual).
    private mutating func releaseHeld(_ out: inout SleepTrackerOutput) {
        guard let h = held else { return }
        held = nil
        let ms = Self.millis(h.time)
        let now = current?.wakes.first { Self.millis($0.time) == ms } ?? h
        if WakeKind.classify(now) == .unusual { logUnusual(now, &out) }
    }

    private mutating func noteUnreadable(_ out: inout SleepTrackerOutput) {
        // The gap flag is set once per phase, so the error line comes once as well.
        guard current?.gap == false else { return }
        current?.gap = true
        out.needsWrite = true
        out.lines.append(TrackerLine(.error, "wake time not readable, the sleep record is incomplete"))
    }

    // MARK: Log lines

    private mutating func logUnusual(_ wake: WakeRecord, _ out: inout SleepTrackerOutput) {
        if unusualLogged < Self.maxLoggedUnusualWakes {
            unusualLogged += 1
            out.lines.append(TrackerLine(.notice, "unusual wake: \(wake.type) (\(wake.reason))"))
        } else if !furtherLogged {
            furtherLogged = true
            out.lines.append(TrackerLine(.notice, "further unusual wakes in this sleep are not logged"))
        }
    }

    // MARK: Helpers

    private static func cut(_ text: String) -> String {
        String(text.prefix(maxTextLength))
    }

    /// Wake times are compared after rounding to milliseconds.
    private static func millis(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000).rounded())
    }

    private static func date(_ millis: Int64) -> Date {
        Date(timeIntervalSince1970: Double(millis) / 1000)
    }
}

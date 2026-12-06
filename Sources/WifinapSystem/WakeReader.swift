import Foundation
import WifinapCore

/// Where the wake values come from. The real one reads the system; tests set them.
protocol WakeReadingSource: Sendable {
    /// `nil` when `kern.waketime` cannot be read.
    func read() -> WakeReading?
    /// `kern.boottime`, `nil` when it cannot be read.
    func bootTime() -> Date?
}

/// Reads `kern.waketime`, `kern.wakereason` and `"Wake Type"` of `IOPMrootDomain`.
/// Only reads; every call takes microseconds to milliseconds.
struct WakeReader: WakeReadingSource {
    func read() -> WakeReading? {
        guard let time = Self.timevalDate("kern.waketime") else { return nil }
        return WakeReading(time: time, reason: Self.sysctlString("kern.wakereason") ?? "",
                           type: Self.typeWord(RootDomain.property("Wake Type")))
    }

    func bootTime() -> Date? { Self.timevalDate("kern.boottime") }

    /// `-` for an empty, missing or non-text value.
    static func typeWord(_ value: Any?) -> String {
        guard let text = value as? String, !text.isEmpty else { return WakeKind.noType }
        return text
    }

    private static func timevalDate(_ name: String) -> Date? {
        var tv = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname(name, &tv, &size, nil, 0) == 0, size == MemoryLayout<timeval>.size else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(tv.tv_sec) + TimeInterval(tv.tv_usec) / 1e6)
    }

    /// `nil` when the call fails; an empty value is `""`.
    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0 else { return nil }
        guard size > 0 else { return "" }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }
}

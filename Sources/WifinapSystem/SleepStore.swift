import Foundation
import WifinapCore

public enum SleepStoreError: Error, Equatable {
    /// The file exists but is not valid JSON for the sleep record.
    case corrupt
    case unsupportedVersion(Int)
    case writeFailed(String)
}

/// Where the sleep record lives. A protocol so tests can block or fail the write.
protocol SleepStore: Sendable {
    /// `nil` when there is no file. A broken file throws and is left untouched.
    func read() throws -> SleepFile?
    func write(_ file: SleepFile) throws
    /// A missing file is no error.
    func delete() throws
}

/// `sleep.json` in a given directory. Writes go to a temporary file next to it, then rename.
/// Times are ISO 8601 in UTC with milliseconds (the wake times need them).
struct FileSleepStore: SleepStore {
    let directory: URL

    init(directory: URL) {
        self.directory = directory
    }

    var fileURL: URL { directory.appendingPathComponent("sleep.json") }

    func read() throws -> SleepFile? {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        } catch {
            throw SleepStoreError.corrupt
        }
        struct Probe: Decodable { var version: Int }
        guard let probe = try? JSONDecoder().decode(Probe.self, from: data) else { throw SleepStoreError.corrupt }
        guard probe.version == SleepFile.currentVersion else { throw SleepStoreError.unsupportedVersion(probe.version) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            guard let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: text))
            }
            return date
        }
        guard let file = try? decoder.decode(SleepFile.self, from: data) else { throw SleepStoreError.corrupt }
        return file
    }

    func write(_ file: SleepFile) throws {
        let fm = FileManager.default
        let temp = directory.appendingPathComponent(".sleep.json.\(UUID().uuidString).tmp")
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .custom { date, encoder in
                var container = encoder.singleValueContainer()
                try container.encode(Self.text(date))
            }
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            try encoder.encode(file).write(to: temp)
            if rename(temp.path, fileURL.path) != 0 {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        } catch {
            try? fm.removeItem(at: temp)
            throw SleepStoreError.writeFailed(String(describing: error).prefix(200).description)
        }
    }

    func delete() throws {
        do {
            try FileManager.default.removeItem(at: fileURL)
        } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            return
        }
    }

    /// UTC with exactly three decimals, rounded (the style's own fraction would cut instead).
    static func text(_ date: Date) -> String {
        let millis = Int64((date.timeIntervalSince1970 * 1000).rounded())
        let seconds = Int64((Double(millis) / 1000).rounded(.down))
        let whole = Date(timeIntervalSince1970: Double(seconds))
        let base = whole.formatted(Date.ISO8601FormatStyle())  // 2026-12-05T01:21:13Z
        let fraction = String(format: "%03d", Int(millis - seconds * 1000))
        return String(base.dropLast()) + "." + fraction + "Z"
    }
}

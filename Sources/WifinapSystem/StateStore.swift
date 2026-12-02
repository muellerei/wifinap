import Foundation
import WifinapCore

public enum StateStoreError: Error, Equatable {
    /// The file exists but is not valid JSON for the saved state.
    case corrupt
    case unsupportedVersion(Int)
    case writeFailed(String)
}

/// `state.json` in a given directory. Writes go to a temporary file next to it, then rename.
public struct StateStore: Sendable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public var fileURL: URL { directory.appendingPathComponent("state.json") }

    /// `nil` when there is no file. A broken file is left untouched.
    public func read() throws -> SavedState? {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        } catch {
            throw StateStoreError.corrupt
        }
        struct Probe: Decodable { var version: Int }
        guard let probe = try? JSONDecoder().decode(Probe.self, from: data) else {
            throw StateStoreError.corrupt
        }
        guard probe.version == SavedState.currentVersion else {
            throw StateStoreError.unsupportedVersion(probe.version)
        }
        guard let state = try? SavedState.decode(from: data) else {
            throw StateStoreError.corrupt
        }
        return state
    }

    public func write(_ state: SavedState) throws {
        let fm = FileManager.default
        let temp = directory.appendingPathComponent(".state.json.\(UUID().uuidString).tmp")
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            try state.encoded().write(to: temp)
            if rename(temp.path, fileURL.path) != 0 {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        } catch {
            try? fm.removeItem(at: temp)
            throw StateStoreError.writeFailed(String(describing: error).prefix(200).description)
        }
    }

    public func delete() throws {
        do {
            try FileManager.default.removeItem(at: fileURL)
        } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            return
        }
    }
}

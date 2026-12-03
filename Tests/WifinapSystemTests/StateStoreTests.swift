import Foundation
import Testing
import WifinapCore
@testable import WifinapSystem

@Suite struct StateStoreTests {
    func tempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("wifinap-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    let sample = SavedState(
        active: true, savedAt: Date(timeIntervalSince1970: 1_796_000_000), restoredAt: nil,
        wifi: RadioEntry(wasOn: true), bluetooth: RadioEntry(wasOn: nil),
        audio: [AudioEntry(uid: "x", muted: false, volume: 0.25, restored: false)])

    @Test func missingFileReadsNil() throws {
        let store = StateStore(directory: try tempDir())
        #expect(try store.read() == nil)
    }

    @Test func writeThenRead() throws {
        let store = StateStore(directory: try tempDir())
        try store.write(sample)
        #expect(try store.read() == sample)
    }

    @Test func createsMissingDirectory() throws {
        let dir = try tempDir().appendingPathComponent("a/b", isDirectory: true)
        let store = StateStore(directory: dir)
        try store.write(sample)
        #expect(try store.read() == sample)
    }

    @Test func overwriteLeavesNoTemporaryFiles() throws {
        let dir = try tempDir()
        let store = StateStore(directory: dir)
        try store.write(sample)
        try store.write(sample.afterRestoringRadios(at: Date(timeIntervalSince1970: 1_796_000_100)))
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(names == ["state.json"])
    }

    @Test func writeFailureReportsErrorAndLeavesNoFile() throws {
        let dir = try tempDir()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path) }
        let store = StateStore(directory: dir)
        #expect(throws: StateStoreError.self) { try store.write(sample) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
    }

    /// The old file stays whole when a write fails. A write straight into `state.json` would
    /// succeed here, because the file itself is writable, and replace the old content.
    @Test func failedWriteKeepsTheOldFile() throws {
        let dir = try tempDir()
        let store = StateStore(directory: dir)
        try store.write(sample)
        let before = try Data(contentsOf: dir.appendingPathComponent("state.json"))
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path) }
        #expect(throws: StateStoreError.self) {
            try store.write(sample.afterRestoringRadios(at: Date(timeIntervalSince1970: 1_796_000_100)))
        }
        #expect(try Data(contentsOf: dir.appendingPathComponent("state.json")) == before)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["state.json"])
    }

    @Test func invalidJSONIsCorruptAndFileUntouched() throws {
        let dir = try tempDir()
        let file = dir.appendingPathComponent("state.json")
        let junk = Data("{not json".utf8)
        try junk.write(to: file)
        let store = StateStore(directory: dir)
        #expect(throws: StateStoreError.corrupt) { try store.read() }
        #expect(try Data(contentsOf: file) == junk)
    }

    @Test func otherVersionIsUnsupportedAndFileUntouched() throws {
        let dir = try tempDir()
        let file = dir.appendingPathComponent("state.json")
        let v2 = Data(#"{"version":2,"somethingNew":true}"#.utf8)
        try v2.write(to: file)
        let store = StateStore(directory: dir)
        #expect(throws: StateStoreError.unsupportedVersion(2)) { try store.read() }
        #expect(try Data(contentsOf: file) == v2)
    }

    @Test func deleteRemovesFileAndIsIdempotent() throws {
        let store = StateStore(directory: try tempDir())
        try store.write(sample)
        try store.delete()
        #expect(try store.read() == nil)
        try store.delete()
    }
}

@Suite struct PathsTests {
    @Test func lockFileSitsInTheGivenDirectory() {
        let dir = URL(fileURLWithPath: "/tmp/x", isDirectory: true)
        #expect(Paths.lockFile(in: dir).path == "/tmp/x/run.lock")
    }

    @Test func supportDirectoryFollowsTheGivenHome() {
        #expect(Paths.supportDirectory(home: "/tmp/h").path == "/tmp/h/Library/Application Support/wifinap")
    }
}

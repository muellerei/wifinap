import Foundation
import Testing
import WifinapCore
@testable import WifinapSystem

@Suite struct SleepStoreTests {
    func tempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("wifinap-sleep-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func millis(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded()) }

    let start = Date(timeIntervalSince1970: 1_796_000_000.250)
    var sample: SleepFile {
        SleepFile(
            current: SleepRecord(start: start),
            last: SleepRecord(
                start: Date(timeIntervalSince1970: 1_795_900_000.5), end: Date(timeIntervalSince1970: 1_795_930_000.125),
                gap: true, droppedWakes: 3,
                wakes: [WakeRecord(time: Date(timeIntervalSince1970: 1_795_901_000.959),
                                   reason: "smc.70070000 lid MTP.DOCK.CHANNELS.AP0.IRQ", type: "HID Activity")]))
    }

    @Test func missingFileReadsNil() throws {
        #expect(try FileSleepStore(directory: try tempDir()).read() == nil)
    }

    @Test func writeThenReadKeepsEverythingToTheMillisecond() throws {
        let store = FileSleepStore(directory: try tempDir())
        try store.write(sample)
        let back = try #require(try store.read())
        #expect(back.version == 1)
        #expect(Self.millis(try #require(back.current).start) == Self.millis(start))
        let last = try #require(back.last)
        #expect(Self.millis(last.start) == 1_795_900_000_500)
        #expect(Self.millis(try #require(last.end)) == 1_795_930_000_125)
        #expect(last.gap && last.droppedWakes == 3)
        #expect(Self.millis(last.wakes[0].time) == 1_795_901_000_959)
        #expect(last.wakes[0].reason == "smc.70070000 lid MTP.DOCK.CHANNELS.AP0.IRQ")
        #expect(last.wakes[0].type == "HID Activity")
    }

    @Test func fileHoldsUtcTimesWithMillisecondsAndExplicitNull() throws {
        let store = FileSleepStore(directory: try tempDir())
        try store.write(SleepFile(current: nil, last: sample.last))
        let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: store.fileURL)) as? [String: Any])
        #expect(json["version"] as? Int == 1)
        #expect(json["current"] is NSNull)
        let last = try #require(json["last"] as? [String: Any])
        #expect(last["start"] as? String == "2026-11-28T21:06:40.500Z")
        #expect(last["end"] as? String == "2026-11-29T05:26:40.125Z")
        let wake = try #require((last["wakes"] as? [[String: Any]])?.first)
        #expect(wake["time"] as? String == "2026-11-28T21:23:20.959Z")
    }

    @Test func millisecondsAreRoundedAndCarryIntoTheNextSecond() throws {
        let store = FileSleepStore(directory: try tempDir())
        let wakes = [
            WakeRecord(time: Date(timeIntervalSince1970: 1_796_000_000.0006), reason: "", type: "-"),
            WakeRecord(time: Date(timeIntervalSince1970: 1_796_000_000.9996), reason: "", type: "-"),
        ]
        try store.write(SleepFile(current: SleepRecord(start: start, wakes: wakes), last: nil))
        let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: store.fileURL)) as? [String: Any])
        let times = try #require(((json["current"] as? [String: Any])?["wakes"] as? [[String: Any]])?.compactMap { $0["time"] as? String })
        #expect(times == ["2026-11-30T00:53:20.001Z", "2026-11-30T00:53:21.000Z"])
    }

    @Test func fileNameIsSleepJson() throws {
        let dir = try tempDir()
        #expect(FileSleepStore(directory: dir).fileURL.lastPathComponent == "sleep.json")
    }

    @Test func aDamagedFileIsAnOwnReadCaseAndStaysUntouched() throws {
        let store = FileSleepStore(directory: try tempDir())
        try Data("{not json".utf8).write(to: store.fileURL)
        #expect(throws: SleepStoreError.corrupt) { try store.read() }
        #expect(try String(contentsOf: store.fileURL, encoding: .utf8) == "{not json")
    }

    @Test func aForeignVersionIsAnOwnReadCase() throws {
        let store = FileSleepStore(directory: try tempDir())
        try Data(#"{"version": 2, "current": null, "last": null, "extra": true}"#.utf8).write(to: store.fileURL)
        #expect(throws: SleepStoreError.unsupportedVersion(2)) { try store.read() }
    }

    @Test func rightVersionWithAWrongBodyIsDamaged() throws {
        let store = FileSleepStore(directory: try tempDir())
        try Data(#"{"version": 1, "current": 5, "last": null}"#.utf8).write(to: store.fileURL)
        #expect(throws: SleepStoreError.corrupt) { try store.read() }
    }

    /// The cap itself is the tracker's; the file must carry a full phase and its counter unchanged.
    @Test func aPhaseAtTheCapRoundTripsWithItsDroppedCounter() throws {
        let wakes = (0..<SleepTracker.maxWakes).map {
            WakeRecord(time: Date(timeIntervalSince1970: 1_796_000_000 + Double($0)), reason: "r\($0)", type: "-")
        }
        let file = SleepFile(current: SleepRecord(start: start, droppedWakes: 41, wakes: wakes), last: nil)
        let store = FileSleepStore(directory: try tempDir())
        try store.write(file)
        let back = try #require(try store.read()?.current)
        #expect(back.wakes.count == 200)
        #expect(back.droppedWakes == 41)
        #expect(back.wakes[199].reason == "r199")
    }

    @Test func createsMissingDirectoryAndLeavesNoTemporaryFiles() throws {
        let dir = try tempDir().appendingPathComponent("a/b", isDirectory: true)
        let store = FileSleepStore(directory: dir)
        try store.write(sample)
        try store.write(sample)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["sleep.json"])
    }

    @Test func aFailedWriteThrowsWriteFailed() throws {
        let dir = try tempDir()
        let store = FileSleepStore(directory: dir)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path) }
        do {
            try store.write(sample)
            Issue.record("expected a failure")
        } catch SleepStoreError.writeFailed {
        } catch {
            Issue.record("wrong error \(error)")
        }
    }

    @Test func deleteRemovesTheFileAndToleratesNone() throws {
        let store = FileSleepStore(directory: try tempDir())
        try store.delete()
        try store.write(sample)
        try store.delete()
        #expect(!FileManager.default.fileExists(atPath: store.fileURL.path))
        #expect(try store.read() == nil)
    }
}

@Suite struct WakeReaderTests {
    @Test func bootTimeIsInThePast() throws {
        let boot = try #require(WakeReader().bootTime())
        #expect(boot < Date())
        #expect(boot > Date(timeIntervalSince1970: 1_000_000_000))
    }

    /// Reading is harmless on any Mac; the values depend on the machine, so only the shape is checked.
    @Test func aReadingHasANonEmptyTypeAndNoTrailingNul() {
        guard let reading = WakeReader().read() else { return }
        #expect(!reading.type.isEmpty)
        #expect(!reading.reason.contains("\0"))
    }

    @Test(arguments: [(nil as String?, "-"), ("", "-"), ("Notification", "Notification"), ("HID Activity", "HID Activity")])
    func typeWordFallsBackToDash(raw: String?, word: String) {
        #expect(WakeReader.typeWord(raw as Any?) == word)
    }

    @Test func aNonTextTypeCountsAsUnreadable() {
        #expect(WakeReader.typeWord(42 as Any?) == "-")
    }
}

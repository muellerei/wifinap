import Testing
@testable import WifinapSystem

@Suite struct LogSubsystemTests {
    @Test func subsystemMatchesBundleIdentifier() {
        #expect(logSubsystem == "net.muellerei.wifinap")
    }
}

@Suite struct LogTruncationTests {
    @Test func shortTextStaysAsIs() {
        #expect(Log.truncated("wifi off: read back off") == "wifi off: read back off")
    }

    @Test func longTextIsCutToTheByteLimit() {
        let text = String(repeating: "a", count: 1000)
        let cut = Log.truncated(text)
        #expect(cut.utf8.count <= 256)
        #expect(cut.hasSuffix("..."))
    }

    @Test func cutNeverSplitsAMultiByteCharacter() {
        let text = String(repeating: "ä", count: 300)
        let cut = Log.truncated(text)
        #expect(cut.utf8.count <= 256)
        #expect(cut.dropLast(3).allSatisfy { $0 == "ä" })
    }
}

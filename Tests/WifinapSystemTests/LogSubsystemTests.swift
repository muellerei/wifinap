import Foundation
import Testing
import WifinapCore
@testable import WifinapSystem

@Suite struct BundleIdentifierTests {
    @Test func constantMatchesTheEmbeddedInfoPlist() throws {
        let plistURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Support/Info.plist")
        let plist = try #require(
            PropertyListSerialization.propertyList(from: Data(contentsOf: plistURL), format: nil) as? [String: Any])
        #expect(plist["CFBundleIdentifier"] as? String == bundleIdentifier)
    }

    @Test func launchAgentLabelDerivesFromIt() {
        #expect(LaunchAgent.label == bundleIdentifier)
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

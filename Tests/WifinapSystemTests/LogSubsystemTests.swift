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
        let agent = LaunchAgent(home: URL(fileURLWithPath: "/nonexistent"), uid: 501, runner: SystemProcessRunner())
        #expect(agent.label == bundleIdentifier)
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

@Suite struct VersionTests {
    private static var root: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    @Test func infoPlistVersionEqualsTheNewestChangelogRelease() throws {
        let plist = try #require(
            PropertyListSerialization.propertyList(
                from: Data(contentsOf: Self.root.appendingPathComponent("Support/Info.plist")),
                format: nil) as? [String: Any])
        let changelog = try String(contentsOf: Self.root.appendingPathComponent("CHANGELOG.md"), encoding: .utf8)
        let release = try #require(changelog.split(separator: "\n").first { $0.hasPrefix("## [") && !$0.hasPrefix("## [Unreleased]") })
        let version = try #require(release.dropFirst(4).split(separator: "]").first)
        #expect(plist["CFBundleShortVersionString"] as? String == String(version))
    }

    @Test func readsNothingWithoutAnEmbeddedPlist() {
        // The test runner has no embedded Info.plist with a short version string of its own.
        #expect(ProgramVersion.read(from: [:]) == nil)
        #expect(ProgramVersion.read(from: ["CFBundleShortVersionString": "1.0"]) == "1.0")
        #expect(ProgramVersion.read(from: ["CFBundleShortVersionString": ""]) == nil)
    }
}

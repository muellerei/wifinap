import Foundation
import Testing

@Suite struct ReleaseNotesScriptTests {
    private static var root: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private struct Result {
        let status: Int32
        let out: String
        let err: String
    }

    private static let fixture = """
        # Changelog

        ## [Unreleased]

        ### Added

        - Not released yet.

        ## [0a1b0] - 2026-12-11

        - Decoy: a regex would match this for 0.1.0.

        ## [0.1.0] - 2026-12-10

        ### Fixed

        - The stable fix.

        Closing line.

        ## [0.1.0-beta.10] - 2026-12-08

        - Beta ten.

        ## [0.1.0-beta.1] - 2026-12-05

        - Beta one.
        - Second line.

        ## [0.0.9] - 2026-12-01

        ## [0.0.8] - 2026-11-30

        - Last.

        """

    private func run(_ arguments: [String]) throws -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [Self.root.appendingPathComponent("scripts/release-notes.sh").path] + arguments
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        try process.run()
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Result(
            status: process.terminationStatus,
            out: String(decoding: outData, as: UTF8.self),
            err: String(decoding: errData, as: UTF8.self))
    }

    private func withFixture<T>(_ body: (String) throws -> T) throws -> T {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wifinap-release-notes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("CHANGELOG.md")
        try Self.fixture.write(to: file, atomically: true, encoding: .utf8)
        return try body(file.path)
    }

    @Test func extractsExactlyTheSectionBody() throws {
        try withFixture { path in
            let result = try run(["0.1.0", path])
            #expect(result.status == 0)
            #expect(result.out == "### Fixed\n\n- The stable fix.\n\nClosing line.\n")
        }
    }

    @Test func lastSectionRunsToTheEndOfTheFile() throws {
        try withFixture { path in
            let result = try run(["0.0.8", path])
            #expect(result.status == 0)
            #expect(result.out == "- Last.\n")
        }
    }

    @Test func unknownVersionFailsWithAMessage() throws {
        try withFixture { path in
            let result = try run(["9.9.9", path])
            #expect(result.status != 0)
            #expect(result.out.isEmpty)
            #expect(result.err.contains("9.9.9"))
        }
    }

    @Test func emptySectionFails() throws {
        try withFixture { path in
            let result = try run(["0.0.9", path])
            #expect(result.status != 0)
            #expect(result.out.isEmpty)
            #expect(!result.err.isEmpty)
        }
    }

    @Test func unreleasedIsNeverAMatch() throws {
        try withFixture { path in
            for name in ["Unreleased", "unreleased"] {
                let result = try run([name, path])
                #expect(result.status != 0)
                #expect(result.out.isEmpty)
            }
        }
    }

    @Test func aVersionMatchesOnlyItself() throws {
        try withFixture { path in
            let stable = try run(["0.1.0", path])
            #expect(!stable.out.contains("Beta"))
            let beta = try run(["0.1.0-beta.1", path])
            #expect(beta.out == "- Beta one.\n- Second line.\n")
            let ten = try run(["0.1.0-beta.10", path])
            #expect(ten.out == "- Beta ten.\n")
        }
    }

    @Test func dotsAreLiteralNotARegex() throws {
        try withFixture { path in
            let result = try run(["0.1.0", path])
            #expect(result.status == 0)
            #expect(!result.out.contains("Decoy"))
            #expect(result.out.hasPrefix("### Fixed"))
        }
    }

    @Test func theNewestRealReleaseHasNotes() throws {
        let changelog = try String(
            contentsOf: Self.root.appendingPathComponent("CHANGELOG.md"), encoding: .utf8)
        let heading = try #require(
            changelog.split(separator: "\n").first { $0.hasPrefix("## [") && !$0.hasPrefix("## [Unreleased]") })
        let version = try #require(heading.dropFirst(4).split(separator: "]").first)
        let result = try run([String(version)])
        #expect(result.status == 0)
        #expect(!result.out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
}

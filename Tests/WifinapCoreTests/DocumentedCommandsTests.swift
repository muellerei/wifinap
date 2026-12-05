import Foundation
import Testing
@testable import WifinapCore

@Suite struct DocumentedCommandsTests {
    // The README table must name every command the program knows.
    @Test(arguments: Subcommand.allCases)
    func readmeCommandTableListsEverySubcommand(command: Subcommand) throws {
        let readmeURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("README.md")
        let readme = try String(contentsOf: readmeURL, encoding: .utf8)
        let section = try #require(readme.components(separatedBy: "\n## Commands\n").dropFirst().first)
        let table = section.components(separatedBy: "\n## ").first ?? section
        #expect(table.contains("`wifinap \(command.rawValue)"))
    }

    @Test(arguments: Subcommand.allCases)
    func usageTextNamesEverySubcommandAsACommandLine(command: Subcommand) {
        #expect(usageText.contains("\n  \(command.rawValue) "))
    }
}

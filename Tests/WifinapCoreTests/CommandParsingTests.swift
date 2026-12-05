import Testing
@testable import WifinapCore

@Suite struct CommandParsingTests {
    @Test(arguments: ["run", "install", "uninstall", "status", "config", "pause", "resume"])
    func knownSubcommands(name: String) {
        #expect(Subcommand(argument: name)?.rawValue == name)
    }

    @Test(arguments: ["", "start", "RUN", "--help", "run "])
    func unknownSubcommands(name: String) {
        #expect(Subcommand(argument: name) == nil)
    }

    @Test func versionIsAnOptionAndNotASubcommand() {
        #expect(Subcommand(argument: "--version") == nil)
        #expect(usageText.contains("--version"))
    }

    @Test func usageListsEverySubcommand() {
        for command in Subcommand.allCases {
            #expect(usageText.contains(command.rawValue))
        }
    }
}

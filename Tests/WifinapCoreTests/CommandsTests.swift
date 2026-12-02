import Testing
@testable import WifinapCore

@Suite struct CommandsTests {
    @Test func noArgumentsShowsAll() {
        #expect(Commands.parseConfig([]) == .success(.showAll))
    }

    @Test(arguments: SettingKey.allCases)
    func oneKeyShowsThatKey(key: SettingKey) {
        #expect(Commands.parseConfig([key.rawValue]) == .success(.show(key)))
    }

    @Test(arguments: SettingKey.allCases)
    func keyAndValueWriteExactlyThatKey(key: SettingKey) {
        #expect(Commands.parseConfig([key.rawValue, "true"]) == .success(.set(key, true)))
        #expect(Commands.parseConfig([key.rawValue, "false"]) == .success(.set(key, false)))
    }

    @Test func unknownKeyFailsWithExit2AndListsTheValidKeys() throws {
        let error = try #require(Commands.parseConfig(["nope", "true"]).failureValue)
        #expect(error.exitCode == 2)
        for key in SettingKey.allCases { #expect(error.message.contains(key.rawValue)) }
        #expect(error.message.contains("nope"))
    }

    @Test(arguments: ["yes", "1", "TRUE", "False", "", "on"])
    func valueOtherThanTrueOrFalseFails(value: String) throws {
        let error = try #require(Commands.parseConfig(["keepMuted", value]).failureValue)
        #expect(error.exitCode == 2)
    }

    @Test func tooManyArgumentsFail() {
        #expect(Commands.parseConfig(["keepMuted", "true", "x"]).failureValue?.exitCode == 2)
    }

    @Test func linesShowEveryKeyWithItsValue() {
        let settings = Settings(exemptClamshell: true, keepMuted: false)
        #expect(Commands.lines(settings) == ["exemptClamshell: true", "keepMuted: false"])
    }

    @Test func settingsSubscriptReadsAndWritesTheMatchingField() {
        var settings = Settings()
        settings[.keepMuted] = true
        #expect(settings == Settings(exemptClamshell: false, keepMuted: true))
        #expect(settings[.exemptClamshell] == false)
    }
}

extension Result {
    var failureValue: Failure? {
        if case .failure(let error) = self { error } else { nil }
    }
}

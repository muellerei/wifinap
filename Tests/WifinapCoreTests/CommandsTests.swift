import Foundation
import Testing
@testable import WifinapCore

@Suite struct CommandsTests {
    @Test func logPredicateSelectsTheBundleSubsystem() {
        #expect(Commands.logPredicate == "subsystem == \"\(bundleIdentifier)\"")
    }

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
        let settings = Settings(exemptClamshell: true, keepMuted: false, onlyOnBattery: true)
        #expect(Commands.lines(settings) == ["exemptClamshell: true", "keepMuted: false", "onlyOnBattery: true"])
    }

    @Test func settingsSubscriptReadsAndWritesTheMatchingField() {
        var settings = Settings()
        settings[.keepMuted] = true
        #expect(settings == Settings(exemptClamshell: false, keepMuted: true))
        #expect(settings[.exemptClamshell] == false)
        settings[.onlyOnBattery] = true
        #expect(settings == Settings(exemptClamshell: false, keepMuted: true, onlyOnBattery: true))
        #expect(settings[.onlyOnBattery] == true)
    }
}

@Suite struct PauseCommandTests {
    let at = Date(timeIntervalSince1970: 1_796_000_000)

    @Test(arguments: [("30m", 1800.0), ("2h", 7200.0), ("1d", 86400.0), ("1m", 60.0), ("90m", 5400.0)])
    func validDurationsAddUpFromNow(text: String, seconds: Double) {
        #expect(Commands.parsePause([text], now: at) == .success(.until(at.addingTimeInterval(seconds))))
    }

    @Test func noDurationPausesUntilResume() {
        #expect(Commands.parsePause([], now: at) == .success(.untilResume))
    }

    @Test(arguments: ["", "30", "m", "h30", "0m", "00h", "-5m", "1.5h", "2w", "30M", "1 h", "+3m", "99999d", "٣m"])
    func invalidDurationsFailWithCodeTwo(text: String) throws {
        let error = try #require(Commands.parsePause([text], now: at).failureValue)
        #expect(error.exitCode == 2)
        #expect(error.message.contains("wifinap pause"))
    }

    @Test func moreThanOneArgumentFails() {
        #expect(Commands.parsePause(["30m", "x"], now: at).failureValue?.exitCode == 2)
    }

    @Test func pauseIsNotAConfigKey() {
        #expect(Commands.parseConfig(["pausedUntil"]).failureValue?.exitCode == 2)
        #expect(!Commands.validKeys.contains("pausedUntil"))
        #expect(Commands.lines(Settings(pause: .untilResume)).count == SettingKey.allCases.count)
    }

    @Test func pauseIsActiveUntilItsEndOnly() {
        #expect(Pause.none.isActive(at: at) == false)
        #expect(Pause.until(at.addingTimeInterval(1)).isActive(at: at))
        #expect(Pause.until(at).isActive(at: at) == false)
        #expect(Pause.untilResume.isActive(at: at))
    }

    let berlin = TimeZone(identifier: "Europe/Berlin")!
    let tokyo = TimeZone(identifier: "Asia/Tokyo")!

    @Test func confirmationNamesTheEnd() {
        #expect(Commands.pauseConfirmation(.untilResume) == "paused until resume")
        #expect(Commands.pauseConfirmation(.until(at), timeZone: berlin) == "paused until 2026-11-30T01:53:20+0100")
        #expect(Commands.pauseConfirmation(.until(at), timeZone: tokyo) == "paused until 2026-11-30T09:53:20+0900")
        #expect(Commands.pauseConfirmation(.none) == "resumed")
    }
}

@Suite struct StatusTextTests {
    let at = Date(timeIntervalSince1970: 1_796_000_000)

    func snapshot(running: Bool = true, saved: SavedStatus = .none,
                  settings: Settings = Settings(exemptClamshell: true, keepMuted: false, onlyOnBattery: true),
                  version: String = "1.2.3", lastSleep: SleepStatus = .none) -> StatusSnapshot {
        StatusSnapshot(version: version, serviceRunning: running, lid: .closed, wifi: .off, bluetooth: .unreadable,
                       bluetoothMissingReason: nil, saved: saved, settings: settings, now: at, lastSleep: lastSleep)
    }

    func statusLines(legacy: Bool) -> [String] {
        let status = StatusSnapshot(serviceRunning: true, lid: .closed, wifi: .off, bluetooth: .unreadable,
                                    bluetoothMissingReason: nil, saved: .none,
                                    settings: Settings(exemptClamshell: true, keepMuted: false, onlyOnBattery: true),
                                    now: at, legacyAgentPresent: legacy)
        return Commands.statusText(status, log: .lines([])).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }

    @Test func oldInstallLineSitsRightAfterServiceExactlyWhenTheFlagIsSet() {
        let line = "old install: \(legacyBundleIdentifier) LaunchAgent still present, run wifinap install"
        let with = statusLines(legacy: true)
        let service = with.firstIndex { $0.hasPrefix("service:") }!
        #expect(with[service + 1] == line)
        #expect(with.filter { $0.hasPrefix("old install:") }.count == 1)
        #expect(!statusLines(legacy: false).contains { $0.hasPrefix("old install:") })
        #expect(Commands.legacyInstallLine == line)
    }

    func sleepLines(_ status: SleepStatus, _ zone: String = "Europe/Berlin") -> [String] {
        Commands.statusText(snapshot(lastSleep: status), log: .lines([]), timeZone: TimeZone(identifier: zone)!)
            .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            .filter { $0.hasPrefix("last sleep:") || $0.hasPrefix("unusual wake:") }
    }

    func utc(_ text: String) -> Date { try! Date.ISO8601FormatStyle().parse(text) }

    func wake(_ time: String, _ reason: String = "AOP.OutboxNotEmpty spu_queue_overflow_ep40", _ type: String = "Notification") -> WakeRecord {
        WakeRecord(time: utc(time), reason: reason, type: type)
    }

    let usualWake = WakeRecord(time: Date(timeIntervalSince1970: 1_796_000_000), reason: "AOP.OutboxNotEmpty spu_queue_overflow_ep40", type: "-")

    @Test func lastSleepWithoutAFileOrWithADamagedOne() {
        #expect(sleepLines(.none) == ["last sleep: none recorded"])
        #expect(sleepLines(.unreadable) == ["last sleep: unreadable (the file is damaged or from another version)"])
    }

    @Test func lastSleepWithOneUnusualWake() {
        let record = SleepRecord(start: utc("2026-12-05T01:21:04Z"), end: utc("2026-12-05T10:07:28Z"),
                                 wakes: [usualWake, wake("2026-12-05T09:02:59Z", "AOP.OutboxNotEmpty spu_queue_overflow_ep40", "Notification")])
        #expect(sleepLines(.recorded(record)) == [
            "last sleep: 2026-12-05T02:21:04+0100 to 2026-12-05T11:07:28+0100 (8 h 46 min), wakes: 2, unusual: 1",
            "unusual wake: 2026-12-05T10:02:59+0100 Notification (AOP.OutboxNotEmpty spu_queue_overflow_ep40)",
        ])
    }

    @Test func lastSleepWithoutUnusualWakesIsOneLine() {
        let record = SleepRecord(start: utc("2026-12-05T01:00:00Z"), end: utc("2026-12-05T02:00:00Z"), wakes: [usualWake])
        #expect(sleepLines(.recorded(record)) == ["last sleep: 2026-12-05T02:00:00+0100 to 2026-12-05T03:00:00+0100 (1 h 0 min), wakes: 1, unusual: 0"])
    }

    @Test func atMostFiveUnusualWakesEarliestFirstThenAMoreLine() {
        let wakes = (1...8).map { wake("2026-12-05T0\($0):00:00Z", "r\($0)", "Notification") }
        let lines = sleepLines(.recorded(SleepRecord(start: utc("2026-12-05T00:00:00Z"), end: utc("2026-12-05T09:00:00Z"), wakes: wakes.reversed())))
        #expect(lines.count == 7)
        #expect(lines[0].hasSuffix("wakes: 8, unusual: 8"))
        #expect(lines[1] == "unusual wake: 2026-12-05T02:00:00+0100 Notification (r1)")
        #expect(lines[5] == "unusual wake: 2026-12-05T06:00:00+0100 Notification (r5)")
        #expect(lines[6] == "unusual wake: … and 3 more")
    }

    @Test func exactlyFiveUnusualWakesHaveNoMoreLine() {
        let wakes = (1...5).map { wake("2026-12-05T0\($0):00:00Z", "r\($0)") }
        let lines = sleepLines(.recorded(SleepRecord(start: utc("2026-12-05T00:00:00Z"), end: utc("2026-12-05T09:00:00Z"), wakes: wakes)))
        #expect(lines.count == 6)
        #expect(!lines.contains { $0.contains("more") })
    }

    @Test func droppedWakesShowAsTwoHundredPlusAndAGapAsIncomplete() {
        let record = SleepRecord(start: utc("2026-12-05T00:00:00Z"), end: utc("2026-12-05T01:00:00Z"), gap: true,
                                 droppedWakes: 40, wakes: Array(repeating: usualWake, count: 200))
        #expect(sleepLines(.recorded(record)) == [
            "last sleep: 2026-12-05T01:00:00+0100 to 2026-12-05T02:00:00+0100 (1 h 0 min), wakes: \(SleepTracker.maxWakes)+, unusual: 0, incomplete (the service did not see all of it)"])
    }

    @Test func durationAcrossTheEndOfSummerTimeIsTheRealElapsedTime() {
        // 2026-10-25: clocks go back at 03:00 CEST; 00:30 CEST to 08:30 CET is nine hours.
        let record = SleepRecord(start: utc("2026-10-24T22:30:00Z"), end: utc("2026-10-25T07:30:00Z"))
        #expect(sleepLines(.recorded(record)) == [
            "last sleep: 2026-10-25T00:30:00+0200 to 2026-10-25T08:30:00+0100 (9 h 0 min), wakes: 0, unusual: 0"])
    }

    @Test func durationIsRoundedToWholeMinutes() {
        let record = SleepRecord(start: utc("2026-12-05T00:00:00Z"), end: utc("2026-12-05T00:59:31Z"))
        #expect(sleepLines(.recorded(record))[0].contains("(1 h 0 min)"))
    }

    @Test func sleepLinesSitBetweenPausedAndTheOptions() {
        let record = SleepRecord(start: utc("2026-12-05T01:00:00Z"), end: utc("2026-12-05T02:00:00Z"))
        let lines = Commands.statusText(snapshot(lastSleep: .recorded(record)), log: .lines([]), timeZone: .gmt)
            .split(separator: "\n").map(String.init)
        let paused = lines.firstIndex { $0.hasPrefix("paused:") }!
        #expect(lines[paused + 1].hasPrefix("last sleep:"))
        #expect(lines[paused + 2] == Commands.lines(Settings(exemptClamshell: true, keepMuted: false, onlyOnBattery: true)).first)
    }

    @Test func statusShowsThePauseLine() {
        let berlin = TimeZone(identifier: "Europe/Berlin")!
        func line(_ pause: Pause) -> String? {
            Commands.statusText(snapshot(settings: Settings(pause: pause)), log: .lines([]), timeZone: berlin)
                .split(separator: "\n").first { $0.hasPrefix("paused:") }.map(String.init)
        }
        #expect(line(.none) == "paused: no")
        #expect(line(.until(at.addingTimeInterval(-5))) == "paused: no")
        #expect(line(.until(at.addingTimeInterval(5))) == "paused: until 2026-11-30T01:53:25+0100")
        #expect(line(.untilResume) == "paused: until resume")
        // The saved line uses the same local format.
        let text = Commands.statusText(snapshot(saved: .state(active: true, since: at, openAudio: 0)),
                                       log: .lines([]), timeZone: TimeZone(identifier: "Asia/Tokyo")!)
        #expect(text.contains("saved: active since 2026-11-30T09:53:20+0900,"))
    }

    @Test func linesComeInTheDocumentedOrderThenABlankLineThenTheProtocol() {
        let text = Commands.statusText(snapshot(), log: .lines(["line one", "line two"]))
        #expect(text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) == [
            "version: 1.2.3", "service: running", "lid: closed", "wifi: off", "bluetooth: unreadable", "saved: none", "paused: no", "last sleep: none recorded",
            "exemptClamshell: true", "keepMuted: false", "onlyOnBattery: true", "", "line one", "line two",
        ])
    }

    @Test func serviceNotRunningIsSaid() {
        #expect(Commands.statusText(snapshot(running: false), log: .lines([])).hasPrefix("version: 1.2.3\nservice: not running\n"))
    }

    @Test func missingModuleIsShown() {
        var s = snapshot()
        s.wifi = .missing
        #expect(Commands.statusText(s, log: .lines([])).contains("wifi: missing\n"))
    }

    @Test func missingBluetoothSaysWhy() {
        var s = snapshot()
        s.bluetooth = .missing
        s.bluetoothMissingReason = .functionNotFound
        #expect(Commands.statusText(s, log: .lines([])).contains("\nbluetooth: missing (control function not found)\nsaved: none\n"))
        s.bluetoothMissingReason = .unexpectedAnswer
        #expect(Commands.statusText(s, log: .lines([])).contains("\nbluetooth: missing (unexpected answer from control function)\nsaved: none\n"))
        s.bluetoothMissingReason = nil
        #expect(Commands.statusText(s, log: .lines([])).contains("\nbluetooth: missing\nsaved: none\n"))
    }

    @Test func refusedBluetoothGrantIsShownWithWhereToChangeIt() {
        var s = snapshot()
        s.bluetoothAuthorization = .denied
        #expect(Commands.statusText(s, log: .lines([])).contains(
            "\nbluetooth: not authorized (denied), allow it in System Settings > Privacy & Security > Bluetooth\nsaved: none\n"))
        s.bluetoothAuthorization = .restricted
        #expect(Commands.statusText(s, log: .lines([])).contains("\nbluetooth: not authorized (restricted), "))
    }

    @Test func administratorPasswordForWifiIsShownNextToTheReading() {
        var s = snapshot()
        s.wifiNeedsAdministrator = true
        #expect(Commands.statusText(s, log: .lines([])).contains("\nwifi: off (switching needs an administrator password)\n"))
        s.wifi = .on
        #expect(Commands.statusText(s, log: .lines([])).contains("\nwifi: on (switching needs an administrator password)\n"))
    }

    @Test func lastWifiSwitchFailureIsShown() {
        var s = snapshot()
        s.wifiLastFailure = "NSPOSIXErrorDomain 1"
        #expect(Commands.statusText(s, log: .lines([])).contains("\nwifi: off (last switch failed: NSPOSIXErrorDomain 1)\n"))
        s.wifiNeedsAdministrator = true
        #expect(Commands.statusText(s, log: .lines([])).contains(
            "\nwifi: off (switching needs an administrator password, last switch failed: NSPOSIXErrorDomain 1)\n"))
    }

    @Test func noWifiNoteWithoutEitherCause() {
        #expect(Commands.statusText(snapshot(), log: .lines([])).contains("\nwifi: off\nbluetooth:"))
    }

    @Test func lastWifiFailureComesFromTheNewestSetPowerLine() {
        let output = """
        Timestamp               Ty Process[PID:TID]
        2026-12-03 01:00:00.000 Ef wifinap[1:2] [io.github.muellerei.wifinap:run] wifi off failed: read back on, setPower failed: NSPOSIXErrorDomain 1
        2026-12-03 02:00:00.000 Df wifinap[1:2] [io.github.muellerei.wifinap:run] wifi off: read back off
        2026-12-03 03:00:00.000 Ef wifinap[1:2] [io.github.muellerei.wifinap:run] wifi on failed: read back off, setPower failed: com.apple.wifi.apple80211API.error -3930
        2026-12-03 03:00:01.000 Ef wifinap[1:2] [io.github.muellerei.wifinap:run] bluetooth off failed: read back on, setPower failed: X 9
        """
        #expect(Commands.lastWifiFailure(output) == "com.apple.wifi.apple80211API.error -3930")
    }

    @Test func laterSuccessfulSwitchClearsTheFailure() {
        let failed = "2026-12-03 01:00:00.000 Ef wifinap[1:2] [x:run] wifi off failed: read back on, setPower failed: NSPOSIXErrorDomain 1\n"
        #expect(Commands.lastWifiFailure(failed + "2026-12-03 02:00:00.000 Df wifinap[1:2] [x:run] wifi on: read back on (2 attempts)\n") == nil)
        #expect(Commands.lastWifiFailure(failed + "2026-12-03 02:00:00.000 Df wifinap[1:2] [x:run] wifi off: read back off\n") == nil)
        // Lines that are not a finished attempt leave it standing.
        #expect(Commands.lastWifiFailure(failed + "2026-12-03 02:00:00.000 Df wifinap[1:2] [x:run] wifi on finished late: read back on\n") == "NSPOSIXErrorDomain 1")
        #expect(Commands.lastWifiFailure(failed + "2026-12-03 02:00:00.000 Df wifinap[1:2] [x:run] bluetooth off: read back off\n") == "NSPOSIXErrorDomain 1")
    }

    @Test func newerFailureWithoutACodeReplacesAnOlderOne() {
        let output = """
        2026-12-03 01:00:00.000 Ef wifinap[1:2] [x:run] wifi off failed: read back on, setPower failed: NSPOSIXErrorDomain 1
        2026-12-03 02:00:00.000 Ef wifinap[1:2] [x:run] wifi on failed: read back off, read back off, wanted on
        """
        #expect(Commands.lastWifiFailure(output) == nil)
    }

    @Test func wifiFailuresWithoutACodeAreNotReported() {
        let output = "2026-12-03 01:00:00.000 Ef wifinap[1:2] [x:run] wifi on failed: read back off, read back off, wanted on\n"
        #expect(Commands.lastWifiFailure(output) == nil)
        #expect(Commands.lastWifiFailure("") == nil)
    }

    @Test func otherGrantStatesLeaveTheBluetoothLineAlone() {
        var s = snapshot()
        for auth in [BluetoothAuthorization.notDetermined, .allowedAlways, .unknown] {
            s.bluetoothAuthorization = auth
            #expect(Commands.statusText(s, log: .lines([])).contains("\nbluetooth: unreadable\nsaved: none\n"))
        }
    }

    @Test func activeSavedStateShowsSinceAndOpenAudio() {
        let text = Commands.statusText(snapshot(saved: .state(active: true, since: at, openAudio: 2)), log: .lines([]), timeZone: .gmt)
        #expect(text.contains("saved: active since 2026-11-30T00:53:20Z, open audio entries: 2\n"))
    }

    @Test func inactiveSavedStateIsShownAsInactive() {
        let text = Commands.statusText(snapshot(saved: .state(active: false, since: at, openAudio: 1)), log: .lines([]), timeZone: .gmt)
        #expect(text.contains("saved: inactive since 2026-11-30T00:53:20Z, open audio entries: 1\n"))
    }

    @Test func damagedSavedStateIsShown() {
        #expect(Commands.statusText(snapshot(saved: .unreadable), log: .lines([])).contains("saved: unreadable"))
    }

    @Test func unreadableProtocolGivesTheHintInsteadOfLines() {
        let text = Commands.statusText(snapshot(), log: .unavailable)
        #expect(text.contains("\n\nprotocol lines unavailable"))
        #expect(text.contains("sudo /usr/bin/log show --predicate 'subsystem == \"io.github.muellerei.wifinap\"' --last 24h"))
    }

    @Test func emptyProtocolSaysSo() {
        #expect(Commands.statusText(snapshot(), log: .lines([])).hasSuffix("(no protocol lines in the last 24 hours)"))
    }

    @Test func logTailKeepsTheLastTenLinesWithoutHeader() {
        let body = (1...15).map { "entry \($0)" }.joined(separator: "\n")
        let output = "Filtering the log data using \"subsystem == x\"\nTimestamp               Ty Process\n" + body + "\n"
        let tail = Commands.logTail(output)
        #expect(tail.count == 10)
        #expect(tail.first == "entry 6" && tail.last == "entry 15")
        #expect(Commands.logTail("Filtering the log data using x\n").isEmpty)
    }

    @Test func uninstallAcceptsNothingOrPurgeOnly() {
        #expect(Commands.parseUninstall([]) == .success(false))
        #expect(Commands.parseUninstall(["--purge"]) == .success(true))
        #expect(Commands.parseUninstall(["--all"]).failureValue?.exitCode == 2)
        #expect(Commands.parseUninstall(["--purge", "x"]).failureValue?.exitCode == 2)
    }

    @Test func versionLineNamesTheProgramAndTheVersion() {
        #expect(Commands.versionLine("0.1.0-beta.1") == "wifinap 0.1.0-beta.1")
        #expect(Commands.versionLine(nil) == "wifinap unknown")
    }

    @Test func versionTakesNoArguments() {
        #expect(Commands.parseVersion([]).failureValue == nil)
        let error = Commands.parseVersion(["x"]).failureValue
        #expect(error?.exitCode == 2)
        #expect(error?.message == "wifinap --version: takes no arguments")
    }

    @Test func installAndStatusTakeNoArguments() {
        #expect(Commands.parseNoArguments(.install, []).failureValue == nil)
        #expect(Commands.parseNoArguments(.status, ["x"]).failureValue?.exitCode == 2)
    }
}

extension Result {
    var failureValue: Failure? {
        if case .failure(let error) = self { error } else { nil }
    }
}

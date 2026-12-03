import Foundation
import WifinapCore
import WifinapSystem

setvbuf(stdout, nil, _IOLBF, 0)

let usage = """
usage: wifinap-probe events
       wifinap-probe wifi on|off|read
       wifinap-probe bluetooth on|off|read [--get-symbol NAME]
       wifinap-probe bluetooth auth
       wifinap-probe bluetooth check [--get-symbol NAME] [--set-symbol NAME]
       wifinap-probe audio list|mute|restore
"""

func fail(_ text: String, code: Int32) -> Never {
    FileHandle.standardError.write(Data((text + "\n").utf8))
    exit(code)
}

func milliseconds(since start: Date) -> Int { Int(Date().timeIntervalSince(start) * 1000) }

let args = Array(CommandLine.arguments.dropFirst())

/// Value after `flag`, or `value` when the flag is absent. A flag without a value is a usage error.
func symbol(_ flag: String, default value: String) -> String {
    guard let i = args.firstIndex(of: flag) else { return value }
    guard i + 1 < args.count else { fail(usage, code: 2) }
    return args[i + 1]
}

if args.first == "bluetooth", args.count == 2, args[1] == "auth" {
    let start = Date()
    print("bluetooth auth: \(Bluetooth().authorization().word) \(milliseconds(since: start)) ms")
    exit(0)
}

if args.first == "bluetooth", args.count >= 2, args[1] == "check" {
    let found = Bluetooth.check(getSymbol: symbol("--get-symbol", default: Bluetooth.defaultGetSymbol),
                                setSymbol: symbol("--set-symbol", default: Bluetooth.defaultSetSymbol))
    let line = Bluetooth.checkLine(get: found.get, set: found.set)
    print(line.text)
    exit(line.exitCode)
}

if args.first == "wifi" || args.first == "bluetooth" {
    guard args.count >= 2, ["on", "off", "read"].contains(args[1]) else { fail(usage, code: 2) }
    if args.contains("--set-symbol") { fail(usage, code: 2) }
    let start = Date()
    if args[0] == "wifi" {
        if args[1] == "read" {
            print("wifi read: \(WiFi.read()) interface=\(WiFi.interfaceName() ?? "none") \(milliseconds(since: start)) ms")
        } else {
            let r = WiFi.set(args[1] == "on")
            print("wifi \(args[1]): reading=\(r.reading) succeeded=\(r.succeeded) attempts=\(r.attempts) error=\(r.error ?? "-") \(milliseconds(since: start)) ms")
        }
    } else {
        let bluetooth = Bluetooth(getSymbol: symbol("--get-symbol", default: Bluetooth.defaultGetSymbol))
        if args[1] == "read" {
            print("bluetooth read: \(bluetooth.read()) \(milliseconds(since: start)) ms")
        } else {
            let r = bluetooth.set(args[1] == "on")
            print("bluetooth \(args[1]): reading=\(r.reading) succeeded=\(r.succeeded) attempts=\(r.attempts) error=\(r.error ?? "-") \(milliseconds(since: start)) ms")
        }
    }
    exit(0)
}

if args.first == "audio" {
    guard args.count == 2, ["list", "mute", "restore"].contains(args[1]) else { fail(usage, code: 2) }
    let outputs = CoreAudioOutputs()
    let caps = Capabilities.read().map { "0x" + String($0, radix: 16) } ?? "unreadable"
    print("caps=\(caps) audioAvailable=\(Capabilities.audioAvailable())")
    func list() {
        for d in outputs.allOutputs() {
            print("  \(d.uid) transport=\(d.transport) physical=\(d.physical) mute=\(d.hasMute ? String(d.muted) : "none") volume=\(d.hasVolume ? String(d.volume) : "none")")
        }
    }
    // The values before `mute` wait here until `restore`; `mute` never overwrites them.
    let file = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("wifinap-probe-audio.json")
    let coder = JSONEncoder()
    switch args[1] {
    case "list":
        list()
    case "mute":
        guard !FileManager.default.fileExists(atPath: file.path) else { fail("saved values exist at \(file.path); run `audio restore` first", code: 1) }
        let entries = outputs.outputDevices().map { AudioEntry(uid: $0.uid, muted: $0.muted, volume: $0.volume, restored: false) }
        do { try coder.encode(entries).write(to: file) } catch { fail("cannot save values: \(error)", code: 1) }
        let start = Date()
        let r = outputs.muteAll()
        print("audio mute: muted=\(r.muted) failed=\(r.failed) \(milliseconds(since: start)) ms")
        list()
    default:
        guard let data = try? Data(contentsOf: file), let entries = try? JSONDecoder().decode([AudioEntry].self, from: data)
        else { fail("no saved values at \(file.path)", code: 1) }
        let start = Date()
        let done = outputs.restore(entries)
        print("audio restore: restored=\(done.count) of \(entries.count) \(milliseconds(since: start)) ms")
        if done.count == entries.count { try? FileManager.default.removeItem(at: file) }
        list()
    }
    exit(0)
}

guard args.first == "events" else {
    fail(usage, code: 2)
}

let start = Date()

@MainActor func line(_ text: String, events: PowerEvents?) {
    let ms = Int(Date().timeIntervalSince(start) * 1000)
    let lid = Lid.read().map { "closed=\($0.closed) causesSleep=\($0.causesSleep)" } ?? "lid=unreadable"
    let caps = Capabilities.read().map { "0x" + String($0, radix: 16) } ?? "unreadable"
    let awake = events.map { String($0.awake) } ?? "-"
    print("\(String(format: "%7d", ms)) ms  \(text.padding(toLength: max(28, text.count), withPad: " ", startingAt: 0)) registry[\(lid)] externalDisplays=\(Displays.externalCount()) caps=\(caps) audio=\(Capabilities.audioAvailable()) awake=\(awake)")
}

var powerEvents: PowerEvents!
powerEvents = PowerEvents { event in
    switch event {
    case .lidClosed(let causesSleep): line("lidClosed(causesSleep=\(causesSleep))", events: powerEvents)
    case .lidOpened: line("lidOpened", events: powerEvents)
    case .canSystemSleep: line("canSystemSleep", events: powerEvents)
    case .willSleep:
        line("willSleep", events: powerEvents)
        powerEvents.acknowledgeWillSleep()
    case .hasPoweredOn: line("hasPoweredOn", events: powerEvents)
    case .started, .uninstall, .audioDeviceAdded: break
    }
}

do {
    try powerEvents.start()
} catch {
    FileHandle.standardError.write(Data("start failed: \(error)\n".utf8))
    exit(1)
}
line("started", events: powerEvents)
RunLoop.main.run()

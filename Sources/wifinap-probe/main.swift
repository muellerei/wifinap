import Foundation
import WifinapCore
import WifinapSystem

setvbuf(stdout, nil, _IOLBF, 0)

let usage = """
usage: wifinap-probe events
       wifinap-probe wifi on|off|read
       wifinap-probe bluetooth on|off|read [--get-symbol NAME]
"""

func fail(_ text: String, code: Int32) -> Never {
    FileHandle.standardError.write(Data((text + "\n").utf8))
    exit(code)
}

func milliseconds(since start: Date) -> Int { Int(Date().timeIntervalSince(start) * 1000) }

let args = Array(CommandLine.arguments.dropFirst())

if args.first == "wifi" || args.first == "bluetooth" {
    guard args.count >= 2, ["on", "off", "read"].contains(args[1]) else { fail(usage, code: 2) }
    let start = Date()
    if args[0] == "wifi" {
        if args[1] == "read" {
            print("wifi read: \(WiFi.read()) interface=\(WiFi.interfaceName() ?? "none") \(milliseconds(since: start)) ms")
        } else {
            let r = WiFi.set(args[1] == "on")
            print("wifi \(args[1]): reading=\(r.reading) succeeded=\(r.succeeded) error=\(r.error ?? "-") \(milliseconds(since: start)) ms")
        }
    } else {
        var getSymbol = Bluetooth.defaultGetSymbol
        if let i = args.firstIndex(of: "--get-symbol"), i + 1 < args.count { getSymbol = args[i + 1] }
        let bluetooth = Bluetooth(getSymbol: getSymbol)
        if args[1] == "read" {
            print("bluetooth read: \(bluetooth.read()) \(milliseconds(since: start)) ms")
        } else {
            let r = bluetooth.set(args[1] == "on")
            print("bluetooth \(args[1]): reading=\(r.reading) succeeded=\(r.succeeded) attempts=\(r.attempts) error=\(r.error ?? "-") \(milliseconds(since: start)) ms")
        }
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
    print("\(String(format: "%7d", ms)) ms  \(text.padding(toLength: 22, withPad: " ", startingAt: 0)) registry[\(lid)] externalDisplays=\(Displays.externalCount()) caps=\(caps) audio=\(Capabilities.audioAvailable()) awake=\(awake)")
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
    case .started, .uninstall: break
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

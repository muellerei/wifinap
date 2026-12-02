import Foundation
import WifinapCore
import WifinapSystem

setvbuf(stdout, nil, _IOLBF, 0)

guard CommandLine.arguments.dropFirst().first == "events" else {
    FileHandle.standardError.write(Data("usage: wifinap-probe events\n".utf8))
    exit(2)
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

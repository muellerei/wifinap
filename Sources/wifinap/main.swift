import Foundation
import WifinapCore
import WifinapSystem

func printError(_ text: String) {
    FileHandle.standardError.write(Data((text + "\n").utf8))
}

let arguments = CommandLine.arguments.dropFirst()
guard let first = arguments.first, let command = Subcommand(argument: first) else {
    printError(usageText)
    exit(2)
}

if command == .run { Run.start() }

if command == .config {
    switch Commands.parseConfig(Array(arguments.dropFirst())) {
    case .failure(let error):
        printError(error.message)
        exit(error.exitCode)
    case .success(let config):
        let store = SettingsStore(defaults: .standard)
        switch config {
        case .showAll:
            print(Commands.lines(store.read()).joined(separator: "\n"))
        case .show(let key):
            print(Commands.lines(store.read(), keys: [key]).joined(separator: "\n"))
        case .set(let key, let value):
            store.write(key, value)
            print(Commands.lines(store.read(), keys: [key]).joined(separator: "\n"))
        }
        exit(0)
    }
}

printError("wifinap \(command.rawValue): not implemented yet")
exit(1)

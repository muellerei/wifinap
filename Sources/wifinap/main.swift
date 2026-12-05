import Foundation
import WifinapCore
import WifinapSystem

func printError(_ text: String) {
    FileHandle.standardError.write(Data((text + "\n").utf8))
}

let arguments = CommandLine.arguments.dropFirst()
if arguments.first == "--version" {
    if case .failure(let error) = Commands.parseVersion(Array(arguments.dropFirst())) {
        printError(error.message)
        printError(usageText)
        exit(error.exitCode)
    }
    print(Commands.versionLine(ProgramVersion.current))
    exit(0)
}
guard let first = arguments.first, let command = Subcommand(argument: first) else {
    printError(usageText)
    exit(2)
}

// Every case ends the process, so the compiler checks that each subcommand is handled.
switch command {
case .run:
    Run.start()
case .config:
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
case .pause:
    switch Commands.parsePause(Array(arguments.dropFirst()), now: Date()) {
    case .failure(let error):
        printError(error.message)
        exit(error.exitCode)
    case .success(let pause):
        exit(Cli.setPause(pause))
    }
case .install, .status, .resume:
    if case .failure(let error) = Commands.parseNoArguments(command, Array(arguments.dropFirst())) {
        printError(error.message)
        exit(error.exitCode)
    }
    if command == .status { exit(Cli.status()) }
    if command == .resume { exit(Cli.setPause(.none)) }
    exit(Cli.install(programPath: Bundle.main.executablePath ?? CommandLine.arguments[0]))
case .uninstall:
    switch Commands.parseUninstall(Array(arguments.dropFirst())) {
    case .failure(let error):
        printError(error.message)
        exit(error.exitCode)
    case .success(let purge):
        exit(await Cli.uninstall(purge: purge))
    }
}

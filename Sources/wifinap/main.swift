import Foundation
import WifinapCore

func printError(_ text: String) {
    FileHandle.standardError.write(Data((text + "\n").utf8))
}

let arguments = CommandLine.arguments.dropFirst()
guard let first = arguments.first, let command = Subcommand(argument: first) else {
    printError(usageText)
    exit(2)
}

printError("wifinap \(command.rawValue): not implemented yet")
exit(1)

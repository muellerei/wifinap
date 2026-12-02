import Foundation

struct ProcessResult: Sendable, Equatable {
    var status: Int32
    /// Standard output and standard error together.
    var output: String
}

/// Runs an external program. Tests replace it; nothing in the tests starts a real process.
protocol ProcessRunner: Sendable {
    func run(_ executable: String, _ arguments: [String]) -> ProcessResult
}

struct SystemProcessRunner: ProcessRunner {
    func run(_ executable: String, _ arguments: [String]) -> ProcessResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            return ProcessResult(status: 127, output: "cannot start \(executable): \(error)")
        }
        // Read before waiting: a full pipe would block the program.
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return ProcessResult(status: process.terminationStatus, output: String(decoding: data, as: UTF8.self))
    }
}

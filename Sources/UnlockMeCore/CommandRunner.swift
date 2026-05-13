import Foundation

public struct Command: Equatable, Sendable {
    public let executable: String
    public let arguments: [String]
    public let standardInput: String?

    public init(executable: String, arguments: [String], standardInput: String? = nil) {
        self.executable = executable
        self.arguments = arguments
        self.standardInput = standardInput
    }
}

public struct CommandResult: Equatable, Sendable {
    public let exitCode: Int32
    public let standardOutput: String
    public let standardError: String

    public init(exitCode: Int32, standardOutput: String, standardError: String) {
        self.exitCode = exitCode
        self.standardOutput = standardOutput
        self.standardError = standardError
    }
}

public protocol CommandRunning {
    func run(_ command: Command) throws -> CommandResult
}

public enum UnlockMeError: Error, LocalizedError, Equatable {
    case commandFailed(executable: String, exitCode: Int32, stderr: String)
    case invalidTarget(URL)

    public var errorDescription: String? {
        switch self {
        case let .commandFailed(executable, exitCode, stderr):
            return "\(executable) failed with exit code \(exitCode): \(stderr)"
        case let .invalidTarget(url):
            return "Invalid target: \(url.path)"
        }
    }
}

public final class ProcessCommandRunner: CommandRunning {
    public init() {}

    public func run(_ command: Command) throws -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: command.executable)
        process.arguments = command.arguments

        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        if let standardInput = command.standardInput {
            let stdin = Pipe()
            process.standardInput = stdin
            stdin.fileHandleForWriting.write(Data(standardInput.utf8))
            try? stdin.fileHandleForWriting.close()
        }

        try process.run()
        process.waitUntilExit()

        return CommandResult(
            exitCode: process.terminationStatus,
            standardOutput: String(data: stdout.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "",
            standardError: String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        )
    }
}

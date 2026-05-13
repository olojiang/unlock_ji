import Foundation

public final class ProcessKiller {
    private let commandRunner: CommandRunning
    private let currentUserProvider: () -> String
    private let administratorPasswordProvider: () -> String?
    private let logger: UnlockLogging

    public init(
        commandRunner: CommandRunning = ProcessCommandRunner(),
        currentUserProvider: @escaping () -> String = NSUserName,
        administratorPasswordProvider: @escaping () -> String? = { nil },
        logger: UnlockLogging = NoopLogger()
    ) {
        self.commandRunner = commandRunner
        self.currentUserProvider = currentUserProvider
        self.administratorPasswordProvider = administratorPasswordProvider
        self.logger = logger
    }

    public func terminate(pid: Int32, owner: String?, processName: String) throws {
        let currentUser = currentUserProvider()
        let command: Command

        if owner == nil || owner == currentUser {
            command = Command(executable: "/bin/kill", arguments: ["-TERM", "\(pid)"])
            logger.info("kill.direct.started", metadata: [
                "pid": "\(pid)",
                "process": processName,
                "owner": owner ?? "unknown"
            ])
        } else if let administratorPassword = administratorPasswordProvider(), !administratorPassword.isEmpty {
            command = Command(
                executable: "/usr/bin/sudo",
                arguments: ["-S", "-p", "", "/bin/kill", "-TERM", "\(pid)"],
                standardInput: administratorPassword + "\n"
            )
            logger.info("kill.sudo.started", metadata: [
                "pid": "\(pid)",
                "process": processName,
                "owner": owner ?? "unknown",
                "current_user": currentUser,
                "password_configured": "true"
            ])
        } else {
            let shell = "kill -TERM \(pid)"
            command = Command(executable: "/usr/bin/osascript", arguments: [
                "-e",
                "do shell script \"\(escapeForAppleScript(shell))\" with administrator privileges"
            ])
            logger.info("kill.authorized.started", metadata: [
                "pid": "\(pid)",
                "process": processName,
                "owner": owner ?? "unknown",
                "current_user": currentUser
            ])
        }

        let result = try commandRunner.run(command)
        logger.info("kill.finished", metadata: [
            "pid": "\(pid)",
            "process": processName,
            "exit_code": "\(result.exitCode)",
            "stderr": result.standardError.trimmingCharacters(in: .whitespacesAndNewlines)
        ])

        guard result.exitCode == 0 else {
            throw UnlockMeError.commandFailed(
                executable: command.executable,
                exitCode: result.exitCode,
                stderr: result.standardError
            )
        }
    }

    private func escapeForAppleScript(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}

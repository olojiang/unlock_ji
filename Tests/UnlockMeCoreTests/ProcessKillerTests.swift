import Testing
@testable import UnlockMeCore

@Suite("process killer")
struct ProcessKillerTests {
    @Test("uses direct kill for current user owned processes")
    func usesDirectKillForCurrentUser() throws {
        let runner = RecordingCommandRunner(result: CommandResult(exitCode: 0, standardOutput: "", standardError: ""))
        let killer = ProcessKiller(commandRunner: runner, currentUserProvider: { "hunter" })

        try killer.terminate(pid: 44, owner: "hunter", processName: "Preview")

        #expect(runner.commands == [
            Command(executable: "/bin/kill", arguments: ["-TERM", "44"])
        ])
    }

    @Test("uses administrator authorization for other users")
    func usesAuthorizationForOtherUsers() throws {
        let runner = RecordingCommandRunner(result: CommandResult(exitCode: 0, standardOutput: "", standardError: ""))
        let killer = ProcessKiller(commandRunner: runner, currentUserProvider: { "hunter" })

        try killer.terminate(pid: 55, owner: "root", processName: "backupd")

        #expect(runner.commands.count == 1)
        #expect(runner.commands[0].executable == "/usr/bin/osascript")
        #expect(runner.commands[0].arguments.joined(separator: " ").contains("administrator privileges"))
        #expect(runner.commands[0].arguments.joined(separator: " ").contains("kill -TERM 55"))
    }

    @Test("uses configured administrator password through sudo stdin")
    func usesConfiguredPasswordThroughSudo() throws {
        let runner = RecordingCommandRunner(result: CommandResult(exitCode: 0, standardOutput: "", standardError: ""))
        let killer = ProcessKiller(
            commandRunner: runner,
            currentUserProvider: { "hunter" },
            administratorPasswordProvider: { "secret pass" }
        )

        try killer.terminate(pid: 55, owner: "root", processName: "backupd")

        #expect(runner.commands == [
            Command(
                executable: "/usr/bin/sudo",
                arguments: ["-S", "-p", "", "/bin/kill", "-TERM", "55"],
                standardInput: "secret pass\n"
            )
        ])
    }

    @Test("falls back to authorization when configured password is empty")
    func fallsBackWhenConfiguredPasswordIsEmpty() throws {
        let runner = RecordingCommandRunner(result: CommandResult(exitCode: 0, standardOutput: "", standardError: ""))
        let killer = ProcessKiller(
            commandRunner: runner,
            currentUserProvider: { "hunter" },
            administratorPasswordProvider: { "" }
        )

        try killer.terminate(pid: 55, owner: "root", processName: "backupd")

        #expect(runner.commands.count == 1)
        #expect(runner.commands[0].executable == "/usr/bin/osascript")
    }
}

private final class RecordingCommandRunner: CommandRunning, @unchecked Sendable {
    private(set) var commands: [Command] = []
    private let result: CommandResult

    init(result: CommandResult) {
        self.result = result
    }

    func run(_ command: Command) throws -> CommandResult {
        commands.append(command)
        return result
    }
}

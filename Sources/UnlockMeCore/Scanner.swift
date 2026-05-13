import Foundation

public struct ScanCommandBuilder: Sendable {
    public init() {}

    public func command(for url: URL, isDirectory: Bool) -> Command {
        if isDirectory {
            return Command(executable: "/usr/sbin/lsof", arguments: ["-F", "pcun", "+D", url.path])
        }

        return Command(executable: "/usr/sbin/lsof", arguments: ["-F", "pcun", "--", url.path])
    }
}

public final class FileOccupancyScanner {
    private let commandBuilder: ScanCommandBuilder
    private let commandRunner: CommandRunning
    private let parser: LsofRecordParser
    private let logger: UnlockLogging
    private let fileManager: FileManager

    public init(
        commandBuilder: ScanCommandBuilder = ScanCommandBuilder(),
        commandRunner: CommandRunning = ProcessCommandRunner(),
        parser: LsofRecordParser = LsofRecordParser(),
        logger: UnlockLogging = NoopLogger(),
        fileManager: FileManager = .default
    ) {
        self.commandBuilder = commandBuilder
        self.commandRunner = commandRunner
        self.parser = parser
        self.logger = logger
        self.fileManager = fileManager
    }

    public func scan(urls: [URL]) throws -> [OpenFileUsage] {
        logger.info("scan.started", metadata: ["target_count": "\(urls.count)"])
        var results: [OpenFileUsage] = []

        for url in urls {
            guard fileManager.fileExists(atPath: url.path) else {
                logger.warning("scan.target_missing", metadata: ["path": url.path])
                continue
            }

            let isDirectory = try isDirectory(url)
            let command = commandBuilder.command(for: url, isDirectory: isDirectory)
            logger.info("scan.command", metadata: [
                "path": url.path,
                "kind": isDirectory ? "directory" : "file",
                "executable": command.executable,
                "arguments": command.arguments.joined(separator: " ")
            ])

            let commandResult = try commandRunner.run(command)
            logger.info("scan.command.finished", metadata: [
                "path": url.path,
                "exit_code": "\(commandResult.exitCode)",
                "stdout_bytes": "\(commandResult.standardOutput.utf8.count)",
                "stderr_bytes": "\(commandResult.standardError.utf8.count)"
            ])

            if commandResult.exitCode != 0 && !commandResult.standardOutput.isEmpty {
                logger.warning("scan.command.nonzero_with_output", metadata: [
                    "path": url.path,
                    "stderr": commandResult.standardError.trimmingCharacters(in: .whitespacesAndNewlines)
                ])
            } else if commandResult.exitCode != 0 {
                logger.info("scan.no_open_files", metadata: ["path": url.path])
                continue
            }

            results.append(contentsOf: parser.parse(output: commandResult.standardOutput, targetRoot: url.path))
        }

        let deduped = Array(Set(results)).sorted {
            if $0.processName == $1.processName { return $0.pid < $1.pid }
            return $0.processName < $1.processName
        }
        logger.info("scan.finished", metadata: ["usage_count": "\(deduped.count)"])
        return deduped
    }

    private func isDirectory(_ url: URL) throws -> Bool {
        let values = try url.resourceValues(forKeys: [.isDirectoryKey])
        return values.isDirectory == true
    }
}

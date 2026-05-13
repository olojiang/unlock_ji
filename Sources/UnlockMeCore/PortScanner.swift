import Foundation

public struct PortListeningProcess: Hashable, Identifiable, Sendable {
    public var id: String {
        "\(pid)|\(port)|\(networkProtocol)|\(address)"
    }

    public let pid: Int32
    public let processName: String
    public let user: String?
    public let port: Int
    public let networkProtocol: String
    public let address: String

    public init(
        pid: Int32,
        processName: String,
        user: String?,
        port: Int,
        networkProtocol: String,
        address: String
    ) {
        self.pid = pid
        self.processName = processName
        self.user = user
        self.port = port
        self.networkProtocol = networkProtocol
        self.address = address
    }
}

public enum PortInputError: Error, LocalizedError, Equatable {
    case empty
    case invalidToken(String)
    case outOfRange(Int)
    case invalidRange(String)

    public var errorDescription: String? {
        switch self {
        case .empty:
            return "请输入端口，例如 3000 或 3000,5000-5010。"
        case let .invalidToken(token):
            return "端口格式无效：\(token)"
        case let .outOfRange(port):
            return "端口超出范围：\(port)，有效范围是 1-65535。"
        case let .invalidRange(range):
            return "端口范围无效：\(range)"
        }
    }
}

public struct PortInputParser: Sendable {
    public init() {}

    public func parse(_ input: String) throws -> [Int] {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw PortInputError.empty
        }

        var ports: [Int] = []
        for rawToken in trimmed.split(separator: ",", omittingEmptySubsequences: false) {
            let token = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty else {
                throw PortInputError.invalidToken(String(rawToken))
            }

            if token.contains("-") {
                let bounds = token.split(separator: "-", omittingEmptySubsequences: false)
                guard bounds.count == 2,
                      let start = Int(bounds[0].trimmingCharacters(in: .whitespacesAndNewlines)),
                      let end = Int(bounds[1].trimmingCharacters(in: .whitespacesAndNewlines)) else {
                    throw PortInputError.invalidRange(token)
                }
                guard start <= end else {
                    throw PortInputError.invalidRange(token)
                }
                try validate(start)
                try validate(end)
                ports.append(contentsOf: start...end)
            } else {
                guard let port = Int(token) else {
                    throw PortInputError.invalidToken(token)
                }
                try validate(port)
                ports.append(port)
            }
        }

        return Array(Set(ports)).sorted()
    }

    private func validate(_ port: Int) throws {
        guard (1...65535).contains(port) else {
            throw PortInputError.outOfRange(port)
        }
    }
}

public struct PortScanCommandBuilder: Sendable {
    public init() {}

    public func command(for port: Int) -> Command {
        Command(
            executable: "/usr/sbin/lsof",
            arguments: ["-n", "-P", "-iTCP:\(port)", "-sTCP:LISTEN", "-F", "pcunP"]
        )
    }
}

public struct PortLsofRecordParser: Sendable {
    public init() {}

    public func parse(output: String, requestedPort: Int) -> [PortListeningProcess] {
        var currentPID: Int32?
        var currentName = ""
        var currentUser: String?
        var currentProtocol = "TCP"
        var records: [PortListeningProcess] = []

        for rawLine in output.split(whereSeparator: \.isNewline) {
            guard let field = rawLine.first else { continue }
            let value = String(rawLine.dropFirst())

            switch field {
            case "p":
                currentPID = Int32(value)
                currentName = ""
                currentUser = nil
                currentProtocol = "TCP"
            case "c":
                currentName = value
            case "u":
                currentUser = value
            case "P":
                currentProtocol = value.isEmpty ? "TCP" : value
            case "n":
                guard let pid = currentPID else { continue }
                records.append(PortListeningProcess(
                    pid: pid,
                    processName: currentName.isEmpty ? "pid-\(pid)" : currentName,
                    user: currentUser,
                    port: requestedPort,
                    networkProtocol: currentProtocol,
                    address: value.isEmpty ? "unknown" : value
                ))
            default:
                continue
            }
        }

        return records
    }
}

public final class PortListenerScanner {
    private let commandBuilder: PortScanCommandBuilder
    private let commandRunner: CommandRunning
    private let parser: PortLsofRecordParser
    private let logger: UnlockLogging

    public init(
        commandBuilder: PortScanCommandBuilder = PortScanCommandBuilder(),
        commandRunner: CommandRunning = ProcessCommandRunner(),
        parser: PortLsofRecordParser = PortLsofRecordParser(),
        logger: UnlockLogging = NoopLogger()
    ) {
        self.commandBuilder = commandBuilder
        self.commandRunner = commandRunner
        self.parser = parser
        self.logger = logger
    }

    public func scan(ports: [Int]) throws -> [PortListeningProcess] {
        logger.info("ports.scan.started", metadata: ["port_count": "\(ports.count)"])
        var results: [PortListeningProcess] = []

        for port in ports {
            let command = commandBuilder.command(for: port)
            logger.info("ports.scan.command", metadata: [
                "port": "\(port)",
                "executable": command.executable,
                "arguments": command.arguments.joined(separator: " ")
            ])

            let commandResult = try commandRunner.run(command)
            logger.info("ports.scan.command.finished", metadata: [
                "port": "\(port)",
                "exit_code": "\(commandResult.exitCode)",
                "stdout_bytes": "\(commandResult.standardOutput.utf8.count)",
                "stderr_bytes": "\(commandResult.standardError.utf8.count)"
            ])

            if commandResult.exitCode != 0 && commandResult.standardOutput.isEmpty {
                continue
            }
            results.append(contentsOf: parser.parse(output: commandResult.standardOutput, requestedPort: port))
        }

        let deduped = Array(Set(results)).sorted {
            if $0.port == $1.port {
                if $0.processName == $1.processName { return $0.pid < $1.pid }
                return $0.processName < $1.processName
            }
            return $0.port < $1.port
        }
        logger.info("ports.scan.finished", metadata: ["listener_count": "\(deduped.count)"])
        return deduped
    }
}

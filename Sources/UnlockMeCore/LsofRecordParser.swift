import Foundation

public struct OpenFileUsage: Hashable, Identifiable, Sendable {
    public var id: String {
        "\(pid)|\(openPath ?? "")|\(targetRoot)"
    }

    public let pid: Int32
    public let processName: String
    public let user: String?
    public let openPath: String?
    public let targetRoot: String

    public init(pid: Int32, processName: String, user: String?, openPath: String?, targetRoot: String) {
        self.pid = pid
        self.processName = processName
        self.user = user
        self.openPath = openPath
        self.targetRoot = targetRoot
    }
}

public struct LsofRecordParser: Sendable {
    public init() {}

    public func parse(output: String, targetRoot: String) -> [OpenFileUsage] {
        var currentPID: Int32?
        var currentName = ""
        var currentUser: String?
        var records: [OpenFileUsage] = []

        for rawLine in output.split(whereSeparator: \.isNewline) {
            guard let field = rawLine.first else { continue }
            let value = String(rawLine.dropFirst())

            switch field {
            case "p":
                currentPID = Int32(value)
                currentName = ""
                currentUser = nil
            case "c":
                currentName = value
            case "u":
                currentUser = value
            case "n":
                guard let pid = currentPID else { continue }
                records.append(OpenFileUsage(
                    pid: pid,
                    processName: currentName.isEmpty ? "pid-\(pid)" : currentName,
                    user: currentUser,
                    openPath: value.isEmpty ? nil : value,
                    targetRoot: targetRoot
                ))
            default:
                continue
            }
        }

        return records
    }
}

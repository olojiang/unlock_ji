import Foundation
import OSLog

public enum LogLevel: String, Sendable {
    case debug = "DEBUG"
    case info = "INFO"
    case warning = "WARN"
    case error = "ERROR"
}

public protocol UnlockLogging {
    func log(_ level: LogLevel, _ message: String, metadata: [String: String])
}

public extension UnlockLogging {
    func debug(_ message: String, metadata: [String: String] = [:]) {
        log(.debug, message, metadata: metadata)
    }

    func info(_ message: String, metadata: [String: String] = [:]) {
        log(.info, message, metadata: metadata)
    }

    func warning(_ message: String, metadata: [String: String] = [:]) {
        log(.warning, message, metadata: metadata)
    }

    func error(_ message: String, metadata: [String: String] = [:]) {
        log(.error, message, metadata: metadata)
    }
}

public final class CompositeLogger: UnlockLogging {
    private let loggers: [UnlockLogging]

    public init(_ loggers: [UnlockLogging]) {
        self.loggers = loggers
    }

    public func log(_ level: LogLevel, _ message: String, metadata: [String: String]) {
        loggers.forEach { $0.log(level, message, metadata: metadata) }
    }
}

public final class OSUnlockLogger: UnlockLogging {
    private let logger = Logger(subsystem: "local.unlock-ji", category: "runtime")

    public init() {}

    public func log(_ level: LogLevel, _ message: String, metadata: [String: String]) {
        let line = format(level, message, metadata: metadata)
        switch level {
        case .debug:
            logger.debug("\(line, privacy: .public)")
        case .info:
            logger.info("\(line, privacy: .public)")
        case .warning:
            logger.warning("\(line, privacy: .public)")
        case .error:
            logger.error("\(line, privacy: .public)")
        }
    }
}

public final class FileUnlockLogger: UnlockLogging {
    public static let defaultLogURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/UnlockJi/unlock-ji.log")

    private let url: URL
    private let lock = NSLock()

    public init(url: URL = FileUnlockLogger.defaultLogURL) {
        self.url = url
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
    }

    public func log(_ level: LogLevel, _ message: String, metadata: [String: String]) {
        lock.lock()
        defer { lock.unlock() }

        let line = "\(timestamp()) \(format(level, message, metadata: metadata))\n"
        guard let data = line.data(using: .utf8) else { return }

        if FileManager.default.fileExists(atPath: url.path) {
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            }
        } else {
            try? data.write(to: url, options: .atomic)
        }
    }

    private func timestamp() -> String {
        ISO8601DateFormatter().string(from: Date())
    }
}

public final class NoopLogger: UnlockLogging {
    public init() {}

    public func log(_ level: LogLevel, _ message: String, metadata: [String: String]) {}
}

private func format(_ level: LogLevel, _ message: String, metadata: [String: String]) -> String {
    let suffix = metadata
        .sorted { $0.key < $1.key }
        .map { "\($0.key)=\($0.value)" }
        .joined(separator: " ")
    return suffix.isEmpty ? "[\(level.rawValue)] \(message)" : "[\(level.rawValue)] \(message) \(suffix)"
}

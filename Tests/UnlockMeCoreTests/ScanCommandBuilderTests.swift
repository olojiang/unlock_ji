import Foundation
import Testing
@testable import UnlockMeCore

@Suite("scan command builder")
struct ScanCommandBuilderTests {
    @Test("builds recursive directory lsof command")
    func buildsRecursiveDirectoryCommand() throws {
        let command = ScanCommandBuilder().command(for: URL(fileURLWithPath: "/tmp/locked-folder"), isDirectory: true)

        #expect(command.executable == "/usr/sbin/lsof")
        #expect(command.arguments == ["-F", "pcun", "+D", "/tmp/locked-folder"])
    }

    @Test("builds single file lsof command")
    func buildsSingleFileCommand() throws {
        let command = ScanCommandBuilder().command(for: URL(fileURLWithPath: "/tmp/locked.txt"), isDirectory: false)

        #expect(command.executable == "/usr/sbin/lsof")
        #expect(command.arguments == ["-F", "pcun", "--", "/tmp/locked.txt"])
    }
}

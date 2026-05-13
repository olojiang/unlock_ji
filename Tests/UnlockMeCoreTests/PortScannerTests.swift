import Testing
@testable import UnlockMeCore

@Suite("port input parser")
struct PortInputParserTests {
    @Test("parses single ports comma lists and ranges")
    func parsesPortInput() throws {
        let ports = try PortInputParser().parse("3000, 5000-5002,3000")

        #expect(ports == [3000, 5000, 5001, 5002])
    }

    @Test("rejects invalid ports")
    func rejectsInvalidPorts() throws {
        #expect(throws: PortInputError.outOfRange(70000)) {
            try PortInputParser().parse("70000")
        }
        #expect(throws: PortInputError.invalidRange("5002-5000")) {
            try PortInputParser().parse("5002-5000")
        }
    }
}

@Suite("port lsof parser")
struct PortLsofRecordParserTests {
    @Test("parses listening process records")
    func parsesListeningProcesses() throws {
        let output = """
        p123
        cnode
        uhunter
        PTCP
        n*:3000 (LISTEN)
        p124
        cpython3
        uroot
        PTCP
        n127.0.0.1:3000 (LISTEN)

        """

        let records = PortLsofRecordParser().parse(output: output, requestedPort: 3000)

        #expect(records.count == 2)
        #expect(records[0].pid == 123)
        #expect(records[0].processName == "node")
        #expect(records[0].user == "hunter")
        #expect(records[0].networkProtocol == "TCP")
        #expect(records[0].address == "*:3000 (LISTEN)")
        #expect(records[1].pid == 124)
        #expect(records[1].user == "root")
    }
}

@Suite("port scan command builder")
struct PortScanCommandBuilderTests {
    @Test("builds macOS lsof listen command")
    func buildsCommand() throws {
        let command = PortScanCommandBuilder().command(for: 5173)

        #expect(command == Command(
            executable: "/usr/sbin/lsof",
            arguments: ["-n", "-P", "-iTCP:5173", "-sTCP:LISTEN", "-F", "pcunP"]
        ))
    }
}

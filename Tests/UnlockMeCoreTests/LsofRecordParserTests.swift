import Testing
@testable import UnlockMeCore

@Suite("lsof -F parser")
struct LsofRecordParserTests {
    @Test("parses process records with multiple open paths")
    func parsesProcessRecordsWithMultipleOpenPaths() throws {
        let output = """
        p120
        cPreview
        uhunter
        n/Users/hunter/Desktop/demo.pdf
        n/Users/hunter/Desktop
        p121
        cQuickLookUIService
        uhunter
        n/Users/hunter/Desktop/demo.pdf

        """

        let records = LsofRecordParser().parse(output: output, targetRoot: "/Users/hunter/Desktop")

        #expect(records.count == 3)
        #expect(records[0].pid == 120)
        #expect(records[0].processName == "Preview")
        #expect(records[0].user == "hunter")
        #expect(records[0].openPath == "/Users/hunter/Desktop/demo.pdf")
        #expect(records[1].openPath == "/Users/hunter/Desktop")
        #expect(records[2].pid == 121)
        #expect(records[2].processName == "QuickLookUIService")
    }

    @Test("ignores malformed pid records")
    func ignoresMalformedPidRecords() throws {
        let output = """
        pnot-a-pid
        cBroken
        n/tmp/file
        p42
        cFinder
        n/tmp/file
        """

        let records = LsofRecordParser().parse(output: output, targetRoot: "/tmp/file")

        #expect(records.count == 1)
        #expect(records[0].pid == 42)
        #expect(records[0].processName == "Finder")
    }
}

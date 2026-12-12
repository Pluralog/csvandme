import XCTest
@testable import CMCore

final class StructureTests: XCTestCase {
    private func report(_ text: String, _ configure: (inout Dialect) -> Void = { _ in }) -> StructureReport {
        let buf = TextBuffer.make(raw: Data(text.utf8) as NSData, encoding: .utf8)
        var d = Dialect()
        configure(&d)
        return RecordIndexer.index(buf, dialect: d).structure
    }

    func testCleanFile() {
        let r = report("a,b,c\n1,2,3\n4,5,6\n")
        XCTAssertFalse(r.hasIssues)
        XCTAssertEqual(r.expectedFields, 3)
        XCTAssertEqual(r.fieldCounts, [3: 3])
        XCTAssertEqual(r.lf, 3)
    }

    func testDeviatingFieldCounts() {
        // record 2 has one field too many, record 4 one too few; quoted separators don't count
        let r = report("a,b,c\n1,2,3\n1,2,3,4\n\"x,y\",2,3\n1,2\n")
        XCTAssertEqual(r.deviatingCount, 2)
        XCTAssertEqual(r.deviatingRecords, [2, 4])
        XCTAssertEqual(r.fieldCounts, [3: 3, 4: 1, 2: 1])
        XCTAssertTrue(r.hasIssues)
    }

    func testBlankLinesAreNotDeviations() {
        let r = report("a,b\n1,2\n\n3,4\n\n")
        XCTAssertEqual(r.deviatingCount, 0)
        XCTAssertEqual(r.blankLines, 2)
        XCTAssertFalse(r.hasIssues)
    }

    func testFromRowSkipsTitleLines() {
        let r = report("Report 2026\nexported by X\na,b\n1,2\n") { $0.fromRow = 3 }
        XCTAssertEqual(r.expectedFields, 2)
        XCTAssertEqual(r.deviatingCount, 0)
    }

    func testUnclosedQuote() {
        let r = report("a,b\n1,2\n3,\"open\n4,5\n6,7\n")
        XCTAssertEqual(r.unclosedQuoteRecord, 2)
        XCTAssertTrue(r.hasIssues)
    }

    func testMixedLineEndingsAndNUL() {
        let r = report("a,b\r\n1,2\n3,\u{0}4\r\n")
        XCTAssertEqual(r.crlf, 2)
        XCTAssertEqual(r.lf, 1)
        XCTAssertTrue(r.mixedLineEndings)
        XCTAssertEqual(r.nulBytes, 1)
    }

    func testMergeDelimitersSkipsFieldCheck() {
        let r = report("a  b\n1 2 3\n") { $0.comma = false; $0.space = true; $0.mergeDelimiters = true }
        XCTAssertFalse(r.checksFields)
        XCTAssertEqual(r.deviatingCount, 0)
    }
}

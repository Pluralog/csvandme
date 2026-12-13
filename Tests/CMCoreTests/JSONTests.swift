import XCTest
@testable import CMCore

final class JSONTests: XCTestCase {
    func fixture(_ name: String) -> URL {
        Bundle.module.url(forResource: "Fixtures/" + name, withExtension: nil)!
    }

    func testDetectByExtensionAndContent() throws {
        XCTAssertEqual(InputKind.detect(fixture("lobbyregister.json")), .json)
        let dir = FileManager.default.temporaryDirectory
        let url = dir.appendingPathComponent("noext-\(UUID().uuidString)")
        try Data("  [ {\"a\":1} ]".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(InputKind.detect(url), .json)
    }

    func testRecordArrayBecomesTable() throws {
        let (src, d) = try Converter.load(fixture("lobbyregister.json"))
        XCTAssertTrue(d.hasHeader)
        XCTAssertEqual(src.rowCount, 3)
        // Key order stays, nesting with a dot.
        XCTAssertEqual(Array(src.headers!.prefix(7)), [
            "registerNumber", "lobbyistIdentity.name", "lobbyistIdentity.membersCount",
            "fieldsOfInterest.code", "fieldsOfInterest.de", "employeeFTE", "active"])
        let h = src.headers!
        func v(_ row: Int, _ col: String) -> String { src.row(row)[h.firstIndex(of: col)!] }
        XCTAssertEqual(v(0, "fieldsOfInterest.code"), "FOI_SP_RELIGION; FOI_SP_FAMILY")
        XCTAssertEqual(v(0, "donations.from"), "1320001")
        XCTAssertEqual(v(0, "active"), "true")
        XCTAssertEqual(v(1, "lobbyistIdentity.name"), "Stiftung \"Krebshilfe\" ä😀")
        XCTAssertEqual(v(1, "fieldsOfInterest.code"), "")
        XCTAssertEqual(v(2, "bigId"), "12345678901234567890")   // no Double rounding
        XCTAssertEqual(v(2, "lobbyistIdentity.membersCount"), "")
    }

    func testDecimalsUseLocale() throws {
        let wb = try JSONWorkbook(url: fixture("lobbyregister.json"))
        var d = Dialect(); d.localeIdentifier = "de_DE"
        let rows = try wb.loadSheet(0, numbers: NumberParser(dialect: d))
        let c = rows[0].firstIndex(of: "employeeFTE")!
        XCTAssertEqual(rows.dropFirst().map { $0[c] }, ["0,25", "1", "0"])
    }

    func testSheets() throws {
        let wb = try JSONWorkbook(url: fixture("lobbyregister.json"))
        XCTAssertEqual(wb.sheetNames, ["results", "searchParameters.facets", "Other fields"])
        let np = NumberParser(dialect: Dialect())
        XCTAssertEqual(try wb.loadSheet(1, numbers: np), [["attribute", "value"], ["activelobbyist", "true"], ["legalform", "LF_RSBR"]])
        let rest = try wb.loadSheet(2, numbers: np)
        XCTAssertEqual(rest[0], ["source", "resultCount", "searchParameters.queryString", "searchParameters.numberRanges"])
        XCTAssertEqual(rest[1], ["Lobbyregister (Auszug)", "3", "", ""])
    }

    func testListsAsColumns() throws {
        let json = """
        [{"id": 1, "tags": ["a", "b"], "orders": [{"n": 10, "q": 2}], "name": "X"},
         {"id": 2, "tags": ["c", "d", "e"], "orders": [{"n": 11}, {"n": 12, "q": 1}], "name": "Y"},
         {"id": 3, "tags": [], "name": "Z"}]
        """
        let wb = try JSONWorkbook(data: Data(json.utf8))
        XCTAssertTrue(wb.hasNestedLists)
        let np = NumberParser(dialect: Dialect())
        // default: one column per field, list values joined
        let joined = try wb.loadSheet(0, numbers: np)
        XCTAssertEqual(joined[0], ["id", "tags", "orders.n", "orders.q", "name"])
        XCTAssertEqual(joined[2], ["2", "c; d; e", "11; 12", "1", "Y"])
        // all levels flat: one column per element, new element columns next to their siblings
        let flat = try wb.loadSheet(0, numbers: np, listsAsColumns: true)
        XCTAssertEqual(flat[0], ["id", "tags.1", "tags.2", "tags.3", "orders.1.n", "orders.1.q",
                                 "orders.2.n", "orders.2.q", "name"])
        XCTAssertEqual(flat[1], ["1", "a", "b", "", "10", "2", "", "", "X"])
        XCTAssertEqual(flat[2], ["2", "c", "d", "e", "11", "", "12", "1", "Y"])
        XCTAssertEqual(flat[3], ["3", "", "", "", "", "", "", "", "Z"])

        XCTAssertFalse(try JSONWorkbook(data: Data("[{\"a\": {\"b\": 1}}]".utf8)).hasNestedLists)
        XCTAssertTrue(try JSONWorkbook(url: fixture("lobbyregister.json")).hasNestedLists)
    }

    func testRootArraysAndJSONLines() throws {
        let np = NumberParser(localeIdentifier: "de_DE") // decimal comma
        let grid = try JSONWorkbook(data: Data("[[\"a\",\"b\"],[1,2.5]]".utf8))
        XCTAssertFalse(grid.hasFixedHeader(sheet: 0))
        XCTAssertEqual(try grid.loadSheet(0, numbers: np), [["a", "b"], ["1", "2,5"]])
        let scalars = try JSONWorkbook(data: Data("[\"x\", \"y\"]".utf8))
        XCTAssertEqual(try scalars.loadSheet(0, numbers: np), [["Value"], ["x"], ["y"]])
        let lines = try JSONWorkbook(data: Data("{\"a\":1}\n{\"a\":2,\"b\":3}\n".utf8))
        XCTAssertEqual(lines.sheetNames, ["Data"])
        XCTAssertEqual(try lines.loadSheet(0, numbers: np), [["a", "b"], ["1", ""], ["2", "3"]])
    }

    func testHostileInput() {
        XCTAssertThrowsError(try JSONWorkbook(data: Data(String(repeating: "[", count: 10_000).utf8)))
        XCTAssertThrowsError(try JSONWorkbook(data: Data("{\"a\":".utf8)))
        XCTAssertThrowsError(try JSONWorkbook(data: Data("{\"a\":\"\\u12".utf8)))
        XCTAssertThrowsError(try JSONWorkbook(data: Data()))
    }
}

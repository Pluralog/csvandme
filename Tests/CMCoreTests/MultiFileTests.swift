import XCTest
@testable import CMCore

final class MultiFileTests: XCTestCase {
    private func snap(_ text: String, locale: String = "en_US") -> TableSnapshot {
        let ts = TextSource(data: Data(text.utf8))
        var d = ts.sniffed
        d.localeIdentifier = locale
        let src = SourceTable(provider: ts.provider(for: d), fromRow: 1, hasHeader: true)
        return TableSnapshot(source: src, dialect: d, columns: Array(0..<src.columnCount), headers: src.headers,
                             edits: CellEdits(), rows: nil)
    }

    private func rows(_ t: TableSnapshot) -> [Int32] { (0..<Int32(t.rowCount)).map { $0 } }

    private func tempDir() throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    // MARK: Join

    func testLookupFirstAndAll() throws {
        let a = snap("Name,Zip\nAnna,50667\nBen,10115\nCara,99999\nDora,\n")
        let b = snap("PLZ,Ort,Land\n50667,Köln,NRW\n10115,Berlin,BE\n10115,Berlin-Mitte,BE\n")
        let r = TableJoin.lookup(a: a, aRows: rows(a), aKeys: [1], b: b, bRows: rows(b), bKeys: [0], take: [1, 2])!
        XCTAssertEqual(r.values, [["Köln", "NRW"], ["Berlin", "BE"], ["", ""], ["", ""]])
        XCTAssertEqual(r.matched, 2)
        XCTAssertEqual(r.ambiguous, 1)
        XCTAssertEqual(r.emptyKeys, 1)
        XCTAssertEqual(r.unmatched, [2, 3])
        let all = TableJoin.lookup(a: a, aRows: rows(a), aKeys: [1], b: b, bRows: rows(b), bKeys: [0], take: [1, 2], multiple: .joinAll)!
        XCTAssertEqual(all.values[1], ["Berlin; Berlin-Mitte", "BE"])
    }

    func testGuessKey() {
        let a = snap("Name,Zip,Amount\nAnna,50667,10\nBen,10115,5\nCara,99999,7\n")
        let b = snap("PLZ,Ort\n50667,Köln\n10115,Berlin\n")
        let g = TableJoin.guessKey(a: a, aRows: rows(a), aColumns: [(0, "Name"), (1, "Zip"), (2, "Amount")],
                                   b: b, bRows: rows(b), bColumns: [(0, "PLZ"), (1, "Ort")])
        XCTAssertEqual(g?.0, 1)
        XCTAssertEqual(g?.1, 0)
    }

    func testLookupNormalizedMultiKey() throws {
        let a = snap("First,Last\nanna , SCHMIDT\nBen,Ott\n")
        let b = snap("Vorname,Nachname,ID\nAnna,Schmidt,7\n")
        let r = TableJoin.lookup(a: a, aRows: rows(a), aKeys: [0, 1], b: b, bRows: rows(b), bKeys: [0, 1], take: [2],
                                 options: DuplicateOptions(ignoreCase: true))!
        XCTAssertEqual(r.values, [["7"], [""]])
        let f = TableJoin.lookup(a: a, aRows: rows(a), aKeys: [0, 1], b: b, bRows: rows(b), bKeys: [0, 1], take: [2],
                                 options: DuplicateOptions(match: .fingerprint))!
        XCTAssertEqual(f.matched, 1)
    }

    // MARK: Append

    func testAppendByTitleWithSourceColumn() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try "Name,City\nAnna,Köln\n".write(to: dir.appendingPathComponent("1.csv"), atomically: true, encoding: .utf8)
        try "City;Name;Phone\nBerlin;\"Ben; jr\";123\n".write(to: dir.appendingPathComponent("2.csv"), atomically: true, encoding: .utf8)
        let out = dir.appendingPathComponent("out.csv")
        let files = TableAppend.expand([dir])
        XCTAssertEqual(files.map(\.lastPathComponent), ["1.csv", "2.csv"])
        let r = try TableAppend.run(files: files, to: out, sourceColumn: "File")
        XCTAssertEqual(r.rows, 2)
        XCTAssertEqual(try String(contentsOf: out, encoding: .utf8),
                       "File,Name,City,Phone\n1.csv,Anna,Köln,\n2.csv,Ben; jr,Berlin,123\n")
    }

    // MARK: Aggregate

    private let sales = """
    Region,Product,Amount
    North,A,10
    South,A,5
    North,B,2.5
    North,A,
    South,B,1

    """

    private func input(_ t: TableSnapshot) -> PipelineInput {
        PipelineInput(source: t.source, rowCount: t.rowCount, dialect: t.dialect, columns: t.columns, edits: t.edits,
                      deleted: IndexSet(), sortKeys: [], filters: [:], search: nil)
    }

    func testGroupAndAggregate() throws {
        let t = snap(sales)
        let r = Aggregate.run(input(t), rows: rows(t), groupBy: [0],
                              measures: [.init(.count), .init(.sum, column: 2), .init(.mean, column: 2), .init(.median, column: 2),
                                         .init(.distinct, column: 1), .init(.joined, column: 1), .init(.countValues, column: 2)],
                              titles: { ["Region", "Product", "Amount"][$0] })!
        XCTAssertEqual(r.rows[0], ["Region", "Number of rows", "Sum: Amount", "Mean: Amount", "Median: Amount",
                                   "Number of different values: Product", "All values (joined): Product", "Number of values: Amount"])
        XCTAssertEqual(r.rows[1], ["North", "3", "12.5", "6.25", "6.25", "2", "A; B", "2"])
        XCTAssertEqual(r.rows[2], ["South", "2", "6", "3", "3", "2", "A; B", "2"])
    }

    func testCrossTable() throws {
        let t = snap(sales)
        let r = Aggregate.run(input(t), rows: rows(t), groupBy: [0], measures: [.init(.sum, column: 2)], pivot: 1,
                              titles: { ["Region", "Product", "Amount"][$0] })!
        XCTAssertEqual(r.rows, [["Region", "A", "B"], ["North", "10", "2.5"], ["South", "5", "1"]])
    }

    func testAggregateManyRowsParallel() throws {
        var text = "k,v\n"
        for i in 0..<100_000 { text += "\(i % 3),1\n" }
        let t = snap(text)
        let r = Aggregate.run(input(t), rows: rows(t), groupBy: [0], measures: [.init(.sum, column: 1)],
                              titles: { ["k", "v"][$0] })!
        let np = NumberParser(dialect: t.dialect)
        XCTAssertEqual(r.rows.dropFirst().map { np.parse($0[1]) }, [33334, 33333, 33333])
    }

    // MARK: Split

    func testSplitByColumnAndRows() throws {
        let t = snap("City,Name\nKöln,A\nBerlin,B\nKöln,C\n,D\na/b,E\n")
        let p = try FileSplit.parts(t, rows: rows(t), mode: .byColumn(0), base: "t")
        XCTAssertEqual(p.map(\.name), ["t – Köln", "t – Berlin", "t – (empty)", "t – a_b"])
        XCTAssertEqual(p[0].rows, [0, 2])
        let q = try FileSplit.parts(t, rows: rows(t), mode: .everyRows(2), base: "t")
        XCTAssertEqual(q.map(\.name), ["t 1", "t 2", "t 3"])
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let urls = try FileSplit.write(t, parts: p, to: dir, format: .csv, dialect: t.dialect, overwrite: false)
        XCTAssertEqual(try String(contentsOf: urls[0], encoding: .utf8), "City,Name\nKöln,A\nKöln,C\n")
        XCTAssertThrowsError(try FileSplit.write(t, parts: p, to: dir, format: .csv, dialect: t.dialect, overwrite: false))
    }

    // MARK: Compare

    func testWideReport() throws {
        let a = snap("ID,Name\n1,Anna\n2,Ben\n3,Cara\n")
        let b = snap("ID,Name\n1,Anna\n2,Benno\n4,Dora\n")
        let keys = [DiffColumn(title: "ID", a: 0, b: 0)], cols = [DiffColumn(title: "Name", a: 1, b: 1)]
        let r = TableDiff.compare(a: a, aRows: rows(a), b: b, bRows: rows(b), keys: keys, columns: cols)!
        XCTAssertEqual(TableDiff.wideReport(r, a: a, b: b, keys: keys, columns: cols), [
            ["Status", "ID", "Name", "Name (other file)"],
            ["changed", "2", "Ben", "Benno"],
            ["only here", "3", "Cara", ""],
            ["only in other file", "4", "", "Dora"],
        ])
    }
}

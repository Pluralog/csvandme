import XCTest
@testable import CMCore

final class AnalysisTests: XCTestCase {
    private func snap(_ text: String, locale: String = "en_US") -> TableSnapshot {
        let ts = TextSource(data: Data(text.utf8))
        var d = ts.sniffed
        d.localeIdentifier = locale
        let src = SourceTable(provider: ts.provider(for: d), fromRow: 1, hasHeader: true)
        return TableSnapshot(source: src, dialect: d, columns: Array(0..<src.columnCount), headers: src.headers,
                             edits: CellEdits(), rows: nil)
    }

    private func rows(_ t: TableSnapshot) -> [Int32] { (0..<Int32(t.rowCount)).map { $0 } }

    private func input(_ t: TableSnapshot) -> PipelineInput {
        PipelineInput(source: t.source, rowCount: t.rowCount, dialect: t.dialect, columns: t.columns, edits: t.edits,
                      deleted: IndexSet(), sortKeys: [], filters: [:], search: nil)
    }

    // MARK: 3.4 selection statistics

    func testQuartilesMinMaxDistinct() {
        let vals: [(String, Double?)] = [("1", 1), ("2", 2), ("3", 3), ("4", 4), ("x", nil), ("4", 4)]
        let s = SelectionStats.compute(vals)!
        XCTAssertEqual(s.min, 1)
        XCTAssertEqual(s.max, 4)
        XCTAssertEqual(s.q1, 2) // 1 2 3 4 4: h = 1 → 2
        XCTAssertEqual(s.q3, 4)
        XCTAssertEqual(s.distinct, 5)
        XCTAssertEqual(SelectionStats.quantile([1, 2, 3, 4], 0.25), 1.75)
    }

    // MARK: 3.3 profile distributions

    func testProfileHistogramsAndDates() {
        let t = snap("n,d,s\n1,2024-01-05,a\n2,2024-01-20,bb\n3,2024-03-02,ccc\n10,2024-03-30,dddd\n")
        let p = ColumnProfiler.profile(input(t), rows: rows(t), column: 0, title: "n")!
        // whole numbers 1…10: one bar per number
        XCTAssertEqual(p.histogram.map(\.label), (1...10).map(String.init))
        XCTAssertEqual(p.histogram.map(\.count), [1, 1, 1, 0, 0, 0, 0, 0, 0, 1])
        let wide = ColumnProfiler.numberBins([0, 0.5, 99.5, 100], format: { String($0) })
        XCTAssertEqual(wide.count, 12)
        XCTAssertEqual(wide.first?.count, 2)
        let d = ColumnProfiler.profile(input(t), rows: rows(t), column: 1, title: "d")!
        XCTAssertEqual(d.kind, .date)
        XCTAssertEqual(d.dateHistogram.map(\.label), ["2024-01", "2024-02", "2024-03"])
        XCTAssertEqual(d.dateHistogram.map(\.count), [2, 0, 2])
        let s = ColumnProfiler.profile(input(t), rows: rows(t), column: 2, title: "s")!
        XCTAssertEqual(s.lengths.map(\.label), ["1", "2", "3", "4"])
    }

    // MARK: 3.2 schema

    private let people = """
    id,name,email,age,joined,zip
    1,Anna,anna@example.org,34,2024-01-05,01234
    2,Ben,ben(at)example.org,abc,2024-02-30,10115
    2,,cara@example.org,141,05.03.2024,1011
    """

    func testValidate() throws {
        let t = snap(people)
        var schema = TableSchema(fields: [
            .init(name: "id", type: .integer, constraints: { var c = TableSchema.Constraints(); c.unique = true; return c }()),
            .init(name: "name", constraints: { var c = TableSchema.Constraints(); c.required = true; return c }()),
            .init(name: "email", format: "email"),
            .init(name: "age", type: .integer, constraints: { var c = TableSchema.Constraints(); c.maximum = 120; return c }()),
            .init(name: "joined", type: .date),
            .init(name: "zip", constraints: { var c = TableSchema.Constraints(); c.pattern = "[0-9]{5}"; return c }()),
            .init(name: "missing"),
        ])
        schema.primaryKey = ["id"]
        let cols = Dictionary(uniqueKeysWithValues: ["id", "name", "email", "age", "joined", "zip"].enumerated().map { ($1, $0) })
        let r = try SchemaCheck.run(schema, input: input(t), rows: rows(t), columns: cols)!
        func count(_ f: String, _ k: SchemaCheck.Kind) -> Int { r.fields.first { $0.field == f }!.counts[k] ?? 0 }
        XCTAssertEqual(count("id", .unique), 1)
        XCTAssertEqual(count("id", .primaryKey), 1)
        XCTAssertEqual(count("name", .missing), 1)
        XCTAssertEqual(count("email", .format), 1)
        XCTAssertEqual(count("age", .type), 1)
        XCTAssertEqual(count("age", .maximum), 1)
        XCTAssertEqual(count("joined", .format), 2) // 2024-02-30 and 05.03.2024 (not ISO)
        XCTAssertEqual(count("zip", .pattern), 1)
        XCTAssertEqual(r.missingColumns, ["missing"])
        XCTAssertEqual(r.rows, [1, 2])
        XCTAssertEqual(r.marks[CellKey(1, 2)], SchemaCheck.Kind.format.title)
        let report = SchemaCheck.report(r, input: input(t), rows: rows(t))
        XCTAssertEqual(report[0].count, 4)
        XCTAssertEqual(report.count, 1 + r.marks.count)

        // custom date format
        var s2 = TableSchema(fields: [.init(name: "joined", type: .date, format: "%d.%m.%Y")])
        s2.primaryKey = nil
        let r2 = try SchemaCheck.run(s2, input: input(t), rows: rows(t), columns: cols)!
        XCTAssertEqual(r2.fields[0].counts[.format], 2)
    }

    func testInferAndFrictionlessRoundTrip() throws {
        let t = snap("id,name,email,age,joined,zip,amount\n1,Anna,anna@example.org,34,2024-01-05,01234,10.5\n"
                     + "2,Ben,ben(at)example.org,abc,2024-02-30,10115,5\n2,,cara@example.org,141,05.03.2024,1011,7\n"
                     + "4,Dora,dora@example.org,28,2024-03-20,50667,3\n")
        let cols = ["id", "name", "email", "age", "joined", "zip", "amount"].enumerated().map { (title: $1, column: $0) }
        let s = SchemaCheck.infer(input(t), rows: rows(t), columns: cols)
        // ≥ 75 % fit: age integer (abc becomes a violation), email format; joined: 3 of 4 are ISO dates,
        // but only 2 are valid ISO → “any”; zip: leading zero → text
        XCTAssertEqual(s.fields.map(\.type), [.integer, .string, .string, .integer, .date, .string, .number])
        XCTAssertEqual(s.fields[2].format, "email")
        XCTAssertEqual(s.fields[4].format, "any")
        XCTAssertEqual(s.fields[0].required, true)
        XCTAssertEqual(s.fields[1].required, false)
        let data = try s.encoded()
        XCTAssertEqual(try TableSchema.decode(data), s)
        // a Frictionless resource with enum numbers, a primary key string and unknown properties
        let json = """
        {"name": "people", "schema": {"fields": [
          {"name": "id", "type": "integer", "constraints": {"required": true, "enum": [1, 2]}, "rdfType": "x"},
          {"name": "geo", "type": "geopoint"}
        ], "primaryKey": "id", "missingValues": ["", "NA"]}}
        """
        let f = try TableSchema.decode(Data(json.utf8))
        XCTAssertEqual(f.fields[0].constraints?.enumValues, ["1", "2"])
        XCTAssertEqual(f.fields[1].type, .any)
        XCTAssertEqual(f.primaryKey, ["id"])
        XCTAssertEqual(f.missingValues, ["", "NA"])
    }

    // MARK: 3.1 SQL

    func testSQLOverVirtualTables() throws {
        let a = snap("Region,Product,Amount,Zip\nNorth,A,10,01234\nSouth,A,5,10115\nNorth,B,2.5,50667\nNorth,A,,99999\n")
        let b = snap("Product,Name\nA,Apple\nB,Banana\n")
        let db = try SQLDatabase(tables: [
            .init(names: ["t", "sales"], snapshot: a, titles: ["Region", "Product", "Amount", "Zip"], rows: rows(a)),
            .init(names: ["t2"], snapshot: b, titles: ["Product", "Name"], rows: rows(b)),
        ], numberFormat: a.dialect)
        let r = try db.query("SELECT Region, SUM(Amount) AS s, COUNT(Amount) AS n FROM sales GROUP BY Region ORDER BY Region")
        XCTAssertEqual(r.columns, ["Region", "s", "n"])
        XCTAssertEqual(r.rows, [["North", "12.5", "2"], ["South", "5", "1"]])
        let j = try db.query("SELECT t.Region, t2.Name FROM t JOIN t2 USING (Product) WHERE Amount > 4 ORDER BY 1")
        XCTAssertEqual(j.rows, [["North", "Apple"], ["South", "Apple"]])
        // leading zeros stay text, empty cells are NULL, rowid = source row
        XCTAssertEqual(try db.query("SELECT Zip FROM t WHERE rowid = 0").rows, [["01234"]])
        XCTAssertEqual(try db.query("SELECT COUNT(*) FROM t WHERE Amount IS NULL").rows, [["1"]])
        XCTAssertEqual(try db.rowids("SELECT rowid FROM t WHERE Region = 'North'"), [0, 2, 3])
        XCTAssertThrowsError(try db.query("SELECT nope FROM t"))
        let lim = try db.query("SELECT * FROM t", limit: 2)
        XCTAssertTrue(lim.truncated)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".csv")
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(try db.export("SELECT Product, Name FROM t2", to: url), 2)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "Product,Name\nA,Apple\nB,Banana\n")
    }

    func testSQLNames() {
        XCTAssertEqual(SQLDatabase.tableName("Orders 2024 (final).csv"), "orders_2024_final_csv")
        XCTAssertEqual(SQLDatabase.tableName("2024.csv"), "t_2024_csv")
        XCTAssertEqual(SQLDatabase.uniqueNames(["Name", "name", "", "rowid"]), ["Name", "name_2", "C", "rowid_"])
    }
}

import XCTest
@testable import CMCore

final class ColumnFeatureTests: XCTestCase {
    func model(_ rows: [[String]], header: [String]) -> TableModel {
        TableModel(source: SourceTable(provider: ArrayRowProvider(rows: [header] + rows), fromRow: 1, hasHeader: true),
                   dialect: { var d = Dialect(); d.localeIdentifier = "de_DE"; return d }())
    }

    func testHiddenColumnsStayInSnapshot() {
        let m = model([["1", "2", "3"]], header: ["a", "b", "c"])
        m.hideColumns([1])
        XCTAssertEqual(m.columns, [0, 2])
        XCTAssertEqual(m.header(1), "c")
        XCTAssertEqual(m.snapshot().columns, [0, 1, 2])
        XCTAssertEqual(m.snapshot().headers, ["a", "b", "c"])
        // Move and insert: hidden ones stay behind their predecessor
        m.moveColumn(from: 1, to: 0)              // c, a  (b hinter a)
        XCTAssertEqual(m.columnOrder, [2, 0, 1])
        let n = m.reserveColumn()
        m.restoreColumns([2, n, 0])
        XCTAssertEqual(m.columnOrder, [2, n, 0, 1])
        // Deleting a visible column, the hidden one attaches to the predecessor
        m.restoreColumns([2, n])
        XCTAssertEqual(m.columnOrder, [2, n, 1])
        m.showColumns([1])
        XCTAssertEqual(m.columns, [2, n, 1])
        // nie alle ausblenden
        m.hideColumns(Set(m.columns))
        XCTAssertEqual(m.columns.count, 3)
    }

    func testRowSubset() {
        let m = model([["x"], ["y"], ["z"]], header: ["a"])
        m.rowSubset = [0, 2]
        let r = Pipeline.run(m.pipelineInput())
        XCTAssertEqual(r?.visible, [0, 2])
    }

    func testSplitAndMerge() throws {
        XCTAssertEqual(try ColumnSplitter(.text(",")).split("a, b ,c"), ["a", "b", "c"])
        XCTAssertEqual(try ColumnSplitter(.text(","), maxParts: 2).split("a,b,c"), ["a", "b,c"])
        XCTAssertEqual(try ColumnSplitter(.whitespace).split("  Max   Muster "), ["Max", "Muster"])
        XCTAssertEqual(try ColumnSplitter(.regex("[;|]")).split("1;2|3"), ["1", "2", "3"])
        XCTAssertEqual(try ColumnSplitter(.text(";"), trim: false).split("a; b"), ["a", " b"])
        XCTAssertEqual(try ColumnSplitter(.text(",")).split(""), [])
        XCTAssertThrowsError(try ColumnSplitter(.regex("(")))
        XCTAssertEqual(ColumnMerge.join(["Domplatz", "", "1"], separator: " "), "Domplatz 1")
        XCTAssertEqual(ColumnMerge.join([" Ringweg ", "7"], separator: " "), "Ringweg 7")
        XCTAssertEqual(ColumnMerge.join(["a", "", "b"], separator: ",", skipEmpty: false), "a,,b")
    }

    func testProfile() throws {
        let m = model([["1,5", "a@b.de", "50667", "Köln"], ["x", "kaputt", "1067", "KÖLN"], ["2", "c@d.com", "", " Köln"],
                       ["3", "e@f.de", "10115", "Bonn"], ["4", "", "80331", "Köln"], ["5", "", "", "Köln"],
                       ["6", "", "", ""], ["7", "", "", ""], ["8", "", "", ""], ["9", "", "", ""], ["10", "", "", ""]],
                      header: ["Betrag", "E-Mail", "PLZ", "Ort"])
        let rows = m.allRowsInOrder
        let p0 = try XCTUnwrap(ColumnProfiler.profile(m.pipelineInput(), rows: rows, column: 0, title: "Betrag"))
        XCTAssertEqual(p0.kind, .number)
        XCTAssertEqual(p0.issues.first?.kind, .notNumber)
        XCTAssertEqual(p0.issues.first?.rows, [1])
        XCTAssertEqual(p0.max, 10)
        XCTAssertEqual(p0.sum, 55.5)
        let p1 = try XCTUnwrap(ColumnProfiler.profile(m.pipelineInput(), rows: rows, column: 1, title: "E-Mail"))
        XCTAssertEqual(p1.empty, 7)
        XCTAssertEqual(p1.issues.map(\.kind), [.email])
        let p2 = try XCTUnwrap(ColumnProfiler.profile(m.pipelineInput(), rows: rows, column: 2, title: "PLZ"))
        XCTAssertEqual(p2.issues.first { $0.kind == .postalCode }?.rows, [1])
        XCTAssertEqual(p2.issues.first { $0.kind == .postalCode }?.digits, 5)
        // The usual length comes from the column (Swiss/Austrian/Danish codes have 4 digits).
        let ch = model([["8001"], ["3011"], ["1201"], ["801"], ["6900"]], header: ["Postal code"])
        let pc = try XCTUnwrap(ColumnProfiler.profile(ch.pipelineInput(), rows: ch.allRowsInOrder, column: 0, title: "Postal code"))
        XCTAssertEqual(pc.issues.first { $0.kind == .postalCode }?.rows, [3])
        XCTAssertEqual(pc.issues.first { $0.kind == .postalCode }?.digits, 4)
        XCTAssertFalse(ColumnTitleWords.contains("Capacity", ColumnTitleWords.postalCode))
        XCTAssertTrue(ColumnTitleWords.contains("CAP", ColumnTitleWords.postalCode))
        XCTAssertTrue(ColumnTitleWords.contains("Kunden-PLZ", ColumnTitleWords.postalCode))
        XCTAssertEqual(p2.kind, .text)
        XCTAssertNil(p2.sum)
        let p3 = try XCTUnwrap(ColumnProfiler.profile(m.pipelineInput(), rows: rows, column: 3, title: "Ort"))
        XCTAssertEqual(p3.top.first?.value, "Köln")
        XCTAssertEqual(Set(p3.issues.first { $0.kind == .variant }?.rows ?? []), [1, 2])
        XCTAssertEqual(p3.issues.first { $0.kind == .edgeSpace }?.rows, [2])
    }

    func testDiff() throws {
        let a = model([["1", "Anna", "Köln"], ["2", "Bert", "Bonn"], ["3", "Cleo", "Essen"]], header: ["id", "name", "ort"])
        let b = model([["2", "Bert", "Berlin"], ["1", "Anna", "Köln "], ["4", "Dora", "Ulm"]], header: ["id", "ort", "name"].reversed())
        // b has the columns in a different order: name, ort, id → match titles
        let bSnap = b.snapshot()
        let cols = [DiffColumn(title: "name", a: 1, b: 1), DiffColumn(title: "ort", a: 2, b: 2)]
        // b header: ["name", "ort", "id"] (reversed) — but the values are id, name, ort; position
        // is enough for the test
        let r = try XCTUnwrap(TableDiff.compare(a: a.snapshot(), aRows: a.allRowsInOrder, b: bSnap, bRows: b.allRowsInOrder,
                                                keys: [DiffColumn(title: "id", a: 0, b: 0)], columns: cols))
        XCTAssertEqual(r.removed, [2])
        XCTAssertEqual(r.added, [2])
        XCTAssertEqual(r.changed.count, 1)          // Bert: Bonn → Berlin; Köln/“Köln ” equal (trim)
        XCTAssertEqual(r.changed.first?.a, 1)
        XCTAssertEqual(r.changed.first?.columns, [1])
        XCTAssertEqual(r.unchanged, 1)
        let rep = TableDiff.report(r, a: a.snapshot(), b: bSnap, keys: [DiffColumn(title: "id", a: 0, b: 0)], columns: cols)
        XCTAssertEqual(rep[1], ["changed", "2", "ort", "Bonn", "Berlin"])
        XCTAssertEqual(rep.count, 4)
        // without key: by position
        let p = try XCTUnwrap(TableDiff.compare(a: a.snapshot(), aRows: a.allRowsInOrder, b: bSnap, bRows: b.allRowsInOrder,
                                                keys: [], columns: cols))
        XCTAssertEqual(p.changed.count, 3)
    }

    func testPseudonymRoundTrip() throws {
        let m = model([["Anna", "Muster", "12"], ["Bert", " Beispiel", "7"], ["Anna", "Muster", "3"], ["", "", "9"]],
                      header: ["Vorname", "Name", "Betrag"])
        let rows = m.allRowsInOrder
        let p = try XCTUnwrap(Pseudonyms.pseudonymize(m.pipelineInput(), rows: rows, columns: [0, 1],
                                                     titles: ["Vorname", "Name"], idTitle: "ID"))
        XCTAssertEqual(p.key.count, 2)
        XCTAssertEqual(p.ids[0], p.ids[2])            // gleiche Kombination → gleiche ID
        XCTAssertNotEqual(p.ids[0], p.ids[1])
        XCTAssertEqual(p.ids[3], "")                  // all empty → no ID
        XCTAssertTrue(p.ids[0].hasPrefix(Pseudonyms.idPrefix))
        XCTAssertTrue(p.ids[0].dropFirst(Pseudonyms.idPrefix.count).allSatisfy { !"01IO".contains($0) })

        // write the key file and read it again
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("schluessel-\(UUID()).csv")
        defer { try? FileManager.default.removeItem(at: url) }
        try TableWriter.write(p.key.snapshot(), format: .csv, dialect: OutputFormat.csv.dialect(basedOn: Dialect()), to: url)
        let (src, _) = try Converter.load(url)
        let key = try PseudonymKey.read(src)
        XCTAssertEqual(key.idTitle, "ID")
        XCTAssertEqual(key.titles, ["Vorname", "Name"])
        XCTAssertEqual(key.values(for: p.ids[1]), ["Bert", " Beispiel"])   // Leerzeichen bleiben erhalten

        // Table passed on: ID + amount, re-sorted, one new row, one touched ID
        let back = model([[p.ids[2], "30"], ["ID-UNBEKANN", "1"], [" " + p.ids[1].lowercased(), "8"], ["", "9"]],
                         header: ["ID", "Betrag"])
        let r = try XCTUnwrap(Pseudonyms.resolve(back.pipelineInput(), rows: back.allRowsInOrder, idColumn: 0, key: key))
        XCTAssertEqual(r.values, [["Anna", "Muster"], ["", ""], ["Bert", " Beispiel"], ["", ""]])
        XCTAssertEqual(r.unknown, [1])
        XCTAssertEqual(r.resolved, 2)
        XCTAssertEqual(Pseudonyms.matchCount(back.pipelineInput(), rows: back.allRowsInOrder, column: 0, key: key), 2)

        // Continue: a known combination keeps its ID, a new one is added
        let m2 = model([["Bert", " Beispiel"], ["Cleo", "Neu"]], header: ["Vorname", "Name"])
        let p2 = try XCTUnwrap(Pseudonyms.pseudonymize(m2.pipelineInput(), rows: m2.allRowsInOrder, columns: [0, 1],
                                                      titles: ["Vorname", "Name"], idTitle: "ID", extending: key))
        XCTAssertEqual(p2.ids[0], p.ids[1])
        XCTAssertEqual(p2.added, 1)
        XCTAssertEqual(p2.key.count, 3)
        XCTAssertThrowsError(try Pseudonyms.pseudonymize(m2.pipelineInput(), rows: m2.allRowsInOrder, columns: [0],
                                                         titles: ["Vorname"], idTitle: "ID", extending: key))
    }
}

final class RowInsertTests: XCTestCase {
    func model(_ n: Int) -> TableModel {
        let rows = [["v"]] + (0..<n).map { ["\($0)"] }
        return TableModel(source: SourceTable(provider: ArrayRowProvider(rows: rows), fromRow: 1, hasHeader: true),
                          dialect: Dialect())
    }

    func values(_ m: TableModel) -> [String] { (0..<m.rowCount).map { m.value($0, 0) } }

    func testInsertKeepsPositionThroughPipeline() {
        let m = model(4)                                   // 0 1 2 3
        let new = m.insertRows(2, at: 1, below: true)      // 0 1 _ _ 2 3
        XCTAssertEqual(new, [4, 5])
        m.setSourceValue(4, 0, "a")
        m.setSourceValue(5, 0, "b")
        XCTAssertEqual(values(m), ["0", "1", "a", "b", "2", "3"])
        m.insertRows(1, at: 0, below: false)               // _ 0 1 a b 2 3
        m.setSourceValue(6, 0, "c")
        XCTAssertEqual(values(m), ["c", "0", "1", "a", "b", "2", "3"])
        // filter on and off: position stays
        m.filters[0] = ColumnFilter(condition: .equals("a"))
        var r = Pipeline.run(m.pipelineInput())!
        m.applyPipeline(order: r.order, visible: r.visible)
        XCTAssertEqual(values(m), ["a"])
        m.filters = [:]
        r = Pipeline.run(m.pipelineInput())!
        m.applyPipeline(order: r.order, visible: r.visible)
        XCTAssertEqual(values(m), ["c", "0", "1", "a", "b", "2", "3"])
        // delete, the manual order is saved
        m.deleteRows(IndexSet(integer: 1))
        r = Pipeline.run(m.pipelineInput())!
        m.applyPipeline(order: r.order, visible: r.visible)
        XCTAssertEqual(values(m), ["c", "1", "a", "b", "2", "3"])
        XCTAssertEqual(m.snapshot().rows, [6, 1, 4, 5, 2, 3])
        // sorting orders in, clearing restores the manual order
        m.sortKeys = [SortKey(column: 0, ascending: true)]
        r = Pipeline.run(m.pipelineInput())!
        m.applyPipeline(order: r.order, visible: r.visible)
        XCTAssertEqual(values(m).first, "1")
        m.sortKeys = []
        r = Pipeline.run(m.pipelineInput())!
        m.applyPipeline(order: r.order, visible: r.visible)
        XCTAssertEqual(values(m), ["c", "1", "a", "b", "2", "3"])
        // appending lands at the end of the manual order
        let z = m.appendRow()
        m.setSourceValue(z, 0, "z")
        XCTAssertEqual(values(m).last, "z")
    }
}

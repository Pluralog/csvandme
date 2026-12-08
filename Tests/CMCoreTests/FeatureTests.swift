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
        // Verschieben und Einfügen: Ausgeblendete bleiben hinter ihrem Vorgänger
        m.moveColumn(from: 1, to: 0)              // c, a  (b hinter a)
        XCTAssertEqual(m.columnOrder, [2, 0, 1])
        let n = m.reserveColumn()
        m.restoreColumns([2, n, 0])
        XCTAssertEqual(m.columnOrder, [2, n, 0, 1])
        // Löschen einer sichtbaren Spalte, Ausgeblendete hängt an der Vorgängerin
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
        XCTAssertEqual(p0.issues.first?.title, "Keine Zahl")
        XCTAssertEqual(p0.issues.first?.rows, [1])
        XCTAssertEqual(p0.max, 10)
        XCTAssertEqual(p0.sum, 55.5)
        let p1 = try XCTUnwrap(ColumnProfiler.profile(m.pipelineInput(), rows: rows, column: 1, title: "E-Mail"))
        XCTAssertEqual(p1.empty, 7)
        XCTAssertEqual(p1.issues.map(\.title), ["Ungültige E-Mail-Adresse"])
        let p2 = try XCTUnwrap(ColumnProfiler.profile(m.pipelineInput(), rows: rows, column: 2, title: "PLZ"))
        XCTAssertEqual(p2.issues.first { $0.title.contains("Postleitzahl") }?.rows, [1])
        XCTAssertEqual(p2.kind, .text)
        XCTAssertNil(p2.sum)
        let p3 = try XCTUnwrap(ColumnProfiler.profile(m.pipelineInput(), rows: rows, column: 3, title: "Ort"))
        XCTAssertEqual(p3.top.first?.value, "Köln")
        XCTAssertEqual(Set(p3.issues.first { $0.title == "Abweichende Schreibweise" }?.rows ?? []), [1, 2])
        XCTAssertEqual(p3.issues.first { $0.title.hasPrefix("Leerzeichen") }?.rows, [2])
    }

    func testDiff() throws {
        let a = model([["1", "Anna", "Köln"], ["2", "Bert", "Bonn"], ["3", "Cleo", "Essen"]], header: ["id", "name", "ort"])
        let b = model([["2", "Bert", "Berlin"], ["1", "Anna", "Köln "], ["4", "Dora", "Ulm"]], header: ["id", "ort", "name"].reversed())
        // b hat die Spalten in anderer Reihenfolge: name, ort, id → Titel zuordnen
        let bSnap = b.snapshot()
        let cols = [DiffColumn(title: "name", a: 1, b: 1), DiffColumn(title: "ort", a: 2, b: 2)]
        // b-Kopf: ["name", "ort", "id"] (reversed) — Werte stehen aber als id, name, ort da; für den Test reicht Position
        let r = try XCTUnwrap(TableDiff.compare(a: a.snapshot(), aRows: a.allRowsInOrder, b: bSnap, bRows: b.allRowsInOrder,
                                                keys: [DiffColumn(title: "id", a: 0, b: 0)], columns: cols))
        XCTAssertEqual(r.removed, [2])
        XCTAssertEqual(r.added, [2])
        XCTAssertEqual(r.changed.count, 1)          // Bert: Bonn → Berlin; Köln/„Köln “ gleich (trim)
        XCTAssertEqual(r.changed.first?.a, 1)
        XCTAssertEqual(r.changed.first?.columns, [1])
        XCTAssertEqual(r.unchanged, 1)
        let rep = TableDiff.report(r, a: a.snapshot(), b: bSnap, keys: [DiffColumn(title: "id", a: 0, b: 0)], columns: cols)
        XCTAssertEqual(rep[1], ["geändert", "2", "ort", "Bonn", "Berlin"])
        XCTAssertEqual(rep.count, 4)
        // ohne Schlüssel: nach Position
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
        XCTAssertEqual(p.ids[3], "")                  // alles leer → keine ID
        XCTAssertTrue(p.ids[0].hasPrefix(Pseudonyms.idPrefix))
        XCTAssertTrue(p.ids[0].dropFirst(Pseudonyms.idPrefix.count).allSatisfy { !"01IO".contains($0) })

        // Schlüsseldatei schreiben und wieder lesen
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("schluessel-\(UUID()).csv")
        defer { try? FileManager.default.removeItem(at: url) }
        try TableWriter.write(p.key.snapshot(), format: .csv, dialect: OutputFormat.csv.dialect(basedOn: Dialect()), to: url)
        let (src, _) = try Converter.load(url)
        let key = try PseudonymKey.read(src)
        XCTAssertEqual(key.idTitle, "ID")
        XCTAssertEqual(key.titles, ["Vorname", "Name"])
        XCTAssertEqual(key.values(for: p.ids[1]), ["Bert", " Beispiel"])   // Leerzeichen bleiben erhalten

        // Weitergegebene Tabelle: ID + Betrag, umsortiert, eine neue Zeile, eine angefasste ID
        let back = model([[p.ids[2], "30"], ["ID-UNBEKANN", "1"], [" " + p.ids[1].lowercased(), "8"], ["", "9"]],
                         header: ["ID", "Betrag"])
        let r = try XCTUnwrap(Pseudonyms.resolve(back.pipelineInput(), rows: back.allRowsInOrder, idColumn: 0, key: key))
        XCTAssertEqual(r.values, [["Anna", "Muster"], ["", ""], ["Bert", " Beispiel"], ["", ""]])
        XCTAssertEqual(r.unknown, [1])
        XCTAssertEqual(r.resolved, 2)
        XCTAssertEqual(Pseudonyms.matchCount(back.pipelineInput(), rows: back.allRowsInOrder, column: 0, key: key), 2)

        // Fortführen: bekannte Kombination behält ihre ID, neue kommt hinzu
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
        // Filter an und aus: Position bleibt
        m.filters[0] = ColumnFilter(condition: .equals("a"))
        var r = Pipeline.run(m.pipelineInput())!
        m.applyPipeline(order: r.order, visible: r.visible)
        XCTAssertEqual(values(m), ["a"])
        m.filters = [:]
        r = Pipeline.run(m.pipelineInput())!
        m.applyPipeline(order: r.order, visible: r.visible)
        XCTAssertEqual(values(m), ["c", "0", "1", "a", "b", "2", "3"])
        // Löschen, gesichert wird die manuelle Reihenfolge
        m.deleteRows(IndexSet(integer: 1))
        r = Pipeline.run(m.pipelineInput())!
        m.applyPipeline(order: r.order, visible: r.visible)
        XCTAssertEqual(values(m), ["c", "1", "a", "b", "2", "3"])
        XCTAssertEqual(m.snapshot().rows, [6, 1, 4, 5, 2, 3])
        // Sortieren ordnet ein, Aufheben stellt die manuelle Reihenfolge her
        m.sortKeys = [SortKey(column: 0, ascending: true)]
        r = Pipeline.run(m.pipelineInput())!
        m.applyPipeline(order: r.order, visible: r.visible)
        XCTAssertEqual(values(m).first, "1")
        m.sortKeys = []
        r = Pipeline.run(m.pipelineInput())!
        m.applyPipeline(order: r.order, visible: r.visible)
        XCTAssertEqual(values(m), ["c", "1", "a", "b", "2", "3"])
        // Anhängen landet am Ende der manuellen Reihenfolge
        let z = m.appendRow()
        m.setSourceValue(z, 0, "z")
        XCTAssertEqual(values(m).last, "z")
    }
}

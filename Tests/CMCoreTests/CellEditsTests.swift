import XCTest
@testable import CMCore

final class CellEditsTests: XCTestCase {
    private func csvModel(rows: Int) -> TableModel {
        var text = "id,name\n"
        for i in 0..<rows { text += "\(i),n\(i)\n" }
        let ts = TextSource(data: Data(text.utf8))
        let d = ts.sniffed
        return TableModel(source: SourceTable(provider: ts.provider(for: d), fromRow: 1, hasHeader: true), dialect: d)
    }

    private func csv(_ m: TableModel) throws -> String {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".csv")
        defer { try? FileManager.default.removeItem(at: url) }
        try TableWriter.write(m.snapshot(), format: .csv, dialect: m.dialect, to: url)
        return try String(contentsOf: url, encoding: .utf8)
    }

    func testColumnValues() {
        var b = ColumnValues.Builder()
        for v in ["a", nil, "", "Köln", nil] { b.append(v) }
        let c = b.build()
        XCTAssertEqual(c.count, 5)
        XCTAssertEqual(c.changedCount, 3)
        XCTAssertEqual((0..<6).map { c[$0] }, ["a", nil, "", "Köln", nil, nil])
        XCTAssertTrue(c.isChanged(2))
        XCTAssertFalse(c.isChanged(1))
    }

    func testBulkEqualsSingleCellEdits() throws {
        let n = 25_000
        let changes = (0..<n).compactMap { r -> (row: Int, col: Int, value: String?)? in
            // every 3rd row unchanged, every 7th set back to its original value
            r % 3 == 0 ? nil : (r, 1, r % 7 == 0 ? "n\(r)" : "X\(r)")
        }
        XCTAssertGreaterThanOrEqual(changes.count, CellEdits.overlayThreshold)
        let bulk = csvModel(rows: n)
        bulk.applyBulk(changes)
        XCTAssertEqual(bulk.edits.cells.count, 0)
        XCTAssertEqual(bulk.edits.columns.count, 1)
        let single = csvModel(rows: n)
        for ch in changes { single.setSourceValue(ch.row, ch.col, ch.value) }
        XCTAssertEqual(bulk.edits.count, single.edits.count)
        for r in [0, 1, 2, 7, 14, 24_998] {
            XCTAssertEqual(bulk.sourceValue(r, 1), single.sourceValue(r, 1), "row \(r)")
            XCTAssertEqual(bulk.isEdited(r, 1), single.isEdited(r, 1), "row \(r)")
        }
        XCTAssertEqual(try csv(bulk), try csv(single))
    }

    func testCellEditOverOverlayAndUndo() {
        let m = csvModel(rows: 12_000)
        let before = m.edits
        m.applyBulk((0..<12_000).map { ($0, 1, "Y") })
        XCTAssertEqual(m.sourceValue(5, 1), "Y")
        // a single edit wins over the overlay — also when it is the original value
        let old = m.setSourceValue(5, 1, "n5")
        XCTAssertEqual(m.sourceValue(5, 1), "n5")
        XCTAssertTrue(m.isEdited(5, 1))
        m.setSourceValue(5, 1, old)
        XCTAssertEqual(m.sourceValue(5, 1), "Y")
        // undo of the bulk change
        m.restoreEdits(before)
        XCTAssertEqual(m.sourceValue(5, 1), "n5")
        XCTAssertTrue(m.edits.isEmpty)
    }

    func testOverlayFoldsExistingCellEditsAndRawCopy() throws {
        let m = csvModel(rows: 11_000)
        m.setSourceValue(3, 0, "keep")           // other column: stays a cell edit
        m.setSourceValue(4, 1, "earlier")        // same column: folded into the overlay
        m.applyBulk((10..<11_000).map { ($0, 1, "Z") })
        XCTAssertEqual(m.edits.cells.count, 1)
        XCTAssertEqual(m.sourceValue(4, 1), "earlier")
        XCTAssertEqual(m.sourceValue(3, 0), "keep")
        let rows = m.edits.editedRows
        XCTAssertTrue(rows.contains(3))
        XCTAssertTrue(rows.contains(4))
        XCTAssertFalse(rows.contains(5))
        let out = try csv(m).split(separator: "\n")
        XCTAssertEqual(out[4], "keep,n3")
        XCTAssertEqual(out[5], "4,earlier")
        XCTAssertEqual(out[6], "5,n5")      // untouched row: raw copy
        XCTAssertEqual(out[11], "10,Z")
    }

    func testBulkPerformanceOneMillionRows() {
        let n = 1_000_000
        let m = csvModel(rows: n)
        let changes = (0..<n).map { (row: $0, col: 1, value: Optional("v\($0)")) }
        let t0 = Date()
        m.applyBulk(changes)
        let dt = Date().timeIntervalSince(t0)
        print(String(format: "applyBulk 1M rows: %.2f s", dt))
        XCTAssertEqual(m.sourceValue(999_999, 1), "v999999")
        XCTAssertEqual(m.edits.cells.count, 0)
    }
}

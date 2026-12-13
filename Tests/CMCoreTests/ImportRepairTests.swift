import XCTest
@testable import CMCore

final class ImportRepairTests: XCTestCase {
    private func tempDir() throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    // MARK: 4.4 import

    func testTrimmedGridAndMergedCells() {
        var g: [[String]] = [[], ["", "", ""], ["", "Region", "", "Sales"], ["", "North", "A", "10"], ["", "", "B", "5"], []]
        g.fillMerged([MergedRange(reference: "B4:B5")!])
        XCTAssertEqual(g.trimmedGrid(), [["Region", "", "Sales"], ["North", "A", "10"], ["North", "B", "5"]])
        XCTAssertEqual(MergedRange(reference: "C2:A1"), MergedRange(r0: 0, c0: 0, r1: 1, c1: 2))
        XCTAssertNil(MergedRange(reference: "A1"))
    }

    func testCombinedTitleRows() {
        XCTAssertEqual(SourceTable.combinedTitles([["", "Sales 2024", "", "Note"], ["ID", "Q1", "Q2", ""]]),
                       ["ID", "Sales 2024 – Q1", "Sales 2024 – Q2", "Note"])
        let p = ArrayRowProvider(rows: [["", "Sales", ""], ["ID", "Q1", "Q2"], ["1", "10", "20"]])
        let t = SourceTable(provider: p, fromRow: 1, hasHeader: true, headerRows: 2)
        XCTAssertEqual(t.headers, ["ID", "Sales – Q1", "Sales – Q2"])
        XCTAssertEqual(t.rowCount, 1)
        XCTAssertEqual(t.row(0), ["1", "10", "20"])
    }

    func testGzipAndZipTables() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let csv = dir.appendingPathComponent("orders.csv")
        try "a;b\n1;Köln\n2;Bonn\n".write(to: csv, atomically: true, encoding: .utf8)
        // gzip via the system tool
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
        p.arguments = ["-k", csv.path]
        try p.run()
        p.waitUntilExit()
        let gz = dir.appendingPathComponent("orders.csv.gz")
        XCTAssertTrue(CompressedFile.isCompressed(gz))
        let (src, d) = try Converter.load(gz)
        XCTAssertEqual(src.rowCount, 2)
        XCTAssertEqual(src.field(0, 1), "Köln")
        XCTAssertEqual(d.primarySeparator, 0x3B)
        // zip with a hidden file and one CSV
        let zipURL = dir.appendingPathComponent("export.zip")
        let w = try ZipWriter(url: zipURL)
        try w.addDeflated("__MACOSX/._orders.csv", Data("x".utf8))
        try w.addDeflated("data/orders.csv", try Data(contentsOf: csv))
        try w.close()
        XCTAssertTrue(CompressedFile.isCompressed(zipURL))
        XCTAssertEqual(try Converter.load(zipURL).0.field(1, 1), "Bonn")
        // an XLSX is a zip, but not a “compressed table”
        let xlsx = dir.appendingPathComponent("t.xlsx")
        try TableWriter.write(TableSnapshot.from(rows: [["a"], ["1"]], hasHeader: true), format: .xlsx, dialect: Dialect(), to: xlsx)
        let renamed = dir.appendingPathComponent("t.zip")
        try FileManager.default.copyItem(at: xlsx, to: renamed)
        XCTAssertFalse(CompressedFile.isCompressed(renamed))
        XCTAssertEqual(RecipeBatch.outputURL(for: gz, in: dir, format: nil).lastPathComponent, "orders.csv")
        XCTAssertThrowsError(try CompressedFile.gunzip(csv, to: dir.appendingPathComponent("x")))
    }

    // MARK: 4.7 repair

    func testMojibakeAndInvisible() {
        XCTAssertEqual(TextRepair.fixMojibake("GrÃ¶ÃŸe"), "Größe")
        XCTAssertEqual(TextRepair.fixMojibake("KÃ¶ln â€“ Bonn"), "Köln – Bonn")
        XCTAssertEqual(TextRepair.fixMojibake("Ã„rger"), "Ärger")
        XCTAssertEqual(TextRepair.fixMojibake("GrÃƒÂ¶ÃƒÅ¸e"), "Größe") // twice damaged
        XCTAssertEqual(TextRepair.fixMojibake("Größe"), "Größe")
        XCTAssertEqual(TextRepair.fixMojibake("São Paulo"), "São Paulo")
        XCTAssertEqual(TextRepair.cleanInvisible("New\u{00A0}York\u{200B}"), "New York")
        XCTAssertEqual(TextRepair.cleanInvisible("\u{FEFF}id"), "id")
        XCTAssertEqual(TextRepair.visualized("a\u{00A0}b\tc\u{200B}"), "a·b→c¬")
    }

    func testMergeExtraFields() {
        let p = ArrayRowProvider(rows: [["Name", "Street", "City"], ["Anna", "Main St", "Boston"],
                                        ["Ben", "Ring", " 7", "Bonn"], ["Cara", "A", "B", "C", "Köln"]])
        let t = SourceTable(provider: p, fromRow: 1, hasHeader: true)
        let ch = StructureRepair.mergeExtraFields(t, rows: [0, 1, 2], expected: 3, column: 1, separator: ",")
        var grid = (0..<3).map { t.row($0) + [String](repeating: "", count: 5 - t.row($0).count) }
        for c in ch { grid[c.row][c.col] = c.value ?? "" }
        XCTAssertEqual(grid[0], ["Anna", "Main St", "Boston", "", ""])
        XCTAssertEqual(grid[1], ["Ben", "Ring, 7", "Bonn", "", ""])
        XCTAssertEqual(grid[2], ["Cara", "A,B,C", "Köln", "", ""])
    }
}

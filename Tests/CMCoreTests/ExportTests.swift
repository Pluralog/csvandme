import XCTest
@testable import CMCore

final class ExportTests: XCTestCase {
    private func snap(_ text: String, locale: String) -> TableSnapshot {
        let ts = TextSource(data: Data(text.utf8))
        var d = ts.sniffed
        d.localeIdentifier = locale
        let src = SourceTable(provider: ts.provider(for: d), fromRow: 1, hasHeader: true)
        return TableSnapshot(source: src, dialect: d, columns: Array(0..<src.columnCount), headers: src.headers,
                             edits: CellEdits(), rows: nil)
    }

    private func write(_ t: TableSnapshot, _ format: OutputFormat, options: CSVOptions = CSVOptions(), name: String = "out") throws -> String {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent(name).appendingPathExtension(format.fileExtension)
        try TableWriter.write(t, format: format, dialect: format.dialect(basedOn: t.dialect), to: url, options: options)
        return try String(contentsOf: url, encoding: .utf8)
    }

    private let german = "Name;Betrag;PLZ\nAnna;1.234,50;01234\n\"Ben \"\"B\"\"\";7;10115\n;;\n"

    func testCSVOptions() throws {
        let t = snap(german, locale: "de_DE")
        XCTAssertEqual(try write(t, .csv), german) // defaults: byte-exact raw copy
        XCTAssertEqual(try write(t, .csv, options: CSVOptions(quoting: .all)),
                       "\"Name\";\"Betrag\";\"PLZ\"\n\"Anna\";\"1.234,50\";\"01234\"\n\"Ben \"\"B\"\"\";\"7\";\"10115\"\n\"\";\"\";\"\"\n")
        XCTAssertEqual(try write(t, .csv, options: CSVOptions(quoting: .nonNumeric)),
                       "\"Name\";\"Betrag\";\"PLZ\"\n\"Anna\";1.234,50;01234\n\"Ben \"\"B\"\"\";7;10115\n;;\n")
        XCTAssertEqual(try write(t, .csv, options: CSVOptions(escape: .backslash)),
                       "Name;Betrag;PLZ\nAnna;1.234,50;01234\n\"Ben \\\"B\\\"\";7;10115\n;;\n")
        XCTAssertEqual(try write(t, .csv, options: CSVOptions(decimal: .point)),
                       "Name;Betrag;PLZ\nAnna;1234.50;01234\n\"Ben \"\"B\"\"\";7;10115\n;;\n")
    }

    func testNumberText() {
        let de = NumberParser(localeIdentifier: "de_DE")
        XCTAssertEqual(NumberText.convert("1.234,50", from: de, decimal: "."), "1234.50")
        XCTAssertEqual(NumberText.convert("45 %", from: de, decimal: "."), "45 %")
        XCTAssertEqual(NumberText.convert("Köln", from: de, decimal: "."), "Köln")
        XCTAssertEqual(NumberText.plain("1.234,5", de), "1234.5")
        XCTAssertEqual(NumberText.plain("01234", de), nil)
        XCTAssertEqual(NumberText.plain("12", de), "12")
        XCTAssertEqual(NumberText.plain("3 €", de), nil)
    }

    func testTextFormats() throws {
        let t = snap(german, locale: "de_DE")
        XCTAssertEqual(try write(t, .json), """
        [
        {"Name":"Anna","Betrag":1234.5,"PLZ":"01234"},
        {"Name":"Ben \\"B\\"","Betrag":7,"PLZ":"10115"},
        {"Name":null,"Betrag":null,"PLZ":null}
        ]

        """)
        XCTAssertEqual(try write(t, .jsonLines).split(separator: "\n").count, 3)
        XCTAssertEqual(try write(t, .markdown), """
        | Name    | Betrag   | PLZ   |
        | ------- | -------: | ----- |
        | Anna    | 1.234,50 | 01234 |
        | Ben "B" |        7 | 10115 |
        |         |          |       |

        """)
        let html = try write(t, .html)
        XCTAssertTrue(html.contains("<th>Betrag</th>"))
        XCTAssertTrue(html.contains("<td>Ben &quot;B&quot;</td>"))
        XCTAssertTrue(html.hasPrefix("<!DOCTYPE html>"))
        XCTAssertEqual(try write(t, .sql, name: "Kunden 2024"), """
        CREATE TABLE "kunden_2024" (
          "Name" TEXT,
          "Betrag" NUMERIC,
          "PLZ" TEXT
        );
        INSERT INTO "kunden_2024" VALUES ('Anna', 1234.5, '01234');
        INSERT INTO "kunden_2024" VALUES ('Ben "B"', 7, '10115');
        INSERT INTO "kunden_2024" VALUES (NULL, NULL, NULL);

        """)
        XCTAssertEqual(try write(t, .fixedWidth), "Name     Betrag    PLZ\nAnna     1.234,50  01234\nBen \"B\"         7  10115\n\n")
    }

    func testClipboardHelpers() {
        let en = NumberParser(localeIdentifier: "en_US")
        XCTAssertEqual(TableEncoder.sqlInList(["b", "a", "b", "", "O'Neil"], numbers: en), "('b', 'a', 'O''Neil')")
        XCTAssertEqual(TableEncoder.sqlInList(["3", "1", "3"], numbers: en), "(3, 1)")
        XCTAssertEqual(TableEncoder.string(.tsv, headers: ["a", "b"], rows: [["1", "x\ty"]], numbers: en), "a\tb\n1\t\"x\ty\"\n")
        XCTAssertEqual(TableEncoder.string(.json, headers: ["a"], rows: [], numbers: en), "[]\n")
    }

    func testQuickLookPreview() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".csv")
        defer { try? FileManager.default.removeItem(at: url) }
        var text = "Name;Betrag\n"
        for i in 0..<1500 { text += "<b>\(i)</b>;\(i),5\n" }
        try text.write(to: url, atomically: true, encoding: .utf8)
        let html = try TablePreview.html(for: url, maxRows: 1000)
        XCTAssertTrue(html.contains("<th>Name</th>"))
        XCTAssertTrue(html.contains("<td>&lt;b&gt;0&lt;/b&gt;</td>"))
        XCTAssertTrue(html.contains("<td class=r>999,5</td>"))
        XCTAssertFalse(html.contains("1000,5"))
        XCTAssertTrue(html.contains("First 1,000 rows") || html.contains("First 1.000 rows"))
    }
}

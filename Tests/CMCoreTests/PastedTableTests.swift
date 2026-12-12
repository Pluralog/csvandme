import XCTest
@testable import CMCore

final class PastedTableTests: XCTestCase {
    /// Reads pasted text like “New from Clipboard” does.
    private func read(_ text: String) -> (Dialect, [[String]]) {
        let ts = TextSource(data: Data(text.utf8))
        let d = ts.sniffed
        let p = ts.provider(for: d)
        return (d, (0..<p.recordCount).map { p.fields($0) })
    }

    func testPrefersTSV() {
        let t = PastedTable.text(tsv: "a\tb\n1\t2\n", html: "<table><tr><td>x</td></tr></table>", plain: "a b")
        XCTAssertEqual(t, "a\tb\n1\t2\n")
    }

    func testExcelTSVWithQuotedLineBreak() {
        let (d, rows) = read("Name\tNote\nMüller\t\"line 1\nline 2\"\nSchmidt\tok\n")
        XCTAssertTrue(d.tab)
        XCTAssertTrue(d.hasHeader)
        XCTAssertEqual(rows, [["Name", "Note"], ["Müller", "line 1\nline 2"], ["Schmidt", "ok"]])
    }

    func testSemicolonText() {
        let t = PastedTable.text(tsv: nil, html: nil, plain: "Ort;Einwohner\nKöln;1.084.831\nBonn;336.465\n")!
        let (d, rows) = read(t)
        XCTAssertTrue(d.semicolon)
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows[1], ["Köln", "1.084.831"])
    }

    func testHTMLTable() {
        let html = """
        <meta charset="utf-8"><style>td { color: red }</style>
        <table class="x"><thead><tr><th>City</th><th colspan="2">Info</th></tr></thead>
        <tbody>
          <tr><td>K&ouml;ln &amp; Bonn</td><td>a<br>b</td><td>&nbsp;</td></tr>
          <tr><td><a href="#">Berlin</a></td><td>  x   y </td><td>&#8364;&#x41;</td></tr>
        </tbody></table><p>after</p>
        """
        let rows = HTMLTable.rows(html)
        XCTAssertEqual(rows, [["City", "Info", ""], ["Köln & Bonn", "a\nb", ""], ["Berlin", "x y", "€A"]])
        // Browser text without tabs → the HTML table wins
        let t = PastedTable.text(tsv: nil, html: html, plain: "City Info\nKöln")!
        let (d, read) = read(t)
        XCTAssertTrue(d.tab)
        XCTAssertEqual(read[1], ["Köln & Bonn", "a\nb", ""])
    }

    func testNothingUsable() {
        XCTAssertNil(PastedTable.text(tsv: nil, html: "<p>no table</p>", plain: "  \n"))
        XCTAssertNil(HTMLTable.rows("<p>no table</p>"))
    }

    func testColumnLetters() {
        XCTAssertEqual((0..<3).map(ColumnLetters.name), ["A", "B", "C"])
        XCTAssertEqual(ColumnLetters.name(25), "Z")
        XCTAssertEqual(ColumnLetters.name(26), "AA")
        XCTAssertEqual(ColumnLetters.name(701), "ZZ")
        XCTAssertEqual(ColumnLetters.name(702), "AAA")
    }
}

final class AddedHeaderRowTests: XCTestCase {
    func testTitleInHeaderlessTableAddsHeaderRow() throws {
        let src = SourceTable(provider: ArrayRowProvider(rows: [["1", "x"], ["2", "y"]]), fromRow: 1, hasHeader: false)
        let m = TableModel(source: src, dialect: Dialect())
        XCTAssertNil(m.headerTitles)
        m.addsHeaderRow = true
        m.setHeader(0, "Nr")
        XCTAssertEqual(m.headerTitles, ["Nr", "B"])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".csv")
        defer { try? FileManager.default.removeItem(at: url) }
        try TableWriter.write(m.snapshot(), format: .csv, dialect: Dialect(), to: url)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "Nr,B\n1,x\n2,y\n")
    }
}

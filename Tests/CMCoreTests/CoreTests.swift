import XCTest
@testable import CMCore

final class SnifferTests: XCTestCase {
    func fixture(_ name: String) -> URL {
        Bundle.module.url(forResource: "Fixtures/" + name, withExtension: nil)!
    }

    func testMatomoUTF16Tab() throws {
        let (src, d) = try Converter.load(fixture("matomo-utf16.csv"))
        XCTAssertEqual(d.encoding, .utf16LE)
        XCTAssertTrue(d.hasBOM)
        XCTAssertTrue(d.tab)
        XCTAssertFalse(d.comma)
        XCTAssertTrue(d.hasHeader)
        XCTAssertEqual(d.lineEnding, .crlf)
        XCTAssertEqual(src.rowCount, 3)
        XCTAssertEqual(src.headers?.first, "Bezeichnung")
        XCTAssertEqual(src.row(2)[0], "/imperia/md/content/hamburg/ärtenliste.pdf")
        XCTAssertEqual(src.row(0)[3], "45%")
    }

    func testWindows1252Semicolon() throws {
        let (src, d) = try Converter.load(fixture("excel-1252.csv"))
        XCTAssertEqual(d.encoding, .windows1252)
        XCTAssertTrue(d.semicolon)
        // decimal comma; the exact locale is the system region if it writes numbers that way
        XCTAssertEqual(d.locale.decimalSeparator, ",")
        XCTAssertTrue(d.hasHeader)
        XCTAssertEqual(src.row(0), ["Müller", "1.234,50", "12.03.2024"])
        XCTAssertEqual(src.row(2)[0], "Özdemir")
    }

    /// “18.992” is a thousands group in de, not an English decimal point — otherwise a donations
    /// CSV was read as en_US and “1118604,18” dropped out of the sum.
    func testLocaleWithGroupedIntegers() {
        let text = """
        Org1\t1.118.604,18\t18.992\t58,90 €
        Org2\t3.145.700\t23.035\t137 €
        Org3\t1.032.901,10\t16.255\t63,54 €
        Org4\t4.909.300\t48.012\t102 €
        Org5\t2.034.601\t25.104\t81,05 €
        Org6\t17.030.870\t110.270\t154 €
        Org7\t817.617\t10.979\t74,47 €
        Org8\t1.496.258\t16.114\t92,85 €
        Org11\t852.707,36\t8.798\t96,92 €

        """
        var d = Dialect()
        d.localeIdentifier = "en_US"
        DialectSniffer.sniffStructure(text, into: &d)
        XCTAssertTrue(d.tab)
        XCTAssertEqual(d.localeIdentifier, "de_DE")

        // Conversely: “1,234” is ambiguous, “1,234,567” and “12.5” are en.
        var e = Dialect()
        e.localeIdentifier = "de_DE"
        DialectSniffer.sniffStructure("a\tb\tc\nx\t1,234\t1,234,567\ny\t2,345\t12.5\nz\t3,456\t$7.25\n", into: &e)
        XCTAssertEqual(e.localeIdentifier, "en_US")

        // The system region wins when it writes numbers the detected way.
        var f = Dialect()
        f.localeIdentifier = "fr_FR"
        DialectSniffer.sniffStructure(text, into: &f)
        XCTAssertEqual(f.localeIdentifier, "fr_FR")
        var g = Dialect()
        g.localeIdentifier = "en_GB"
        DialectSniffer.sniffStructure(text, into: &g)
        XCTAssertEqual(g.localeIdentifier, "de_DE")
    }

    func testExcelDialectFollowsRegion() {
        XCTAssertTrue(Dialect.excel(localeIdentifier: "de_DE").semicolon)
        XCTAssertTrue(Dialect.excel(localeIdentifier: "fr_FR").semicolon)
        XCTAssertTrue(Dialect.excel(localeIdentifier: "en_US").comma)
        XCTAssertFalse(Dialect.excel(localeIdentifier: "en_GB").semicolon)
        XCTAssertTrue(Dialect.excel().hasBOM)
        XCTAssertEqual(OutputFormat(name: "csvExcelGerman"), .csvExcel)
    }

    func testQuotedFields() throws {
        let (src, d) = try Converter.load(fixture("quoted.csv"))
        XCTAssertTrue(d.comma)
        XCTAssertEqual(src.rowCount, 3)
        XCTAssertEqual(src.row(0)[1], "Zeile eins\nZeile zwei")
        XCTAssertEqual(src.row(1)[1], "Er sagte \"Hallo\"")
        XCTAssertEqual(src.row(2), ["3", "5\" Monitor", "30"])
        XCTAssertTrue(src.isQuoted(0, 1))
        XCTAssertFalse(src.isQuoted(0, 0))
    }

    func testFixedWidth() throws {
        let (src, d) = try Converter.load(fixture("fixed.txt"))
        XCTAssertEqual(d.mode, .fixedWidth)
        XCTAssertEqual(d.fixedBreaks, [10, 20])
        XCTAssertEqual(src.row(1), ["Bert", "Hamburg", "345"])
        XCTAssertEqual(src.row(2)[1], "Köln")
    }

    func testHeaderDetection() {
        let d = Dialect()
        XCTAssertTrue(DialectSniffer.detectHeader([["a", "b"], ["1", "2"]], dialect: d))
        XCTAssertFalse(DialectSniffer.detectHeader([["1", "2"], ["3", "4"]], dialect: d))
        XCTAssertFalse(DialectSniffer.detectHeader([["x", "y"], ["x", "z"]], dialect: d))
    }
}

final class ParserTests: XCTestCase {
    func rows(_ text: String, _ configure: (inout Dialect) -> Void = { _ in }) -> [[String]] {
        var d = Dialect()
        configure(&d)
        let buf = TextBuffer.make(raw: NSData(data: Data(text.utf8)), encoding: .utf8)
        let idx = RecordIndexer.index(buf, dialect: d)
        let p = CSVRowProvider(buffer: buf, dialect: d, index: idx)
        return (0..<p.recordCount).map { p.fields($0) }
    }

    func testEmptyAndTrailingFields() {
        XCTAssertEqual(rows("a,,c\n,\n"), [["a", "", "c"], ["", ""]])
        XCTAssertEqual(rows("a,b"), [["a", "b"]])
        XCTAssertEqual(rows(""), [])
    }

    func testCRLFAndCR() {
        XCTAssertEqual(rows("a,b\r\nc,d\r\n"), [["a", "b"], ["c", "d"]])
        XCTAssertEqual(rows("a,b\rc,d"), [["a", "b"], ["c", "d"]])
    }

    func testMergeAndTrim() {
        XCTAssertEqual(rows("a  b   c\n") { $0.comma = false; $0.space = true; $0.mergeDelimiters = true }, [["a", "b", "c"]])
        XCTAssertEqual(rows(" a , b \n") { $0.trimSpaces = true }, [["a", "b"]])
    }

    func testSingleField() {
        let buf = TextBuffer.make(raw: NSData(data: Data("x,\"a,\"\"b\",z\n".utf8)), encoding: .utf8)
        let p = RowParser(dialect: Dialect())
        XCTAssertEqual(p.field(buf, 0, buf.end, column: 1).0, "a,\"b")
        XCTAssertEqual(p.field(buf, 0, buf.end, column: 2).0, "z")
        XCTAssertEqual(p.field(buf, 0, buf.end, column: 7).0, "")
    }

    func testNumbers() {
        let de = NumberParser(localeIdentifier: "de_DE")
        XCTAssertEqual(de.parse("1.234,56"), 1234.56)
        XCTAssertEqual(de.parse("1.234.567"), 1234567)
        XCTAssertEqual(de.parse("0.5"), 0.5)
        XCTAssertEqual(de.parse("-3"), -3)
        XCTAssertEqual(de.parse("45%"), 45)
        XCTAssertEqual(de.parse("1,5e3"), 1500)
        XCTAssertEqual(de.parse("12 €"), 12)
        XCTAssertNil(de.parse("abc"))
        XCTAssertNil(de.parse("1.2.3"))
        XCTAssertNil(de.parse(""))
        let en = NumberParser(localeIdentifier: "en_US")
        XCTAssertEqual(en.parse("1,234.56"), 1234.56)
        XCTAssertNil(en.parse("1,5"))
        XCTAssertEqual(de.format(1234.5), "1234,5")
        XCTAssertEqual(de.format(0.1 + 0.2), "0,3")
        XCTAssertEqual(en.format(3), "3")
    }

    func testDates() {
        let dp = DateParser(localeIdentifier: "de_DE")
        XCTAssertNotNil(dp.parse("12.03.2024"))
        XCTAssertLessThan(dp.parse("01.02.2024")!, dp.parse("02.01.2025")!)
        XCTAssertEqual(dp.parse("2024-03-12"), dp.parse("12.03.2024"))
        XCTAssertNil(dp.parse("31.13.2024"))
        XCTAssertNil(dp.parse("hallo"))
    }
}

final class ModelTests: XCTestCase {
    func model(_ rows: [[String]], header: Bool = true) -> TableModel {
        let src = SourceTable(provider: ArrayRowProvider(rows: rows), fromRow: 1, hasHeader: header)
        var d = Dialect()
        d.localeIdentifier = "de_DE"
        return TableModel(source: src, dialect: d)
    }

    func run(_ m: TableModel) {
        let r = Pipeline.run(m.pipelineInput())!
        m.applyPipeline(order: r.order, visible: r.visible)
    }

    func testSortNumericGerman() {
        let m = model([["n", "v"], ["a", "10"], ["b", "9,5"], ["c", ""], ["d", "1.000"]])
        m.sortKeys = [SortKey(column: 1, ascending: true)]
        run(m)
        XCTAssertEqual((0..<m.rowCount).map { m.value($0, 0) }, ["b", "a", "d", "c"])
        m.sortKeys = [SortKey(column: 1, ascending: false)]
        run(m)
        XCTAssertEqual((0..<m.rowCount).map { m.value($0, 0) }, ["d", "a", "b", "c"])
    }

    func testSortTextUmlauts() {
        let m = model([["n"], ["Zebra"], ["Ärger"], ["apfel"], ["Bär"], ["Azur"], ["Bar"], ["Öl"], ["Ozon"], ["Pirat"], ["Ufer"], ["Übel"], ["Vase"]])
        m.sortKeys = [SortKey(column: 0, ascending: true)]
        run(m)
        // Umlauts as letters of their own directly after the base letter: A < Ä < B.
        XCTAssertEqual((0..<m.rowCount).map { m.value($0, 0) },
                       ["apfel", "Azur", "Ärger", "Bar", "Bär", "Ozon", "Öl", "Pirat", "Ufer", "Übel", "Vase", "Zebra"])
        m.sortKeys = [SortKey(column: 0, ascending: false)]
        run(m)
        XCTAssertEqual((0..<m.rowCount).map { m.value($0, 0) }.prefix(3), ["Zebra", "Vase", "Übel"])
    }

    func testFilterAndSearch() {
        let m = model([["Stadt", "Land"], ["Berlin", "DE"], ["Wien", "AT"], ["Bern", "CH"], ["Bonn", "DE"]])
        m.filters[1] = ColumnFilter(excluded: ["AT"])
        run(m)
        XCTAssertEqual(m.rowCount, 3)
        m.search = SearchSpec(text: "ber")
        run(m)
        XCTAssertEqual((0..<m.rowCount).map { m.value($0, 0) }, ["Berlin", "Bern"])
        m.search = SearchSpec(text: "^B.r", regex: true)
        run(m)
        XCTAssertEqual((0..<m.rowCount).map { m.value($0, 0) }, ["Berlin", "Bern"])
        m.search = SearchSpec(text: "de", columns: [0])
        run(m)
        XCTAssertEqual(m.rowCount, 0)
        m.search = nil
        m.filters[1] = ColumnFilter(condition: .equals("de"))
        run(m)
        XCTAssertEqual((0..<m.rowCount).map { m.value($0, 0) }, ["Berlin", "Bonn"])
    }

    func testEditDeleteAndUndo() {
        let m = model([["a", "b"], ["1", "2"], ["3", "4"], ["5", "6"]])
        m.setSourceValue(0, 1, "X")
        XCTAssertEqual(m.value(0, 1), "X")
        XCTAssertTrue(m.isEdited(0, 1))
        let old = m.deleteRows(IndexSet([1]))
        XCTAssertEqual(m.rowCount, 2)
        XCTAssertEqual(m.value(1, 0), "5")
        m.restoreRows(old)
        XCTAssertEqual(m.rowCount, 3)
        let cols = m.deleteColumns(IndexSet([0]))
        XCTAssertEqual(m.header(0), "b")
        m.restoreColumns(cols)
        XCTAssertEqual(m.header(0), "a")
        m.deleteRows(IndexSet([0]))
        let snap = m.snapshot()
        XCTAssertEqual(snap.rowCount, 2)
        XCTAssertEqual(snap.rowValues(0), ["3", "4"])
    }

    func testMatcherAndReplace() throws {
        let plain = try TextMatcher(SearchSpec(text: "koln"))
        XCTAssertTrue(plain.matches("Köln"))
        XCTAssertEqual(plain.replace("Koln und koln", with: "X"), "X und X")
        XCTAssertNil(plain.replace("Bonn", with: "X"))
        let cs = try TextMatcher(SearchSpec(text: "a", caseSensitive: true))
        XCTAssertEqual(cs.replace("aA", with: "b"), "bA")
        let rx = try TextMatcher(SearchSpec(text: #"(\d+)\.(\d+)"#, regex: true))
        XCTAssertEqual(rx.replace("Preis 12.50 €", with: "$1,$2"), "Preis 12,50 €")
        XCTAssertThrowsError(try TextMatcher(SearchSpec(text: "(", regex: true)))
        XCTAssertEqual(plain.count(in: "Köln, koln, KOLN"), 3)
        XCTAssertEqual(plain.count(in: "Bonn"), 0)
        XCTAssertEqual(rx.count(in: "1.5 und 2.25"), 2)
        let kind = ColumnTyper.kind(model([["a", "b"], ["x", "10"], ["y", "2,5"]]).pipelineInput(), column: 1)
        XCTAssertEqual(kind, .number)
        let m = model([["a"], ["1"]])
        m.search = SearchSpec(text: "(", regex: true) // invalid → no filter
        run(m)
        XCTAssertEqual(m.rowCount, 1)
    }

    func testAppendRows() throws {
        let m = model([["n", "v"], ["b", "2"], ["a", "1"]])
        let before = m.rows
        let r = m.appendRow()
        XCTAssertEqual(r, 2)
        m.setSourceValue(r, 0, "c")
        m.setSourceValue(r, 1, "3")
        XCTAssertEqual(m.rowCount, 3)
        XCTAssertEqual(m.value(2, 0), "c")
        XCTAssertTrue(m.hasStructuralChanges)
        // sorting takes new rows into account
        m.sortKeys = [SortKey(column: 1, ascending: false)]
        run(m)
        XCTAssertEqual((0..<m.rowCount).map { m.value($0, 0) }, ["c", "b", "a"])
        // appending in a sorted view: the new row appears at the end
        let r2 = m.appendRow()
        m.setSourceValue(r2, 0, "d")
        XCTAssertEqual(m.value(3, 0), "d")
        // save as CSV (raw copy for old rows, new ones normally)
        let snap = m.snapshot()
        XCTAssertEqual(snap.rowCount, 4)
        XCTAssertEqual(snap.rowValues(3), ["d", ""])
        // Undo
        m.restoreRows(before)
        XCTAssertEqual(m.rowCount, 2)
    }

    func testAppendRowToCSVFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cm-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let input = dir.appendingPathComponent("in.csv")
        try Data("a,b\n1,2\n".utf8).write(to: input)
        let (src, d) = try Converter.load(input)
        let m = TableModel(source: src, dialect: d)
        let r = m.appendRow()
        m.setSourceValue(r, 1, "x")
        _ = m.appendRow() // leer
        let out = dir.appendingPathComponent("out.csv")
        try TableWriter.write(m.snapshot(), format: .csv, dialect: d, to: out)
        XCTAssertEqual(try String(contentsOf: out, encoding: .utf8), "a,b\n1,2\n,x\n,\n")
    }

    func testDistinctValues() {
        let m = model([["x"], ["b"], ["a"], ["b"]])
        let d = Pipeline.distinctValues(m.pipelineInput(), column: 0)!
        XCTAssertEqual(d.values.map(\.value), ["a", "b"])
        XCTAssertEqual(d.values.map(\.count), [1, 2])
    }

    func testStats() {
        let vals: [(String, Double?)] = [("1", 1), ("2", 2), ("hallo welt", nil), ("", nil), ("10", 10)]
        let s = SelectionStats.compute(vals)!
        XCTAssertEqual(s.cells, 5)
        XCTAssertEqual(s.filled, 4)
        XCTAssertEqual(s.words, 5)
        XCTAssertEqual(s.characters, 1 + 1 + 10 + 2)
        XCTAssertEqual(s.sum, 13)
        XCTAssertEqual(s.mean!, 13.0 / 3, accuracy: 1e-9)
        XCTAssertEqual(s.median, 2)
    }

    /// Millions of two-decimal values must not drift by cents (naive summation did).
    func testStatsSumIsCompensated() {
        let n = 2_000_000
        let vals = (0..<n).lazy.map { _ in ("613.96", Optional(613.96)) }
        let s = SelectionStats.compute(vals)!
        XCTAssertEqual(s.sum, 1_227_920_000, accuracy: 1e-5)
    }
}

final class FormatTests: XCTestCase {
    var tmp: URL!

    override func setUp() {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("cm-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: tmp) }

    func fixture(_ name: String) -> URL {
        Bundle.module.url(forResource: "Fixtures/" + name, withExtension: nil)!
    }

    func testZipRoundTrip() throws {
        let url = tmp.appendingPathComponent("t.zip")
        let z = try ZipWriter(url: url)
        try z.addStored("a.txt", Data("hallo".utf8))
        let big = Data(String(repeating: "Lorem ipsum dolor sit amet. ", count: 50_000).utf8)
        let e = try z.beginDeflated("dir/b.txt")
        try e.write(big.prefix(100_000))
        try e.write(big.dropFirst(100_000))
        try e.finish()
        try z.close()
        let r = try ZipReader(url: url)
        XCTAssertEqual(try r.extract("a.txt"), Data("hallo".utf8))
        XCTAssertEqual(try r.extract("dir/b.txt"), big)
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-tq", url.path]
        try unzip.run(); unzip.waitUntilExit()
        XCTAssertEqual(unzip.terminationStatus, 0)
    }

    func testReadLibreOfficeXLSX() throws {
        let (src, d) = try Converter.load(fixture("libreoffice.xlsx"))
        XCTAssertTrue(d.hasHeader)
        XCTAssertEqual(src.headers, ["Stadt", "Einwohner", "Stand"])
        XCTAssertEqual(src.rowCount, 3)
        XCTAssertEqual(src.row(0)[0], "Berlin")
        XCTAssertEqual(src.row(0)[1], "3755251")
        XCTAssertEqual(src.row(2)[2], "2024-06-14")
    }

    func testReadLibreOfficeODS() throws {
        let (src, _) = try Converter.load(fixture("libreoffice.ods"))
        XCTAssertEqual(src.headers, ["Stadt", "Einwohner", "Stand"])
        XCTAssertEqual(src.rowCount, 3)
        XCTAssertEqual(src.row(2)[0], "München")
        XCTAssertEqual(src.row(1)[1], "1892122")
        XCTAssertEqual(src.row(2)[2], "2024-06-14")
    }

    func testGenericXML() throws {
        let (src, d) = try Converter.load(fixture("katalog.xml"))
        XCTAssertTrue(d.hasHeader)
        XCTAssertEqual(src.headers, ["@id", "titel", "autor", "preis"])
        XCTAssertEqual(src.rowCount, 3)
        XCTAssertEqual(src.row(1), ["2", "Die Räuber", "Schiller", ""])
    }

    func testRoundTripAllFormats() throws {
        let rows = [["Name", "Wert", "Text"], ["Ä  b", "1,5", "Zeile\nzwei"], ["00123", "-2", "a\"b;c"], ["", "", "x"]]
        var d = Dialect()
        d.localeIdentifier = "de_DE"
        let snap = TableSnapshot.from(rows: rows, hasHeader: true, dialect: d)
        for fmt in [OutputFormat.csv, .csvExcel, .tsv, .xlsx, .ods] {
            let url = tmp.appendingPathComponent("rt." + fmt.fileExtension)
            try TableWriter.write(snap, format: fmt, dialect: fmt.dialect(basedOn: d), to: url)
            let (src, _) = try Converter.load(url)
            XCTAssertEqual(src.rowCount, 3, "\(fmt)")
            XCTAssertEqual(src.row(0)[0], "Ä  b", "\(fmt)")
            XCTAssertEqual(src.row(0)[2], "Zeile\nzwei", "\(fmt)")
            XCTAssertEqual(src.row(1)[0], "00123", "\(fmt)")
            XCTAssertEqual(src.row(1)[2], "a\"b;c", "\(fmt)")
            if !fmt.isText {
                // workbooks load numbers in the system region's format
                XCTAssertEqual(src.row(0)[1], "1" + (Locale(identifier: Dialect.systemLocale).decimalSeparator ?? ".") + "5", "\(fmt)")
            }
        }
    }

    func testRawCopyKeepsBytes() throws {
        let input = tmp.appendingPathComponent("in.csv")
        let text = "a,b\n\"x\",  y\n1,2\n"
        try Data(text.utf8).write(to: input)
        let (src, d) = try Converter.load(input)
        let m = TableModel(source: src, dialect: d)
        m.setSourceValue(1, 1, "3")
        let out = tmp.appendingPathComponent("out.csv")
        try TableWriter.write(m.snapshot(), format: .csv, dialect: d, to: out)
        XCTAssertEqual(try String(contentsOf: out, encoding: .utf8), "a,b\n\"x\",  y\n1,3\n")
    }
}

final class ColumnTransformTests: XCTestCase {
    func run(_ op: ColumnOperation, _ values: [String], seed: UInt64 = 42) throws -> [String] {
        var t = try ColumnTransformer(op, seed: seed)
        return values.map { t.next($0) }
    }

    func testPseudonymKeepsIdentity() throws {
        let out = try run(.anonymize(.pseudonym, label: "Kunde"), ["Anna", "Bert", "Anna", ""])
        XCTAssertEqual(out, ["Kunde 1", "Kunde 2", "Kunde 1", ""])
        XCTAssertEqual(try run(.anonymize(.email, label: "Kundin"), ["a@x.de"]), ["kundin1@example.com"])
    }

    func testFakeNamesKeepIdentity() throws {
        let values = (0..<2000).map { "Person \($0 % 1700)" } + [""]
        let out = try run(.anonymize(.fakeName, label: ""), values)
        XCTAssertEqual(out.last, "")
        XCTAssertEqual(out[0], out[1700]) // equal values, equal names
        XCTAssertEqual(Set(out.prefix(1700)).count, 1700) // different values, different names (beyond 1,600 numbered)
        XCTAssertTrue(out[0].contains(" "))
        XCTAssertEqual(try run(.anonymize(.fakeName, label: ""), values), out) // same seed → same result
    }

    func testSuggestedStyle() {
        XCTAssertEqual(AnonymizeStyle.suggested(for: ["a@b.de", "c@d.com", ""]), .email)
        XCTAssertEqual(AnonymizeStyle.suggested(for: ["+49 40 123456", "DE89 3704 0044 0532 0130 00"]), .digits)
        XCTAssertEqual(AnonymizeStyle.suggested(for: ["Anna Schmidt", "Bernd Müller"]), .pseudonym)
        XCTAssertEqual(AnonymizeStyle.requested(in: "Anonymize with random names"), .fakeName)
        XCTAssertEqual(AnonymizeStyle.requested(in: "Durch zufällige Namen ersetzen"), .fakeName)
        XCTAssertEqual(AnonymizeStyle.requested(in: "Remplacer par des noms fictifs"), .fakeName)
        XCTAssertEqual(AnonymizeStyle.requested(in: "Sustituir por nombres aleatorios"), .fakeName)
        XCTAssertTrue(InstructionWords.qualifiers.occursAsWord(in: "Anonymize the names using random first names"))
        XCTAssertFalse(InstructionWords.qualifiers.occursAsWord(in: "Anonymize the names and the random brands".replacingOccurrences(of: " and", with: ""))) // whole words only: “random”, “brands” don't count
        XCTAssertFalse(InstructionWords.qualifiers.occursAsWord(in: "In uppercase"))
        XCTAssertFalse(InstructionWords.qualifiers.occursAsWord(in: "Mettre en majuscules"))
        XCTAssertEqual(InstructionWords.qualifiers.countAsWords(in: "Anonymize with random names with animal last names"), 2)
        XCTAssertEqual(AnonymizeStyle.requested(in: "Namen maskieren"), .mask)
        XCTAssertNil(AnonymizeStyle.requested(in: "Anonymisieren"))
        XCTAssertEqual(AnonymizeStyle.requested(in: "Mask the names"), .mask)
        XCTAssertEqual(AnonymizeStyle.requested(in: "Delete the phone numbers"), .remove)
        XCTAssertNil(AnonymizeStyle.requested(in: "Anonymize"))
    }

    func testMentionedColumns() {
        let titles = ["loc", "lastmod", "Titel", "A", "url_alt", "url", "Name", "Unit price", "Avis"]
        // explicit: after a column word (also as a list), before “column”, or in quotes
        XCTAssertEqual(mentionedColumns(in: "Erstelle einen Seitentitel aus der URL in Spalte loc", titles: titles), [0])
        XCTAssertEqual(mentionedColumns(in: "aus „url_alt“ und LASTMOD", titles: titles), [4])
        XCTAssertEqual(mentionedColumns(in: "a oder Spalte A", titles: titles), [3])
        XCTAssertEqual(mentionedColumns(in: "Seitentitel", titles: titles), [])
        XCTAssertEqual(mentionedColumns(in: "from the columns loc, lastmod and url_alt", titles: titles), [0, 1, 4])
        XCTAssertEqual(mentionedColumns(in: "Take the domain from the url column", titles: titles), [5])
        XCTAssertEqual(mentionedColumns(in: "multiply by column Unit price", titles: titles), [7])
        XCTAssertEqual(mentionedColumns(in: "Classez le ton de la colonne « Avis »", titles: titles), [8])
        XCTAssertEqual(mentionedColumns(in: "Use \"Name\" as the key", titles: titles), [6])
        // plain words are no reference (user decision)
        XCTAssertEqual(mentionedColumns(in: "Replace each name with a random first name", titles: titles), [])
        XCTAssertEqual(mentionedColumns(in: "Classez le ton de chaque avis", titles: titles), [])
        XCTAssertEqual(mentionedColumns(in: "Spalte X und loc", titles: titles), []) // list stops at an unknown title
    }

    func testSuggestedColumnTitle() {
        XCTAssertEqual(suggestedColumnTitle(from: "Erstelle einen Seitentitel aus der URL in Spalte loc", excluding: ["loc"], language: "de"), "Seitentitel")
        XCTAssertEqual(suggestedColumnTitle(from: "Domain aus E-Mail", excluding: ["E-Mail"], language: "de"), "Domain")
        XCTAssertEqual(suggestedColumnTitle(from: "in Großbuchstaben", excluding: [], language: "de"), "Großbuchstaben")
        XCTAssertEqual(suggestedColumnTitle(from: "anonymisieren", excluding: [], language: "de"), "Result")
        XCTAssertEqual(suggestedColumnTitle(from: "Create a page title from the URL in column loc", excluding: ["loc"], language: "en"), "Page title")
        XCTAssertEqual(suggestedColumnTitle(from: "Crée un titre de page à partir de l'URL de la colonne loc", excluding: ["loc"], language: "fr"), "Titre de page")
        XCTAssertEqual(suggestedColumnTitle(from: "Extrais le domaine de l'adresse e-mail", excluding: [], language: "fr"), "Domaine")
        XCTAssertEqual(suggestedColumnTitle(from: "Crea un título de página a partir de la URL", excluding: [], language: "es"), "Título de página")
        XCTAssertEqual(suggestedColumnTitle(from: "Extrae el dominio del correo", excluding: [], language: "es"), "Dominio")
        XCTAssertEqual(suggestedColumnTitle(from: "Extract the domain from email", excluding: ["email"], language: "en"), "Domain")
        XCTAssertEqual(suggestedColumnTitle(from: "Translate into French", excluding: [], language: "en"), "Result")
        XCTAssertEqual(suggestedColumnTitle(from: "anonymize", excluding: [], language: "en"), "Result")
        XCTAssertEqual(suggestedColumnTitle(from: "Erstelle einen Seitentitel aus loc", excluding: ["loc"], language: "en"), "Result")
    }

    func testReservedColumnIsEmptyAndWritten() throws {
        let src = SourceTable(provider: ArrayRowProvider(rows: [["h1", "h2"], ["a", "b"]]), fromRow: 1, hasHeader: true)
        let m = TableModel(source: src, dialect: Dialect())
        let c = m.reserveColumn()
        XCTAssertEqual(c, 2)
        XCTAssertEqual(m.reserveColumn(), 3)
        m.restoreColumns([0, c, 1])
        m.setHeader(c, "neu")
        XCTAssertEqual(m.value(0, 1), "")
        m.setSourceValue(0, c, "x")
        let snap = m.snapshot()
        XCTAssertEqual(snap.headers, ["h1", "neu", "h2"])
        XCTAssertEqual(snap.rowValues(0), ["a", "x", "b"])
    }

    func testMaskAndDigits() throws {
        XCTAssertEqual(try run(.anonymize(.mask, label: ""), ["Max Müller-Lüdenscheid"]), ["M** M*****-L**********"])
        let d = try run(.anonymize(.digits, label: ""), ["+49 40 1234", "+49 40 1234"])
        XCTAssertEqual(d[0], d[1])
        XCTAssertTrue(d[0].hasPrefix("+"))
        XCTAssertEqual(d[0].count, 11)
    }

    func testFillIsStableAndUnique() throws {
        let animals = ["Fuchs", "Dachs", "Igel"]
        let a = try run(.fill(values: animals, unique: false), Array(repeating: "", count: 20))
        XCTAssertEqual(a, try run(.fill(values: animals, unique: false), Array(repeating: "x", count: 20)))
        XCTAssertTrue(a.allSatisfy(animals.contains))
        let u = try run(.fill(values: animals, unique: true), Array(repeating: "", count: 5))
        XCTAssertEqual(Set(u.prefix(3)), Set(animals))
        XCTAssertEqual(u[3], u[0] + " 2")
    }

    func testRegexCaseTrimMapping() throws {
        XCTAssertEqual(try run(.regexReplace(pattern: "(\\d+)-(\\d+)", template: "$2/$1"), ["12-34"]), ["34/12"])
        XCTAssertThrowsError(try ColumnTransformer(.regexReplace(pattern: "(", template: ""), seed: 0))
        XCTAssertEqual(try run(.changeCase(.upper), ["straße"]), ["STRASSE"])
        XCTAssertEqual(try run(.trim, ["  a   b "]), ["a b"])
        XCTAssertEqual(try run(.mapping(["a": "b"]), ["a", "c"]), ["b", "c"])
    }
}

final class FilterTests: XCTestCase {
    func testIncludeListHidesUnlistedValues() {
        let src = SourceTable(provider: ArrayRowProvider(rows: [["Ort"], ["Bonn"], ["Köln"], ["Aachen"]]), fromRow: 1, hasHeader: true)
        let m = TableModel(source: src, dialect: Dialect())
        m.filters[0] = ColumnFilter(included: [])
        XCTAssertEqual(Pipeline.run(m.pipelineInput())?.visible, [])
        m.filters[0] = ColumnFilter(included: ["Köln"])
        XCTAssertEqual(Pipeline.run(m.pipelineInput())?.visible, [1])
        var f = ColumnFilter(included: ["Köln", "Bonn"])
        f.hide("Bonn")
        XCTAssertEqual(f.included, ["Köln"])
        XCTAssertTrue(ColumnFilter(included: []).isActive)
    }
}

final class DuplicateTests: XCTestCase {
    func model(_ rows: [[String]]) -> TableModel {
        TableModel(source: SourceTable(provider: ArrayRowProvider(rows: [["name", "ort"]] + rows), fromRow: 1, hasHeader: true),
                   dialect: Dialect())
    }

    func testFindAndDelete() throws {
        let m = model([["Anna", "Köln"], ["Bert", "Bonn"], ["anna ", "KÖLN"], ["Anna", "Köln"], ["", ""], ["", ""], ["Cleo", "Bonn"]])
        let all = (0..<Int32(m.dataRowCount)).map { $0 }
        var r = try XCTUnwrap(Duplicates.find(m.pipelineInput(), rows: all, columns: [0, 1], options: DuplicateOptions()))
        XCTAssertEqual(r.groupCount, 1)
        XCTAssertEqual(r.repeats, [3])
        XCTAssertEqual(r.members, [0, 3])
        r = try XCTUnwrap(Duplicates.find(m.pipelineInput(), rows: all, columns: [0, 1], options: DuplicateOptions(ignoreCase: true)))
        XCTAssertEqual(r.repeats, [2, 3])
        XCTAssertEqual(r.largest.first?.count, 3)
        XCTAssertEqual(r.largest.first?.values, ["Anna", "Köln"])
        r = try XCTUnwrap(Duplicates.find(m.pipelineInput(), rows: all, columns: [1], options: DuplicateOptions(skipEmpty: false)))
        XCTAssertEqual(r.groupCount, 3) // Köln, Bonn, empty
        XCTAssertEqual(r.repeats, [3, 5, 6])

        r = try XCTUnwrap(Duplicates.find(m.pipelineInput(), rows: all, columns: [0], options: DuplicateOptions(match: .fingerprint)))
        XCTAssertEqual(r.repeats, [2, 3])
        let p = model([["Meier"], ["Mayr"], ["Schmidt"], ["Schmitt"], ["Müller"]])
        r = try XCTUnwrap(Duplicates.find(p.pipelineInput(), rows: [0, 1, 2, 3, 4], columns: [0], options: DuplicateOptions(match: .phonetic)))
        XCTAssertEqual(r.repeats, [1, 3])

        m.deleteSourceRows(IndexSet([3, 5, 6]))
        XCTAssertEqual(m.rowCount, 4)
        XCTAssertEqual((0..<m.rowCount).map { m.value($0, 0) }, ["Anna", "Bert", "anna ", ""])
    }
}

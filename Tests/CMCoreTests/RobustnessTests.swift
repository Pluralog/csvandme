import XCTest
@testable import CMCore

/// Kaputte oder bösartige Eingaben dürfen nur Fehler liefern, nie abstürzen
/// oder hängen.
final class RobustnessTests: XCTestCase {
    private func le16(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF)] }
    private func le32(_ v: Int) -> [UInt8] { le16(v & 0xFFFF) + le16(v >> 16 & 0xFFFF) }

    /// Lokaler Header + ein Central-Directory-Eintrag mit frei wählbaren Feldern.
    private func zip(nameLen: Int, name: [UInt8], method: Int = 0, csize: Int = 0, usize: Int = 0, offset: Int = 0) -> Data {
        var d: [UInt8] = [0x50, 0x4B, 0x03, 0x04] + Array(repeating: 0, count: 26)
        let cd = d.count
        d += le32(0x02014B50) + Array(repeating: 0, count: 6) + le16(method) + Array(repeating: 0, count: 8)
        d += le32(csize) + le32(usize) + le16(nameLen) + le16(0) + le16(0) + Array(repeating: 0, count: 8) + le32(offset) + name
        let cdSize = d.count - cd
        d += le32(0x06054B50) + le16(0) + le16(0) + le16(1) + le16(1) + le32(cdSize) + le32(cd) + le16(0)
        return Data(d)
    }

    func testZipNameBeyondEnd() {
        XCTAssertThrowsError(try ZipReader(data: zip(nameLen: 60000, name: [])))
    }

    func testZipHeaderOffsetBeyondEnd() throws {
        let z = try ZipReader(data: zip(nameLen: 1, name: [0x61], offset: 0x7FFF_FFF0))
        XCTAssertThrowsError(try z.extract("a"))
    }

    func testZipBombSizeRejected() throws {
        // Behauptet 4 GB aus 0 Byte — darf nicht reserviert werden.
        let z = try ZipReader(data: zip(nameLen: 1, name: [0x61], method: 8, csize: 0, usize: 0xFFFF_FFF0))
        XCTAssertThrowsError(try z.extract("a"))
    }

    func testGRELDeepNestingIsAnError() {
        let n = 5000
        let parens = String(repeating: "(", count: n) + "1" + String(repeating: ")", count: n)
        XCTAssertThrowsError(try GREL.parse(parens))
        XCTAssertThrowsError(try GREL.parse(String(repeating: "-", count: n) + "1"))
        XCTAssertThrowsError(try GREL.parse(Array(repeating: "1", count: n).joined(separator: "+")))
        XCTAssertThrowsError(try GREL.parse("value" + String(repeating: ".trim()", count: n)))
        // Übliche Ausdrücke bleiben erlaubt.
        XCTAssertNoThrow(try GREL.parse(Array(repeating: "1", count: 150).joined(separator: "+")))
        XCTAssertThrowsError(try GREL.parse(Array(repeating: "1", count: 250).joined(separator: "+")))
        XCTAssertNoThrow(try GREL.parse(String(repeating: "(", count: 50) + "1" + String(repeating: ")", count: 50)))
    }

    func testGRELEvaluatesAtLimitOnBackgroundThread() throws {
        // Auswertung läuft im Hintergrund mit kleinem Stack (512 KB). Release
        // schafft > 500 Ebenen, Debug-Frames sind viel größer — daher hier 100.
        let p = try GREL.parse(Array(repeating: "1", count: 100).joined(separator: "+"))
        let done = expectation(description: "ausgewertet")
        DispatchQueue.global().async {
            let ev = GRELEvaluator(localeIdentifier: "de_DE")
            XCTAssertEqual(ev.output(ev.evaluate(p, GRELContext(value: ""))).text, "100")
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
    }

    func testPadLimit() throws {
        let ev = GRELEvaluator(localeIdentifier: "de_DE")
        let p = try GREL.parse("padLeft(value, 100000000000)")
        XCTAssertTrue(ev.evaluate(p, GRELContext(value: "x")).isError)
        let q = try GREL.parse("padRight(value, 100000000000)")
        XCTAssertTrue(ev.evaluate(q, GRELContext(value: "x")).isError)
    }

    func testFormatNumberCachedFormatters() throws {
        let ev = GRELEvaluator(localeIdentifier: "de_DE")
        let de = try GREL.parse("formatNumber(1234.5, 2)")
        let en = try GREL.parse("formatNumber(1234.5, 1, \"en\")")
        for _ in 0..<3 {
            XCTAssertEqual(ev.output(ev.evaluate(de, GRELContext(value: ""))).text, "1.234,50")
            XCTAssertEqual(ev.output(ev.evaluate(en, GRELContext(value: ""))).text, "1,234.5")
        }
    }

    /// Wird das Original nach dem Öffnen gekürzt, bleibt der Inhalt lesbar
    /// (APFS-Klon) — vorher: SIGBUS.
    func testMappedFileSurvivesTruncation() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("a.csv")
        let text = String(repeating: "a;b;c\n", count: 200_000)
        try text.write(to: url, atomically: false, encoding: .utf8)
        let source = try TextSource(url: url)
        let h = try FileHandle(forWritingTo: url)
        try h.truncate(atOffset: 0)
        try h.close()
        let p = source.provider(for: source.sniffed)
        XCTAssertEqual(p.fields(p.recordCount - 1), ["a", "b", "c"])
        XCTAssertEqual(source.raw.length, text.utf8.count)
    }

    func testRowCacheKeepsRecentRows() {
        let text = (0..<10_000).map { "\($0);x" }.joined(separator: "\n")
        let raw = Data(text.utf8) as NSData
        var d = Dialect(); d.comma = false; d.semicolon = true; d.hasHeader = false
        let buf = TextBuffer.make(raw: raw, encoding: .utf8)
        let p = CSVRowProvider(buffer: buf, dialect: d, index: RecordIndexer.index(buf, dialect: d))
        for r in 0..<9_000 { XCTAssertEqual(p.field(r, 0), String(r)); _ = p.fields(r) }
        XCTAssertEqual(p.fields(8_999), ["8999", "x"])
        XCTAssertEqual(p.field(5_000, 0), "5000")
    }
}

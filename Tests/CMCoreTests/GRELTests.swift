import XCTest
@testable import CMCore

final class GRELTests: XCTestCase {
    let ev = GRELEvaluator(localeIdentifier: "de_DE")

    func run(_ src: String, value: String = "", row: [String: String] = [:]) throws -> String {
        let p = try GREL.parse(src, columns: Array(row.keys))
        let out = ev.output(ev.evaluate(p, GRELContext(value: value, columnName: "x", rowIndex: 3, lookup: { row[$0] })))
        if let m = out.message { return "FEHLER: \(m)" }
        return out.text ?? ""
    }

    /// Jedes Beispiel der Hilfe muss stimmen.
    func testHelpExamples() throws {
        XCTAssertGreaterThan(GRELLibrary.docs.count, 70)
        for d in GRELLibrary.docs {
            XCTAssertEqual(try run(d.example), d.result, "\(d.name): \(d.example)")
        }
        // jede dokumentierte Funktion ist auch aufrufbar
        for d in GRELLibrary.docs {
            XCTAssertFalse(try run("\(d.name)()").contains("Unbekannte Funktion"), d.name)
        }
    }

    func testSyntax() throws {
        XCTAssertEqual(try run("value.trim().toUppercase()", value: " köln "), "KÖLN")
        XCTAssertEqual(try run("toUppercase(trim(value))", value: " köln "), "KÖLN")
        XCTAssertEqual(try run("1 + 2 * 3 - 4 / 2"), "5")
        XCTAssertEqual(try run("(1 + 2) * 3 % 4"), "1")
        XCTAssertEqual(try run("7 / 2"), "3,5")
        XCTAssertEqual(try run("value + 1", value: "5"), "51")
        XCTAssertEqual(try run("value.toNumber() + 1", value: "5"), "6")
        XCTAssertEqual(try run("value * 2", value: "1,5"), "3")
        XCTAssertEqual(try run("!(1 < 2) || 3 >= 3 && \"a\" != 'b'"), "true")
        XCTAssertEqual(try run("\"5\" == 5"), "true")
        XCTAssertEqual(try run("-value.toNumber()", value: "4"), "-4")
        XCTAssertEqual(try run("value[1, 3]", value: "Hamburg"), "am")
        XCTAssertEqual(try run("value[2,]", value: "Hamburg"), "mburg")
        XCTAssertEqual(try run("value[-1]", value: "Hamburg"), "g")
        XCTAssertEqual(try run("\"a\\\"b\\n\".length()"), "4")
        XCTAssertEqual(try run("\"x\".replace(/X/i, \"y\")"), "y")
        XCTAssertEqual(try run("\"a/b\".split(/\\//).join(\"-\")"), "a-b")
        XCTAssertEqual(try run("rowIndex + 1"), "4")
        XCTAssertEqual(try run("row.index"), "3")
        XCTAssertEqual(try run("columnName"), "x")
        XCTAssertEqual(try run("cell.value", value: "v"), "v")
        XCTAssertEqual(try run("[1, [2, 3]].length()"), "2")
        XCTAssertEqual(try run("\"\".toDate()"), "FEHLER: „“ ist kein Datum")
        XCTAssertEqual(try run("\"2024-03-12 08:05\".toDate()"), "2024-03-12 08:05:00")
        XCTAssertEqual(try run("\"12/03/2024\".toDate(true).toString(\"d.M.\")"), "3.12.")
        XCTAssertEqual(try run("\"03.2024\".toDate(\"MM.yyyy\").toString(\"yyyy-MM-dd\")"), "2024-03-01")
    }

    func testColumns() throws {
        let row = ["Strasse": "Domplatz", "Hausnummer": "1", "einwohner gemeinde": "1.084.831"]
        XCTAssertEqual(try run("cells[\"Strasse\"].value + \" \" + cells.Hausnummer.value", row: row), "Domplatz 1")
        XCTAssertEqual(try run("[Strasse] + \" \" + [Hausnummer]", row: row), "Domplatz 1")
        XCTAssertEqual(try run("round([einwohner gemeinde].toNumber() / 1000)", row: row), "1085")
        XCTAssertEqual(try run("row.cells[\"Strasse\"].value", row: row), "Domplatz")
        // [x] ohne passende Spalte bleibt eine Liste
        XCTAssertEqual(try run("[value].length()", value: "a", row: row), "1")
        XCTAssertEqual(try run("cells[\"Fehlt\"].value", row: row), "FEHLER: Spalte „Fehlt“ gibt es nicht")
        let p = try GREL.parse("[Strasse] + cells[\"Hausnummer\"].value + cells.Ort.value", columns: Array(row.keys))
        XCTAssertEqual(p.referencedColumns, ["Strasse", "Hausnummer", "Ort"])
    }

    func testErrorsAndControl() throws {
        XCTAssertThrowsError(try GREL.parse("value.trim("))
        XCTAssertThrowsError(try GREL.parse("1 +"))
        XCTAssertThrowsError(try GREL.parse("\"offen"))
        XCTAssertThrowsError(try GREL.parse("/(/"))
        XCTAssertThrowsError(try GREL.parse("1 2"))
        XCTAssertEqual(try run("value.nope()"), "FEHLER: Unbekannte Funktion „nope“")
        XCTAssertEqual(try run("1 / 0"), "FEHLER: Division durch 0")
        XCTAssertEqual(try run("\"abc\".toNumber() + 1"), "FEHLER: „abc“ ist keine Zahl")
        XCTAssertEqual(try run("if(isError(value.toNumber()), \"?\", value)", value: "x"), "?")
        XCTAssertEqual(try run("trim()"), "FEHLER: trim erwartet 1 Argumente")
        // faule Auswertung: der Fehlerzweig wird nicht berechnet
        XCTAssertEqual(try run("if(true, 1, 1 / 0)"), "1")
        XCTAssertEqual(try run("false && (1 / 0)"), "false")
    }

    func testKeys() {
        XCTAssertEqual(TextKeys.cologne("Müller-Lüdenscheidt"), "65752682")
        XCTAssertEqual(TextKeys.cologne("Müller"), TextKeys.cologne("Miller"))
        XCTAssertEqual(TextKeys.soundex("Robert"), "R163")
        XCTAssertEqual(TextKeys.soundex("Tymczak"), "T522")
        XCTAssertEqual(TextKeys.soundex("Pfister"), "P236")
        XCTAssertEqual(TextKeys.fingerprint("  AWO KV Essen e.V. "), TextKeys.fingerprint("Essen AWO kv eV"))
    }

    func testEnglishLocaleOutput() throws {
        let en = GRELEvaluator(localeIdentifier: "en_US")
        let p = try GREL.parse("value.toNumber() * 2")
        XCTAssertEqual(en.output(en.evaluate(p, GRELContext(value: "1,234.5"))).text, "2469")
        XCTAssertEqual(en.output(en.evaluate(try GREL.parse("7 / 2"), GRELContext(value: ""))).text, "3.5")
    }
}

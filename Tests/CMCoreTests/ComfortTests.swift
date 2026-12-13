import XCTest
@testable import CMCore

/// Phase 6: fill series, cell detail JSON, conditional formatting.
final class ComfortTests: XCTestCase {
    private let en = NumberParser(localeIdentifier: "en_US")
    private let de = NumberParser(localeIdentifier: "de_DE")

    private func model(_ text: String) -> TableModel {
        let ts = TextSource(data: Data(text.utf8))
        var d = ts.sniffed
        d.localeIdentifier = "en_US"
        return TableModel(source: SourceTable(provider: ts.provider(for: d), fromRow: 1, hasHeader: true), dialect: d)
    }

    // MARK: Fill series

    func testNumberSeries() {
        XCTAssertEqual(FillSeries.continued(["1"], count: 3, numbers: en), ["2", "3", "4"])
        XCTAssertEqual(FillSeries.continued(["10", "20"], count: 2, numbers: en), ["30", "40"])
        XCTAssertEqual(FillSeries.continued(["5", "3"], count: 3, numbers: en), ["1", "-1", "-3"])
        XCTAssertEqual(FillSeries.continued(["0.5", "1.0"], count: 2, numbers: en), ["1.5", "2.0"])
        XCTAssertEqual(FillSeries.continued(["0,25"], count: 2, numbers: de), ["1,25", "2,25"])
        XCTAssertEqual(FillSeries.continued(["007"], count: 2, numbers: en), ["008", "009"])
        XCTAssertEqual(FillSeries.continued(["1", "1.5"], count: 1, numbers: en), ["2.0"])
    }

    func testDateSeries() {
        XCTAssertEqual(FillSeries.continued(["2026-12-30"], count: 3, numbers: en), ["2026-12-31", "2027-01-01", "2027-01-02"])
        XCTAssertEqual(FillSeries.continued(["2026-01-01", "2026-01-08"], count: 2, numbers: en), ["2026-01-15", "2026-01-22"])
        XCTAssertEqual(FillSeries.continued(["26.02.2026", "28.02.2026"], count: 1, numbers: de), ["02.03.2026"])
        // same day of month → months
        XCTAssertEqual(FillSeries.continued(["15.01.2026", "15.02.2026"], count: 2, numbers: de), ["15.03.2026", "15.04.2026"])
    }

    func testTextSeries() {
        XCTAssertEqual(FillSeries.continued(["Item 7"], count: 2, numbers: en), ["Item 8", "Item 9"])
        XCTAssertEqual(FillSeries.continued(["A-08", "A-10"], count: 2, numbers: en), ["A-12", "A-14"])
        XCTAssertEqual(FillSeries.continued(["red", "green"], count: 3, numbers: en), ["red", "green", "red"])
        XCTAssertEqual(FillSeries.continued(["45 %"], count: 2, numbers: en), ["45 %", "45 %"])
    }

    func testNumbering() {
        XCTAssertEqual(FillSeries.numbering(start: 1, step: 1, count: 3, numbers: en), ["1", "2", "3"])
        XCTAssertEqual(FillSeries.numbering(start: 8, step: 1, count: 3, width: 3, numbers: en), ["008", "009", "010"])
        XCTAssertEqual(FillSeries.numbering(start: 0, step: 0.5, count: 3, decimals: 1, numbers: de), ["0,0", "0,5", "1,0"])
    }

    // MARK: JSON

    func testPrettyJSON() {
        let s = #"{"z":1,"a":[true,null,{"k":"x\"y"}],"big":12345678901234567890,"e":{}}"#
        XCTAssertEqual(PrettyJSON.format(s), """
        {
          "z": 1,
          "a": [
            true,
            null,
            {
              "k": "x\\"y"
            }
          ],
          "big": 12345678901234567890,
          "e": {}
        }
        """)
        XCTAssertEqual(PrettyJSON.compact(PrettyJSON.format(s)!), s)
        XCTAssertNil(PrettyJSON.format("Köln"))
        XCTAssertNil(PrettyJSON.format("{broken"))
        XCTAssertNil(PrettyJSON.format("42"))
    }

    // MARK: Conditional formatting

    func testRules() {
        let rules = [
            FormatRule(column: 0, condition: .greater, value: "10", color: "#FF0000"),
            FormatRule(column: 0, condition: .contains, value: "KÖ", color: "#00FF00"),
            FormatRule(column: nil, condition: .empty, color: "#0000FF"),
            FormatRule(column: 2, condition: .equals, value: "yes", color: "#123456", wholeRow: true),
        ]
        let e = FormatEvaluator(rules: rules, numbers: en)
        let row = ["x", "y", "YES"]
        XCTAssertEqual(e.fill(column: 0, value: "11", rowValue: { row[$0] })?.color, "#FF0000")
        XCTAssertEqual(e.fill(column: 0, value: "Köln", rowValue: { row[$0] })?.color, "#00FF00")
        XCTAssertEqual(e.fill(column: 1, value: "", rowValue: { row[$0] })?.color, "#0000FF")
        // whole row: column 2 says yes → every cell of the row
        XCTAssertEqual(e.fill(column: 1, value: "z", rowValue: { row[$0] })?.color, "#123456")
        XCTAssertNil(e.fill(column: 1, value: "z", rowValue: { _ in "no" }))
        // invalid number/regex: rule ignored instead of matching everything
        let bad = FormatEvaluator(rules: [FormatRule(column: 0, condition: .less, value: "abc"),
                                          FormatRule(column: 0, condition: .matches, value: "(")], numbers: en)
        XCTAssertTrue(bad.isEmpty)
        let between = FormatRule(column: 0, condition: .between, value: "5", value2: "1")
        let b = FormatEvaluator(rules: [between], numbers: en)
        XCTAssertTrue(b.matches(between, "3"))
        XCTAssertFalse(b.matches(between, "6"))
    }

    func testRuleStats() {
        let m = model("Name,Amount\nAnna,10\nben,30\nBen,20\nCara,\n")
        let dup = FormatRule(column: 0, condition: .duplicate)
        let uni = FormatRule(column: 0, condition: .unique)
        let scale = FormatRule(column: 1, condition: .colorScale)
        let stats = FormatRuleStats.compute([dup, uni, scale], input: m.pipelineInput())
        XCTAssertEqual(stats[dup.id]?.repeated, ["ben"])
        XCTAssertEqual(stats[scale.id]?.min, 10)
        XCTAssertEqual(stats[scale.id]?.max, 30)
        let e = FormatEvaluator(rules: [dup, scale], numbers: en, stats: stats)
        XCTAssertTrue(e.matches(dup, "BEN"))
        XCTAssertFalse(e.matches(dup, "Anna"))
        XCTAssertEqual(e.fill(column: 1, value: "20", rowValue: { _ in "" })?.strength, 0.5)
        XCTAssertTrue(FormatEvaluator(rules: [uni], numbers: en, stats: stats).matches(uni, "Anna"))
        // without stats the rule waits (no flicker of wrong colors)
        XCTAssertTrue(FormatEvaluator(rules: [dup], numbers: en).isEmpty)
    }
}

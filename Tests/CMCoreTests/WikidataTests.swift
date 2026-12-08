import XCTest
@testable import CMCore

final class WikidataTests: XCTestCase {
    let berlin = WDCell(query: "Berlin", status: .matched, values: [.item("Q64", "Berlin")],
                        candidates: [WDValue(id: "Q64", label: "Berlin", desc: "Hauptstadt", score: 100),
                                     WDValue(id: "Q821244", label: "Berlin", desc: "Stadt in \"NH\"", score: 71.5)])

    // MARK: Zellformat

    func testEncodeIsStableAndCompact() {
        XCTAssertEqual(WDCell(status: .matched, values: [.item("Q64", "Berlin")]).encoded(),
                       #"{"wd":1,"s":"m","m":[{"id":"Q64","l":"Berlin"}]}"#)
        let s = berlin.encoded()
        XCTAssertTrue(s.hasPrefix(#"{"wd":1,"q":"Berlin","s":"m","m":"#))
        XCTAssertTrue(s.contains(#""sc":100}"#), s)
        XCTAssertTrue(s.contains(#""sc":71.5"#), s)
        XCTAssertTrue(s.contains(#"Stadt in \"NH\""#), s)
        XCTAssertEqual(WDCell.parse(s), berlin)
        XCTAssertEqual(WDCell.parse(s)?.encoded(), s)
        // Umlaute bleiben UTF-8
        XCTAssertTrue(WDCell(status: .matched, values: [.item("Q1", "Köln")]).encoded().contains("Köln"))
    }

    func testRoundTripAllValueKinds() {
        let v: [WDValue] = [
            WDValue(id: "Q133442", label: "Stadtstaat", rank: "p",
                    qualifiers: [WDQualifier(property: "P580", values: [WDValue(time: "+1990-10-03T00:00:00Z/11")]),
                                 WDQualifier(property: "P1082", values: [WDValue(amount: "12.5", unit: "Q11573", unitLabel: "Meter")])]),
            WDValue(text: "10115"),
            WDValue(text: "Berlin", lang: "de"),
            WDValue(lat: 52.52, lon: 13.405),
        ]
        let c = WDCell(property: "P31", status: .matched, values: v, more: true)
        let parsed = WDCell.parse(c.encoded())
        XCTAssertEqual(parsed, c)
        XCTAssertEqual(parsed?.displayText, "Stadtstaat · 10115 · Berlin · 52.52, 13.405")
    }

    func testTolerantParsing() {
        // von Hand: Leerzeichen, andere Reihenfolge, Zahl statt Text
        let hand = #"{ "s" : "c", "wd": 1, "c": [ {"l":"Frankfurt am Main","id":"Q1794","sc":"82"} ], "q":"Frankfurt" }"#
        let c = WDCell.parse(hand)
        XCTAssertNil(c, "beginnt nicht mit {\"wd\": — gilt nicht als Wikidata-Zelle")
        let ok = #"{"wd":1, "c": [ {"l":"Frankfurt am Main","id":"Q1794","sc":"82"} ], "q":"Frankfurt", "s":"c"}"#
        let p = WDCell.parse(ok)
        XCTAssertEqual(p?.status, .candidates)
        XCTAssertEqual(p?.candidates.first?.score, 82)
        XCTAssertEqual(p?.displayText, "Frankfurt am Main ?")
        XCTAssertNil(WDCell.parse(#"{"wd":1,"s":"m""#)) // kaputt
        XCTAssertFalse(WDCell.isCell("{\"w"))
        XCTAssertFalse(WDCell.isCell(""))
    }

    func testDisplayAndStatus() {
        XCTAssertEqual(berlin.displayText, "Berlin")
        XCTAssertEqual(WDCell(query: "Xyz", status: .none).displayText, "Xyz")
        XCTAssertEqual(WDCell(query: "Xyz", status: .pending).displayText, "Xyz")
        XCTAssertEqual(CellDisplay.text("plain"), "plain")
        XCTAssertEqual(CellDisplay.text(berlin.encoded()), "Berlin")
        for st in WDCell.Status.allCases {
            XCTAssertEqual(WDCell.quickStatus(WDCell(query: "x", status: st, values: [.item("Q1")]).encoded()), st)
        }
        XCTAssertNil(WDCell.quickStatus("Berlin"))
    }

    func testCompareKeyUsesIDs() {
        let a = WDCell(status: .matched, values: [.item("Q64", "Berlin")]).encoded()
        let b = WDCell(query: "berlin", status: .matched, values: [.item("Q64", "Berlin (Stadt)")]).encoded()
        XCTAssertEqual(CellDisplay.compareKey(a), CellDisplay.compareKey(b))
        XCTAssertNotEqual(CellDisplay.compareKey(a), CellDisplay.compareKey(WDCell(status: .matched, values: [.item("Q1055")]).encoded()))
    }

    func testIDsInText() {
        XCTAssertEqual(WDIDs.items(in: "https://www.wikidata.org/wiki/Q64"), ["Q64"])
        XCTAssertEqual(WDIDs.items(in: "Q64; wd:Q1055, Q64"), ["Q64", "Q1055"])
        XCTAssertEqual(WDIDs.items(in: "Q0 Q64x XQ5 Q12"), ["Q12"])
        XCTAssertTrue(WDIDs.isItemID("Q42"))
        XCTAssertFalse(WDIDs.isItemID("Q042"))
        XCTAssertTrue(WDIDs.isPropertyID("P31"))
    }

    func testTimeParsing() {
        XCTAssertEqual(WDTime.fromText("03.10.1990"), "+1990-10-03T00:00:00Z/11")
        XCTAssertEqual(WDTime.fromText("1990-10-03"), "+1990-10-03T00:00:00Z/11")
        XCTAssertEqual(WDTime.fromText("10.1990"), "+1990-10-00T00:00:00Z/10")
        XCTAssertEqual(WDTime.fromText("1990-10"), "+1990-10-00T00:00:00Z/10")
        XCTAssertEqual(WDTime.fromText("1237"), "+1237-00-00T00:00:00Z/9")
        XCTAssertEqual(WDTime.fromText("+1237-00-00T00:00:00Z/9"), "+1237-00-00T00:00:00Z/9")
        XCTAssertNil(WDTime.fromText("gestern"))
        XCTAssertNil(WDTime.fromText("32.13.2000"))
        XCTAssertEqual(WDTime.display("+1990-10-03T00:00:00Z/11"), "03.10.1990")
        XCTAssertEqual(WDTime.display("+1237-00-00T00:00:00Z/9"), "1237")
        XCTAssertEqual(WDTime.display("-0500-00-00T00:00:00Z/9"), "500 v. Chr.")
        var c = DateComponents()
        c.year = 2026; c.month = 12; c.day = 8; c.hour = 12
        c.timeZone = TimeZone(identifier: "UTC")
        XCTAssertEqual(WDTime.today(Calendar(identifier: .gregorian).date(from: c)!), "+2026-12-08T00:00:00Z/11")
    }

    // MARK: Pipeline

    func testSortAndDistinctUseLabels() {
        let cells = [
            WDCell(status: .matched, values: [.item("Q1055", "Hamburg")]).encoded(),
            WDCell(query: "aachen", status: .none).encoded(),
            WDCell(status: .matched, values: [.item("Q64", "Berlin")]).encoded(),
        ]
        let model = TableModel(source: SourceTable(provider: ArrayRowProvider(rows: [["Ort"]] + cells.map { [$0] }),
                                                   fromRow: 1, hasHeader: true), dialect: Dialect())
        model.sortKeys = [SortKey(column: 0, ascending: true)]
        let r = Pipeline.run(model.pipelineInput())!
        XCTAssertEqual(r.order, [1, 2, 0])
        let d = Pipeline.distinctValues(model.pipelineInput(), column: 0)!
        XCTAssertEqual(d.values.map(\.value), ["aachen", "Berlin", "Hamburg"])
        // Filter auf den angezeigten Wert
        var f = ColumnFilter()
        f.included = ["Berlin"]
        model.sortKeys = []
        model.filters = [0: f]
        XCTAssertEqual(Pipeline.run(model.pipelineInput())!.visible, [2])
        let st = Pipeline.wikidataStats(model.pipelineInput(), column: 0)
        XCTAssertEqual(st?.matched, 2)
        XCTAssertEqual(st?.none, 1)
    }

    func testDiffComparesIDs() {
        let a = TableSnapshot.from(rows: [["id", "Ort"], ["1", WDCell(status: .matched, values: [.item("Q64", "Berlin")]).encoded()]], hasHeader: true)
        let b = TableSnapshot.from(rows: [["id", "Ort"], ["1", WDCell(query: "x", status: .matched, values: [.item("Q64", "Berlin, Stadt")]).encoded()]], hasHeader: true)
        let cols = [DiffColumn(title: "Ort", a: 1, b: 1)]
        let r = TableDiff.compare(a: a, aRows: [0], b: b, bRows: [0], keys: [], columns: cols)!
        XCTAssertTrue(r.changed.isEmpty)
    }

    // MARK: QuickStatements

    func cell(_ s: WDCell.Status, _ ids: String...) -> String {
        WDCell(query: "x", status: s, values: ids.map { .item($0) }).encoded()
    }

    func testQuickStatements() {
        let rows: [[String: String]] = [
            ["Item": cell(.matched, "Q64"), "Land": "Q183", "Seit": "03.10.1990", "Quelle": "https://example.org/a", "Typ": cell(.matched, "Q515", "Q1549591")],
            ["Item": cell(.candidates), "Land": "Q183", "Seit": "", "Quelle": "", "Typ": ""],
            ["Item": WDCell(query: "Neuer Ort", status: .new).encoded(), "Name": "Neuer Ort", "Land": "Q183", "Seit": "1990", "Quelle": "", "Typ": ""],
            ["Item": WDCell(query: "Neuer Ort", status: .new).encoded(), "Name": "Neuer Ort", "Land": "Q183", "Seit": "1990", "Quelle": "", "Typ": cell(.matched, "Q515")],
            ["Item": cell(.matched, "Q1055"), "Land": "Q183", "Seit": "gestern", "Quelle": "", "Typ": ""],
            ["Item": "Hamburg", "Land": "Q183"],
        ]
        let schema = QSSchema(
            itemColumn: "Item",
            terms: [QSTerm(kind: .label, lang: "de", source: .column("Name")),
                    QSTerm(kind: .description, lang: "de", source: .constant("Ort"))],
            statements: [
                QSStatement(property: "P17", value: .column("Land"),
                            qualifiers: [QSSnak(property: "P580", value: .column("Seit"))],
                            references: [QSSnak(property: "P854", value: .column("Quelle")),
                                         QSSnak(property: "P813", value: .now)]),
                QSStatement(property: "P31", value: .column("Typ")),
            ])
        let types = ["P17": "wikibase-item", "P580": "time", "P854": "url", "P813": "time", "P31": "wikibase-item"]
        var c = DateComponents()
        c.year = 2026; c.month = 12; c.day = 8
        c.timeZone = TimeZone(identifier: "UTC")
        let today = Calendar(identifier: .gregorian).date(from: c)!
        let r = QSGenerator.generate(schema: schema, rows: Array(0..<Int32(rows.count)),
                                     value: { rows[Int($0)][$1] ?? (rows[Int($0)].isEmpty ? nil : "") },
                                     datatypes: types, numbers: NumberParser(dialect: Dialect()), today: today)
        let expected = """
        Q64\tP17\tQ183\tP580\t+1990-10-03T00:00:00Z/11\tS854\t"https://example.org/a"\tS813\t+2026-12-08T00:00:00Z/11
        Q64\tP31\tQ515
        Q64\tP31\tQ1549591
        Q1055\tP17\tQ183\tS813\t+2026-12-08T00:00:00Z/11
        CREATE
        LAST\tLde\t"Neuer Ort"
        LAST\tDde\t"Ort"
        LAST\tP17\tQ183\tP580\t+1990-00-00T00:00:00Z/9\tS813\t+2026-12-08T00:00:00Z/11
        LAST\tP31\tQ515

        """
        XCTAssertEqual(r.text, expected)
        XCTAssertEqual(r.items, 2)
        XCTAssertEqual(r.newItems, 1)
        XCTAssertEqual(r.skipped[.unconfirmed], [1])
        XCTAssertEqual(r.skipped[.invalidValue], [4])
        XCTAssertEqual(r.skipped[.noItem], [5])
        XCTAssertTrue(r.warnings.contains { $0.contains("gestern") }, "\(r.warnings)")
    }

    func testQSValueConversion() {
        let np = { var d = Dialect(); d.localeIdentifier = "de_DE"; return NumberParser(dialect: d) }()
        XCTAssertEqual(QSGenerator.convert("1.234,5", type: "quantity", lang: nil, numbers: np).values, ["1234.5"])
        XCTAssertEqual(QSGenerator.convert(WDCell(status: .matched, values: [WDValue(amount: "+12", unit: "Q11573")]).encoded(),
                                           type: "quantity", lang: nil, numbers: np).values, ["12U11573"])
        XCTAssertEqual(QSGenerator.convert("52.52, 13.405", type: "globe-coordinate", lang: nil, numbers: np).values, ["@52.52/13.405"])
        XCTAssertEqual(QSGenerator.convert("Berlin", type: "monolingualtext", lang: "de", numbers: np).values, [#"de:"Berlin""#])
        XCTAssertNotNil(QSGenerator.convert(#"5" Monitor"#, type: "string", lang: nil, numbers: np).error)
        XCTAssertNotNil(QSGenerator.convert(WDCell(query: "x", status: .candidates).encoded(), type: "wikibase-item", lang: nil, numbers: np).error)
        XCTAssertEqual(QSGenerator.convert("", type: "string", lang: nil, numbers: np).values, [])
    }

    func testSchemaCodable() throws {
        let s = QSSchema(itemColumn: "Ort (Wikidata)",
                         terms: [QSTerm(kind: .label, lang: "de", source: .column("Ort"))],
                         statements: [QSStatement(property: "P17", value: .constant("Q183"),
                                                  references: [QSSnak(property: "P813", value: .now)])])
        let data = try s.encoded()
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(json.contains("\"itemColumn\" : \"Ort (Wikidata)\""), json)
        XCTAssertFalse(json.contains("\"id\""), "UUIDs gehören nicht in die Datei")
        let back = try QSSchema.decode(data)
        XCTAssertEqual(back.itemColumn, s.itemColumn)
        XCTAssertEqual(back.statements.first?.references.first?.value.today, true)
        XCTAssertEqual(back.properties, ["P17", "P813"])
        XCTAssertEqual(back.columns, ["Ort (Wikidata)", "Ort"])
        XCTAssertEqual(QSSchema.sidecarURL(for: URL(fileURLWithPath: "/tmp/Orte.csv")).lastPathComponent, "Orte.wikidata.json")
    }
}

final class WikidataFacetTests: XCTestCase {
    func testFacetsFilterAndCount() {
        func c(_ s: WDCell.Status, _ score: Double?) -> String {
            WDCell(query: "x", status: s, values: s == .matched ? [.item("Q1")] : [],
                   candidates: score.map { [WDValue(id: "Q1", label: "A", score: $0)] } ?? []).encoded()
        }
        // Spalte 0: Urteil/Score; Spalte 1: zweite Wikidata-Spalte
        let rows: [[String]] = [
            ["A", "B"],
            [c(.matched, 100), c(.matched, 90)],
            [c(.candidates, 71), c(.none, nil)],
            [c(.none, nil), c(.matched, 100)],
            ["", c(.candidates, 50)],
            [c(.candidates, 40), c(.matched, 100)],
        ]
        let model = TableModel(source: SourceTable(provider: ArrayRowProvider(rows: rows), fromRow: 1, hasHeader: true), dialect: Dialect())
        XCTAssertEqual(WDCell.parse(c(.matched, 100))?.bestScore, 100)

        model.wdFacets = [0: WDFacet(judgments: [.candidates])]
        XCTAssertEqual(Pipeline.run(model.pipelineInput())!.visible, [1, 4])
        model.wdFacets = [0: WDFacet(judgments: [.candidates]), 1: WDFacet(judgments: [.matched])]
        XCTAssertEqual(Pipeline.run(model.pipelineInput())!.visible, [4])
        model.wdFacets = [0: WDFacet(scoreRange: 60...100, includeNoScore: false)]
        XCTAssertEqual(Pipeline.run(model.pipelineInput())!.visible, [0, 1])
        model.wdFacets = [0: WDFacet(judgments: [.blank])]
        XCTAssertEqual(Pipeline.run(model.pipelineInput())!.visible, [3])

        // Zählungen: Spalte 0 zählt über Zeilen, die die Facette von Spalte 1 erfüllen
        let counts = Pipeline.wikidataFacetCounts(model.pipelineInput(), columns: [0, 1],
                                                   facets: [1: WDFacet(judgments: [.matched])])!
        XCTAssertEqual(counts[0]?.judgments[.matched], 1)
        XCTAssertEqual(counts[0]?.judgments[.none], 1)
        XCTAssertEqual(counts[0]?.judgments[.candidates], 1)
        XCTAssertEqual(counts[0]?.judgments[.blank], nil)
        // Spalte 1 zählt alle Zeilen (ihre eigene Facette zählt nicht)
        XCTAssertEqual(counts[1]?.judgments.values.reduce(0, +), 5)
        XCTAssertEqual(counts[1]?.histogram[100], 2)
        XCTAssertEqual(counts[1]?.noScore, 1)
    }

    func testOnlyIfEmptyAndFixedItem() {
        func cell(_ id: String) -> String { WDCell(status: .matched, values: [.item(id)]).encoded() }
        let rows: [[String: String]] = [
            ["Item": cell("Q64"), "Land": "Q183"],
            ["Item": cell("Q1055"), "Land": "Q183"],
            ["Item": cell("Q1055"), "Land": "Q40"],
            ["Item": WDCell(query: "Neu", status: .new).encoded(), "Land": "Q183"],
        ]
        let schema = QSSchema(itemColumn: "Item", statements: [
            QSStatement(property: "P17", value: .column("Land"), onlyIfEmpty: true),
            QSStatement(property: "P31", value: .item("Q515", "Stadt")),
        ])
        XCTAssertEqual(schema.onlyIfEmptyProperties, ["P17"])
        let r = QSGenerator.generate(schema: schema, rows: [0, 1, 2, 3], value: { rows[Int($0)][$1] },
                                     datatypes: ["P17": "wikibase-item", "P31": "wikibase-item"],
                                     numbers: NumberParser(dialect: Dialect()),
                                     existing: ["Q64": ["P17"]])
        XCTAssertEqual(r.text, """
        Q64\tP31\tQ515
        Q1055\tP17\tQ183
        Q1055\tP31\tQ515
        CREATE
        LAST\tP17\tQ183
        LAST\tP31\tQ515

        """)
        // Q64 hat schon P17, Q1055 bekommt nur den ersten Wert
        XCTAssertEqual(r.alreadySet, 2)
        let data = try! schema.encoded()
        let back = try! QSSchema.decode(data)
        XCTAssertEqual(back.statements[0].onlyIfEmpty, true)
        XCTAssertEqual(back.statements[1].value.item, "Q515")
    }

    /// Referenz ohne Property (aus einem älteren Schema) darf kein „S“ ohne Nummer erzeugen.
    func testInvalidSnakIgnored() {
        let row = ["Item": WDCell(status: .matched, values: [.item("Q64")]).encoded(), "Url": "https://example.org/a"]
        let schema = QSSchema(itemColumn: "Item", statements: [
            QSStatement(property: "P17", value: .item("Q183"),
                        references: [QSSnak(property: "", value: .now),
                                     QSSnak(property: "P854", value: .column("Url")),
                                     QSSnak(property: "P813", value: .now)]),
            QSStatement(property: "", value: .constant("x")),
        ])
        var c = DateComponents()
        c.year = 2026; c.month = 12; c.day = 8
        c.timeZone = TimeZone(identifier: "UTC")
        // ohne Datentypen: „heute“ muss trotzdem ein Zeitpunkt sein
        let r = QSGenerator.generate(schema: schema, rows: [0], value: { _, t in row[t] }, datatypes: [:],
                                     numbers: NumberParser(dialect: Dialect()),
                                     today: Calendar(identifier: .gregorian).date(from: c)!)
        XCTAssertEqual(r.text, "Q64\tP17\tQ183\tS854\t\"https://example.org/a\"\tS813\t+2026-12-08T00:00:00Z/11\n")
        XCTAssertTrue(r.warnings.contains { $0.contains("Referenz ohne gültige Property") }, "\(r.warnings)")
        XCTAssertTrue(r.warnings.contains { $0.contains("Aussage ohne gültige Property") })
    }

    /// Maskierte Anführungszeichen („""“) in Feldern dürfen die Trennzeichen-Erkennung
    /// nicht stören — z. B. gesicherte Wikidata-Zellen (JSON) in einer Komma-CSV.
    func testSnifferWithEscapedQuotes() {
        let cell = WDCell(query: "Stiftung, Berlin", status: .new).encoded()
        var csv = "id,name,wd,note\n"
        for i in 0..<20 {
            let q = "\"" + cell.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            csv += "R\(i),Name \(i),\(q),\"Sonstiges im Bereich \"\"Bildung, Erziehung\"\"\"\n"
        }
        let d = DialectSniffer.sniff(raw: Data(csv.utf8) as NSData)
        XCTAssertTrue(d.comma)
        XCTAssertEqual(d.other, "")
        XCTAssertEqual(DialectSniffer.fieldCount(#"a,"x ""y, z"" w",b"#, sep: 0x2C, quote: 0x22), 3)
    }
}

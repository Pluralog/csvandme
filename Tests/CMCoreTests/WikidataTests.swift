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
        XCTAssertEqual(WDTime.display("+1990-10-03T00:00:00Z/11", locale: Locale(identifier: "de_DE")), "03.10.1990")
        XCTAssertEqual(WDTime.display("+1990-10-03T00:00:00Z/11", locale: Locale(identifier: "en_US")), "10/03/1990")
        XCTAssertEqual(WDTime.display("+1990-10-00T00:00:00Z/10", locale: Locale(identifier: "de_DE")), "Oktober 1990")
        XCTAssertEqual(WDTime.display("+1990-10-00T00:00:00Z/10", locale: Locale(identifier: "en_US")), "October 1990")
        XCTAssertEqual(WDTime.display("+1237-00-00T00:00:00Z/9"), "1237")
        XCTAssertEqual(WDTime.display("-0500-00-00T00:00:00Z/9"), "500 BCE")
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
        // filter on the displayed value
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
        // values without a QID are silently ignored for item properties
        for raw in [WDCell(query: "x", status: .candidates).encoded(), WDCell(query: "x", status: .none).encoded(),
                    WDCell(query: "x", status: .new).encoded(), "Berlin", "k. A."] {
            let c = QSGenerator.convert(raw, type: "wikibase-item", lang: nil, numbers: np)
            XCTAssertEqual(c.values, [], raw)
            XCTAssertNil(c.error, raw)
        }
        XCTAssertEqual(QSGenerator.convert("Q64", type: "wikibase-item", lang: nil, numbers: np).values, ["Q64"])
        XCTAssertEqual(QSGenerator.convert("", type: "string", lang: nil, numbers: np).values, [])
        // unit/currency for numbers without their own unit (e.g. donations P8093 in euros)
        XCTAssertEqual(QSGenerator.convert("1.500", type: "quantity", lang: nil, unit: "Q4916", numbers: np).values, ["1500U4916"])
        XCTAssertEqual(QSGenerator.convert(WDCell(status: .matched, values: [WDValue(amount: "+12", unit: "Q11573")]).encoded(),
                                           type: "quantity", lang: nil, unit: "Q4916", numbers: np).values, ["12U11573"])
        XCTAssertEqual(QSGenerator.convert(WDCell(status: .matched, values: [WDValue(amount: "7")]).encoded(),
                                           type: "quantity", lang: nil, unit: "Q4916", numbers: np).values, ["7U4916"])
    }

    func testQSUnitInSchema() throws {
        let np = { var d = Dialect(); d.localeIdentifier = "de_DE"; return NumberParser(dialect: d) }()
        var src = QSSource.column("Betrag")
        src.unit = "Q4916"
        src.unitLabel = "Euro"
        let st = QSStatement(property: "P8093", value: src,
                             qualifiers: [QSSnak(property: "P585", value: .constant("2025"))])
        let schema = QSSchema(itemColumn: "Item", statements: [st])
        let back = try QSSchema.decode(schema.encoded())
        XCTAssertEqual(back.statements.first?.value.unit, "Q4916")
        // switching the kind of value keeps language and unit
        XCTAssertEqual(src.keepingOptions.unit, "Q4916")
        XCTAssertNil(src.keepingOptions.column)

        let cells: [String: String] = ["Item": WDCell(query: "X", status: .matched, values: [WDValue(id: "Q42")]).encoded(), "Betrag": "2.500"]
        let r = QSGenerator.generate(schema: back, rows: [0], value: { _, c in cells[c] },
                                     datatypes: ["P8093": "quantity", "P585": "time"], numbers: np)
        XCTAssertTrue(r.text.hasPrefix("Q42\tP8093\t2500U4916\tP585\t"), r.text)
    }

    func testConstraintViolations() {
        let np = { var d = Dialect(); d.localeIdentifier = "de_DE"; return NumberParser(dialect: d) }()
        func item(_ q: String) -> String { WDCell(query: q, status: .matched, values: [WDValue(id: q)]).encoded() }
        let rows: [[String: String]] = [
            ["Item": item("Q1"), "Betrag": "100", "Jahr": "2024", "GND": "12345678", "Quelle": "https://a", "Stand": "2026"],
            ["Item": item("Q1"), "Betrag": "200", "Jahr": "2024", "GND": "1234", "Quelle": ""],      // 2nd value for 2024, format
            ["Item": item("Q2"), "Betrag": "2,5", "Jahr": "", "GND": "12345678", "Quelle": "https://b"], // ohne P585, GND doppelt
            ["Item": item("Q3"), "Betrag": "50", "Jahr": "2025", "GND": "1234", "Quelle": "https://c"],  // Ausnahme Q3
        ]
        var donation = WDConstraints()
        donation.unitType = "Q8142"
        donation.requiredQualifiers = ["P585"]
        donation.citationNeeded = true
        donation.singleValue = true
        donation.separators = ["P585"]
        donation.integer = true
        var gnd = WDConstraints()
        gnd.formats = ["[0-9]{8}"]
        gnd.distinctValues = true
        gnd.exceptions[.format] = ["Q3"]
        gnd.mandatory = [.format]
        var date = WDConstraints()
        date.scope = [.main, .qualifier]

        let schema = QSSchema(itemColumn: "Item", statements: [
            QSStatement(property: "P8093", value: .column("Betrag"),
                        qualifiers: [QSSnak(property: "P585", value: .column("Jahr"))],
                        references: [QSSnak(property: "P854", value: .column("Quelle")), QSSnak(property: "P585", value: .column("Stand"))]),
            QSStatement(property: "P227", value: .column("GND")),
        ])
        let r = QSGenerator.generate(schema: schema, rows: [0, 1, 2, 3], value: { rows[Int($0)][$1] },
                                     datatypes: ["P8093": "quantity", "P585": "time", "P854": "url", "P227": "external-id"],
                                     numbers: np, constraints: ["P8093": donation, "P227": gnd, "P585": date])
        func rowsOf(_ p: String, _ k: WDConstraintKind) -> [Int32] {
            r.violations.filter { $0.property == p && $0.kind == k }.flatMap(\.rows).sorted()
        }
        XCTAssertEqual(rowsOf("P8093", .units), [0, 1, 2, 3])
        XCTAssertEqual(rowsOf("P8093", .requiredQualifier), [2])
        XCTAssertEqual(rowsOf("P8093", .citationNeeded), [1])
        XCTAssertEqual(rowsOf("P8093", .singleValue), [0, 1])
        XCTAssertEqual(rowsOf("P8093", .integer), [2])
        XCTAssertEqual(rowsOf("P227", .format), [1])
        XCTAssertEqual(rowsOf("P227", .distinctValues), [0, 1, 2, 3]) // 12345678 on Q1/Q2, 1234 on Q1/Q3
        XCTAssertEqual(rowsOf("P585", .scope), [0]) // not intended as a reference
        XCTAssertTrue(r.violations.first { $0.kind == .format }?.mandatory == true)
        // violations are only warnings: all commands stay
        XCTAssertTrue(r.skipped.isEmpty, "\(r.skipped)")
        XCTAssertEqual(r.text.split(separator: "\n").filter { $0.contains("P227") }.count, 4)

        let hints = QSSchemaHints.hints(for: QSStatement(property: "P8093", value: .column("Betrag")),
                                        constraints: ["P8093": donation])
        XCTAssertEqual(hints, ["Mandatory qualifier P585 is missing", "Citation needed"])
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
        // column 0: judgment/score; column 1: second Wikidata column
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

        // counts: column 0 counts over rows that satisfy the facet of column 1
        let counts = Pipeline.wikidataFacetCounts(model.pipelineInput(), columns: [0, 1],
                                                   facets: [1: WDFacet(judgments: [.matched])])!
        XCTAssertEqual(counts[0]?.judgments[.matched], 1)
        XCTAssertEqual(counts[0]?.judgments[.none], 1)
        XCTAssertEqual(counts[0]?.judgments[.candidates], 1)
        XCTAssertEqual(counts[0]?.judgments[.blank], nil)
        // column 1 counts all rows (its own facet doesn't count)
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
        // Q64 already has P17, Q1055 only gets the first value
        XCTAssertEqual(r.alreadySet, 2)
        let data = try! schema.encoded()
        let back = try! QSSchema.decode(data)
        XCTAssertEqual(back.statements[0].onlyIfEmpty, true)
        XCTAssertEqual(back.statements[1].value.item, "Q515")
    }

    /// “Only if no value” per qualifier value: donations 2024 despite an existing value for 2023.
    func testOnlyIfEmptyDistinctQualifier() {
        func cell(_ id: String) -> String { WDCell(status: .matched, values: [.item(id)]).encoded() }
        let rows: [[String: String]] = [
            ["Item": cell("Q1"), "Betrag": "100", "Jahr": "2024"],   // Wikidata has only 2023 → write
            ["Item": cell("Q2"), "Betrag": "200", "Jahr": "2024"],   // Wikidata has 2024 (day precision) → don't
            ["Item": cell("Q3"), "Betrag": "300", "Jahr": "2024"],   // Wikidata only without a year → write
            ["Item": cell("Q1"), "Betrag": "150", "Jahr": "2024"],   // already 2024 in this run → don't
            ["Item": cell("Q1"), "Betrag": "90", "Jahr": "2022"],    // anderes Jahr → schreiben
            ["Item": cell("Q3"), "Betrag": "50", "Jahr": ""],        // without a year, Wikidata has one without → don't
        ]
        let schema = QSSchema(itemColumn: "Item", statements: [
            QSStatement(property: "P8093", value: .column("Betrag"),
                        qualifiers: [QSSnak(property: "P585", value: .column("Jahr"))],
                        onlyIfEmpty: true, distinctQualifiers: ["P585", "P999999"]),
        ])
        XCTAssertEqual(schema.statements[0].effectiveDistinctQualifiers, ["P585"])
        XCTAssertEqual(schema.onlyIfEmptyProperties, [])
        XCTAssertEqual(schema.onlyIfEmptyQualified, ["P8093": ["P585"]])
        let y2023 = WDTime.Parts(year: 2023, month: 1, day: 1, precision: 9)
        let d2024 = WDTime.Parts(year: 2024, month: 6, day: 30, precision: 11)
        let existing: [String: [String: [QSQualifierValues]]] = [
            "Q1": ["P8093": [["P585": [.time(y2023)]]]],
            "Q2": ["P8093": [["P585": [.time(y2023)]], ["P585": [.time(d2024)]]]],
            "Q3": ["P8093": [[:]]],
        ]
        let r = QSGenerator.generate(schema: schema, rows: [0, 1, 2, 3, 4, 5], value: { rows[Int($0)][$1] },
                                     datatypes: ["P8093": "quantity", "P585": "time"],
                                     numbers: NumberParser(dialect: Dialect()),
                                     existingQualified: existing)
        XCTAssertEqual(r.text, """
        Q1\tP8093\t100\tP585\t+2024-00-00T00:00:00Z/9
        Q3\tP8093\t300\tP585\t+2024-00-00T00:00:00Z/9
        Q1\tP8093\t90\tP585\t+2022-00-00T00:00:00Z/9

        """)
        XCTAssertEqual(r.alreadySet, 3)
        let back = try! QSSchema.decode(try! schema.encoded())
        XCTAssertEqual(back.statements[0].distinctQualifiers, ["P585", "P999999"])
        // without distinguishing, the field is not written (old sidecars stay byte-identical)
        let plain = QSSchema(itemColumn: "Item", statements: [QSStatement(property: "P17", value: .column("Land"))])
        XCTAssertFalse(String(decoding: try! plain.encoded(), as: UTF8.self).contains("distinctQualifiers"))
    }

    /// Fixed text as a reference (title P1476 = monolingual text) needs a language.
    func testConstantMonolingualReference() {
        let rows: [[String: String]] = [["Item": WDCell(status: .matched, values: [.item("Q1")]).encoded()]]
        func run(_ lang: String?) -> QSGenerator.Result {
            let schema = QSSchema(itemColumn: "Item", statements: [
                QSStatement(property: "P31", value: .item("Q5"),
                            references: [QSSnak(property: "P1476", value: QSSource(constant: "Spendenbericht 2026", lang: lang))]),
            ])
            return QSGenerator.generate(schema: schema, rows: [0], value: { rows[Int($0)][$1] },
                                        datatypes: ["P31": "wikibase-item", "P1476": "monolingualtext"],
                                        numbers: NumberParser(dialect: Dialect()))
        }
        XCTAssertEqual(run("en").text, "Q1\tP31\tQ5\tS1476\ten:\"Spendenbericht 2026\"\n")
        XCTAssertEqual(run(nil).text, "Q1\tP31\tQ5\tS1476\t\(QSGenerator.defaultLanguage):\"Spendenbericht 2026\"\n")
        let missing = run("")
        XCTAssertEqual(missing.text, "Q1\tP31\tQ5\n")
        XCTAssertEqual(missing.skipped[.invalidValue], [0])
        XCTAssertTrue(missing.warnings.contains { $0.contains("Language for “Spendenbericht 2026” is missing") })
        XCTAssertFalse(run("Deutsch").warnings.isEmpty)
        XCTAssertTrue(QSGenerator.isLanguageCode("de-ch"))
        XCTAssertTrue(QSGenerator.isLanguageCode("be-tarask"))
        XCTAssertFalse(QSGenerator.isLanguageCode("1de"))
    }

    func testMatchValues() {
        XCTAssertEqual(QSMatchValue.fromQS("Q5"), .entity("Q5"))
        XCTAssertEqual(QSMatchValue.fromQS("\"abc\""), .text("abc"))
        XCTAssertEqual(QSMatchValue.fromQS("de:\"Hallo\""), .monolingual(lang: "de", text: "Hallo"))
        XCTAssertEqual(QSMatchValue.fromQS("12.5U11573"), .number(12.5))
        XCTAssertEqual(QSMatchValue.fromQS("-3"), .number(-3))
        XCTAssertEqual(QSMatchValue.fromQS("@52.5/13.4"), .coordinate(lat: 52.5, lon: 13.4))
        XCTAssertEqual(QSMatchValue.fromQS("+2024-05-00T00:00:00Z/10"),
                       .time(WDTime.Parts(year: 2024, month: 5, day: 0, precision: 10)))
        let may = QSMatchValue.fromQS("+2024-05-00T00:00:00Z/10")
        XCTAssertTrue(may.matches(.time(WDTime.Parts(year: 2024, month: 5, day: 17, precision: 11))))
        XCTAssertFalse(may.matches(.time(WDTime.Parts(year: 2024, month: 6, day: 1, precision: 11))))
        XCTAssertTrue(QSMatchValue.fromQS("+2024-00-00T00:00:00Z/9").matches(.time(WDTime.Parts(year: 2020, month: 1, day: 1, precision: 8))))
        XCTAssertTrue(QSMatchValue.number(100).matches(.number(100.0000000001)))
        XCTAssertFalse(QSMatchValue.entity("Q5").matches(.text("Q5")))
    }

    /// A reference without a property (from an older schema) must not produce an “S” without a
    /// number.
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
        // without datatypes: “today” must still be a point in time
        let r = QSGenerator.generate(schema: schema, rows: [0], value: { _, t in row[t] }, datatypes: [:],
                                     numbers: NumberParser(dialect: Dialect()),
                                     today: Calendar(identifier: .gregorian).date(from: c)!)
        XCTAssertEqual(r.text, "Q64\tP17\tQ183\tS854\t\"https://example.org/a\"\tS813\t+2026-12-08T00:00:00Z/11\n")
        XCTAssertTrue(r.warnings.contains { $0.contains("reference without a valid property") }, "\(r.warnings)")
        XCTAssertTrue(r.warnings.contains { $0.contains("Statement without a valid property") })
    }

    /// Escaped quotes (“""”) inside fields must not disturb the separator detection — e.g.
    /// saved Wikidata cells (JSON) in a comma CSV.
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

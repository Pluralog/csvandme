import XCTest
import CMCore
@testable import CMWikidata

/// Service responses from recorded fixtures — without network.
final class ParsingTests: XCTestCase {
    func fixture(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    func testReconcileResponse() throws {
        let r = try ReconciLinkService.parseReconcile(fixture("reconcile"), count: 3)
        XCTAssertEqual(r.count, 3)
        XCTAssertEqual(r[0].first?.id, "Q64")
        XCTAssertEqual(r[0].first?.match, true)
        XCTAssertEqual(r[0].first?.score, 100)
        XCTAssertTrue(r[0].first!.types.contains { $0.id == "Q133442" })
        // duplicate types are merged
        XCTAssertEqual(Set(r[0].first!.types.map(\.id)).count, r[0].first!.types.count)
        XCTAssertEqual(r[1].prefix(2).map(\.id), ["Q1794", "Q4024"])
        XCTAssertTrue(r[2].isEmpty || r[2].allSatisfy { !$0.match })

        let berlin = Reconciler.cell(query: "Berlin", parts: [r[0]], autoMatch: .service)
        XCTAssertEqual(berlin.status, .matched)
        XCTAssertEqual(berlin.ids, ["Q64"])
        XCTAssertLessThanOrEqual(berlin.candidates.count, WDCell.maxCandidates)
        let frankfurt = Reconciler.cell(query: "Frankfurt", parts: [r[1]], autoMatch: .service)
        XCTAssertEqual(frankfurt.status, .candidates)
        XCTAssertEqual(frankfurt.displayText, "Frankfurt am Main ?")
        // equal score → scoreGap doesn't confirm either
        XCTAssertEqual(Reconciler.cell(query: "Frankfurt", parts: [r[1]], autoMatch: .scoreGap).status, .candidates)
        XCTAssertEqual(Reconciler.cell(query: "Berlin", parts: [r[0]], autoMatch: .never).status, .candidates)
        XCTAssertEqual(Reconciler.cell(query: "x", parts: [[]], autoMatch: .service).status, .none)
        XCTAssertEqual(Reconciler.cell(query: "x", parts: [nil], autoMatch: .service).status, .pending)
        // two parts: one confirmed, one open
        let both = Reconciler.cell(query: "Berlin; Frankfurt", parts: [r[0], r[1]], autoMatch: .service)
        XCTAssertEqual(both.status, .candidates)
        XCTAssertEqual(both.ids, ["Q64"])
        XCTAssertEqual(both.candidates.first?.id, "Q1794")
        // cell survives encoding
        XCTAssertEqual(WDCell.parse(berlin.encoded()), berlin)
    }

    func testSuggestResponse() throws {
        let s = try ReconciLinkService.parseSuggest(fixture("suggest-type"))
        XCTAssertEqual(s.first?.id, "Q515")
        XCTAssertEqual(s.first?.name, "Stadt")
    }

    func testClaims() throws {
        let ents = try WikidataAPI.parseEntities(fixture("wbgetentities-Q64"))
        let q64 = try XCTUnwrap(ents["Q64"])
        XCTAssertEqual(WikidataAPI.terms(q64, languages: ["de", "en"]).label, "Berlin")

        let all = WDClaims.values(q64, property: "P31", rank: .all, qualifiers: .all)
        XCTAssertGreaterThan(all.values.count, 3)
        XCTAssertTrue(all.values.allSatisfy { $0.id?.hasPrefix("Q") == true })
        let best = WDClaims.values(q64, property: "P31", rank: .best, qualifiers: .none)
        XCTAssertLessThanOrEqual(best.values.count, all.values.count)
        XCTAssertTrue(best.values.allSatisfy { $0.qualifiers.isEmpty && $0.rank != "d" })

        // population: many values with point in time (P585) → cap
        let pop = WDClaims.values(q64, property: "P1082", rank: .all, qualifiers: .only(["P585"]), limit: 10)
        XCTAssertTrue(pop.more)
        XCTAssertEqual(pop.values.count, 10)
        XCTAssertNotNil(pop.values.first?.amount)
        XCTAssertFalse(pop.values.first!.amount!.hasPrefix("+"))
        XCTAssertTrue(pop.values.contains { $0.qualifiers.first?.property == "P585" && $0.qualifiers.first?.values.first?.time != nil })

        let coord = WDClaims.values(q64, property: "P625", rank: .best, qualifiers: .none)
        XCTAssertEqual(coord.values.first?.lat ?? 0, 52.5, accuracy: 0.2)
        let name = WDClaims.values(q64, property: "P1448", rank: .best, qualifiers: .none)
        XCTAssertNotNil(name.values.first?.lang)

        let labeled = WDClaims.fillLabels(best.values, ["Q515": .init(label: "Stadt", description: nil)])
        let cell = WDCell(property: "P31", status: .matched, values: labeled)
        XCTAssertEqual(WDCell.parse(cell.encoded()), cell)
        XCTAssertTrue(WDClaims.referencedIDs(pop.values).isEmpty == false || pop.values.allSatisfy { $0.unit == nil })
    }

    func testConstraints() throws {
        func item(_ id: String) -> [String: Any] {
            ["snaktype": "value", "datavalue": ["type": "wikibase-entityid", "value": ["id": id]]]
        }
        func prop(_ id: String) -> [String: Any] { item(id) }
        func str(_ s: String) -> [String: Any] { ["snaktype": "value", "datavalue": ["type": "string", "value": s]] }
        func qty(_ a: String) -> [String: Any] {
            ["snaktype": "value", "datavalue": ["type": "quantity", "value": ["amount": a, "unit": "1"]]]
        }
        let novalue: [String: Any] = ["snaktype": "novalue"]
        func constraint(_ type: String, _ q: [String: [[String: Any]]], rank: String = "normal") -> [String: Any] {
            ["mainsnak": item(type), "rank": rank, "qualifiers": q]
        }
        // like P8093 donations: type of unit currency, mandatory qualifier P585, reference, one
        // value per P585
        let donations: WikidataAPI.Entity = ["claims": [
            "P2876": [["mainsnak": item("Q8142"), "rank": "normal"]],
            "P2302": [
                constraint("Q21510856", ["P2306": [prop("P585")]]),
                constraint("Q54554025", [:]),
                constraint("Q19474404", ["P4155": [prop("P585")]]),
                constraint("Q53869507", ["P5314": [item("Q54828448"), item("Q54828449")], "P2316": [item("Q62026391")]]),
                constraint("Q21502838", ["P2306": [prop("P31")]]), // conflicts with: not checkable → ignored
            ],
        ]]
        let d = WikidataAPI.constraints(donations)
        XCTAssertTrue(d.requiresUnit)
        XCTAssertTrue(d.isCurrency)
        XCTAssertEqual(d.units, [])
        XCTAssertEqual(d.requiredQualifiers, ["P585"])
        XCTAssertTrue(d.citationNeeded)
        XCTAssertTrue(d.singleValue)
        XCTAssertEqual(d.separators, ["P585"])
        XCTAssertEqual(d.scope, [.main, .qualifier])
        XCTAssertFalse(d.mandatory.contains(.scope))

        let other: WikidataAPI.Entity = ["claims": ["P2302": [
            constraint("Q21514353", ["P2305": [item("Q11573"), novalue]]),
            constraint("Q21502404", ["P1793": [str("[0-9]{8}")], "P2316": [item("Q21502408")], "P2303": [item("Q42")]]),
            constraint("Q21510860", ["P2313": [qty("+0")], "P2312": [qty("+100")]]),
            constraint("Q21510851", ["P2306": [novalue]]),
            constraint("Q21502410", [:], rank: "deprecated"),
        ]]]
        let o = WikidataAPI.constraints(other)
        XCTAssertEqual(o.units, ["Q11573"])
        XCTAssertFalse(o.requiresUnit)
        XCTAssertEqual(o.formats, ["[0-9]{8}"])
        XCTAssertTrue(o.mandatory.contains(.format))
        XCTAssertEqual(o.exceptions[.format], ["Q42"])
        XCTAssertEqual(o.minQuantity, 0)
        XCTAssertEqual(o.maxQuantity, 100)
        XCTAssertEqual(o.allowedQualifiers, [])
        XCTAssertFalse(o.distinctValues) // veraltet
        XCTAssertTrue(WikidataAPI.constraints(["claims": [:]]).isEmpty)

        // Codable (Platten-Cache)
        let back = try JSONDecoder().decode(WDConstraints.self, from: JSONEncoder().encode(o))
        XCTAssertEqual(back, o)
    }

    func testMaxlagDetection() {
        XCTAssertTrue(WDHTTP.isMaxlag(Data(#"{"error":{"code":"maxlag","info":"Waiting"}}"#.utf8)))
        XCTAssertFalse(WDHTTP.isMaxlag(Data(#"{"entities":{}}"#.utf8)))
    }

    func testUserAgentHasContact() {
        XCTAssertTrue(WikidataConfig.userAgent.contains("(https://cividata.org)"))
        XCTAssertEqual(WikidataConfig.languages("de"), ["de", "en", "mul"])
        XCTAssertEqual(ReconciLinkService(endpoint: "https://example.org/", language: "de").apiURL.absoluteString,
                       "https://example.org/de/api")
    }
}

final class QuickReconTests: XCTestCase {
    func testDomainNormalization() {
        XCTAssertEqual(QuickRecon.domain("https://www.Example.org/de/?x=1"), "example.org")
        XCTAssertEqual(QuickRecon.domain("example.org"), "example.org")
        XCTAssertEqual(QuickRecon.domain("http://user@sub.example.org:8080/"), "sub.example.org")
        XCTAssertNil(QuickRecon.domain("kein Link"))
        XCTAssertNil(QuickRecon.domain("<script>"))
        XCTAssertEqual(QuickRecon.urlVariants("a.org").count, 8)
        XCTAssertEqual(QuickRecon.key("  R001 ", mode: .exact), "R001")
    }

    func testQueryEscapes() {
        let q = QuickRecon.query(property: "P2657", keys: [#"a"b\c"#], mode: .exact, languages: ["de", "en"])
        XCTAssertTrue(q.contains(#""a\"b\\c""#), q)
        XCTAssertTrue(q.contains("wdt:P2657"))
        XCTAssertTrue(q.contains("\"de,en\""))
        let d = QuickRecon.query(property: "P856", keys: ["a.org"], mode: .domain, languages: ["de"])
        XCTAssertTrue(d.contains("<https://www.a.org/>"))
    }

    func testParseAndCells() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "sparql-website", withExtension: "json", subdirectory: "Fixtures"))
        let found = try QuickRecon.parse(Data(contentsOf: url), mode: .domain)
        XCTAssertEqual(found["cartercenter.org"]?.first?.id, "Q118483")
        XCTAssertEqual(found["cartercenter.org"]?.first?.name, "Carter Center")

        let one = QuickRecon.cell(query: "https://www.cartercenter.org", items: found["cartercenter.org"])
        XCTAssertEqual(one.status, .matched)
        XCTAssertEqual(one.ids, ["Q118483"])
        XCTAssertEqual(one.bestScore, 100)
        XCTAssertEqual(QuickRecon.cell(query: "x", items: []).status, .none)
        XCTAssertEqual(QuickRecon.cell(query: "x", items: nil).status, .pending)
        let two = QuickRecon.cell(query: "x", items: [WDEntityRef(id: "Q1", name: "A"), WDEntityRef(id: "Q2", name: "B")])
        XCTAssertEqual(two.status, .candidates)
        XCTAssertEqual(two.candidates.count, 2)
        XCTAssertTrue(two.values.isEmpty)
    }
}

final class ExistingTests: XCTestCase {
    func testQueryAndParse() throws {
        let q = WDExisting.query(items: ["Q64", "Q1055"], properties: ["P17"])
        XCTAssertTrue(q.contains("wd:Q64 wd:Q1055"))
        XCTAssertTrue(q.contains("p:P17"))
        let json = #"{"results":{"bindings":[{"item":{"type":"uri","value":"http://www.wikidata.org/entity/Q64"},"prop":{"type":"uri","value":"http://www.wikidata.org/prop/P17"}}]}}"#
        XCTAssertEqual(try WDExisting.parse(Data(json.utf8)), ["Q64": ["P17"]])
    }

    func testQualifiedQueryAndParse() throws {
        let q = WDExisting.qualifiedQuery(items: ["Q1"], property: "P8093", qualifiers: ["P585", "P518"])
        XCTAssertTrue(q.contains("?item p:P8093 ?st"))
        XCTAssertTrue(q.contains(#"("P585" pq:P585 pqv:P585) ("P518" pq:P518 pqv:P518)"#))
        let e = "http://www.wikidata.org/entity/"
        let json = """
        {"results":{"bindings":[
          {"item":{"type":"uri","value":"\(e)Q1"},"st":{"type":"uri","value":"\(e)statement/Q1-a"},
           "qual":{"type":"literal","value":"P585"},
           "v":{"datatype":"http://www.w3.org/2001/XMLSchema#dateTime","type":"literal","value":"2023-01-01T00:00:00Z"},
           "prec":{"datatype":"http://www.w3.org/2001/XMLSchema#integer","type":"literal","value":"9"}},
          {"item":{"type":"uri","value":"\(e)Q1"},"st":{"type":"uri","value":"\(e)statement/Q1-a"},
           "qual":{"type":"literal","value":"P518"},"v":{"type":"uri","value":"\(e)Q42"}},
          {"item":{"type":"uri","value":"\(e)Q1"},"st":{"type":"uri","value":"\(e)statement/Q1-b"}},
          {"item":{"type":"uri","value":"\(e)Q2"},"st":{"type":"uri","value":"\(e)statement/Q2-a"},
           "qual":{"type":"literal","value":"P1"},"v":{"xml:lang":"de","type":"literal","value":"Hallo"}},
          {"item":{"type":"uri","value":"\(e)Q2"},"st":{"type":"uri","value":"\(e)statement/Q2-b"},
           "qual":{"type":"literal","value":"P2"},"v":{"datatype":"http://www.w3.org/2001/XMLSchema#decimal","type":"literal","value":"+12.5"}},
          {"item":{"type":"uri","value":"\(e)Q2"},"st":{"type":"uri","value":"\(e)statement/Q2-c"},
           "qual":{"type":"literal","value":"P625"},"v":{"datatype":"http://www.opengis.net/ont/geosparql#wktLiteral","type":"literal","value":"Point(13.4 52.5)"}}
        ]}}
        """
        let r = try WDExisting.parseQualified(Data(json.utf8))
        XCTAssertEqual(r["Q1"]?.count, 2)
        XCTAssertEqual(r["Q1"]?[0]["P585"], [.time(WDTime.Parts(year: 2023, month: 1, day: 1, precision: 9))])
        XCTAssertEqual(r["Q1"]?[0]["P518"], [.entity("Q42")])
        XCTAssertEqual(r["Q1"]?[1], [:])
        XCTAssertEqual(r["Q2"]?[0]["P1"], [.monolingual(lang: "de", text: "Hallo")])
        XCTAssertEqual(r["Q2"]?[1]["P2"], [.number(12.5)])
        XCTAssertEqual(r["Q2"]?[2]["P625"], [.coordinate(lat: 52.5, lon: 13.4)])
    }
}

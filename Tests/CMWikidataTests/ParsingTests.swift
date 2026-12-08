import XCTest
import CMCore
@testable import CMWikidata

/// Antworten der Dienste anhand aufgezeichneter Fixtures — ohne Netz.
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
        // doppelte Typen werden zusammengefasst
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
        // gleicher Score → auch scoreGap bestätigt nicht
        XCTAssertEqual(Reconciler.cell(query: "Frankfurt", parts: [r[1]], autoMatch: .scoreGap).status, .candidates)
        XCTAssertEqual(Reconciler.cell(query: "Berlin", parts: [r[0]], autoMatch: .never).status, .candidates)
        XCTAssertEqual(Reconciler.cell(query: "x", parts: [[]], autoMatch: .service).status, .none)
        XCTAssertEqual(Reconciler.cell(query: "x", parts: [nil], autoMatch: .service).status, .pending)
        // zwei Teile: einer bestätigt, einer offen
        let both = Reconciler.cell(query: "Berlin; Frankfurt", parts: [r[0], r[1]], autoMatch: .service)
        XCTAssertEqual(both.status, .candidates)
        XCTAssertEqual(both.ids, ["Q64"])
        XCTAssertEqual(both.candidates.first?.id, "Q1794")
        // Zelle übersteht Kodieren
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

        // Einwohnerzahl: viele Werte mit Zeitpunkt (P585) → Obergrenze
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
}

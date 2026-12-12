import XCTest
import CMCore
@testable import CMWikidata

/// Against the real services — only with CSVANDME_LIVE=1 (skipped otherwise).
final class LiveTests: XCTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CSVANDME_LIVE"] == "1", "nur mit CSVANDME_LIVE=1")
    }

    func testReconcileAndExtend() async throws {
        let service = ReconciLinkService()
        let queries = [ReconQuery(query: "Berlin", type: "Q515"),
                       ReconQuery(query: "Köln", properties: [ReconProperty(pid: "P17", value: "Q183")]),
                       ReconQuery(query: "A+B & C/D")]
        let box = LockBox()
        try await Reconciler.run(queries, service: service, parallel: 2, batchSize: 2) { b, r, e in
            box.add(b, r, e)
        }
        XCTAssertNil(box.error)
        XCTAssertEqual(box.results[queries[0]]?.first?.id, "Q64")
        XCTAssertEqual(box.results[queries[1]]?.first?.id, "Q365")
        XCTAssertNotNil(box.results[queries[2]])

        let types = try await service.suggest(.type, prefix: "Mensch")
        XCTAssertTrue(types.contains { $0.id == "Q5" })

        let ext = try await WDExtender.fetch(ids: ["Q64", "Q365"], properties: ["P31", "P1082"], rank: .best,
                                             qualifiers: .only(["P585"]), languages: ["de", "en", "mul"]) { _ in }
        XCTAssertFalse(ext.values["Q64"]?["P31"]?.values.isEmpty ?? true)
        XCTAssertNotNil(ext.values["Q64"]?["P31"]?.values.first?.label)
        XCTAssertEqual(ext.propertyLabels["P1082"], "Einwohnerzahl")
        let dt = try await WikidataAPI.datatypes(["P17", "P580", "P1082", "P625"])
        XCTAssertEqual(dt, ["P17": "wikibase-item", "P580": "time", "P1082": "quantity", "P625": "globe-coordinate"])
    }
}

extension LiveTests {
    func testQuickReconByDomain() async throws {
        let found = LockedFound()
        try await QuickRecon.run(property: "P856", keys: ["cartercenter.org", "gibt-es-sicher-nicht-xyz.org"], mode: .domain,
                                 languages: ["de", "en"]) { _, r, e in found.add(r, e) }
        XCTAssertNil(found.error)
        XCTAssertEqual(found.items["cartercenter.org"]?.first?.id, "Q118483")
        XCTAssertEqual(found.items["gibt-es-sicher-nicht-xyz.org"]?.count, 0)
    }
}

extension LiveTests {
    func testPropertyConstraints() async throws {
        let c = try await WikidataAPI.constraints(["P8093", "P227", "P31"])
        let donations = try XCTUnwrap(c["P8093"])
        XCTAssertTrue(donations.isCurrency)
        XCTAssertTrue(donations.requiresUnit)
        XCTAssertTrue(donations.requiredQualifiers.contains("P585"))
        XCTAssertTrue(donations.singleValue)
        XCTAssertFalse(try XCTUnwrap(c["P227"]).formats.isEmpty)
    }

    func testExistingValues() async throws {
        let ex = try await WDExisting.fetch(items: ["Q64", "Q1055"], properties: ["P17", "P1"])
        XCTAssertEqual(ex["Q64"], ["P17"])
        XCTAssertEqual(ex["Q1055"], ["P17"])
    }

    /// Q100151628 has donations (P8093) with point in time (P585) for several years at year
    /// precision.
    func testExistingQualifiedValues() async throws {
        let ex = try await WDExisting.fetchQualified(items: ["Q100151628"], qualified: ["P8093": ["P585"]])
        let sts = try XCTUnwrap(ex["Q100151628"]?["P8093"])
        let y2022 = QSMatchValue.fromQS("+2022-00-00T00:00:00Z/9")
        XCTAssertTrue(sts.contains { $0["P585"]?.contains { $0.matches(y2022) } == true })
    }
}

final class LockedFound: @unchecked Sendable {
    private let lock = NSLock()
    var items: [String: [WDEntityRef]] = [:]
    var error: Error?
    func add(_ r: [String: [WDEntityRef]]?, _ e: Error?) {
        lock.lock(); defer { lock.unlock() }
        if let r { items.merge(r) { a, _ in a } }
        if let e { error = e }
    }
}

final class LockBox: @unchecked Sendable {
    private let lock = NSLock()
    var results: [ReconQuery: [ReconCandidate]] = [:]
    var error: Error?
    func add(_ b: [ReconQuery], _ r: [[ReconCandidate]]?, _ e: Error?) {
        lock.lock(); defer { lock.unlock() }
        if let r { for (q, c) in zip(b, r) { results[q] = c } }
        if let e { error = e }
    }
}

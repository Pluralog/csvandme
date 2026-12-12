import CMCore
import Foundation

/// Eine Abgleichsanfrage (W3C Reconciliation API).
public struct ReconQuery: Hashable, Sendable {
    public var query: String
    public var type: String?
    public var properties: [ReconProperty]
    public var limit: Int

    public init(query: String, type: String? = nil, properties: [ReconProperty] = [], limit: Int = WDCell.maxCandidates) {
        self.query = query
        self.type = type
        self.properties = properties
        self.limit = limit
    }

    var json: [String: Any] {
        var o: [String: Any] = ["query": query, "limit": limit]
        if let type {
            o["type"] = type
            o["type_strict"] = "should"
        }
        if !properties.isEmpty { o["properties"] = properties.map { ["pid": $0.pid, "v": $0.value] } }
        return o
    }
}

/// Additional column as a hint: property + value (QID or text).
public struct ReconProperty: Hashable, Sendable {
    public var pid: String
    public var value: String
    public init(pid: String, value: String) {
        self.pid = pid
        self.value = value
    }
}

public struct ReconCandidate: Equatable, Sendable {
    public var id: String
    public var name: String
    public var description: String?
    public var score: Double
    public var match: Bool
    public var types: [WDEntityRef]

    public init(id: String, name: String, description: String? = nil, score: Double, match: Bool, types: [WDEntityRef] = []) {
        self.id = id
        self.name = name
        self.description = description
        self.score = score
        self.match = match
        self.types = types
    }

    public var value: WDValue {
        WDValue(id: id, label: name, desc: description?.isEmpty == true ? nil : description, score: (score * 10).rounded() / 10)
    }
}

/// Item, property or type with label (suggestions, types).
public struct WDEntityRef: Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var description: String?
    public init(id: String, name: String, description: String? = nil) {
        self.id = id
        self.name = name
        self.description = description
    }
}

public enum SuggestKind: String, Sendable {
    case entity, property, type
}

/// The seam for reconciliation services — today only the Wikidata service on wmcloud (formerly
/// reconci.link), maybe a direct client later.
public protocol ReconService: Sendable {
    /// Ergebnis je Anfrage in derselben Reihenfolge.
    func reconcile(_ queries: [ReconQuery]) async throws -> [[ReconCandidate]]
    func suggest(_ kind: SuggestKind, prefix: String) async throws -> [WDEntityRef]
}

public struct ReconciLinkService: ReconService {
    public let base: URL
    public let language: String

    /// `endpoint` ohne Sprache, z. B. https://wikidata-reconciliation.wmcloud.org
    public init(endpoint: String = WikidataConfig.defaultReconEndpoint, language: String = "") {
        var e = endpoint.trimmingCharacters(in: .whitespaces)
        while e.hasSuffix("/") { e.removeLast() }
        base = URL(string: e) ?? URL(string: WikidataConfig.defaultReconEndpoint)!
        self.language = language.isEmpty ? UILanguage.preferredContentLanguage : language
    }

    var apiURL: URL { base.appendingPathComponent(language).appendingPathComponent("api") }

    public func reconcile(_ queries: [ReconQuery]) async throws -> [[ReconCandidate]] {
        guard !queries.isEmpty else { return [] }
        var dict: [String: Any] = [:]
        for (i, q) in queries.enumerated() { dict["q\(i)"] = q.json }
        let json = try JSONSerialization.data(withJSONObject: dict)
        let data = try await WDHTTP.shared.postForm(apiURL, ["queries": String(decoding: json, as: UTF8.self)])
        return try Self.parseReconcile(data, count: queries.count, host: base.host ?? String(localized: "reconciliation service"))
    }

    public func suggest(_ kind: SuggestKind, prefix: String) async throws -> [WDEntityRef] {
        let p = prefix.trimmingCharacters(in: .whitespaces)
        guard !p.isEmpty else { return [] }
        var c = URLComponents(url: base.appendingPathComponent(language).appendingPathComponent("suggest").appendingPathComponent(kind.rawValue),
                              resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "prefix", value: p)]
        let data = try await WDHTTP.shared.get(c.url!)
        return try Self.parseSuggest(data, host: base.host ?? String(localized: "reconciliation service"))
    }

    // MARK: Reading responses (tested with fixtures)

    public static func parseReconcile(_ data: Data, count: Int, host: String = String(localized: "reconciliation service")) throws -> [[ReconCandidate]] {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw WikidataError.badResponse(host)
        }
        return (0..<count).map { i in
            guard let q = o["q\(i)"] as? [String: Any], let res = q["result"] as? [[String: Any]] else { return [] }
            return res.compactMap { r in
                guard let id = r["id"] as? String else { return nil }
                var seen = Set<String>()
                let types = (r["type"] as? [[String: Any]] ?? []).compactMap { t -> WDEntityRef? in
                    guard let tid = t["id"] as? String, seen.insert(tid).inserted else { return nil }
                    return WDEntityRef(id: tid, name: t["name"] as? String ?? tid)
                }
                return ReconCandidate(id: id, name: r["name"] as? String ?? id,
                                      description: r["description"] as? String,
                                      score: (r["score"] as? NSNumber)?.doubleValue ?? 0,
                                      match: r["match"] as? Bool ?? false, types: types)
            }
        }
    }

    public static func parseSuggest(_ data: Data, host: String = String(localized: "reconciliation service")) throws -> [WDEntityRef] {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let res = o["result"] as? [[String: Any]] else { throw WikidataError.badResponse(host) }
        return res.compactMap { r in
            guard let id = r["id"] as? String else { return nil }
            return WDEntityRef(id: id, name: r["name"] as? String ?? id, description: r["description"] as? String)
        }
    }
}

// MARK: Running the reconciliation

public enum AutoMatch: String, CaseIterable, Sendable, Identifiable {
    /// only if the service reports `match: true` (like OpenRefine)
    case service
    /// service or score ≥ 90 with a gap of ≥ 10 points to the second candidate
    case scoreGap
    /// never — confirm everything by hand
    case never

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .service: String(localized: "If the service is certain")
        case .scoreGap: String(localized: "Unique or score ≥ 90 with a gap ≥ 10")
        case .never: String(localized: "Never (confirm everything by hand)")
        }
    }

    public func accepts(_ c: [ReconCandidate]) -> Bool {
        guard let best = c.first else { return false }
        switch self {
        case .never: return false
        case .service: return best.match
        case .scoreGap:
            if best.match { return true }
            let second = c.count > 1 ? c[1].score : 0
            return best.score >= 90 && best.score - second >= 10
        }
    }
}

public enum Reconciler {
    /// Cell from the results of the parts of a cell (“Berlin; Hamburg” → two parts). `results ==
    /// nil` → not queried (error/cancelled).
    public static func cell(query: String, parts: [[ReconCandidate]?], autoMatch: AutoMatch) -> WDCell {
        if parts.isEmpty || parts.contains(where: { $0 == nil }) {
            return WDCell(query: query, status: .pending)
        }
        var values: [WDValue] = []
        var openCandidates: [[ReconCandidate]] = []
        for p in parts {
            let c = p!
            if autoMatch.accepts(c), let best = c.first {
                if !values.contains(where: { $0.id == best.id }) { values.append(.item(best.id, best.name)) }
            } else {
                openCandidates.append(c)
            }
        }
        if openCandidates.isEmpty {
            // with one part keep the candidates (to change one's mind in the popover)
            let cands = parts.count == 1 ? Array(parts[0]!.prefix(WDCell.maxCandidates)).map(\.value) : []
            return WDCell(query: query, status: .matched, values: values, candidates: cands)
        }
        let cands = Array((openCandidates.first { !$0.isEmpty } ?? []).prefix(WDCell.maxCandidates)).map(\.value)
        if cands.isEmpty && values.isEmpty { return WDCell(query: query, status: .none) }
        return WDCell(query: query, status: .candidates, values: values, candidates: cands)
    }

    /// Requests in batches (10 per request like OpenRefine) with limited parallelism. `onBatch`
    /// reports every batch (results or error) — so the results so far survive a cancellation.
    /// Throws only on cancellation.
    public static func run(_ queries: [ReconQuery], service: ReconService, parallel: Int = 4, batchSize: Int = 10,
                           onBatch: @escaping @Sendable ([ReconQuery], [[ReconCandidate]]?, Error?) -> Void) async throws {
        let batches = stride(from: 0, to: queries.count, by: batchSize).map { Array(queries[$0..<min(queries.count, $0 + batchSize)]) }
        try await withThrowingTaskGroup(of: ([ReconQuery], [[ReconCandidate]]?, Error?).self) { group in
            var next = 0
            func add() {
                guard next < batches.count else { return }
                let b = batches[next]
                next += 1
                group.addTask {
                    do {
                        return (b, try await service.reconcile(b), nil)
                    } catch let e as URLError where e.code == .cancelled {
                        throw CancellationError()
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        return (b, nil, error)
                    }
                }
            }
            for _ in 0..<max(1, parallel) { add() }
            while let (b, res, err) = try await group.next() {
                onBatch(b, res, err)
                try Task.checkCancellation()
                add()
            }
        }
    }
}

import CMCore
import Foundation

/// Fast reconciliation via unique identifiers (domain, register numbers …): exactly one item with
/// this value → confirmed, none → no match, several → candidates to choose from. Via SPARQL
/// (query.wikidata.org).
public enum QuickRecon {
    public static let sparqlURL = URL(string: "https://query.wikidata.org/sparql")!
    /// At most this many candidates with several matches.
    public static let maxCandidates = 10

    public enum Mode: Sendable, Equatable {
        /// value exactly (trimmed) as text
        case exact
        /// Webseiten (Datentyp url): gleiche Domain (ohne www., Schema, Pfad)
        case domain
    }

    /// Normalized key of a cell value; nil = unusable.
    public static func key(_ raw: String, mode: Mode) -> String? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        switch mode {
        case .exact: return s
        case .domain: return domain(s)
        }
    }

    /// “https://www.Example.org/de/” → “example.org”
    public static func domain(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let r = s.range(of: "://") { s = String(s[r.upperBound...]) }
        if let i = s.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) { s = String(s[..<i]) }
        if let at = s.lastIndex(of: "@") { s = String(s[s.index(after: at)...]) }
        if let colon = s.lastIndex(of: ":") { s = String(s[..<colon]) }
        if s.hasPrefix("www.") { s.removeFirst(4) }
        while s.hasSuffix(".") { s.removeLast() }
        guard s.contains("."), s.count <= 253,
              s.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || $0 == "." || $0 == "-" }),
              !s.hasPrefix("."), !s.hasPrefix("-") else { return nil }
        return s
    }

    /// Website variants of a domain (http/https, with/without www, with/without “/”).
    public static func urlVariants(_ domain: String) -> [String] {
        var out: [String] = []
        for scheme in ["https://", "http://"] {
            for host in [domain, "www." + domain] {
                out.append(scheme + host)
                out.append(scheme + host + "/")
            }
        }
        return out
    }

    /// SPARQL query for a batch of keys.
    public static func query(property: String, keys: [String], mode: Mode, languages: [String]) -> String {
        let values: String
        switch mode {
        case .exact:
            values = keys.map(literal).joined(separator: " ")
        case .domain:
            values = keys.flatMap { urlVariants($0) }.map { "<\($0)>" }.joined(separator: " ")
        }
        let langs = languages.joined(separator: ",")
        return """
        SELECT ?value ?item ?itemLabel ?itemDescription WHERE {
          VALUES ?value { \(values) }
          ?item wdt:\(property) ?value .
          SERVICE wikibase:label { bd:serviceParam wikibase:language "\(langs)". }
        }
        """
    }

    static func literal(_ s: String) -> String {
        var o = "\""
        for c in s.unicodeScalars {
            switch c {
            case "\\": o += "\\\\"
            case "\"": o += "\\\""
            case "\n": o += "\\n"
            case "\r": o += "\\r"
            case "\t": o += "\\t"
            default: o.unicodeScalars.append(c)
            }
        }
        return o + "\""
    }

    /// SPARQL JSON → key → items (in order, without duplicates).
    public static func parse(_ data: Data, mode: Mode) throws -> [String: [WDEntityRef]] {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = (o["results"] as? [String: Any])?["bindings"] as? [[String: Any]] else {
            throw WikidataError.badResponse("query.wikidata.org")
        }
        func v(_ row: [String: Any], _ k: String) -> String? { (row[k] as? [String: Any])?["value"] as? String }
        var out: [String: [WDEntityRef]] = [:]
        for row in rows {
            guard let value = v(row, "value"), let item = v(row, "item"),
                  let k = key(value, mode: mode) else { continue }
            let id = (item as NSString).lastPathComponent
            guard WDIDs.isItemID(id) else { continue }
            if out[k]?.contains(where: { $0.id == id }) == true { continue }
            let label = v(row, "itemLabel").flatMap { $0 == id ? nil : $0 } ?? id
            out[k, default: []].append(WDEntityRef(id: id, name: label, description: v(row, "itemDescription")))
        }
        return out
    }

    /// Cell from the items found.
    public static func cell(query: String, items: [WDEntityRef]?) -> WDCell {
        guard let items else { return WDCell(query: query, status: .pending) }
        let cands = items.prefix(maxCandidates).map {
            WDValue(id: $0.id, label: $0.name, desc: $0.description?.isEmpty == true ? nil : $0.description, score: 100)
        }
        switch items.count {
        case 0: return WDCell(query: query, status: .none)
        case 1: return WDCell(query: query, status: .matched, values: [.item(items[0].id, items[0].name)], candidates: Array(cands))
        default: return WDCell(query: query, status: .candidates, candidates: Array(cands))
        }
    }

    /// Query all keys (batches of 100, two in parallel). `onBatch` reports every batch (matches per
    /// key, without matches = empty list) or its error.
    public static func run(property: String, keys: [String], mode: Mode, languages: [String], batchSize: Int = 100,
                           onBatch: @escaping @Sendable ([String], [String: [WDEntityRef]]?, Error?) -> Void) async throws {
        let size = mode == .domain ? max(1, batchSize / 4) : batchSize
        let batches = stride(from: 0, to: keys.count, by: size).map { Array(keys[$0..<min(keys.count, $0 + size)]) }
        try await withThrowingTaskGroup(of: ([String], [String: [WDEntityRef]]?, Error?).self) { group in
            var next = 0
            func add() {
                guard next < batches.count else { return }
                let b = batches[next]
                next += 1
                group.addTask {
                    do {
                        let q = query(property: property, keys: b, mode: mode, languages: languages)
                        let data = try await WDHTTP.shared.postForm(sparqlURL, ["query": q, "format": "json"])
                        var found = try parse(data, mode: mode)
                        for k in b where found[k] == nil { found[k] = [] }
                        return (b, found, nil)
                    } catch let e as URLError where e.code == .cancelled {
                        throw CancellationError()
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        return (b, nil, error)
                    }
                }
            }
            for _ in 0..<2 { add() }
            while let (b, res, err) = try await group.next() {
                onBatch(b, res, err)
                try Task.checkCancellation()
                add()
            }
        }
    }
}

/// Which items already have a value for which properties? (QuickStatements: “only add if no value
/// exists”). Queries only QIDs/P numbers.
public enum WDExisting {
    public static func query(items: [String], properties: [String]) -> String {
        let iv = items.map { "wd:\($0)" }.joined(separator: " ")
        let pv = properties.map { "p:\($0)" }.joined(separator: " ")
        return """
        SELECT DISTINCT ?item ?prop WHERE {
          VALUES ?item { \(iv) }
          VALUES ?prop { \(pv) }
          ?item ?prop [] .
        }
        """
    }

    public static func parse(_ data: Data) throws -> [String: Set<String>] {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = (o["results"] as? [String: Any])?["bindings"] as? [[String: Any]] else {
            throw WikidataError.badResponse("query.wikidata.org")
        }
        var out: [String: Set<String>] = [:]
        for row in rows {
            guard let item = (row["item"] as? [String: Any])?["value"] as? String,
                  let prop = (row["prop"] as? [String: Any])?["value"] as? String else { continue }
            let id = (item as NSString).lastPathComponent, p = (prop as NSString).lastPathComponent
            guard WDIDs.isItemID(id), WDIDs.isPropertyID(p) else { continue }
            out[id, default: []].insert(p)
        }
        return out
    }

    public static func fetch(items: [String], properties: [String],
                             progress: (@Sendable (Double) -> Void)? = nil) async throws -> [String: Set<String>] {
        let ids = Array(Set(items.filter(WDIDs.isItemID))).sorted()
        let ps = properties.filter(WDIDs.isPropertyID)
        guard !ids.isEmpty, !ps.isEmpty else { return [:] }
        var out: [String: Set<String>] = [:]
        var done = 0
        for start in stride(from: 0, to: ids.count, by: 200) {
            try Task.checkCancellation()
            let chunk = Array(ids[start..<min(ids.count, start + 200)])
            let data = try await WDHTTP.shared.postForm(QuickRecon.sparqlURL, ["query": query(items: chunk, properties: ps), "format": "json"])
            out.merge(try parse(data)) { $0.union($1) }
            done += chunk.count
            progress?(Double(done) / Double(ids.count))
        }
        return out
    }
    // MARK: With qualifiers (“only if no value with the same qualifier exists”)

    /// All statements of the property with the values of the given qualifiers; statements without
    /// these qualifiers come as a row without `?qual`. Points in time via `pqv:` with precision.
    public static func qualifiedQuery(items: [String], property: String, qualifiers: [String]) -> String {
        let iv = items.map { "wd:\($0)" }.joined(separator: " ")
        let qv = qualifiers.map { "(\"\($0)\" pq:\($0) pqv:\($0))" }.joined(separator: " ")
        return """
        SELECT ?item ?st ?qual ?v ?prec WHERE {
          VALUES ?item { \(iv) }
          ?item p:\(property) ?st .
          OPTIONAL {
            VALUES (?qual ?pq ?pqv) { \(qv) }
            { ?st ?pq ?v . FILTER(!isLiteral(?v) || datatype(?v) != xsd:dateTime) }
            UNION
            { ?st ?pqv ?vn . ?vn wikibase:timeValue ?v ; wikibase:timePrecision ?prec . }
          }
        }
        """
    }

    /// SPARQL response → item → statements (qualifier → values), in response order.
    public static func parseQualified(_ data: Data) throws -> [String: [QSQualifierValues]] {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = (o["results"] as? [String: Any])?["bindings"] as? [[String: Any]] else {
            throw WikidataError.badResponse("query.wikidata.org")
        }
        var order: [String] = []
        var byStatement: [String: (item: String, values: QSQualifierValues)] = [:]
        for row in rows {
            guard let item = (row["item"] as? [String: Any])?["value"] as? String,
                  let st = (row["st"] as? [String: Any])?["value"] as? String else { continue }
            let id = (item as NSString).lastPathComponent
            guard WDIDs.isItemID(id) else { continue }
            if byStatement[st] == nil { order.append(st); byStatement[st] = (id, [:]) }
            guard let qual = (row["qual"] as? [String: Any])?["value"] as? String, WDIDs.isPropertyID(qual),
                  let v = row["v"] as? [String: Any], let mv = matchValue(v, precision: row["prec"] as? [String: Any])
            else { continue }
            byStatement[st]!.values[qual, default: []].append(mv)
        }
        var out: [String: [QSQualifierValues]] = [:]
        for st in order {
            let e = byStatement[st]!
            out[e.item, default: []].append(e.values)
        }
        return out
    }

    /// Ein SPARQL-Binding → Vergleichswert.
    static func matchValue(_ b: [String: Any], precision: [String: Any]?) -> QSMatchValue? {
        guard let value = b["value"] as? String else { return nil }
        let type = b["type"] as? String
        if type == "uri" {
            let prefix = "http://www.wikidata.org/entity/"
            if value.hasPrefix(prefix) { return .entity(String(value.dropFirst(prefix.count))) }
            return .text(value)
        }
        if type == "bnode" { return nil } // “unknown value”
        if let lang = b["xml:lang"] as? String { return .monolingual(lang: lang, text: value) }
        let dt = (b["datatype"] as? String) ?? ""
        if dt.hasSuffix("#dateTime") {
            guard var t = WDTime.parts(value) else { return nil }
            t.precision = (precision?["value"] as? String).flatMap(Int.init) ?? 11
            return .time(t)
        }
        if dt.hasSuffix("#decimal") || dt.hasSuffix("#integer") || dt.hasSuffix("#double") || dt.hasSuffix("#float") {
            return Double(value).map(QSMatchValue.number) ?? .text(value)
        }
        if dt.hasSuffix("#wktLiteral") {
            // Point(13.4 52.5) — longitude first
            let inner = value.drop { $0 != "(" }.dropFirst().prefix { $0 != ")" }
            let p = inner.split(separator: " ")
            if p.count == 2, let lo = Double(p[0]), let la = Double(p[1]) { return .coordinate(lat: la, lon: lo) }
            return nil
        }
        return .text(value)
    }

    /// Property → Qualifikatoren (`QSSchema.onlyIfEmptyQualified`) → Item → Property → vorhandene Aussagen.
    public static func fetchQualified(items: [String], qualified: [String: [String]],
                                      progress: (@Sendable (Double) -> Void)? = nil) async throws -> [String: [String: [QSQualifierValues]]] {
        let ids = Array(Set(items.filter(WDIDs.isItemID))).sorted()
        let props = qualified.keys.filter(WDIDs.isPropertyID).sorted()
        guard !ids.isEmpty, !props.isEmpty else { return [:] }
        var out: [String: [String: [QSQualifierValues]]] = [:]
        let total = Double(ids.count * props.count)
        var done = 0
        for p in props {
            let quals = (qualified[p] ?? []).filter(WDIDs.isPropertyID)
            guard !quals.isEmpty else { continue }
            for start in stride(from: 0, to: ids.count, by: 200) {
                try Task.checkCancellation()
                let chunk = Array(ids[start..<min(ids.count, start + 200)])
                let data = try await WDHTTP.shared.postForm(QuickRecon.sparqlURL,
                    ["query": qualifiedQuery(items: chunk, property: p, qualifiers: quals), "format": "json"])
                for (item, sts) in try parseQualified(data) { out[item, default: [:]][p, default: []] += sts }
                done += chunk.count
                progress?(Double(done) / total)
            }
        }
        return out
    }
}

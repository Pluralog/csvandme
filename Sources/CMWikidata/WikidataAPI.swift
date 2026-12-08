import CMCore
import Foundation

/// Offizielle Wikidata-API (wbgetentities): Labels, Claims mit Qualifikatoren,
/// Property-Datentypen. Öffentliche Daten — werden im Speicher und
/// (Property-Datentypen) auf Platte zwischengespeichert.
public enum WikidataAPI {
    public struct Terms: Sendable, Equatable {
        public var label: String?
        public var description: String?
    }

    /// Rohdaten je Entität (JSON-Objekt aus wbgetentities).
    public typealias Entity = [String: Any]

    /// wbgetentities in Paketen zu 50, nacheinander (Wikimedia bittet um serielle Anfragen).
    public static func entities(_ ids: [String], props: String, languages: [String],
                                progress: (@Sendable (Int) -> Void)? = nil) async throws -> [String: Entity] {
        var out: [String: Entity] = [:]
        let unique = Array(Set(ids)).sorted()
        var done = 0
        for start in stride(from: 0, to: unique.count, by: 50) {
            try Task.checkCancellation()
            let chunk = Array(unique[start..<min(unique.count, start + 50)])
            var c = URLComponents(url: WikidataConfig.apiURL, resolvingAgainstBaseURL: false)!
            c.queryItems = [
                URLQueryItem(name: "action", value: "wbgetentities"),
                URLQueryItem(name: "ids", value: chunk.joined(separator: "|")),
                URLQueryItem(name: "props", value: props),
                URLQueryItem(name: "languages", value: languages.joined(separator: "|")),
                URLQueryItem(name: "languagefallback", value: "1"),
                URLQueryItem(name: "format", value: "json"),
                URLQueryItem(name: "maxlag", value: "5"),
            ]
            let data = try await WDHTTP.shared.get(c.url!)
            let ents = try parseEntities(data)
            out.merge(ents) { a, _ in a }
            done += chunk.count
            progress?(done)
        }
        return out
    }

    public static func parseEntities(_ data: Data) throws -> [String: Entity] {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw WikidataError.badResponse("www.wikidata.org")
        }
        if let e = o["error"] as? [String: Any] {
            // einzelne unbekannte IDs lässt die API mit „no-such-entity“ den ganzen Aufruf scheitern
            if e["code"] as? String == "no-such-entity" { return [:] }
            throw WikidataError.api(e["info"] as? String ?? "Fehler")
        }
        var out: [String: Entity] = [:]
        for (id, v) in o["entities"] as? [String: Any] ?? [:] {
            guard let ent = v as? Entity, ent["missing"] == nil else { continue }
            out[id] = ent
        }
        return out
    }

    /// Label/Beschreibung in der ersten verfügbaren Sprache.
    public static func terms(_ e: Entity, languages: [String]) -> Terms {
        func pick(_ key: String) -> String? {
            guard let m = e[key] as? [String: Any] else { return nil }
            for l in languages {
                if let v = (m[l] as? [String: Any])?["value"] as? String { return v }
            }
            return (m.values.first as? [String: Any])?["value"] as? String
        }
        return Terms(label: pick("labels"), description: pick("descriptions"))
    }

    // MARK: Labels (mit Speicher-Cache)

    private static let lock = NSLock()
    nonisolated(unsafe) private static var termCache: [String: Terms] = [:]

    /// Labels/Beschreibungen für Items/Properties; Ergebnis aus dem Cache, wenn vorhanden.
    public static func terms(_ ids: [String], languages: [String],
                             progress: (@Sendable (Int) -> Void)? = nil) async throws -> [String: Terms] {
        let key = languages.joined(separator: "|")
        var (out, missing) = lock.withLock { () -> ([String: Terms], [String]) in
            var out: [String: Terms] = [:]
            var missing: [String] = []
            for id in Set(ids) {
                if let t = termCache[key + "/" + id] { out[id] = t } else { missing.append(id) }
            }
            return (out, missing)
        }
        if !missing.isEmpty {
            let ents = try await entities(missing, props: "labels|descriptions", languages: languages, progress: progress)
            let fetched = ents.mapValues { terms($0, languages: languages) }
            lock.withLock {
                for (id, t) in fetched { termCache[key + "/" + id] = t }
            }
            out.merge(fetched) { a, _ in a }
            missing = []
        }
        return out
    }

    // MARK: Property-Datentypen (Platten-Cache)

    nonisolated(unsafe) private static var datatypeCache: [String: String]?

    static var cacheDirectory: URL {
        // Eigenes Verzeichnis: Caches/de.pluralog.csvandme wird stündlich geleert (Exporte).
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("de.pluralog.csvandme.wikidata", isDirectory: true)
    }

    static var datatypeFile: URL { cacheDirectory.appendingPathComponent("datatypes.json") }

    public static func datatypes(_ pids: [String]) async throws -> [String: String] {
        var (out, missing) = lock.withLock { () -> ([String: String], [String]) in
            if datatypeCache == nil {
                datatypeCache = (try? Data(contentsOf: datatypeFile)).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
            }
            var out: [String: String] = [:]
            var missing: [String] = []
            for p in Set(pids) where WDIDs.isPropertyID(p) {
                if let t = datatypeCache?[p] { out[p] = t } else { missing.append(p) }
            }
            return (out, missing)
        }
        guard !missing.isEmpty else { return out }
        let ents = try await entities(missing, props: "datatype", languages: ["en"])
        let fetched = ents.compactMapValues { $0["datatype"] as? String }
        out.merge(fetched) { a, _ in a }
        missing = []
        let snapshot = lock.withLock { () -> [String: String] in
            for (k, v) in fetched { datatypeCache?[k] = v }
            return datatypeCache ?? [:]
        }
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(snapshot).write(to: datatypeFile, options: .atomic)
        return out
    }
}

/// Werte einer Property aus den Claims einer Entität (Datenerweiterung).
public enum WDClaims {
    public enum RankMode: String, CaseIterable, Sendable, Identifiable {
        /// bevorzugte, sonst normale; veraltete nie (wie wdt: in WDQS)
        case best
        /// alle, auch veraltete
        case all
        public var id: String { rawValue }
        public var title: String { self == .best ? "Beste (bevorzugt, sonst normal)" : "Alle" }
    }

    public enum QualifierMode: Equatable, Sendable {
        case none
        case all
        case only(Set<String>)
    }

    public static let maxValues = 50

    /// Werte (ohne Labels — die setzt `fillLabels`) und ob abgeschnitten wurde.
    public static func values(_ entity: WikidataAPI.Entity, property: String, rank: RankMode,
                              qualifiers: QualifierMode, limit: Int = maxValues) -> (values: [WDValue], more: Bool) {
        guard let claims = (entity["claims"] as? [String: Any])?[property] as? [[String: Any]] else { return ([], false) }
        var chosen = claims
        if rank == .best {
            let preferred = claims.filter { $0["rank"] as? String == "preferred" }
            chosen = preferred.isEmpty ? claims.filter { $0["rank"] as? String == "normal" } : preferred
        }
        var out: [WDValue] = []
        for c in chosen {
            guard let snak = c["mainsnak"] as? [String: Any], var v = value(snak) else { continue }
            switch c["rank"] as? String {
            case "preferred": v.rank = "p"
            case "deprecated": v.rank = "d"
            default: break
            }
            if qualifiers != .none, let qs = c["qualifiers"] as? [String: Any] {
                let order = (c["qualifiers-order"] as? [String]) ?? qs.keys.sorted(by: WDCell.propertyOrder)
                for p in order {
                    if case .only(let set) = qualifiers, !set.contains(p) { continue }
                    let vs = (qs[p] as? [[String: Any]] ?? []).compactMap(value)
                    if !vs.isEmpty { v.qualifiers.append(WDQualifier(property: p, values: vs)) }
                }
            }
            out.append(v)
        }
        let more = out.count > limit
        return (Array(out.prefix(limit)), more)
    }

    /// Ein Snak → Wert; „unbekannt“/„kein Wert“ → nil.
    public static func value(_ snak: [String: Any]) -> WDValue? {
        guard snak["snaktype"] as? String == "value",
              let dv = snak["datavalue"] as? [String: Any],
              let type = dv["type"] as? String else { return nil }
        let v = dv["value"]
        switch type {
        case "wikibase-entityid":
            guard let o = v as? [String: Any], let id = o["id"] as? String else { return nil }
            return WDValue(id: id)
        case "string":
            return (v as? String).map { WDValue(text: $0) }
        case "time":
            guard let o = v as? [String: Any], let t = o["time"] as? String else { return nil }
            let p = (o["precision"] as? NSNumber)?.intValue ?? 11
            return WDValue(time: "\(t)/\(p)")
        case "quantity":
            guard let o = v as? [String: Any], var a = o["amount"] as? String else { return nil }
            if a.hasPrefix("+") { a.removeFirst() }
            var unit = o["unit"] as? String
            if unit == "1" { unit = nil }
            unit = unit.map { ($0 as NSString).lastPathComponent }
            return WDValue(amount: a, unit: unit)
        case "globecoordinate":
            guard let o = v as? [String: Any],
                  let la = (o["latitude"] as? NSNumber)?.doubleValue,
                  let lo = (o["longitude"] as? NSNumber)?.doubleValue else { return nil }
            return WDValue(lat: la, lon: lo)
        case "monolingualtext":
            guard let o = v as? [String: Any], let t = o["text"] as? String else { return nil }
            return WDValue(text: t, lang: o["language"] as? String)
        default:
            return nil
        }
    }

    /// Alle referenzierten Items/Einheiten (für Labels).
    public static func referencedIDs(_ vs: [WDValue]) -> Set<String> {
        var out = Set<String>()
        for v in vs {
            if let id = v.id { out.insert(id) }
            if let u = v.unit { out.insert(u) }
            for q in v.qualifiers { out.formUnion(referencedIDs(q.values)) }
        }
        return out
    }

    public static func fillLabels(_ vs: [WDValue], _ terms: [String: WikidataAPI.Terms]) -> [WDValue] {
        vs.map { v in
            var v = v
            if let id = v.id, v.label == nil { v.label = terms[id]?.label }
            if let u = v.unit { v.unitLabel = terms[u]?.label }
            v.qualifiers = v.qualifiers.map { WDQualifier(property: $0.property, values: fillLabels($0.values, terms)) }
            return v
        }
    }
}

/// Werte aus Wikidata holen (Datenerweiterung): Claims paketweise laden, nur
/// die gewünschten Properties behalten (Entitäten wie Berlin haben MB an Claims),
/// danach Labels der referenzierten Items nachladen.
public enum WDExtender {
    public struct Result: Sendable {
        /// QID → Property → (Werte, abgeschnitten)
        public var values: [String: [String: (values: [WDValue], more: Bool)]]
        /// Property → Label
        public var propertyLabels: [String: String]
    }

    public static func fetch(ids: [String], properties: [String], rank: WDClaims.RankMode,
                             qualifiers: WDClaims.QualifierMode, languages: [String],
                             progress: @escaping @Sendable (Double) -> Void) async throws -> Result {
        let unique = Array(Set(ids)).sorted()
        var out: [String: [String: (values: [WDValue], more: Bool)]] = [:]
        var done = 0
        for start in stride(from: 0, to: unique.count, by: 50) {
            try Task.checkCancellation()
            let chunk = Array(unique[start..<min(unique.count, start + 50)])
            let ents = try await WikidataAPI.entities(chunk, props: "claims", languages: languages)
            for (id, e) in ents {
                var per: [String: (values: [WDValue], more: Bool)] = [:]
                for p in properties {
                    let r = WDClaims.values(e, property: p, rank: rank, qualifiers: qualifiers)
                    if !r.values.isEmpty { per[p] = r }
                }
                out[id] = per
            }
            done += chunk.count
            progress(0.8 * Double(done) / Double(max(1, unique.count)))
        }
        // Labels: referenzierte Items, Einheiten, Qualifikator-Properties, gewählte Properties
        var refs = Set<String>(properties)
        for per in out.values {
            for (vs, _) in per.values {
                refs.formUnion(WDClaims.referencedIDs(vs))
            }
        }
        let refCount = refs.count
        let terms = try await WikidataAPI.terms(Array(refs), languages: languages) { n in
            progress(0.8 + 0.2 * Double(n) / Double(max(1, refCount)))
        }
        for (id, per) in out {
            out[id] = per.mapValues { (values: WDClaims.fillLabels($0.values, terms), more: $0.more) }
        }
        var labels: [String: String] = [:]
        for p in properties { labels[p] = terms[p]?.label ?? p }
        return Result(values: out, propertyLabels: labels)
    }
}

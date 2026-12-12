import Foundation

// MARK: Schema (sidecar `‹file›.wikidata.json`)

/// Where a value comes from: column (by its title), fixed value, fixed QID or today.
public struct QSSource: Codable, Equatable, Sendable {
    public var column: String?
    public var constant: String?
    /// fixed QID (chosen via the Wikidata search) and its label for display
    public var item: String?
    public var itemLabel: String?
    public var today: Bool?
    /// language for monolingual text from a column (nil = `QSGenerator.defaultLanguage`)
    public var lang: String?
    /// unit or currency (QID) for quantities without their own unit, e.g. Q4916 euro for donations
    /// (P8093)
    public var unit: String?
    public var unitLabel: String?

    public init(column: String? = nil, constant: String? = nil, item: String? = nil, itemLabel: String? = nil,
                today: Bool? = nil, lang: String? = nil, unit: String? = nil, unitLabel: String? = nil) {
        self.column = column
        self.constant = constant
        self.item = item
        self.itemLabel = itemLabel
        self.today = today
        self.lang = lang
        self.unit = unit
        self.unitLabel = unitLabel
    }

    /// Empty source that keeps language and unit (when switching the kind of value).
    public var keepingOptions: QSSource { QSSource(lang: lang, unit: unit, unitLabel: unitLabel) }

    public static func column(_ t: String) -> QSSource { QSSource(column: t) }
    public static func constant(_ v: String) -> QSSource { QSSource(constant: v) }
    public static func item(_ id: String, _ label: String? = nil) -> QSSource { QSSource(item: id, itemLabel: label) }
    public static var now: QSSource { QSSource(today: true) }

    public var isEmpty: Bool { column == nil && (constant ?? "").isEmpty && (item ?? "").isEmpty && today != true }
}

/// Qualifier or reference: property + value.
public struct QSSnak: Codable, Equatable, Sendable, Identifiable {
    public var id = UUID()
    public var property: String
    public var value: QSSource

    public init(property: String, value: QSSource) {
        self.property = property
        self.value = value
    }

    enum CodingKeys: String, CodingKey { case property, value }
}

public struct QSStatement: Codable, Equatable, Sendable, Identifiable {
    public var id = UUID()
    public var property: String
    public var value: QSSource
    public var qualifiers: [QSSnak]
    public var references: [QSSnak]
    /// Only add if the item has no value for this property yet.
    public var onlyIfEmpty: Bool
    /// With `onlyIfEmpty`: qualifier properties to distinguish by — then only an existing statement
    /// with the same values of these qualifiers blocks (e.g. donations P8093 per point in time
    /// P585). Empty = every existing value blocks.
    public var distinctQualifiers: [String]

    public init(property: String, value: QSSource, qualifiers: [QSSnak] = [], references: [QSSnak] = [],
                onlyIfEmpty: Bool = false, distinctQualifiers: [String] = []) {
        self.property = property
        self.value = value
        self.qualifiers = qualifiers
        self.references = references
        self.onlyIfEmpty = onlyIfEmpty
        self.distinctQualifiers = distinctQualifiers
    }

    /// Effective distinguishing qualifiers: only valid ones that occur as qualifiers.
    public var effectiveDistinctQualifiers: [String] {
        guard onlyIfEmpty else { return [] }
        let present = Set(qualifiers.map(\.property).filter(WDIDs.isPropertyID))
        return Array(Set(distinctQualifiers).intersection(present)).sorted(by: WDCell.propertyOrder)
    }

    enum CodingKeys: String, CodingKey { case property, value, qualifiers, references, onlyIfEmpty, distinctQualifiers }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        property = try c.decode(String.self, forKey: .property)
        value = try c.decode(QSSource.self, forKey: .value)
        qualifiers = try c.decodeIfPresent([QSSnak].self, forKey: .qualifiers) ?? []
        references = try c.decodeIfPresent([QSSnak].self, forKey: .references) ?? []
        onlyIfEmpty = try c.decodeIfPresent(Bool.self, forKey: .onlyIfEmpty) ?? false
        distinctQualifiers = try c.decodeIfPresent([String].self, forKey: .distinctQualifiers) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(property, forKey: .property)
        try c.encode(value, forKey: .value)
        try c.encode(qualifiers, forKey: .qualifiers)
        try c.encode(references, forKey: .references)
        try c.encode(onlyIfEmpty, forKey: .onlyIfEmpty)
        if !distinctQualifiers.isEmpty { try c.encode(distinctQualifiers, forKey: .distinctQualifiers) }
    }
}

public struct QSTerm: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case label, description, alias
        public var title: String {
            switch self {
            case .label: String(localized: "Label")
            case .description: String(localized: "Description")
            case .alias: String(localized: "Alias")
            }
        }
        var prefix: String {
            switch self {
            case .label: "L"
            case .description: "D"
            case .alias: "A"
            }
        }
    }

    public var id = UUID()
    public var kind: Kind
    public var lang: String
    public var source: QSSource

    public init(kind: Kind, lang: String, source: QSSource) {
        self.kind = kind
        self.lang = lang
        self.source = source
    }

    enum CodingKeys: String, CodingKey { case kind, lang, source }
}

public struct QSSchema: Codable, Equatable, Sendable {
    public var version = 1
    /// title of the Wikidata column with the items
    public var itemColumn: String
    public var terms: [QSTerm]
    public var statements: [QSStatement]
    /// write labels for existing items too (default: only new ones)
    public var termsForExistingItems: Bool

    public init(itemColumn: String, terms: [QSTerm] = [], statements: [QSStatement] = [], termsForExistingItems: Bool = false) {
        self.itemColumn = itemColumn
        self.terms = terms
        self.statements = statements
        self.termsForExistingItems = termsForExistingItems
    }

    enum CodingKeys: String, CodingKey { case version, itemColumn, terms, statements, termsForExistingItems }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        itemColumn = try c.decode(String.self, forKey: .itemColumn)
        terms = try c.decodeIfPresent([QSTerm].self, forKey: .terms) ?? []
        statements = try c.decodeIfPresent([QSStatement].self, forKey: .statements) ?? []
        termsForExistingItems = try c.decodeIfPresent(Bool.self, forKey: .termsForExistingItems) ?? false
    }

    /// All properties used (for loading the datatypes).
    public var properties: [String] {
        var out: [String] = []
        for s in statements {
            out.append(s.property)
            out += s.qualifiers.map(\.property)
            out += s.references.map(\.property)
        }
        return Array(Set(out)).sorted(by: WDCell.propertyOrder)
    }

    /// Properties with “only add if no value exists” (without distinguishing by qualifiers).
    public var onlyIfEmptyProperties: [String] {
        Array(Set(statements.filter { $0.onlyIfEmpty && $0.effectiveDistinctQualifiers.isEmpty }.map(\.property)))
            .sorted(by: WDCell.propertyOrder)
    }

    /// Property → qualifiers whose values must be queried for “only if no equal value exists”.
    public var onlyIfEmptyQualified: [String: [String]] {
        var out: [String: Set<String>] = [:]
        for st in statements where WDIDs.isPropertyID(st.property) {
            let d = st.effectiveDistinctQualifiers
            if !d.isEmpty { out[st.property, default: []].formUnion(d) }
        }
        return out.mapValues { $0.sorted(by: WDCell.propertyOrder) }
    }

    /// Alle verwendeten Spaltentitel.
    public var columns: [String] {
        var out = [itemColumn]
        for t in terms { if let c = t.source.column { out.append(c) } }
        for s in statements {
            for src in [s.value] + s.qualifiers.map(\.value) + s.references.map(\.value) {
                if let c = src.column { out.append(c) }
            }
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0).inserted }
    }

    public func encoded() throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try enc.encode(self)
    }

    public static func decode(_ data: Data) throws -> QSSchema {
        try JSONDecoder().decode(QSSchema.self, from: data)
    }

    /// `Orte.csv` → `Orte.wikidata.json`
    public static func sidecarURL(for url: URL) -> URL {
        url.deletingPathExtension().appendingPathExtension("wikidata.json")
    }
}

// MARK: Comparison with existing statements

/// Qualifier property → values of a statement.
public typealias QSQualifierValues = [String: [QSMatchValue]]

/// A value to compare with existing Wikidata statements — from the QuickStatements format
/// (`fromQS`) or from the SPARQL response (CMWikidata).
public enum QSMatchValue: Equatable, Sendable {
    case entity(String)
    case text(String)
    case monolingual(lang: String, text: String)
    case number(Double)
    case time(WDTime.Parts)
    case coordinate(lat: Double, lon: Double)

    /// QS value (`Q5`, `"Text"`, `de:"Text"`, `12.5U11573`, `+2024-00-00T00:00:00Z/9`,
    /// `@52.5/13.4`). Quantities are compared by amount only (`pq:` doesn't return the unit).
    public static func fromQS(_ v: String) -> QSMatchValue {
        if v.count >= 2, v.hasPrefix("\""), v.hasSuffix("\"") { return .text(String(v.dropFirst().dropLast())) }
        if WDIDs.isItemID(v) || WDIDs.isPropertyID(v) { return .entity(v) }
        if v.hasPrefix("@") {
            let p = v.dropFirst().split(separator: "/")
            if p.count == 2, let la = Double(p[0]), let lo = Double(p[1]) { return .coordinate(lat: la, lon: lo) }
        }
        if let colon = v.firstIndex(of: ":"), v.hasSuffix("\""), v[v.index(after: colon)...].hasPrefix("\"") {
            let lang = String(v[..<colon])
            if !lang.isEmpty, lang.allSatisfy({ $0.isLetter || $0 == "-" }) {
                return .monolingual(lang: lang, text: String(v[v.index(colon, offsetBy: 2)..<v.index(before: v.endIndex)]))
            }
        }
        if (v.hasPrefix("+") || v.hasPrefix("-")), v.contains("T"), v.hasSuffix("Z") || v.contains("Z/"),
           let t = WDTime.parts(v) { return .time(t) }
        var amount = Substring(v)
        if let u = amount.firstIndex(of: "U") { amount = amount[..<u] }
        if amount.hasPrefix("+") { amount = amount.dropFirst() }
        if let d = Double(amount) { return .number(d) }
        return .text(v)
    }

    /// Equal in the Wikidata sense: points in time at the coarser of the two precisions (2024 ≙
    /// 2024-01-01 at year precision), numbers and coordinates numerically.
    public func matches(_ o: QSMatchValue) -> Bool {
        switch (self, o) {
        case let (.entity(a), .entity(b)): return a.uppercased() == b.uppercased()
        case let (.text(a), .text(b)): return a == b
        case let (.monolingual(la, a), .monolingual(lb, b)): return la.lowercased() == lb.lowercased() && a == b
        case let (.number(a), .number(b)): return abs(a - b) <= 1e-9 * max(1, abs(a), abs(b))
        case let (.coordinate(a1, a2), .coordinate(b1, b2)): return abs(a1 - b1) < 1e-5 && abs(a2 - b2) < 1e-5
        case let (.time(a), .time(b)):
            let p = min(a.precision, b.precision)
            if p < 9 {
                // Jahrzehnt (8), Jahrhundert (7), …
                var f = 1
                for _ in 0..<min(9 - p, 9) { f *= 10 }
                return a.year / f == b.year / f
            }
            if a.year != b.year { return false }
            if p >= 10, a.month != b.month { return false }
            if p >= 11, a.day != b.day { return false }
            return true
        default: return false
        }
    }

    /// Do two statements have the same values for all `qualifiers`? A qualifier missing on both
    /// sides counts as equal; missing on one side as different.
    public static func same(_ a: QSQualifierValues, _ b: QSQualifierValues, in qualifiers: [String]) -> Bool {
        for q in qualifiers {
            let x = a[q] ?? [], y = b[q] ?? []
            if x.isEmpty != y.isEmpty { return false }
            guard x.allSatisfy({ v in y.contains { v.matches($0) } }),
                  y.allSatisfy({ v in x.contains { v.matches($0) } }) else { return false }
        }
        return true
    }
}

// MARK: Erzeugen

/// Generates QuickStatements v1 (tab-separated) from table + schema.
public enum QSGenerator {
    public enum SkipReason: CaseIterable, Sendable {
        case noItem, unconfirmed, multipleItems, invalidValue, missingColumn

        public var title: String {
            switch self {
            case .noItem: String(localized: "No Wikidata cell in the item column")
            case .unconfirmed: String(localized: "Item not confirmed")
            case .multipleItems: String(localized: "Several items in the item cell")
            case .invalidValue: String(localized: "Invalid value")
            case .missingColumn: String(localized: "Column missing")
            }
        }
    }

    public struct Result: Sendable {
        public var text: String
        public var commands: Int
        public var items: Int
        public var newItems: Int
        /// statements dropped because of “only if no value exists”
        public var alreadySet: Int
        /// Grund → Quellzeilen
        public var skipped: [SkipReason: [Int32]]
        /// individual notes (e.g. “Row 12, P569: “yesterday” is not a date”), at most 200
        public var warnings: [String]
        /// violations of property constraints (warnings only — the commands stay in)
        public var violations: [QSViolation] = []
    }

    /// - Parameters:
    ///   - rows: source rows in output order
    ///   - value: cell value for (source row, column title); nil = column missing
    ///   - datatypes: property → Wikidata datatype (`wikibase-item`, `time`, …); missing = guess
    ///     from the value
    ///   - rowLabel: row number for notes
    ///   - existing: item → properties that already have a value on Wikidata (for `onlyIfEmpty`)
    ///   - existingQualified: item → property → existing statements with their qualifier values
    ///     (for `onlyIfEmpty` with `distinctQualifiers`, see `QSSchema.onlyIfEmptyQualified`)
    ///   - constraints: property → constraints; violations go into `Result.violations`
    public static func generate(schema: QSSchema, rows: [Int32], value: (Int32, String) -> String?,
                                datatypes: [String: String], numbers: NumberParser,
                                today: Date = Date(), rowLabel: @escaping (Int32) -> Int = { Int($0) + 1 },
                                existing: [String: Set<String>] = [:],
                                existingQualified: [String: [String: [QSQualifierValues]]] = [:],
                                constraints: [String: WDConstraints] = [:]) -> Result {
        var checker = QSConstraintCollector(constraints: constraints, rowLabel: rowLabel)
        var out: [String] = []
        var seenLines = Set<String>()
        var skipped: [SkipReason: [Int32]] = [:]
        var warnings: [String] = []
        var items = Set<String>()
        // new items: key (cell byte-identical) → lines without item prefix
        var newOrder: [String] = []
        var newLines: [String: [String]] = [:]
        var newSeen: [String: Set<String>] = [:]
        let todayValue = WDTime.today(today)
        var alreadySet = 0
        // “only if empty”: already filled in this run (item or new item → properties)
        var filled: [String: Set<String>] = [:]
        // the same with qualifier values (item → property → emitted combinations)
        var filledQualified: [String: [String: [QSQualifierValues]]] = [:]

        func warn(_ r: Int32, _ m: String) {
            if warnings.count < 200 { warnings.append(String(localized: "Row \(rowLabel(r)): \(m)")) }
        }

        // report schema errors once instead of generating broken commands
        var schemaWarnings: [String] = []
        for st in schema.statements {
            if !WDIDs.isPropertyID(st.property) {
                schemaWarnings.append(String(localized: "Statement without a valid property (“\(st.property)”) ignored"))
            }
            for q in st.qualifiers where !WDIDs.isPropertyID(q.property) {
                schemaWarnings.append(String(localized: "\(st.property): qualifier without a valid property ignored"))
            }
            for q in st.references where !WDIDs.isPropertyID(q.property) {
                schemaWarnings.append(String(localized: "\(st.property): reference without a valid property ignored"))
            }
        }
        warnings += Array(Set(schemaWarnings)).sorted()

        rowLoop: for r in rows {
            guard let itemRaw = value(r, schema.itemColumn) else {
                skipped[.missingColumn, default: []].append(r)
                continue
            }
            guard let cell = WDCell.parse(itemRaw) else {
                skipped[.noItem, default: []].append(r)
                continue
            }
            let isNew: Bool
            var item = ""
            switch cell.status {
            case .new:
                isNew = true
            case .matched:
                let ids = cell.ids
                guard !ids.isEmpty else { skipped[.noItem, default: []].append(r); continue rowLoop }
                guard ids.count == 1 else { skipped[.multipleItems, default: []].append(r); continue rowLoop }
                isNew = false
                item = ids[0]
            default:
                skipped[.unconfirmed, default: []].append(r)
                continue rowLoop
            }

            var lines: [String] = []
            var invalid = false

            // Bezeichnungen
            if isNew || schema.termsForExistingItems {
                for t in schema.terms {
                    guard let raw = resolveRaw(t.source, r, value, todayValue) else {
                        if t.source.column != nil { invalid = true; warn(r, String(localized: "Column “\(t.source.column!)” is missing")) }
                        continue
                    }
                    let texts = plainTexts(raw)
                    for s in texts where !s.isEmpty {
                        guard let q = quoted(s) else {
                            invalid = true
                            warn(r, String(localized: "\(t.kind.title) contains quotes, a tab or a line break"))
                            continue
                        }
                        lines.append("\(t.kind.prefix)\(t.lang)\t\(q)")
                        if t.kind != .alias { break } // only one label/description per language
                    }
                }
            }

            // Aussagen
            let itemKey = isNew ? "new:" + itemRaw : item
            for st in schema.statements where WDIDs.isPropertyID(st.property) {
                // convert qualifiers and references first (distinguishing by qualifier values)
                var snakErrors: [String] = []
                var tail = ""
                var qualValues: QSQualifierValues = [:]
                // emitted qualifier/reference values, checked only when the statement is really
                // created
                var snakOut: [(property: String, value: String, type: String?, role: WDPropertyRole)] = []
                for (snaks, prefix) in [(st.qualifiers, "P"), (st.references, "S")] {
                    for q in snaks where WDIDs.isPropertyID(q.property) {
                        guard let qraw = resolveRaw(q.value, r, value, todayValue) else { continue }
                        // “today” is always a point in time, even without a known datatype
                        let qtype = q.value.today == true ? "time" : datatypes[q.property]
                        let qc = convert(qraw, type: qtype, lang: q.value.lang, unit: q.value.unit, numbers: numbers)
                        if let e = qc.error { snakErrors.append("\(q.property): \(e)") }
                        let pid = prefix == "S" ? "S" + q.property.dropFirst() : q.property
                        for v in qc.values {
                            tail += "\t\(pid)\t\(v)"
                            snakOut.append((q.property, v, qtype, prefix == "P" ? .qualifier : .reference))
                        }
                        if prefix == "P" { qualValues[q.property, default: []] += qc.values.map(QSMatchValue.fromQS) }
                    }
                }
                let distinct = st.effectiveDistinctQualifiers
                if st.onlyIfEmpty {
                    if distinct.isEmpty {
                        if !isNew, existing[item]?.contains(st.property) == true { alreadySet += 1; continue }
                        if filled[itemKey]?.contains(st.property) == true { alreadySet += 1; continue }
                    } else {
                        let same = { (other: QSQualifierValues) in QSMatchValue.same(other, qualValues, in: distinct) }
                        if !isNew, existingQualified[item]?[st.property]?.contains(where: same) == true { alreadySet += 1; continue }
                        if filledQualified[itemKey]?[st.property]?.contains(where: same) == true { alreadySet += 1; continue }
                    }
                }
                guard let raw = resolveRaw(st.value, r, value, todayValue) else {
                    if st.value.column != nil { invalid = true; warn(r, String(localized: "Column “\(st.value.column!)” is missing")) }
                    continue
                }
                let type = st.value.today == true ? "time" : datatypes[st.property]
                let conv = convert(raw, type: type, lang: st.value.lang, unit: st.value.unit, numbers: numbers)
                if let e = conv.error { invalid = true; warn(r, "\(st.property): \(e)") }
                if conv.values.isEmpty { continue }
                for e in snakErrors { invalid = true; warn(r, e) }
                for v in conv.values { lines.append("\(st.property)\t\(v)\(tail)") }
                if !constraints.isEmpty {
                    let exItem = isNew ? nil : item
                    for v in conv.values {
                        checker.checkValue(v, property: st.property, type: type, role: .main, statement: nil,
                                           item: exItem, row: r, today: todayValue)
                    }
                    for s in snakOut {
                        checker.checkValue(s.value, property: s.property, type: s.type, role: s.role, statement: st.property,
                                           item: exItem, row: r, today: todayValue)
                    }
                    let qset = Set(snakOut.filter { $0.role == .qualifier }.map(\.property))
                    checker.checkStatement(property: st.property, qualifiers: qset,
                                           hasReference: snakOut.contains { $0.role == .reference }, item: exItem, row: r)
                    var qmap: [String: [String]] = [:]
                    for s in snakOut where s.role == .qualifier { qmap[s.property, default: []].append(QSMatchValue.normalizedKey(s.value)) }
                    for v in conv.values { checker.noteValue(v, property: st.property, itemKey: itemKey, qualifiers: qmap, row: r) }
                }
                if st.onlyIfEmpty {
                    filled[itemKey, default: []].insert(st.property)
                    if !distinct.isEmpty {
                        filledQualified[itemKey, default: [:]][st.property, default: []]
                            .append(qualValues.filter { distinct.contains($0.key) })
                    }
                }
            }

            if invalid { skipped[.invalidValue, default: []].append(r) }
            if lines.isEmpty { continue }

            if isNew {
                let key = itemRaw
                if newLines[key] == nil {
                    newOrder.append(key)
                    newLines[key] = []
                    newSeen[key] = []
                }
                for l in lines where newSeen[key]!.insert(l).inserted { newLines[key]!.append(l) }
            } else {
                items.insert(item)
                for l in lines {
                    let full = "\(item)\t\(l)"
                    if seenLines.insert(full).inserted { out.append(full) }
                }
            }
        }

        // New items: CREATE + all lines directly after it (LAST = most recently created item)
        var newCount = 0
        for key in newOrder {
            guard let ls = newLines[key], !ls.isEmpty else { continue }
            newCount += 1
            out.append("CREATE")
            for l in ls { out.append("LAST\t\(l)") }
        }
        let text = out.isEmpty ? "" : out.joined(separator: "\n") + "\n"
        return Result(text: text, commands: out.count, items: items.count, newItems: newCount,
                      alreadySet: alreadySet, skipped: skipped, warnings: warnings, violations: checker.finish())
    }

    // MARK: Values

    static func resolveRaw(_ src: QSSource, _ r: Int32, _ value: (Int32, String) -> String?, _ today: String) -> String? {
        if src.today == true { return today }
        if let id = src.item, !id.isEmpty { return id }
        if let c = src.column { return value(r, c) }
        return src.constant ?? ""
    }

    /// Texts of a cell: Wikidata cell → values (text or label), otherwise the text.
    static func plainTexts(_ raw: String) -> [String] {
        if let c = WDCell.parse(raw) {
            return c.values.map { $0.text ?? $0.label ?? "" }
        }
        return [raw.trimmingCharacters(in: .whitespaces)]
    }

    /// `"Text"` — nil if the text contains quotes, TAB or a line break.
    static func quoted(_ s: String) -> String? {
        if s.contains(where: { $0 == "\"" || $0 == "\t" || $0.isNewline }) { return nil }
        return "\"\(s)\""
    }

    public struct Converted: Equatable {
        public var values: [String]
        public var error: String?
    }

    /// Language of monolingual text when neither the cell nor the source names one (schemas saved
    /// before the language field existed): the user's preferred language.
    public static var defaultLanguage: String { UILanguage.preferredContentLanguage }

    /// Cell value → QuickStatements values for a datatype. `unit` applies to quantities without
    /// their own unit.
    public static func convert(_ raw: String, type: String?, lang: String?, unit: String? = nil,
                               numbers: NumberParser) -> Converted {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return Converted(values: []) }
        let cell = WDCell.parse(raw)
        let t = type ?? guessType(cell: cell, raw: trimmed)

        switch t {
        case "wikibase-item", "wikibase-property", "wikibase-lexeme", "wikibase-form", "wikibase-sense":
            // values without a QID (text, candidates, no match, new item) are silently ignored — no
            // statement, but no error either (columns with QIDs are often incomplete)
            if let cell {
                guard cell.status == .matched else { return Converted(values: []) }
                return Converted(values: cell.ids)
            }
            if t == "wikibase-property", WDIDs.isPropertyID(trimmed) { return Converted(values: [trimmed]) }
            return Converted(values: WDIDs.items(in: trimmed))

        case "time":
            if let cell {
                let ts = cell.values.compactMap(\.time)
                return ts.isEmpty ? Converted(values: [], error: String(localized: "not a point in time")) : Converted(values: ts)
            }
            guard let ts = WDTime.fromText(trimmed) else { return Converted(values: [], error: String(localized: "“\(trimmed)” is not a date")) }
            return Converted(values: [ts])

        case "quantity":
            if let cell {
                let vs = cell.values.compactMap { v -> String? in
                    guard let a = v.amount else { return nil }
                    return quantity(a, unit: v.unit ?? unit)
                }
                return vs.isEmpty ? Converted(values: [], error: String(localized: "not a quantity")) : Converted(values: vs)
            }
            guard let d = numbers.parse(trimmed), d.isFinite else { return Converted(values: [], error: String(localized: "“\(trimmed)” is not a number")) }
            return Converted(values: [quantity(WDNumber.format(d), unit: unit)])

        case "globe-coordinate":
            if let cell {
                let vs = cell.values.compactMap { v -> String? in
                    guard let la = v.lat, let lo = v.lon else { return nil }
                    return "@\(WDNumber.format(la))/\(WDNumber.format(lo))"
                }
                return vs.isEmpty ? Converted(values: [], error: String(localized: "not a coordinate")) : Converted(values: vs)
            }
            let parts = trimmed.split(whereSeparator: { $0 == "," || $0 == "/" || $0 == ";" || $0 == " " })
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard parts.count == 2, let la = Double(parts[0]), let lo = Double(parts[1]),
                  abs(la) <= 90, abs(lo) <= 180 else {
                return Converted(values: [], error: String(localized: "“\(trimmed)” is not a coordinate (52.52, 13.405)"))
            }
            return Converted(values: ["@\(WDNumber.format(la))/\(WDNumber.format(lo))"])

        case "monolingualtext":
            let pairs: [(String, String)]
            if let cell {
                pairs = cell.values.map { ($0.lang ?? lang ?? defaultLanguage, $0.text ?? $0.label ?? "") }
            } else {
                pairs = [(lang ?? defaultLanguage, trimmed)]
            }
            var out: [String] = []
            for (l, s) in pairs where !s.isEmpty {
                guard isLanguageCode(l) else {
                    return Converted(values: out, error: l.isEmpty ? String(localized: "Language for “\(s)” is missing") : String(localized: "“\(l)” is not a language code"))
                }
                guard let q = quoted(s) else { return Converted(values: out, error: String(localized: "Text contains quotes, a tab or a line break")) }
                out.append("\(l):\(q)")
            }
            return Converted(values: out)

        default: // string, external-id, url, commonsMedia, …
            let texts = cell.map { $0.values.map { $0.text ?? $0.label ?? $0.id ?? "" } } ?? [trimmed]
            var out: [String] = []
            for s in texts where !s.isEmpty {
                guard let q = quoted(s) else { return Converted(values: out, error: String(localized: "Text contains quotes, a tab or a line break")) }
                out.append(q)
            }
            return Converted(values: out)
        }
    }

    /// Wikidata language code: lowercase letters, digits and hyphens, starting with a letter (de,
    /// en, de-ch, zh-hans, be-tarask).
    public static func isLanguageCode(_ l: String) -> Bool {
        guard let f = l.first, f.isASCII, f.isLowercase, l.count <= 20 else { return false }
        return l.allSatisfy { ($0.isASCII && ($0.isLowercase || $0.isNumber)) || $0 == "-" }
    }

    /// `12.5` or `12.5U11573` (QuickStatements: U + number of the unit).
    static func quantity(_ amount: String, unit: String?) -> String {
        var a = amount
        if a.hasPrefix("+") { a.removeFirst() }
        if let u = unit, WDIDs.isItemID(u) { return a + "U" + u.dropFirst() }
        return a
    }

    /// Without a known datatype: guess from the value.
    static func guessType(cell: WDCell?, raw: String) -> String {
        if let v = cell?.values.first {
            if v.id != nil { return "wikibase-item" }
            if v.time != nil { return "time" }
            if v.amount != nil { return "quantity" }
            if v.lat != nil { return "globe-coordinate" }
            if v.lang != nil { return "monolingualtext" }
            return "string"
        }
        if WDIDs.isItemID(raw) { return "wikibase-item" }
        if (raw.hasPrefix("+") || raw.hasPrefix("-")), raw.contains("T00:00:00Z") { return "time" }
        return "string"
    }
}

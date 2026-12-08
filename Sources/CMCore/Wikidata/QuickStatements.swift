import Foundation

// MARK: Schema (Sidecar `‹Datei›.wikidata.json`)

/// Woher ein Wert kommt: Spalte (über ihren Titel), fester Wert, feste Q-ID oder heute.
public struct QSSource: Codable, Equatable, Sendable {
    public var column: String?
    public var constant: String?
    /// Feste Q-ID (über die Wikidata-Suche gewählt) und ihr Label für die Anzeige
    public var item: String?
    public var itemLabel: String?
    public var today: Bool?
    /// Sprache bei einsprachigem Text aus einer Spalte (Standard „de“).
    public var lang: String?

    public init(column: String? = nil, constant: String? = nil, item: String? = nil, itemLabel: String? = nil,
                today: Bool? = nil, lang: String? = nil) {
        self.column = column
        self.constant = constant
        self.item = item
        self.itemLabel = itemLabel
        self.today = today
        self.lang = lang
    }

    public static func column(_ t: String) -> QSSource { QSSource(column: t) }
    public static func constant(_ v: String) -> QSSource { QSSource(constant: v) }
    public static func item(_ id: String, _ label: String? = nil) -> QSSource { QSSource(item: id, itemLabel: label) }
    public static var now: QSSource { QSSource(today: true) }

    public var isEmpty: Bool { column == nil && (constant ?? "").isEmpty && (item ?? "").isEmpty && today != true }
}

/// Qualifikator oder Referenz: Property + Wert.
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
    /// Nur einfügen, wenn das Item für diese Property noch keinen Wert hat.
    public var onlyIfEmpty: Bool

    public init(property: String, value: QSSource, qualifiers: [QSSnak] = [], references: [QSSnak] = [], onlyIfEmpty: Bool = false) {
        self.property = property
        self.value = value
        self.qualifiers = qualifiers
        self.references = references
        self.onlyIfEmpty = onlyIfEmpty
    }

    enum CodingKeys: String, CodingKey { case property, value, qualifiers, references, onlyIfEmpty }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        property = try c.decode(String.self, forKey: .property)
        value = try c.decode(QSSource.self, forKey: .value)
        qualifiers = try c.decodeIfPresent([QSSnak].self, forKey: .qualifiers) ?? []
        references = try c.decodeIfPresent([QSSnak].self, forKey: .references) ?? []
        onlyIfEmpty = try c.decodeIfPresent(Bool.self, forKey: .onlyIfEmpty) ?? false
    }
}

public struct QSTerm: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case label, description, alias
        public var title: String {
            switch self {
            case .label: "Bezeichnung"
            case .description: "Beschreibung"
            case .alias: "Alias"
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
    /// Titel der Wikidata-Spalte mit den Items
    public var itemColumn: String
    public var terms: [QSTerm]
    public var statements: [QSStatement]
    /// Bezeichnungen auch für bestehende Items schreiben (Standard: nur neue)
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

    /// Alle verwendeten Properties (für das Laden der Datentypen).
    public var properties: [String] {
        var out: [String] = []
        for s in statements {
            out.append(s.property)
            out += s.qualifiers.map(\.property)
            out += s.references.map(\.property)
        }
        return Array(Set(out)).sorted(by: WDCell.propertyOrder)
    }

    /// Properties mit „nur einfügen, wenn kein Wert vorhanden“.
    public var onlyIfEmptyProperties: [String] {
        Array(Set(statements.filter(\.onlyIfEmpty).map(\.property))).sorted(by: WDCell.propertyOrder)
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

// MARK: Erzeugen

/// Erzeugt QuickStatements v1 (TAB-getrennt) aus Tabelle + Schema.
public enum QSGenerator {
    public enum SkipReason: String, CaseIterable, Sendable {
        case noItem = "Keine Wikidata-Zelle in der Item-Spalte"
        case unconfirmed = "Item nicht bestätigt"
        case multipleItems = "Mehrere Items in der Item-Zelle"
        case invalidValue = "Ungültiger Wert"
        case missingColumn = "Spalte fehlt"
    }

    public struct Result: Sendable {
        public var text: String
        public var commands: Int
        public var items: Int
        public var newItems: Int
        /// Aussagen, die wegen „nur wenn kein Wert vorhanden“ entfallen sind
        public var alreadySet: Int
        /// Grund → Quellzeilen
        public var skipped: [SkipReason: [Int32]]
        /// Einzelne Hinweise (z. B. „Zeile 12, P569: „gestern“ ist kein Datum“), höchstens 200
        public var warnings: [String]
    }

    /// - Parameters:
    ///   - rows: Quellzeilen in Ausgabereihenfolge
    ///   - value: Zellwert für (Quellzeile, Spaltentitel); nil = Spalte fehlt
    ///   - datatypes: Property → Wikidata-Datentyp (`wikibase-item`, `time`, …); fehlend = aus dem Wert raten
    ///   - rowLabel: Zeilennummer für Hinweise
    ///   - existing: Item → Properties, die auf Wikidata schon einen Wert haben (für `onlyIfEmpty`)
    public static func generate(schema: QSSchema, rows: [Int32], value: (Int32, String) -> String?,
                                datatypes: [String: String], numbers: NumberParser,
                                today: Date = Date(), rowLabel: (Int32) -> Int = { Int($0) + 1 },
                                existing: [String: Set<String>] = [:]) -> Result {
        var out: [String] = []
        var seenLines = Set<String>()
        var skipped: [SkipReason: [Int32]] = [:]
        var warnings: [String] = []
        var items = Set<String>()
        // neue Items: Schlüssel (Zelle byte-gleich) → Zeilen ohne Item-Präfix
        var newOrder: [String] = []
        var newLines: [String: [String]] = [:]
        var newSeen: [String: Set<String>] = [:]
        let todayValue = WDTime.today(today)
        var alreadySet = 0
        // „nur wenn leer“: in diesem Lauf schon befüllt (Item bzw. neues Item → Properties)
        var filled: [String: Set<String>] = [:]

        func warn(_ r: Int32, _ m: String) {
            if warnings.count < 200 { warnings.append("Zeile \(rowLabel(r)): \(m)") }
        }

        // Schema-Fehler einmal melden statt kaputte Befehle zu erzeugen
        var schemaWarnings: [String] = []
        for st in schema.statements {
            if !WDIDs.isPropertyID(st.property) {
                schemaWarnings.append("Aussage ohne gültige Property („\(st.property)“) ignoriert")
            }
            for q in st.qualifiers where !WDIDs.isPropertyID(q.property) {
                schemaWarnings.append("\(st.property): Qualifikator ohne gültige Property ignoriert")
            }
            for q in st.references where !WDIDs.isPropertyID(q.property) {
                schemaWarnings.append("\(st.property): Referenz ohne gültige Property ignoriert")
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
                        if t.source.column != nil { invalid = true; warn(r, "Spalte „\(t.source.column!)“ fehlt") }
                        continue
                    }
                    let texts = plainTexts(raw)
                    for s in texts where !s.isEmpty {
                        guard let q = quoted(s) else {
                            invalid = true
                            warn(r, "\(t.kind.title) enthält Anführungszeichen, Tabulator oder Zeilenumbruch")
                            continue
                        }
                        lines.append("\(t.kind.prefix)\(t.lang)\t\(q)")
                        if t.kind != .alias { break } // nur ein Label/eine Beschreibung je Sprache
                    }
                }
            }

            // Aussagen
            let itemKey = isNew ? "new:" + itemRaw : item
            for st in schema.statements where WDIDs.isPropertyID(st.property) {
                if st.onlyIfEmpty {
                    if !isNew, existing[item]?.contains(st.property) == true { alreadySet += 1; continue }
                    if filled[itemKey]?.contains(st.property) == true { alreadySet += 1; continue }
                }
                guard let raw = resolveRaw(st.value, r, value, todayValue) else {
                    if st.value.column != nil { invalid = true; warn(r, "Spalte „\(st.value.column!)“ fehlt") }
                    continue
                }
                let type = st.value.today == true ? "time" : datatypes[st.property]
                let conv = convert(raw, type: type, lang: st.value.lang, numbers: numbers)
                if let e = conv.error { invalid = true; warn(r, "\(st.property): \(e)") }
                if conv.values.isEmpty { continue }
                var tail = ""
                for (snaks, prefix) in [(st.qualifiers, "P"), (st.references, "S")] {
                    for q in snaks where WDIDs.isPropertyID(q.property) {
                        guard let qraw = resolveRaw(q.value, r, value, todayValue) else { continue }
                        // „heute“ ist immer ein Zeitpunkt, auch ohne bekannten Datentyp
                        let qtype = q.value.today == true ? "time" : datatypes[q.property]
                        let qc = convert(qraw, type: qtype, lang: q.value.lang, numbers: numbers)
                        if let e = qc.error { invalid = true; warn(r, "\(q.property): \(e)") }
                        let pid = prefix == "S" ? "S" + q.property.dropFirst() : q.property
                        for v in qc.values { tail += "\t\(pid)\t\(v)" }
                    }
                }
                for v in conv.values { lines.append("\(st.property)\t\(v)\(tail)") }
                if st.onlyIfEmpty { filled[itemKey, default: []].insert(st.property) }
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

        // Neue Items: CREATE + alle Zeilen direkt dahinter (LAST = zuletzt angelegtes Item)
        var newCount = 0
        for key in newOrder {
            guard let ls = newLines[key], !ls.isEmpty else { continue }
            newCount += 1
            out.append("CREATE")
            for l in ls { out.append("LAST\t\(l)") }
        }
        let text = out.isEmpty ? "" : out.joined(separator: "\n") + "\n"
        return Result(text: text, commands: out.count, items: items.count, newItems: newCount,
                      alreadySet: alreadySet, skipped: skipped, warnings: warnings)
    }

    // MARK: Werte

    static func resolveRaw(_ src: QSSource, _ r: Int32, _ value: (Int32, String) -> String?, _ today: String) -> String? {
        if src.today == true { return today }
        if let id = src.item, !id.isEmpty { return id }
        if let c = src.column { return value(r, c) }
        return src.constant ?? ""
    }

    /// Texte einer Zelle: Wikidata-Zelle → Werte (Text bzw. Label), sonst der Text.
    static func plainTexts(_ raw: String) -> [String] {
        if let c = WDCell.parse(raw) {
            return c.values.map { $0.text ?? $0.label ?? "" }
        }
        return [raw.trimmingCharacters(in: .whitespaces)]
    }

    /// `"Text"` — nil, wenn der Text Anführungszeichen, TAB oder Zeilenumbruch enthält.
    static func quoted(_ s: String) -> String? {
        if s.contains(where: { $0 == "\"" || $0 == "\t" || $0.isNewline }) { return nil }
        return "\"\(s)\""
    }

    public struct Converted: Equatable {
        public var values: [String]
        public var error: String?
    }

    /// Zellwert → QuickStatements-Werte für einen Datentyp.
    public static func convert(_ raw: String, type: String?, lang: String?, numbers: NumberParser) -> Converted {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return Converted(values: []) }
        let cell = WDCell.parse(raw)
        let t = type ?? guessType(cell: cell, raw: trimmed)

        switch t {
        case "wikibase-item", "wikibase-property", "wikibase-lexeme", "wikibase-form", "wikibase-sense":
            if let cell {
                if cell.status == .new { return Converted(values: [], error: "Verweis auf ein neues Item ist nicht möglich") }
                guard cell.status == .matched else { return Converted(values: [], error: "„\(cell.displayText)“ ist nicht bestätigt") }
                return Converted(values: cell.ids)
            }
            let ids = WDIDs.items(in: trimmed)
            if t == "wikibase-property", WDIDs.isPropertyID(trimmed) { return Converted(values: [trimmed]) }
            if ids.isEmpty { return Converted(values: [], error: "„\(trimmed)“ enthält keine QID") }
            return Converted(values: ids)

        case "time":
            if let cell {
                let ts = cell.values.compactMap(\.time)
                return ts.isEmpty ? Converted(values: [], error: "kein Zeitpunkt") : Converted(values: ts)
            }
            guard let ts = WDTime.fromText(trimmed) else { return Converted(values: [], error: "„\(trimmed)“ ist kein Datum") }
            return Converted(values: [ts])

        case "quantity":
            if let cell {
                let vs = cell.values.compactMap { v -> String? in
                    guard let a = v.amount else { return nil }
                    return quantity(a, unit: v.unit)
                }
                return vs.isEmpty ? Converted(values: [], error: "keine Menge") : Converted(values: vs)
            }
            guard let d = numbers.parse(trimmed), d.isFinite else { return Converted(values: [], error: "„\(trimmed)“ ist keine Zahl") }
            return Converted(values: [quantity(WDNumber.format(d), unit: nil)])

        case "globe-coordinate":
            if let cell {
                let vs = cell.values.compactMap { v -> String? in
                    guard let la = v.lat, let lo = v.lon else { return nil }
                    return "@\(WDNumber.format(la))/\(WDNumber.format(lo))"
                }
                return vs.isEmpty ? Converted(values: [], error: "keine Koordinate") : Converted(values: vs)
            }
            let parts = trimmed.split(whereSeparator: { $0 == "," || $0 == "/" || $0 == ";" || $0 == " " })
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard parts.count == 2, let la = Double(parts[0]), let lo = Double(parts[1]),
                  abs(la) <= 90, abs(lo) <= 180 else {
                return Converted(values: [], error: "„\(trimmed)“ ist keine Koordinate (52.52, 13.405)")
            }
            return Converted(values: ["@\(WDNumber.format(la))/\(WDNumber.format(lo))"])

        case "monolingualtext":
            let pairs: [(String, String)]
            if let cell {
                pairs = cell.values.map { ($0.lang ?? lang ?? "de", $0.text ?? $0.label ?? "") }
            } else {
                pairs = [(lang ?? "de", trimmed)]
            }
            var out: [String] = []
            for (l, s) in pairs where !s.isEmpty {
                guard let q = quoted(s) else { return Converted(values: out, error: "Text enthält Anführungszeichen, Tabulator oder Zeilenumbruch") }
                out.append("\(l):\(q)")
            }
            return Converted(values: out)

        default: // string, external-id, url, commonsMedia, …
            let texts = cell.map { $0.values.map { $0.text ?? $0.label ?? $0.id ?? "" } } ?? [trimmed]
            var out: [String] = []
            for s in texts where !s.isEmpty {
                guard let q = quoted(s) else { return Converted(values: out, error: "Text enthält Anführungszeichen, Tabulator oder Zeilenumbruch") }
                out.append(q)
            }
            return Converted(values: out)
        }
    }

    /// `12.5` bzw. `12.5U11573` (QuickStatements: U + Nummer der Einheit).
    static func quantity(_ amount: String, unit: String?) -> String {
        var a = amount
        if a.hasPrefix("+") { a.removeFirst() }
        if let u = unit, WDIDs.isItemID(u) { return a + "U" + u.dropFirst() }
        return a
    }

    /// Ohne bekannten Datentyp: aus dem Wert raten.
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

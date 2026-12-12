import Foundation

// MARK: Constraints of a property (P2302)

/// Kind of property constraint that can be checked without further queries (only from the property
/// and the values of the export — like the “issues” in OpenRefine).
public enum WDConstraintKind: String, Codable, CaseIterable, Sendable {
    case format, units, integer, range, oneOf, scope
    case allowedQualifiers, requiredQualifier, citationNeeded
    case singleValue, distinctValues

    /// QID of the constraint type on Wikidata
    public static let byItem: [String: WDConstraintKind] = [
        "Q21502404": .format,
        "Q21514353": .units,
        "Q52848401": .integer,
        "Q21510860": .range,
        "Q21510859": .oneOf,
        "Q53869507": .scope,
        "Q21510851": .allowedQualifiers,
        "Q21510856": .requiredQualifier,
        "Q54554025": .citationNeeded,
        "Q19474404": .singleValue,
        "Q52060874": .singleValue, // “single best value” — QuickStatements sets no rank
        "Q21502410": .distinctValues,
    ]

    public var title: String {
        switch self {
        case .format: String(localized: "Format")
        case .units: String(localized: "Unit")
        case .integer: String(localized: "Integer")
        case .range: String(localized: "Range")
        case .oneOf: String(localized: "Allowed values")
        case .scope: String(localized: "Scope")
        case .allowedQualifiers: String(localized: "Allowed qualifiers")
        case .requiredQualifier: "Pflicht-Qualifikator"
        case .citationNeeded: String(localized: "Citation needed")
        case .singleValue: String(localized: "Single value")
        case .distinctValues: String(localized: "Distinct value")
        }
    }
}

extension WDConstraintKind: CodingKeyRepresentable {}

/// Where a property is used (constraint “property scope”, P5314).
public enum WDPropertyRole: String, Codable, Sendable {
    case main, qualifier, reference

    public static let byItem: [String: WDPropertyRole] = [
        "Q54828448": .main, "Q54828449": .qualifier, "Q54828450": .reference,
    ]

    public var title: String {
        switch self {
        case .main: String(localized: "Statement")
        case .qualifier: String(localized: "Qualifier")
        case .reference: String(localized: "Reference")
        }
    }
}

/// The checkable constraints of a property (from P2302; deprecated ones are skipped when loading).
public struct WDConstraints: Codable, Equatable, Sendable {
    /// format as a regular expression (whole value), P1793
    public var formats: [String] = []
    /// allowed units (QIDs) and whether “no unit” is allowed
    public var units: [String] = []
    public var unitsAllowNone = false
    public var hasUnitsConstraint = false
    /// type of unit (P2876), e.g. Q8142 currency
    public var unitType: String?
    public var integer = false
    /// range for quantities (P2313/P2312)
    public var minQuantity: Double?
    public var maxQuantity: Double?
    /// range for points in time (P2310/P2311, WD time); `maxDateNow` = “unknown value” = today
    public var minDate: String?
    public var maxDate: String?
    public var maxDateNow = false
    /// allowed values (QIDs), P2305
    public var oneOf: [String] = []
    /// erlaubte Verwendung, nil = beliebig
    public var scope: [WDPropertyRole]?
    /// allowed qualifiers, nil = any ([] = none)
    public var allowedQualifiers: [String]?
    public var requiredQualifiers: [String] = []
    public var citationNeeded = false
    public var singleValue = false
    /// qualifiers by which several values are allowed (P4155, e.g. P585 for donations)
    public var separators: [String] = []
    public var distinctValues = false
    /// exceptions (items, P2303) per constraint
    public var exceptions: [WDConstraintKind: [String]] = [:]
    /// mandatory constraints (P2316 = Q21502408); the others are suggestions
    public var mandatory: Set<WDConstraintKind> = []

    public init() {}

    /// Without a unit the value would be wrong (e.g. donations P8093 without currency).
    public var requiresUnit: Bool { !unitsAllowNone && (!units.isEmpty || unitType != nil) }
    public var isCurrency: Bool { unitType == "Q8142" }

    public var isEmpty: Bool { self == WDConstraints() }

    func excepts(_ kind: WDConstraintKind, item: String?) -> Bool {
        guard let item, let ex = exceptions[kind] else { return false }
        return ex.contains(item)
    }
}

// MARK: Checking

/// A violation, summarized over all rows.
public struct QSViolation: Sendable, Equatable, Identifiable {
    public var property: String
    public var kind: WDConstraintKind
    /// how the property was used, for qualifiers/references with the statement (“qualifier of
    /// P8093”)
    public var context: String?
    public var message: String
    /// first example (“Row 12: …”)
    public var example: String
    public var rows: [Int32]
    public var mandatory: Bool

    public var id: String { "\(property)/\(kind.rawValue)/\(context ?? "")/\(message)" }
}

/// Collects violations during generation (one instance per run, not thread-safe).
struct QSConstraintCollector {
    let constraints: [String: WDConstraints]
    let rowLabel: (Int32) -> Int
    private var found: [String: QSViolation] = [:]
    private var order: [String] = []
    private var regexCache: [String: NSRegularExpression?] = [:]
    /// single value: item + property + separator values → (values, rows)
    private var single: [String: (values: Set<String>, rows: [Int32], property: String)] = [:]
    /// distinct value: property + value → (items, rows)
    private var distinct: [String: (items: Set<String>, rows: [Int32], property: String, value: String)] = [:]

    init(constraints: [String: WDConstraints], rowLabel: @escaping (Int32) -> Int) {
        self.constraints = constraints
        self.rowLabel = rowLabel
    }

    mutating func add(_ p: String, _ kind: WDConstraintKind, _ context: String?, _ message: String,
                      row: Int32, detail: String) {
        let key = "\(p)/\(kind.rawValue)/\(context ?? "")/\(message)"
        if found[key] == nil {
            order.append(key)
            found[key] = QSViolation(property: p, kind: kind, context: context, message: message,
                                     example: String(localized: "Row \(rowLabel(row)): \(detail)"), rows: [],
                                     mandatory: constraints[p]?.mandatory.contains(kind) == true)
        }
        if found[key]!.rows.last != row { found[key]!.rows.append(row) }
    }

    /// Single value (QuickStatements form) of a statement, qualifier or reference.
    mutating func checkValue(_ v: String, property p: String, type: String?, role: WDPropertyRole,
                             statement: String?, item: String?, row: Int32, today: String) {
        guard let c = constraints[p] else { return }
        let ctx = role == .main ? nil : String(localized: "\(role.title) of \(statement ?? "")")
        if let scope = c.scope, !scope.contains(role), !c.excepts(.scope, item: item) {
            add(p, .scope, ctx, String(localized: "not intended as \(role.title) (only \(scope.map(\.title).joined(separator: ", ")))"),
                row: row, detail: v)
        }
        let mv = QSMatchValue.fromQS(v)
        switch mv {
        case let .text(s):
            if type != "quantity" && type != "time" { checkFormat(s, c, p, ctx, item, row) }
        case let .monolingual(_, s):
            checkFormat(s, c, p, ctx, item, row)
        case let .entity(id):
            if !c.oneOf.isEmpty, !c.oneOf.contains(id), !c.excepts(.oneOf, item: item) {
                add(p, .oneOf, ctx, String(localized: "value not among the allowed ones"), row: row, detail: id)
            }
        case let .number(d):
            let unit = Self.unit(of: v)
            if !c.excepts(.units, item: item) {
                if unit == nil, c.requiresUnit {
                    add(p, .units, ctx, c.isCurrency ? String(localized: "currency missing") : String(localized: "unit missing"), row: row, detail: v)
                } else if let u = unit, c.hasUnitsConstraint, !c.units.contains(u) {
                    add(p, .units, ctx, c.units.isEmpty ? String(localized: "no unit allowed") : String(localized: "unit \(u) not allowed"), row: row, detail: v)
                }
            }
            if c.integer, d.rounded() != d, !c.excepts(.integer, item: item) {
                add(p, .integer, ctx, String(localized: "not an integer"), row: row, detail: v)
            }
            if !c.excepts(.range, item: item) {
                if let lo = c.minQuantity, d < lo {
                    add(p, .range, ctx, String(localized: "less than \(WDNumber.format(lo))"), row: row, detail: v)
                }
                if let hi = c.maxQuantity, d > hi {
                    add(p, .range, ctx, String(localized: "greater than \(WDNumber.format(hi))"), row: row, detail: v)
                }
            }
        case let .time(t):
            guard !c.excepts(.range, item: item) else { break }
            if let lo = c.minDate.flatMap(WDTime.parts), Self.compare(t, lo) < 0 {
                add(p, .range, ctx, String(localized: "before \(WDTime.display(c.minDate!))"), row: row, detail: WDTime.display(v))
            }
            let hiString = c.maxDateNow ? today : c.maxDate
            if let hs = hiString, let hi = WDTime.parts(hs), Self.compare(t, hi) > 0 {
                add(p, .range, ctx, c.maxDateNow ? String(localized: "lies in the future") : String(localized: "after \(WDTime.display(hs))"),
                    row: row, detail: WDTime.display(v))
            }
        case .coordinate:
            break
        }
    }

    private mutating func checkFormat(_ s: String, _ c: WDConstraints, _ p: String, _ ctx: String?, _ item: String?, _ row: Int32) {
        guard !c.formats.isEmpty, !c.excepts(.format, item: item) else { return }
        for f in c.formats {
            if regexCache[f] == nil {
                regexCache[f] = .some(try? NSRegularExpression(pattern: "^(?:\(f))$"))
            }
            guard let re = regexCache[f] ?? nil else { continue } // unusable pattern: don't check
            let ns = s as NSString
            if re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) == nil {
                add(p, .format, ctx, String(localized: "does not match the format"), row: row, detail: String(localized: "“\(s)” (pattern \(f))"))
                return
            }
        }
    }

    /// An emitted statement: qualifiers and references.
    mutating func checkStatement(property p: String, qualifiers: Set<String>, hasReference: Bool,
                                 item: String?, row: Int32) {
        guard let c = constraints[p] else { return }
        if let allowed = c.allowedQualifiers, !c.excepts(.allowedQualifiers, item: item) {
            for q in qualifiers.sorted(by: WDCell.propertyOrder) where !allowed.contains(q) {
                add(p, .allowedQualifiers, nil, String(localized: "qualifier \(q) not allowed"), row: row, detail: q)
            }
        }
        if !c.excepts(.requiredQualifier, item: item) {
            for q in c.requiredQualifiers where !qualifiers.contains(q) {
                add(p, .requiredQualifier, nil, String(localized: "qualifier \(q) missing"), row: row, detail: String(localized: "without \(q)"))
            }
        }
        if c.citationNeeded, !hasReference, !c.excepts(.citationNeeded, item: item) {
            add(p, .citationNeeded, nil, String(localized: "statement without reference"), row: row, detail: String(localized: "without reference"))
        }
    }

    /// For “single value”/“distinct value” across the whole export.
    mutating func noteValue(_ v: String, property p: String, itemKey: String, qualifiers: [String: [String]], row: Int32) {
        guard let c = constraints[p] else { return }
        if c.singleValue {
            let sep = c.separators.sorted().map { "\($0)=\((qualifiers[$0] ?? []).sorted().joined(separator: ","))" }
            let key = ([itemKey, p] + sep).joined(separator: "\u{1F}")
            var e = single[key] ?? ([], [], p)
            e.values.insert(QSMatchValue.normalizedKey(v))
            if e.rows.last != row { e.rows.append(row) }
            single[key] = e
        }
        if c.distinctValues {
            let key = p + "\u{1F}" + QSMatchValue.normalizedKey(v)
            var e = distinct[key] ?? ([], [], p, v)
            e.items.insert(itemKey)
            if e.rows.last != row { e.rows.append(row) }
            distinct[key] = e
        }
    }

    mutating func finish() -> [QSViolation] {
        for (key, e) in single.sorted(by: { $0.value.rows.first ?? 0 < $1.value.rows.first ?? 0 }) where e.values.count > 1 {
            let item = key.split(separator: "\u{1F}").first.map(String.init)
            guard constraints[e.property]?.excepts(.singleValue, item: item) != true else { continue }
            let sepNote = constraints[e.property]?.separators.isEmpty == false ? String(localized: " (with equal separator qualifiers)") : ""
            for r in e.rows {
                add(e.property, .singleValue, nil, String(localized: "several values for the same item") + sepNote, row: r,
                    detail: String(localized: "\(e.values.count) values"))
            }
        }
        for (_, e) in distinct.sorted(by: { $0.value.rows.first ?? 0 < $1.value.rows.first ?? 0 }) where e.items.count > 1 {
            for r in e.rows {
                add(e.property, .distinctValues, nil, String(localized: "same value for several items"), row: r,
                    detail: String(localized: "\(e.value) on \(e.items.count) items"))
            }
        }
        return order.compactMap { found[$0] }
    }

    /// QID of the unit from `12.5U11573`.
    static func unit(of v: String) -> String? {
        guard let u = v.firstIndex(of: "U") else { return nil }
        let n = v[v.index(after: u)...]
        return n.isEmpty ? nil : "Q" + n
    }

    /// Comparison at the coarser precision of the two points in time.
    static func compare(_ a: WDTime.Parts, _ b: WDTime.Parts) -> Int {
        let p = min(a.precision, b.precision)
        let ka = [a.year, p >= 10 ? a.month : 0, p >= 11 ? a.day : 0]
        let kb = [b.year, p >= 10 ? b.month : 0, p >= 11 ? b.day : 0]
        return ka == kb ? 0 : (ka.lexicographicallyPrecedes(kb) ? -1 : 1)
    }
}

extension QSMatchValue {
    /// Key for “same value” (numbers numerically, time at precision).
    static func normalizedKey(_ v: String) -> String {
        switch fromQS(v) {
        case let .number(d): return "n:\(d)|" + (QSConstraintCollector.unit(of: v) ?? "")
        case let .entity(id): return "e:" + id.uppercased()
        case let .time(t): return "t:\(t.year)-\(t.precision >= 10 ? t.month : 0)-\(t.precision >= 11 ? t.day : 0)"
        default: return "s:" + v
        }
    }
}

// MARK: Hinweise im Schema

public enum QSSchemaHints {
    /// What in the schema itself already violates constraints (qualifiers, references, scope). One
    /// list of short texts per statement.
    public static func hints(for st: QSStatement, constraints: [String: WDConstraints],
                             label: (String) -> String = { $0 }) -> [String] {
        var out: [String] = []
        let qs = Set(st.qualifiers.map(\.property).filter(WDIDs.isPropertyID))
        if let c = constraints[st.property] {
            if let scope = c.scope, !scope.contains(.main) {
                out.append(String(localized: "\(label(st.property)) is not intended as a statement (only \(scope.map(\.title).joined(separator: ", ")))"))
            }
            for q in c.requiredQualifiers where !qs.contains(q) {
                out.append(String(localized: "Mandatory qualifier \(label(q)) is missing"))
            }
            if let allowed = c.allowedQualifiers {
                for q in qs.sorted(by: WDCell.propertyOrder) where !allowed.contains(q) {
                    out.append(String(localized: "Qualifier \(label(q)) is not allowed here"))
                }
            }
            if c.citationNeeded, st.references.isEmpty {
                out.append(String(localized: "Citation needed"))
            }
        }
        for (snaks, role) in [(st.qualifiers, WDPropertyRole.qualifier), (st.references, .reference)] {
            for s in snaks where WDIDs.isPropertyID(s.property) {
                if let scope = constraints[s.property]?.scope, !scope.contains(role) {
                    out.append(String(localized: "\(label(s.property)) is not intended as \(role.title)"))
                }
            }
        }
        return out
    }
}

import Foundation

/// A Wikidata value in a cell: item, text, point in time, quantity, coordinate or monolingual text
/// — optionally with rank and qualifiers. JSON keys: see the Wikidata section in CLAUDE.md.
public struct WDValue: Equatable, Sendable {
    /// item (Q…) or property (P…)
    public var id: String?
    /// Label (`l`)
    public var label: String?
    /// description (`d`) — candidates only
    public var desc: String?
    /// score 0–100 (`sc`) — candidates only
    public var score: Double?
    /// text, external ID, URL; with `lang` monolingual text (`v`)
    public var text: String?
    public var lang: String?
    /// Zeitpunkt im QuickStatements-Format `+1990-10-03T00:00:00Z/11` (`t`)
    public var time: String?
    /// quantity (`n`, without “+”, dot as decimal separator), unit (`u`, QID) and its label (`ul`)
    public var amount: String?
    public var unit: String?
    public var unitLabel: String?
    public var lat: Double?
    public var lon: Double?
    /// Rang (`r`): "p" bevorzugt, "d" veraltet, nil normal
    public var rank: String?
    /// Qualifikatoren (`q`) in Reihenfolge
    public var qualifiers: [WDQualifier]

    public init(id: String? = nil, label: String? = nil, desc: String? = nil, score: Double? = nil,
                text: String? = nil, lang: String? = nil, time: String? = nil,
                amount: String? = nil, unit: String? = nil, unitLabel: String? = nil,
                lat: Double? = nil, lon: Double? = nil, rank: String? = nil, qualifiers: [WDQualifier] = []) {
        self.id = id; self.label = label; self.desc = desc; self.score = score
        self.text = text; self.lang = lang; self.time = time
        self.amount = amount; self.unit = unit; self.unitLabel = unitLabel
        self.lat = lat; self.lon = lon; self.rank = rank; self.qualifiers = qualifiers
    }

    public static func item(_ id: String, _ label: String? = nil) -> WDValue { WDValue(id: id, label: label) }

    public var isItem: Bool { id != nil }

    /// Display without QID (the grid draws it separately).
    public var displayText: String {
        if let id { return label.map { $0.isEmpty ? id : $0 } ?? id }
        if let time { return WDTime.display(time) }
        if let amount {
            let u = unitLabel ?? unit
            return u.map { "\(amount) \($0)" } ?? amount
        }
        if let lat, let lon { return "\(WDNumber.format(lat)), \(WDNumber.format(lon))" }
        return text ?? ""
    }
}

public struct WDQualifier: Equatable, Sendable {
    public var property: String
    public var values: [WDValue]
    public init(property: String, values: [WDValue]) {
        self.property = property
        self.values = values
    }
}

/// Content of a Wikidata cell (reconciliation or extension).
public struct WDCell: Equatable, Sendable {
    public enum Status: String, Sendable, CaseIterable {
        /// confirmed
        case matched = "m"
        /// candidates, unconfirmed
        case candidates = "c"
        /// no candidate
        case none = "n"
        /// marked as new item
        case new = "new"
        /// not queried yet (error or cancelled) — “Continue” queries them again
        case pending = "e"

        public var title: String {
            switch self {
            case .matched: String(localized: "Confirmed")
            case .candidates: String(localized: "Candidates")
            case .none: String(localized: "No match")
            case .new: String(localized: "New item")
            case .pending: String(localized: "Not queried")
            }
        }
    }

    public static let version = 1
    /// At most this many candidates are stored in the cell.
    public static let maxCandidates = 3

    public var query: String?
    public var property: String?
    public var status: Status
    public var values: [WDValue]
    public var candidates: [WDValue]
    public var more: Bool

    public init(query: String? = nil, property: String? = nil, status: Status, values: [WDValue] = [],
                candidates: [WDValue] = [], more: Bool = false) {
        self.query = query
        self.property = property
        self.status = status
        self.values = values
        self.candidates = candidates
        self.more = more
    }

    // MARK: Erkennen

    private static let prefix: [UInt8] = Array("{\"wd\":".utf8)

    /// Does the text start like a Wikidata cell? A byte comparison, so ordinary columns don't get
    /// slower in sorting/filtering.
    @inline(__always)
    public static func isCell(_ s: String) -> Bool {
        var it = s.utf8.makeIterator()
        guard it.next() == 0x7B else { return false } // “{”
        for b in prefix.dropFirst() where it.next() != b { return false }
        return true
    }

    /// Read tolerantly (also hand-edited JSON); nil = not a valid cell.
    public static func parse(_ s: String) -> WDCell? {
        guard isCell(s), s.utf8.count <= maxBytes,
              let obj = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any],
              obj["wd"] != nil else { return nil }
        let statusRaw = obj["s"] as? String ?? "m"
        let status = Status(rawValue: statusRaw) ?? .matched
        return WDCell(query: obj["q"] as? String,
                      property: obj["p"] as? String,
                      status: status,
                      values: values(obj["m"], depth: 0),
                      candidates: values(obj["c"], depth: 0),
                      more: obj["more"] as? Bool ?? false)
    }

    /// Larger cells don't count as Wikidata cells (protection against huge JSON).
    public static let maxBytes = 1 << 20

    private static func values(_ any: Any?, depth: Int) -> [WDValue] {
        guard depth < 4, let arr = any as? [Any] else { return [] }
        return arr.compactMap { value($0 as? [String: Any], depth: depth) }
    }

    private static func value(_ o: [String: Any]?, depth: Int) -> WDValue? {
        guard let o else { return nil }
        func str(_ k: String) -> String? {
            if let s = o[k] as? String { return s }
            if let n = o[k] as? NSNumber { return n.stringValue }
            return nil
        }
        func dbl(_ k: String) -> Double? {
            if let n = o[k] as? NSNumber { return n.doubleValue }
            if let s = o[k] as? String { return Double(s) }
            return nil
        }
        var quals: [WDQualifier] = []
        if let q = o["q"] as? [String: Any] {
            // JSONSerialization loses the order → sort by P number
            for k in q.keys.sorted(by: WDCell.propertyOrder) {
                let vs = values(q[k], depth: depth + 1)
                if !vs.isEmpty { quals.append(WDQualifier(property: k, values: vs)) }
            }
        }
        let v = WDValue(id: str("id"), label: str("l"), desc: str("d"), score: dbl("sc"),
                        text: str("v"), lang: str("lang"), time: str("t"),
                        amount: str("n"), unit: str("u"), unitLabel: str("ul"),
                        lat: dbl("lat"), lon: dbl("lon"), rank: str("r"), qualifiers: quals)
        if v.id == nil && v.text == nil && v.time == nil && v.amount == nil && v.lat == nil { return nil }
        return v
    }

    /// P31 < P279 < P1082 (numerisch statt lexikografisch).
    public static func propertyOrder(_ a: String, _ b: String) -> Bool {
        let na = Int(a.dropFirst()), nb = Int(b.dropFirst())
        if let na, let nb, a.first == b.first { return na < nb }
        return a < b
    }

    // MARK: Schreiben

    /// Compact JSON with fixed key order, non-ASCII unescaped — equal content yields equal bytes
    /// (duplicates, filters, “all identical”).
    public func encoded() -> String {
        var o = "{\"wd\":\(Self.version)"
        if let query { o += ",\"q\":"; JSONOut.string(query, into: &o) }
        if let property { o += ",\"p\":"; JSONOut.string(property, into: &o) }
        o += ",\"s\":\"\(status.rawValue)\""
        if !values.isEmpty { o += ",\"m\":"; Self.encode(values, into: &o) }
        if !candidates.isEmpty { o += ",\"c\":"; Self.encode(candidates, into: &o) }
        if more { o += ",\"more\":true" }
        o += "}"
        return o
    }

    static func encode(_ vs: [WDValue], into o: inout String) {
        o += "["
        for (i, v) in vs.enumerated() {
            if i > 0 { o += "," }
            encode(v, into: &o)
        }
        o += "]"
    }

    static func encode(_ v: WDValue, into o: inout String) {
        var first = true
        func key(_ k: String) {
            o += first ? "{\"\(k)\":" : ",\"\(k)\":"
            first = false
        }
        if let s = v.id { key("id"); JSONOut.string(s, into: &o) }
        if let s = v.label { key("l"); JSONOut.string(s, into: &o) }
        if let s = v.desc { key("d"); JSONOut.string(s, into: &o) }
        if let d = v.score { key("sc"); o += WDNumber.format(d) }
        if let s = v.text { key("v"); JSONOut.string(s, into: &o) }
        if let s = v.lang { key("lang"); JSONOut.string(s, into: &o) }
        if let s = v.time { key("t"); JSONOut.string(s, into: &o) }
        if let s = v.amount { key("n"); JSONOut.string(s, into: &o) }
        if let s = v.unit { key("u"); JSONOut.string(s, into: &o) }
        if let s = v.unitLabel { key("ul"); JSONOut.string(s, into: &o) }
        if let d = v.lat { key("lat"); o += WDNumber.format(d) }
        if let d = v.lon { key("lon"); o += WDNumber.format(d) }
        if let s = v.rank { key("r"); JSONOut.string(s, into: &o) }
        if !v.qualifiers.isEmpty {
            key("q")
            o += "{"
            for (i, q) in v.qualifiers.enumerated() {
                if i > 0 { o += "," }
                JSONOut.string(q.property, into: &o)
                o += ":"
                encode(q.values, into: &o)
            }
            o += "}"
        }
        if first { o += "{" }
        o += "}"
    }

    // MARK: Anzeige

    /// Text for sorting, AutoFilter, statistics: labels separated by “ · ”; unconfirmed the best
    /// candidate with “?”, without a match the query.
    public var displayText: String {
        switch status {
        case .matched, .new:
            if values.isEmpty { return query ?? "" }
            return values.map(\.displayText).joined(separator: " · ")
        case .candidates:
            if !values.isEmpty { return values.map(\.displayText).joined(separator: " · ") + " ?" }
            if let c = candidates.first { return c.displayText + " ?" }
            return query ?? ""
        case .none, .pending:
            return query ?? ""
        }
    }

    /// QIDs of the values (for file comparison, extension, QuickStatements).
    public var ids: [String] { values.compactMap(\.id) }

    /// Status without a JSON parser: looks for `"s":"` (our encoder writes `s` before `m`/`c`,
    /// values have no key `s`). Falls back to `parse`.
    public static func quickStatus(_ s: String) -> Status? {
        guard isCell(s) else { return nil }
        let u = Array(s.utf8.prefix(4096))
        let needle: [UInt8] = Array("\"s\":\"".utf8)
        if u.count > needle.count {
            var i = 0
            while i + needle.count < u.count {
                if u[i] == 0x22 && Array(u[i..<(i + needle.count)]) == needle {
                    var j = i + needle.count
                    var raw: [UInt8] = []
                    while j < u.count && u[j] != 0x22 { raw.append(u[j]); j += 1 }
                    if let st = Status(rawValue: String(decoding: raw, as: UTF8.self)) { return st }
                    break
                }
                i += 1
            }
        }
        return parse(s)?.status
    }
}

/// Display of a cell for sorting, filtering and statistics — ordinary text stays unchanged,
/// Wikidata cells become their labels.
public enum CellDisplay {
    @inline(__always)
    public static func text(_ raw: String) -> String {
        guard WDCell.isCell(raw) else { return raw }
        return WDCell.parse(raw)?.displayText ?? raw
    }

    /// Comparison key for the file comparison: for Wikidata cells the set of QIDs.
    public static func compareKey(_ raw: String) -> String {
        guard WDCell.isCell(raw), let c = WDCell.parse(raw) else { return raw }
        let ids = c.ids
        if ids.isEmpty { return c.displayText }
        return "wd:" + Set(ids).sorted().joined(separator: ",")
    }
}

// MARK: Hilfen

enum JSONOut {
    /// JSON string with minimal escaping (non-ASCII stays UTF-8).
    static func string(_ s: String, into o: inout String) {
        o += "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": o += "\\\""
            case "\\": o += "\\\\"
            case "\n": o += "\\n"
            case "\r": o += "\\r"
            case "\t": o += "\\t"
            default:
                if u.value < 0x20 {
                    o += String(format: "\\u%04x", u.value)
                } else {
                    o.unicodeScalars.append(u)
                }
            }
        }
        o += "\""
    }
}

public enum WDNumber {
    /// 100 instead of 100.0; otherwise the shortest representation with a dot.
    public static func format(_ d: Double) -> String {
        if d.isFinite, d == d.rounded(), abs(d) < 1e15 { return String(Int64(d)) }
        return "\(d)"
    }
}

/// Points in time in the Wikidata/QuickStatements format `+YYYY-MM-DDT00:00:00Z/precision`.
public enum WDTime {
    /// Readable in the region's date format: precision 11 → 03.10.1990 / 10/03/1990, 10 → the
    /// month name (Oktober 1990 / October 1990), otherwise the year (BCE for negative years).
    public static func display(_ t: String, locale: Locale = .current) -> String {
        guard let p = parts(t) else { return t }
        // BCE: just the year — day/month of proleptic dates would only mislead.
        if p.year < 0 { return String(localized: "\(-p.year) BCE") }
        let template: String
        switch p.precision {
        case 11 where p.month > 0 && p.day > 0: template = "ddMMyyyy"
        case 10 where p.month > 0: template = "MMMMyyyy"
        default: return "\(p.year)"
        }
        var c = DateComponents()
        c.year = p.year; c.month = p.month; c.day = p.precision == 11 ? p.day : 1
        guard let date = utcCalendar.date(from: c) else { return "\(p.year)" }
        return formatter(template, locale).string(from: date)
    }

    private static let utcCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal
    }()

    private static let formatterCache = NSCache<NSString, DateFormatter>()

    /// DateFormatter is thread-safe for formatting; one per template and locale.
    private static func formatter(_ template: String, _ locale: Locale) -> DateFormatter {
        let key = "\(template)|\(locale.identifier)" as NSString
        if let f = formatterCache.object(forKey: key) { return f }
        let f = DateFormatter()
        f.locale = locale
        f.calendar = utcCalendar
        f.timeZone = utcCalendar.timeZone
        f.setLocalizedDateFormatFromTemplate(template)
        formatterCache.setObject(f, forKey: key)
        return f
    }

    public struct Parts: Equatable, Sendable {
        public var year: Int, month: Int, day: Int, precision: Int
        public init(year: Int, month: Int, day: Int, precision: Int) {
            self.year = year; self.month = month; self.day = day; self.precision = precision
        }
    }

    public static func parts(_ t: String) -> Parts? {
        // +1990-10-03T00:00:00Z/11
        var s = Substring(t)
        var precision = 11
        if let slash = s.lastIndex(of: "/") {
            precision = Int(s[s.index(after: slash)...]) ?? 11
            s = s[..<slash]
        }
        var neg = false
        if s.first == "+" { s = s.dropFirst() } else if s.first == "-" { neg = true; s = s.dropFirst() }
        let date = s.split(separator: "T").first ?? s
        let comps = date.split(separator: "-", omittingEmptySubsequences: false)
        guard comps.count >= 1, let y = Int(comps[0]) else { return nil }
        let m = comps.count > 1 ? Int(comps[1]) ?? 0 : 0
        let d = comps.count > 2 ? Int(comps[2]) ?? 0 : 0
        return Parts(year: neg ? -y : y, month: m, day: d, precision: precision)
    }

    /// From cell text: ISO (1990-10-03, 1990-10, 1990), German (03.10.1990, 10.1990) or already in
    /// QS format. nil = not readable.
    public static func fromText(_ raw: String) -> String? {
        let s = raw.trimmingCharacters(in: .whitespaces)
        if s.isEmpty { return nil }
        if (s.hasPrefix("+") || s.hasPrefix("-")) && s.contains("T") && s.contains("Z") {
            return s.contains("/") ? s : s + "/11"
        }
        func make(_ y: Int, _ m: Int, _ d: Int, _ p: Int) -> String? {
            guard y != 0, (0...12).contains(m), (0...31).contains(d) else { return nil }
            if p >= 10 && m == 0 { return nil }
            if p == 11 && d == 0 { return nil }
            let sign = y < 0 ? "-" : "+"
            return sign + String(format: "%04d-%02d-%02dT00:00:00Z/%d", abs(y), m, d, p)
        }
        let digits = CharacterSet.decimalDigits
        func allDigits<S: StringProtocol>(_ x: S) -> Bool { !x.isEmpty && x.unicodeScalars.allSatisfy(digits.contains) }
        if s.contains("-") && !s.hasPrefix("-") {
            let c = s.split(separator: "-")
            if c.count == 3, allDigits(c[0]), allDigits(c[1]), allDigits(c[2]), c[0].count == 4 {
                return make(Int(c[0])!, Int(c[1])!, Int(c[2].prefix(2))!, 11)
            }
            if c.count == 2, allDigits(c[0]), allDigits(c[1]), c[0].count == 4 {
                return make(Int(c[0])!, Int(c[1])!, 0, 10)
            }
            return nil
        }
        if s.contains(".") {
            let c = s.split(separator: ".")
            if c.count == 3, allDigits(c[0]), allDigits(c[1]), allDigits(c[2]), c[2].count == 4 {
                return make(Int(c[2])!, Int(c[1])!, Int(c[0])!, 11)
            }
            if c.count == 2, allDigits(c[0]), allDigits(c[1]), c[1].count == 4 {
                return make(Int(c[1])!, Int(c[0])!, 0, 10)
            }
            return nil
        }
        if allDigits(s), s.count <= 4, let y = Int(s) { return make(y, 0, 0, 9) }
        return nil
    }

    /// Today (UTC calendar day) with day precision.
    public static func today(_ date: Date = Date()) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "+%04d-%02d-%02dT00:00:00Z/11", c.year!, c.month!, c.day!)
    }
}

/// Find QIDs in any text: “Q64”, “https://www.wikidata.org/wiki/Q64”, “wd:Q64” — also several,
/// separated by any characters.
public enum WDIDs {
    public static func items(in s: String) -> [String] {
        var out: [String] = []
        let u = Array(s.utf8)
        var i = 0
        while i < u.count {
            if u[i] == 0x51, i + 1 < u.count, u[i + 1] >= 0x31, u[i + 1] <= 0x39,
               i == 0 || !isWordByte(u[i - 1]) || u[i - 1] == 0x2F {
                var j = i + 1
                while j < u.count, u[j] >= 0x30, u[j] <= 0x39 { j += 1 }
                if j == u.count || !isWordByte(u[j]) {
                    let id = String(decoding: u[i..<j], as: UTF8.self)
                    if !out.contains(id) { out.append(id) }
                }
                i = j
            } else {
                i += 1
            }
        }
        return out
    }

    @inline(__always) private static func isWordByte(_ b: UInt8) -> Bool {
        (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) || b == 0x5F
    }

    public static func isItemID(_ s: String) -> Bool {
        guard s.count >= 2, s.first == "Q", let f = s.dropFirst().first, f != "0" else { return false }
        return s.dropFirst().allSatisfy(\.isASCII) && s.dropFirst().allSatisfy(\.isNumber)
    }

    public static func isPropertyID(_ s: String) -> Bool {
        guard s.count >= 2, s.first == "P", let f = s.dropFirst().first, f != "0" else { return false }
        return s.dropFirst().allSatisfy(\.isASCII) && s.dropFirst().allSatisfy(\.isNumber)
    }
}

/// Status counts of a Wikidata column (progress bar in the header).
public struct WDColumnStats: Equatable, Sendable {
    public var matched = 0, candidates = 0, none = 0, new = 0, pending = 0
    public var total: Int { matched + candidates + none + new + pending }
    public init() {}

    public mutating func add(_ s: WDCell.Status) {
        switch s {
        case .matched: matched += 1
        case .candidates: candidates += 1
        case .none: none += 1
        case .new: new += 1
        case .pending: pending += 1
        }
    }

    public static func + (a: WDColumnStats, b: WDColumnStats) -> WDColumnStats {
        var r = a
        r.matched += b.matched; r.candidates += b.candidates; r.none += b.none
        r.new += b.new; r.pending += b.pending
        return r
    }
}

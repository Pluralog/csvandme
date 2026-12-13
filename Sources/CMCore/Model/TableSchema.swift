import Foundation

/// Column types and rules for checking a table — a subset of the **Frictionless Table Schema**
/// (https://specs.frictionlessdata.io/table-schema/), so schemas can be exchanged with open-data
/// tools. Fields are matched to columns by name (title). Unknown JSON properties are ignored.
public struct TableSchema: Codable, Equatable, Sendable {
    public enum FieldType: String, Codable, CaseIterable, Sendable {
        case string, integer, number, boolean, date, datetime, time, year, any

        public init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = FieldType(rawValue: raw) ?? .any
        }

        public var title: String {
            switch self {
            case .string: String(localized: "Text")
            case .integer: String(localized: "Integer")
            case .number: String(localized: "Number")
            case .boolean: String(localized: "Yes/no")
            case .date: String(localized: "Date")
            case .datetime: String(localized: "Date and time")
            case .time: String(localized: "Time")
            case .year: String(localized: "Year")
            case .any: String(localized: "Any")
            }
        }
    }

    public struct Constraints: Codable, Equatable, Sendable {
        public var required: Bool?
        public var unique: Bool?
        public var pattern: String?
        public var enumValues: [String]?
        public var minimum: Double?
        public var maximum: Double?
        public var minLength: Int?
        public var maxLength: Int?

        enum CodingKeys: String, CodingKey {
            case required, unique, pattern, enumValues = "enum", minimum, maximum, minLength, maxLength
        }

        public init() {}

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            required = try c.decodeIfPresent(Bool.self, forKey: .required)
            unique = try c.decodeIfPresent(Bool.self, forKey: .unique)
            pattern = try c.decodeIfPresent(String.self, forKey: .pattern)
            enumValues = try c.decodeIfPresent([Scalar].self, forKey: .enumValues)?.map(\.text)
            // minimum/maximum may be numbers or (for dates) strings — only numbers are checked
            minimum = (try? c.decodeIfPresent(Double.self, forKey: .minimum)) ?? nil
            maximum = (try? c.decodeIfPresent(Double.self, forKey: .maximum)) ?? nil
            minLength = try c.decodeIfPresent(Int.self, forKey: .minLength)
            maxLength = try c.decodeIfPresent(Int.self, forKey: .maxLength)
        }

        public var isEmpty: Bool { self == Constraints() }
    }

    /// A JSON scalar as text (`enum` values may be numbers or booleans).
    struct Scalar: Decodable {
        let text: String
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let s = try? c.decode(String.self) { text = s }
            else if let i = try? c.decode(Int.self) { text = String(i) }
            else if let d = try? c.decode(Double.self) { text = String(d) }
            else if let b = try? c.decode(Bool.self) { text = b ? "true" : "false" }
            else { text = "" }
        }
    }

    public struct Field: Codable, Equatable, Sendable, Identifiable {
        public var id: String { name }
        public var name: String
        public var type: FieldType
        /// string: `email`, `uri`, `uuid`; date/time: `any`, `default` (ISO) or a strftime pattern
        /// like `%d.%m.%Y`.
        public var format: String?
        public var title: String?
        public var description: String?
        public var constraints: Constraints?
        public var trueValues: [String]?
        public var falseValues: [String]?

        public init(name: String, type: FieldType = .string, format: String? = nil, constraints: Constraints? = nil) {
            self.name = name
            self.type = type
            self.format = format
            self.constraints = constraints
        }

        public var required: Bool { constraints?.required ?? false }
        public var unique: Bool { constraints?.unique ?? false }
    }

    public var fields: [Field]
    public var missingValues: [String]?
    public var primaryKey: [String]?

    enum CodingKeys: String, CodingKey { case fields, missingValues, primaryKey }

    public init(fields: [Field], primaryKey: [String]? = nil) {
        self.fields = fields
        self.primaryKey = primaryKey
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fields = try c.decode([Field].self, forKey: .fields)
        missingValues = try c.decodeIfPresent([String].self, forKey: .missingValues)
        // primaryKey: a string or a list
        if let s = try? c.decodeIfPresent(String.self, forKey: .primaryKey) {
            primaryKey = [s]
        } else {
            primaryKey = try? c.decodeIfPresent([String].self, forKey: .primaryKey)
        }
    }

    public func encoded() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try e.encode(self)
    }

    public static func decode(_ data: Data) throws -> TableSchema {
        // also a Frictionless data package / resource with an embedded schema
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any], obj["fields"] == nil {
            if let s = obj["schema"] as? [String: Any] {
                return try decode(JSONSerialization.data(withJSONObject: s))
            }
            if let res = (obj["resources"] as? [[String: Any]])?.first, let s = res["schema"] as? [String: Any] {
                return try decode(JSONSerialization.data(withJSONObject: s))
            }
        }
        return try JSONDecoder().decode(TableSchema.self, from: data)
    }
}

// MARK: - Validation

public enum SchemaCheck {
    public enum Kind: Int, CaseIterable, Sendable {
        case missing, type, format, pattern, enumeration, minimum, maximum, minLength, maxLength, unique, primaryKey

        public var title: String {
            switch self {
            case .missing: String(localized: "Required value missing")
            case .type: String(localized: "Wrong type")
            case .format: String(localized: "Wrong format")
            case .pattern: String(localized: "Does not match the pattern")
            case .enumeration: String(localized: "Not an allowed value")
            case .minimum: String(localized: "Below the minimum")
            case .maximum: String(localized: "Above the maximum")
            case .minLength: String(localized: "Too short")
            case .maxLength: String(localized: "Too long")
            case .unique: String(localized: "Not unique")
            case .primaryKey: String(localized: "Primary key not unique")
            }
        }
    }

    public struct FieldResult: Sendable, Identifiable {
        public var id: String { field }
        public let field: String
        /// Source column (nil: no column with this name).
        public let column: Int?
        public var counts: [Kind: Int] = [:]
        public var examples: [String] = []
        public var total: Int { counts.values.reduce(0, +) }
    }

    public struct Result: Sendable {
        public let fields: [FieldResult]
        /// Source rows with at least one violation (table order).
        public let rows: [Int32]
        /// Cell → message (for marking; at most `markLimit`).
        public let marks: [CellKey: String]
        public let missingColumns: [String]
        public var total: Int { fields.reduce(0) { $0 + $1.total } }
    }

    public static let markLimit = 500_000

    /// Compiled checks of one field (thread-safe after construction except the formatter, which
    /// is created per chunk).
    struct Checker: @unchecked Sendable {
        let field: TableSchema.Field
        let np: NumberParser
        let plain = NumberParser(localeIdentifier: "en_US")
        let dp: DateParser
        let regex: NSRegularExpression?
        let enumSet: Set<String>?
        let dateFormat: String?
        let trues: Set<String>
        let falses: Set<String>

        init(_ f: TableSchema.Field, dialect: Dialect) throws {
            field = f
            np = NumberParser(dialect: dialect)
            dp = DateParser(localeIdentifier: dialect.localeIdentifier)
            if let p = f.constraints?.pattern, !p.isEmpty {
                do { regex = try NSRegularExpression(pattern: "^(?:" + p + ")$") } catch {
                    throw TextMatcherError.invalidRegex((error as NSError).localizedFailureReason ?? p)
                }
            } else {
                regex = nil
            }
            enumSet = f.constraints?.enumValues.map(Set.init)
            if let fmt = f.format, fmt != "default", fmt != "any", [.date, .datetime, .time].contains(f.type) {
                dateFormat = Self.strftimeToICU(fmt)
            } else {
                dateFormat = nil
            }
            trues = Set(f.trueValues ?? ["true", "True", "TRUE", "1"])
            falses = Set(f.falseValues ?? ["false", "False", "FALSE", "0"])
        }

        /// `%d.%m.%Y` → `dd.MM.yyyy`.
        static func strftimeToICU(_ s: String) -> String {
            let map: [Character: String] = ["Y": "yyyy", "y": "yy", "m": "MM", "d": "dd", "H": "HH", "M": "mm", "S": "ss",
                                            "b": "MMM", "B": "MMMM", "I": "hh", "p": "a", "z": "Z", "j": "DDD"]
            var out = ""
            var it = s.makeIterator()
            while let c = it.next() {
                if c == "%", let n = it.next() {
                    out += map[n] ?? String(n)
                } else if c.isLetter {
                    out += "'\(c)'"
                } else {
                    out.append(c)
                }
            }
            return out
        }

        /// Value of a number/integer field (nil = not readable).
        func number(_ t: String) -> Double? { np.parse(t) ?? plain.parse(t) }

        /// First violation of the value (missing values are handled by the caller).
        func check(_ t: String, formatter: DateFormatter?) -> Kind? {
            let c = field.constraints
            switch field.type {
            case .integer:
                guard let d = number(t), d.rounded() == d else { return .type }
                if let m = c?.minimum, d < m { return .minimum }
                if let m = c?.maximum, d > m { return .maximum }
            case .number:
                guard let d = number(t) else { return .type }
                if let m = c?.minimum, d < m { return .minimum }
                if let m = c?.maximum, d > m { return .maximum }
            case .year:
                guard t.count == 4, let y = Int(t) else { return .type }
                if let m = c?.minimum, Double(y) < m { return .minimum }
                if let m = c?.maximum, Double(y) > m { return .maximum }
            case .boolean:
                if !trues.contains(t) && !falses.contains(t) { return .type }
            case .date, .datetime, .time:
                if let formatter {
                    if formatter.date(from: t) == nil { return .format }
                } else if field.format == nil || field.format == "default" {
                    if !Self.isISO(t, field.type) { return .format }
                } else if dp.parse(t) == nil {
                    return .type
                }
            case .string:
                switch field.format {
                case "email": if !matches(ColumnProfiler.emailRegex, t) { return .format }
                case "uri": if !matches(ColumnProfiler.urlRegex, t) { return .format }
                case "uuid": if UUID(uuidString: t) == nil { return .format }
                default: break
                }
            case .any: break
            }
            if let regex, !matches(regex, t) { return .pattern }
            if let enumSet, !enumSet.contains(t) { return .enumeration }
            if let m = c?.minLength, t.count < m { return .minLength }
            if let m = c?.maxLength, t.count > m { return .maxLength }
            return nil
        }

        func matches(_ r: NSRegularExpression, _ t: String) -> Bool {
            r.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) != nil
        }

        static let isoDate = try! NSRegularExpression(pattern: "^\\d{4}-\\d{2}-\\d{2}$")
        static let isoDateTime = try! NSRegularExpression(pattern: "^\\d{4}-\\d{2}-\\d{2}T\\d{2}:\\d{2}:\\d{2}(\\.\\d+)?(Z|[+-]\\d{2}:?\\d{2})?$")
        static let isoTime = try! NSRegularExpression(pattern: "^\\d{2}:\\d{2}:\\d{2}$")

        static func isISO(_ t: String, _ type: TableSchema.FieldType) -> Bool {
            let r = type == .date ? isoDate : type == .time ? isoTime : isoDateTime
            guard r.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) != nil else { return false }
            // the date part must exist (no 2024-02-30)
            guard type != .time else { return true }
            let p = t.prefix(10).split(separator: "-").compactMap { Int($0) }
            guard p.count == 3, (1...12).contains(p[1]) else { return false }
            let leap = p[0] % 4 == 0 && (p[0] % 100 != 0 || p[0] % 400 == 0)
            let days = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][p[1] - 1]
            return (1...days).contains(p[2])
        }

        func makeFormatter() -> DateFormatter? {
            guard let dateFormat else { return nil }
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(identifier: "UTC")
            f.dateFormat = dateFormat
            f.isLenient = false
            return f
        }
    }

    public enum CheckError: Error, LocalizedError {
        case pattern(String, String)
        public var errorDescription: String? {
            switch self {
            case .pattern(let field, let m): String(localized: "Pattern of “\(field)”: \(m)")
            }
        }
    }

    /// `columns`: title → source column (first match). Rows in table order.
    public static func run(_ schema: TableSchema, input: PipelineInput, rows: [Int32], columns: [String: Int],
                           cancel: CancelToken? = nil) throws -> Result? {
        let reader = ValueReader(input)
        let missing = Set(schema.missingValues ?? [""])
        var checkers: [(Checker, Int)] = []
        var missingColumns: [String] = []
        var results: [FieldResult] = []
        for f in schema.fields {
            guard let c = columns[f.name] else {
                missingColumns.append(f.name)
                results.append(FieldResult(field: f.name, column: nil))
                continue
            }
            do { checkers.append((try Checker(f, dialect: input.dialect), c)) } catch {
                throw CheckError.pattern(f.name, error.localizedDescription)
            }
            results.append(FieldResult(field: f.name, column: c))
        }
        let index = Dictionary(results.enumerated().map { ($0.element.field, $0.offset) }, uniquingKeysWith: { a, _ in a })

        // value checks in parallel: per chunk a list of (row index, checker index, kind)
        let n = rows.count
        let chunk = Pipeline.chunk
        let chunks = max(1, (n + chunk - 1) / chunk)
        typealias Hit = (i: Int32, k: Int16, kind: Kind)
        var parts = [[Hit]](repeating: [], count: chunks)
        parts.withUnsafeMutableBufferPointer { buf in
            let base = buf.baseAddress!
            DispatchQueue.concurrentPerform(iterations: chunks) { ci in
                let formatters = checkers.map { $0.0.makeFormatter() }
                var out: [Hit] = []
                for i in (ci * chunk)..<min(n, (ci + 1) * chunk) {
                    if i & 0xFFF == 0 && cancel?.isCancelled == true { return }
                    let r = Int(rows[i])
                    for (k, (ch, c)) in checkers.enumerated() {
                        let t = CellDisplay.text(reader.value(r, c)).trimmingCharacters(in: .whitespaces)
                        if missing.contains(t) {
                            if ch.field.required { out.append((Int32(i), Int16(k), .missing)) }
                            continue
                        }
                        if let kind = ch.check(t, formatter: formatters[k]) { out.append((Int32(i), Int16(k), kind)) }
                    }
                }
                (base + ci).pointee = out
            }
        }
        if cancel?.isCancelled == true { return nil }
        var hits = parts.flatMap { $0 }

        // uniqueness (sequential: one dictionary per field)
        for (k, (ch, c)) in checkers.enumerated() where ch.field.unique {
            var seen = Set<String>()
            for (i, r) in rows.enumerated() {
                let t = CellDisplay.text(reader.value(Int(r), c)).trimmingCharacters(in: .whitespaces)
                if missing.contains(t) { continue }
                if !seen.insert(t).inserted { hits.append((Int32(i), Int16(k), .unique)) }
            }
        }
        // primary key: combination unique and present
        var pkHits: [Int32] = []
        if let pk = schema.primaryKey, !pk.isEmpty {
            let cols = pk.compactMap { columns[$0] }
            if cols.count == pk.count {
                var seen = Set<String>()
                for (i, r) in rows.enumerated() {
                    let key = cols.map { CellDisplay.text(reader.value(Int(r), $0)).trimmingCharacters(in: .whitespaces) }
                    if !seen.insert(key.joined(separator: "\u{1F}")).inserted { pkHits.append(Int32(i)) }
                }
            }
        }

        var marks: [CellKey: String] = [:]
        var rowSet = Set<Int32>()
        for h in hits {
            let (ch, c) = checkers[Int(h.k)]
            let fi = index[ch.field.name]!
            results[fi].counts[h.kind, default: 0] += 1
            let r = rows[Int(h.i)]
            rowSet.insert(r)
            if results[fi].examples.count < 3 {
                let v = CellDisplay.text(reader.value(Int(r), c))
                let ex = v.isEmpty ? String(localized: "(empty)") : v
                if !results[fi].examples.contains(ex) { results[fi].examples.append(ex) }
            }
            if marks.count < markLimit { marks[CellKey(Int(r), c)] = h.kind.title }
        }
        if !pkHits.isEmpty, let first = schema.primaryKey?.first, let fi = index[first] {
            results[fi].counts[.primaryKey] = pkHits.count
            for i in pkHits {
                rowSet.insert(rows[Int(i)])
                if marks.count < markLimit, let c = columns[first] { marks[CellKey(Int(rows[Int(i)]), c)] = Kind.primaryKey.title }
            }
        }
        let order = rows.filter(rowSet.contains)
        return Result(fields: results, rows: order, marks: marks, missingColumns: missingColumns)
    }

    /// Report: one row per violation (row number in table order, column, problem, value).
    public static func report(_ r: Result, input: PipelineInput, rows: [Int32]) -> [[String]] {
        let reader = ValueReader(input)
        let pos = Dictionary(rows.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { a, _ in a })
        var titles: [Int: String] = [:]
        for f in r.fields { if let c = f.column { titles[c] = f.field } }
        var out = [[String(localized: "Row"), String(localized: "Column"), String(localized: "Problem"), String(localized: "Value")]]
        let sorted = r.marks.sorted { a, b in
            let pa = pos[a.key.row] ?? 0, pb = pos[b.key.row] ?? 0
            return pa != pb ? pa < pb : a.key.col < b.key.col
        }
        for (k, msg) in sorted {
            out.append([String((pos[k.row] ?? 0) + 1), titles[Int(k.col)] ?? "", msg, reader.value(Int(k.row), Int(k.col))])
        }
        return out
    }

    // MARK: Inference

    /// Share of the filled values that must fit a type for it to be suggested.
    static let inferShare = 0.75

    /// A schema from the data: per column the narrowest type all filled values (of a sample) fit;
    /// required if no value of the sample is empty.
    public static func infer(_ input: PipelineInput, rows: [Int32], columns: [(title: String, column: Int)], sample: Int = 20_000) -> TableSchema {
        let reader = ValueReader(input)
        let np = NumberParser(dialect: input.dialect)
        let dp = DateParser(localeIdentifier: input.dialect.localeIdentifier)
        let sampleRows = rows.count <= sample ? rows : stride(from: 0, to: rows.count, by: rows.count / sample).map { rows[$0] }
        let fields = columns.map { col -> TableSchema.Field in
            var filled = 0, empty = 0
            var ints = 0, nums = 0, bools = 0, dates = 0, isos = 0, emails = 0, urls = 0
            var leadingZero = false
            let boolWords: Set<String> = ["true", "false", "True", "False", "TRUE", "FALSE"]
            for r in sampleRows {
                let t = CellDisplay.text(reader.value(Int(r), col.column)).trimmingCharacters(in: .whitespaces)
                if t.isEmpty { empty += 1; continue }
                filled += 1
                if t.count > 1, t.hasPrefix("0"), let second = t.dropFirst().first, second.isNumber { leadingZero = true }
                if let d = np.parse(t) {
                    nums += 1
                    if d.rounded() == d { ints += 1 }
                } else if dp.parse(t) != nil {
                    dates += 1
                    if Checker.isISO(t, .date) { isos += 1 }
                }
                if boolWords.contains(t) { bools += 1 }
                let range = NSRange(t.startIndex..., in: t)
                if ColumnProfiler.emailRegex.firstMatch(in: t, range: range) != nil { emails += 1 }
                if ColumnProfiler.urlRegex.firstMatch(in: t, range: range) != nil { urls += 1 }
            }
            // A type is suggested when most values (≥ 75 %) fit it: the others are exactly what the
            // check should report. Identifiers with leading zeros (postal codes) stay text.
            func most(_ n: Int) -> Bool { filled > 0 && Double(n) >= Double(filled) * inferShare }
            let textual = ColumnTitleWords.contains(col.title, ColumnTitleWords.postalCode) || leadingZero
            var f = TableSchema.Field(name: col.title)
            if filled == 0 {
                f.type = .string
            } else if most(bools) {
                f.type = .boolean
            } else if most(nums) && ints == nums && !textual {
                // integer only if no number has decimals (10.5 next to 3 and 7 means decimals)
                f.type = .integer
            } else if most(nums) && !textual {
                f.type = .number
            } else if most(dates) {
                f.type = .date
                f.format = most(isos) ? nil : "any"
            } else if most(emails) {
                f.format = "email"
            } else if most(urls) {
                f.format = "uri"
            }
            if empty == 0 && filled > 0 {
                var c = TableSchema.Constraints()
                c.required = true
                f.constraints = c
            }
            return f
        }
        return TableSchema(fields: fields)
    }
}

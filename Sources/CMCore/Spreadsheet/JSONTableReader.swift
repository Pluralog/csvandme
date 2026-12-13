import Foundation

/// JSON as a table (simplified, like generic XML): every array of objects reachable via object keys
/// becomes a sheet — the largest first. Nested objects become columns “a.b.c”, arrays inside a
/// record are joined with “; ”. Remaining fields of the root object go into the sheet “Other
/// fields” (one row). JSON Lines (one value per line) is treated like a root array.
/// With `listsAsColumns` every list element gets its own column (`tags.1`, `orders.2.id`), and new
/// element columns are placed next to their siblings.
public final class JSONWorkbook: Workbook {
    private let root: JSONValue
    private let sheets: [Sheet]
    public var sheetNames: [String] { sheets.map(\.name) }

    struct Sheet {
        let name: String
        let path: [String]      // object keys from the root
        let isRest: Bool        // “Other fields”
    }

    public convenience init(url: URL) throws {
        let data = try MappedFile.data(url) as Data
        try self.init(data: data)
    }

    public init(data: Data) throws {
        root = try JSONValue.parseDocument(data)
        var found: [(sheet: Sheet, count: Int, records: Bool)] = []
        Self.collectArrays(root, path: [], into: &found)
        found.sort { a, b in
            a.records != b.records ? a.records : a.count > b.count
        }
        var s = found.map(\.sheet)
        if case .object(let fields) = root {
            let sheetPaths = Set(s.map(\.path))
            if fields.contains(where: { !sheetPaths.contains([$0.key]) }) {
                s.append(Sheet(name: s.isEmpty ? String(localized: "Object") : String(localized: "Other fields"), path: [], isRest: true))
            }
        }
        if s.isEmpty { s = [Sheet(name: "JSON", path: [], isRest: true)] }
        sheets = s
    }

    /// Does the sheet always have a header row (column names from the keys)? Only arrays of arrays
    /// yield raw rows — there the detection decides.
    public func hasFixedHeader(sheet index: Int) -> Bool {
        guard sheets.indices.contains(index), !sheets[index].isRest,
              case .array(let items)? = value(at: sheets[index].path) else { return true }
        return !items.allSatisfy { if case .array = $0 { true } else { false } }
    }

    /// Does any record (or the “Other fields” object) contain a list? Arrays reached via object
    /// keys from the root are sheets, not lists in a record.
    public private(set) lazy var hasNestedLists: Bool = {
        func containsList(_ v: JSONValue) -> Bool {
            switch v {
            case .array: true
            case .object(let fields): fields.contains { containsList($0.value) }
            default: false
            }
        }
        let paths = Set(sheets.filter { !$0.isRest }.map(\.path))
        func scan(_ v: JSONValue, path: [String]) -> Bool {
            switch v {
            case .array(let items):
                // every non-empty array reached via object keys is a sheet
                guard paths.contains(path) else { return false }
                return items.contains { item in
                    if case .object(let fields) = item { return fields.contains { containsList($0.value) } }
                    return false
                }
            case .object(let fields):
                return fields.contains { scan($0.value, path: path + [$0.key]) }
            default: return false
            }
        }
        return scan(root, path: [])
    }()

    public func loadSheet(_ index: Int, numbers: NumberParser) throws -> [[String]] {
        try loadSheet(index, numbers: numbers, listsAsColumns: false)
    }

    public func loadSheet(_ index: Int, numbers: NumberParser, listsAsColumns: Bool) throws -> [[String]] {
        guard sheets.indices.contains(index) else { return [] }
        let sheet = sheets[index]
        if sheet.isRest {
            var rec = Record(numbers: numbers, listsAsColumns: listsAsColumns)
            if case .object(let fields) = root {
                let excluded = Set(sheets.filter { !$0.isRest }.map(\.path))
                rec.flattenObject(fields, prefix: "", pathPrefix: [], excluding: excluded)
            } else {
                rec.flatten(root, prefix: "")
            }
            return [rec.columns, rec.row(count: rec.columns.count)]
        }
        guard case .array(let items)? = value(at: sheet.path) else { return [] }
        // Array of arrays: take the rows directly.
        if !items.isEmpty, items.allSatisfy({ if case .array = $0 { true } else { false } }) {
            return items.map { item -> [String] in
                guard case .array(let cells) = item else { return [] }
                return cells.map { cell in
                    var r = Record(numbers: numbers)
                    r.flatten(cell, prefix: "")
                    return r.values.first ?? ""
                }
            }.trimmedGrid()
        }
        var columns = Columns(groupSiblings: listsAsColumns)
        var rows: [[Int: String]] = []
        rows.reserveCapacity(items.count)
        for item in items {
            var rec = Record(numbers: numbers, listsAsColumns: listsAsColumns)
            rec.flatten(item, prefix: "")
            var row: [Int: String] = [:]
            for (i, name) in rec.columns.enumerated() { row[columns.index(name)] = rec.values[i] }
            rows.append(row)
        }
        let order = columns.order
        var out: [[String]] = [order.map { columns.names[$0] }]
        out.reserveCapacity(rows.count + 1)
        for r in rows { out.append(order.map { r[$0] ?? "" }) }
        return out
    }

    private func value(at path: [String]) -> JSONValue? {
        var v = root
        for key in path {
            guard case .object(let fields) = v, let next = fields.first(where: { $0.key == key })?.value else { return nil }
            v = next
        }
        return v
    }

    /// Look for arrays via object keys (not into arrays — their content belongs to the record).
    private static func collectArrays(_ v: JSONValue, path: [String], into found: inout [(sheet: Sheet, count: Int, records: Bool)]) {
        switch v {
        case .array(let items):
            guard !items.isEmpty else { return }
            let records = items.contains { if case .object = $0 { true } else { false } }
            let name = path.isEmpty ? String(localized: "Data") : path.joined(separator: ".")
            found.append((Sheet(name: name, path: path, isRest: false), items.count, records))
        case .object(let fields):
            for (k, child) in fields { collectArrays(child, path: path + [k], into: &found) }
        default: break
        }
    }

    /// Column names by id (first-seen order) and the output order. With `groupSiblings` a new
    /// column goes after the last column sharing the longest dotted prefix — `tags.3`, first seen
    /// in the tenth record, lands behind `tags.2`, not at the end.
    struct Columns {
        var names: [String] = []
        private(set) var order: [Int] = []
        private var lookup: [String: Int] = [:]
        let groupSiblings: Bool

        init(groupSiblings: Bool = false) { self.groupSiblings = groupSiblings }

        mutating func index(_ name: String) -> Int {
            if let i = lookup[name] { return i }
            let id = names.count
            names.append(name)
            lookup[name] = id
            if groupSiblings, let pos = insertionPoint(name) { order.insert(id, at: pos) } else { order.append(id) }
            return id
        }

        private func insertionPoint(_ name: String) -> Int? {
            let parts = name.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count > 1 else { return nil }
            for k in stride(from: parts.count - 1, through: 1, by: -1) {
                let prefix = parts[..<k].joined(separator: ".") + "."
                if let last = order.lastIndex(where: { names[$0].hasPrefix(prefix) }) { return last + 1 }
            }
            return nil
        }
    }

    /// A flattened record in key order.
    struct Record {
        let numbers: NumberParser
        let listsAsColumns: Bool
        var columns: [String] = []
        var values: [String] = []
        private var lookup: [String: Int] = [:]

        init(numbers: NumberParser, listsAsColumns: Bool = false) {
            self.numbers = numbers
            self.listsAsColumns = listsAsColumns
        }

        func row(count: Int) -> [String] { (0..<count).map { $0 < values.count ? values[$0] : "" } }

        mutating func put(_ name: String, _ value: String) {
            if let i = lookup[name] {
                if value.isEmpty { return }
                values[i] = values[i].isEmpty ? value : values[i] + "; " + value
            } else {
                lookup[name] = columns.count
                columns.append(name)
                values.append(value)
            }
        }

        mutating func flatten(_ v: JSONValue, prefix: String) {
            let name = prefix.isEmpty ? String(localized: "Value") : prefix
            switch v {
            case .null: put(name, "")
            case .bool(let b): put(name, b ? "true" : "false")
            case .string(let s): put(name, s)
            case .number(let raw): put(name, Self.render(raw, numbers))
            case .array(let items):
                if items.isEmpty { put(listsAsColumns ? name + ".1" : name, "") }
                if listsAsColumns {
                    for (i, item) in items.enumerated() { flatten(item, prefix: name + "." + String(i + 1)) }
                } else {
                    for item in items { flatten(item, prefix: prefix) }
                }
            case .object(let fields):
                flattenObject(fields, prefix: prefix, pathPrefix: nil, excluding: [])
            }
        }

        /// `pathPrefix` != nil: carry paths from the root to skip sheet arrays.
        mutating func flattenObject(_ fields: [(key: String, value: JSONValue)], prefix: String,
                                    pathPrefix: [String]?, excluding: Set<[String]>) {
            for (k, child) in fields {
                let p = pathPrefix.map { $0 + [k] }
                if let p, excluding.contains(p) { continue }
                let name = prefix.isEmpty ? k : prefix + "." + k
                if let p, case .object(let sub) = child {
                    flattenObject(sub, prefix: name, pathPrefix: p, excluding: excluding)
                } else {
                    flatten(child, prefix: name)
                }
            }
        }

        /// Integers unchanged (also beyond 2^53), decimals with the locale's decimal separator.
        static func render(_ raw: String, _ numbers: NumberParser) -> String {
            if !raw.contains(where: { $0 == "." || $0 == "e" || $0 == "E" }) { return raw }
            guard let d = Double(raw) else { return raw }
            return numbers.format(d)
        }
    }
}

/// Minimal JSON tree that — unlike `JSONSerialization` — keeps key order and numbers as text.
enum JSONValue {
    case null
    case bool(Bool)
    case number(String)
    case string(String)
    case array([JSONValue])
    case object([(key: String, value: JSONValue)])

    static let maxDepth = 256

    /// One document or JSON Lines (several values in a row → array).
    static func parseDocument(_ data: Data) throws -> JSONValue {
        try data.withUnsafeBytes { raw -> JSONValue in
            var p = Parser(bytes: raw.bindMemory(to: UInt8.self))
            if p.bytes.count >= 3, p.bytes[0] == 0xEF, p.bytes[1] == 0xBB, p.bytes[2] == 0xBF { p.i = 3 }
            p.skipWS()
            guard p.i < p.bytes.count else { throw p.error(String(localized: "The file is empty.")) }
            var values = [try p.value(depth: 0)]
            p.skipWS()
            while p.i < p.bytes.count {
                values.append(try p.value(depth: 0))
                p.skipWS()
            }
            return values.count == 1 ? values[0] : .array(values)
        }
    }

    struct Parser {
        let bytes: UnsafeBufferPointer<UInt8>
        var i = 0

        func error(_ msg: String) -> WorkbookError {
            .unreadable(String(localized: "JSON error at byte \(i): \(msg)"))
        }

        mutating func skipWS() {
            while i < bytes.count, bytes[i] == 0x20 || bytes[i] == 0x0A || bytes[i] == 0x0D || bytes[i] == 0x09 { i += 1 }
        }

        mutating func value(depth: Int) throws -> JSONValue {
            guard depth < JSONValue.maxDepth else { throw error(String(localized: "nested too deeply")) }
            skipWS()
            guard i < bytes.count else { throw error(String(localized: "unexpected end of file")) }
            switch bytes[i] {
            case UInt8(ascii: "{"):
                i += 1
                var fields: [(key: String, value: JSONValue)] = []
                skipWS()
                if i < bytes.count, bytes[i] == UInt8(ascii: "}") { i += 1; return .object(fields) }
                while true {
                    skipWS()
                    guard i < bytes.count, bytes[i] == UInt8(ascii: "\"") else { throw error(String(localized: "key expected")) }
                    let key = try string()
                    skipWS()
                    guard i < bytes.count, bytes[i] == UInt8(ascii: ":") else { throw error(String(localized: "“:” expected")) }
                    i += 1
                    fields.append((key, try value(depth: depth + 1)))
                    skipWS()
                    guard i < bytes.count else { throw error(String(localized: "unexpected end of file")) }
                    if bytes[i] == UInt8(ascii: ",") { i += 1; continue }
                    if bytes[i] == UInt8(ascii: "}") { i += 1; return .object(fields) }
                    throw error(String(localized: "“,” or “}” expected"))
                }
            case UInt8(ascii: "["):
                i += 1
                var items: [JSONValue] = []
                skipWS()
                if i < bytes.count, bytes[i] == UInt8(ascii: "]") { i += 1; return .array(items) }
                while true {
                    items.append(try value(depth: depth + 1))
                    skipWS()
                    guard i < bytes.count else { throw error(String(localized: "unexpected end of file")) }
                    if bytes[i] == UInt8(ascii: ",") { i += 1; continue }
                    if bytes[i] == UInt8(ascii: "]") { i += 1; return .array(items) }
                    throw error(String(localized: "“,” or “]” expected"))
                }
            case UInt8(ascii: "\""):
                return .string(try string())
            case UInt8(ascii: "t"): try literal("true"); return .bool(true)
            case UInt8(ascii: "f"): try literal("false"); return .bool(false)
            case UInt8(ascii: "n"): try literal("null"); return .null
            default:
                let start = i
                while i < bytes.count {
                    let b = bytes[i]
                    if (b >= 0x30 && b <= 0x39) || b == UInt8(ascii: "-") || b == UInt8(ascii: "+")
                        || b == UInt8(ascii: ".") || b == UInt8(ascii: "e") || b == UInt8(ascii: "E") { i += 1 } else { break }
                }
                guard i > start else { throw error(String(localized: "unexpected character")) }
                return .number(String(decoding: UnsafeBufferPointer(rebasing: bytes[start..<i]), as: UTF8.self))
            }
        }

        mutating func literal(_ word: String) throws {
            for u in word.utf8 {
                guard i < bytes.count, bytes[i] == u else { throw error(String(localized: "“\(word)” expected")) }
                i += 1
            }
        }

        /// Positioned on the opening quote.
        mutating func string() throws -> String {
            i += 1
            let start = i
            while i < bytes.count, bytes[i] != UInt8(ascii: "\""), bytes[i] != UInt8(ascii: "\\") { i += 1 }
            guard i < bytes.count else { throw error(String(localized: "unterminated string")) }
            if bytes[i] == UInt8(ascii: "\"") {
                defer { i += 1 }
                return String(decoding: UnsafeBufferPointer(rebasing: bytes[start..<i]), as: UTF8.self)
            }
            // Mit Escapes: byteweise aufbauen.
            var out = Array(bytes[start..<i])
            while i < bytes.count {
                let b = bytes[i]
                if b == UInt8(ascii: "\"") { i += 1; return String(decoding: out, as: UTF8.self) }
                if b != UInt8(ascii: "\\") { out.append(b); i += 1; continue }
                i += 1
                guard i < bytes.count else { break }
                let e = bytes[i]
                i += 1
                switch e {
                case UInt8(ascii: "n"): out.append(0x0A)
                case UInt8(ascii: "t"): out.append(0x09)
                case UInt8(ascii: "r"): out.append(0x0D)
                case UInt8(ascii: "b"): out.append(0x08)
                case UInt8(ascii: "f"): out.append(0x0C)
                case UInt8(ascii: "u"):
                    var scalar = try hex4()
                    if (0xD800...0xDBFF).contains(scalar), i + 1 < bytes.count,
                       bytes[i] == UInt8(ascii: "\\"), bytes[i + 1] == UInt8(ascii: "u") {
                        i += 2
                        let low = try hex4()
                        if (0xDC00...0xDFFF).contains(low) {
                            scalar = 0x10000 + ((scalar - 0xD800) << 10) + (low - 0xDC00)
                        }
                    }
                    out.append(contentsOf: String(Unicode.Scalar(scalar).map(Character.init) ?? "\u{FFFD}").utf8)
                default: out.append(e)   // \" \\ \/
                }
            }
            throw error(String(localized: "unterminated string"))
        }

        mutating func hex4() throws -> UInt32 {
            guard i + 4 <= bytes.count else { throw error(String(localized: "incomplete \\u escape")) }
            var v: UInt32 = 0
            for _ in 0..<4 {
                let b = bytes[i]
                let d: UInt8
                switch b {
                case 0x30...0x39: d = b - 0x30
                case 0x41...0x46: d = b - 0x37
                case 0x61...0x66: d = b - 0x57
                default: throw error(String(localized: "invalid \\u escape"))
                }
                v = v << 4 | UInt32(d)
                i += 1
            }
            return v
        }
    }
}

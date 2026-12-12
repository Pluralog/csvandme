import Foundation

/// JSON as a table (simplified, like generic XML): every array of objects reachable via object keys
/// becomes a sheet — the largest first. Nested objects become columns “a.b.c”, arrays inside a
/// record are joined with “; ”. Remaining fields of the root object go into the sheet “Other
/// fields” (one row). JSON Lines (one value per line) is treated like a root array.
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

    public func loadSheet(_ index: Int, numbers: NumberParser) throws -> [[String]] {
        guard sheets.indices.contains(index) else { return [] }
        let sheet = sheets[index]
        if sheet.isRest {
            var rec = Record(numbers: numbers)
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
        var columns = Columns()
        var rows: [[Int: String]] = []
        rows.reserveCapacity(items.count)
        for item in items {
            var rec = Record(numbers: numbers)
            rec.flatten(item, prefix: "")
            var row: [Int: String] = [:]
            for (i, name) in rec.columns.enumerated() { row[columns.index(name)] = rec.values[i] }
            rows.append(row)
        }
        var out: [[String]] = [columns.names]
        out.reserveCapacity(rows.count + 1)
        for r in rows { out.append((0..<columns.names.count).map { r[$0] ?? "" }) }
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

    struct Columns {
        var names: [String] = []
        private var lookup: [String: Int] = [:]
        mutating func index(_ name: String) -> Int {
            if let i = lookup[name] { return i }
            names.append(name)
            lookup[name] = names.count - 1
            return names.count - 1
        }
    }

    /// A flattened record in key order.
    struct Record {
        let numbers: NumberParser
        var columns: [String] = []
        var values: [String] = []
        private var lookup: [String: Int] = [:]

        init(numbers: NumberParser) { self.numbers = numbers }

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
                if items.isEmpty { put(name, "") }
                for item in items { flatten(item, prefix: prefix) }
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

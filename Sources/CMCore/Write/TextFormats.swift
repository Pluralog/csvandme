import Foundation

/// CSV options beyond the dialect (export panel). The defaults write minimal RFC 4180 quoting and
/// leave values unchanged — only then may unchanged rows be copied byte for byte.
public struct CSVOptions: Equatable, Sendable {
    public enum Quoting: String, CaseIterable, Sendable {
        /// only where needed (separator, quote, line break, surrounding spaces)
        case minimal
        /// every field
        case all
        /// every field that is not a number
        case nonNumeric
        /// never (fields with separators break the file — the user's choice)
        case never

        public var title: String {
            switch self {
            case .minimal: String(localized: "Where needed")
            case .all: String(localized: "All fields")
            case .nonNumeric: String(localized: "All except numbers")
            case .never: String(localized: "Never")
            }
        }
    }

    public enum Escape: String, CaseIterable, Sendable {
        /// `""` inside quotes (RFC 4180, Excel)
        case doubled
        /// `\"` (MySQL, some Unix tools)
        case backslash

        public var title: String {
            switch self {
            case .doubled: String(localized: "Doubled (\"\")")
            case .backslash: String(localized: "Backslash (\\\")")
            }
        }
    }

    public enum Decimal: String, CaseIterable, Sendable {
        case keep, point, comma

        public var title: String {
            switch self {
            case .keep: String(localized: "As in the table")
            case .point: String(localized: "Point (1234.5)")
            case .comma: String(localized: "Comma (1234,5)")
            }
        }
    }

    public var quoting = Quoting.minimal
    public var escape = Escape.doubled
    public var decimal = Decimal.keep

    public init(quoting: Quoting = .minimal, escape: Escape = .doubled, decimal: Decimal = .keep) {
        self.quoting = quoting
        self.escape = escape
        self.decimal = decimal
    }

    public var isDefault: Bool { self == CSVOptions() }
}

public enum NumberText {
    /// A number written with another decimal separator, without grouping: “1.234,50” (de) →
    /// “1234.50”. Trailing zeros stay. Values that aren't plain numbers come back unchanged.
    public static func convert(_ v: String, from np: NumberParser, decimal: Character) -> String {
        let t = v.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, np.parse(t) != nil else { return v }
        let dec = Character(UnicodeScalar(np.decimal)), grp = Character(UnicodeScalar(np.grouping))
        var out = ""
        for c in t {
            if c.isNumber || c == "-" || c == "+" { out.append(c) }
            else if c == dec { out.append(decimal) }
            else if c == grp { continue }
            else { return v } // %, €, exponent … stay as they are
        }
        return out
    }

    /// Plain number for JSON/SQL (point, no grouping); nil if the value isn't a number or is an
    /// identifier with a leading zero (postal codes stay text).
    public static func plain(_ v: String, _ np: NumberParser) -> String? {
        let t = v.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, let d = np.parse(t), d.isFinite else { return nil }
        if t.count > 1, t.hasPrefix("0"), t.dropFirst().first?.isNumber == true { return nil }
        if t.hasPrefix("+") || t.contains(where: { !($0.isNumber || $0 == "-" || $0 == Character(UnicodeScalar(np.decimal))
                                                      || $0 == Character(UnicodeScalar(np.grouping))) }) {
            return nil // 45 %, 3 €, 1e5 stay text — they are not plain numbers in the source
        }
        if d == d.rounded() && abs(d) < 9e15 { return String(Int64(d)) }
        return String(d)
    }
}

/// Text formats beyond CSV: JSON, JSON Lines, Markdown, HTML, SQL, fixed width. One encoder per
/// format produces text per row, so file export (streaming) and “Copy as …” share the code.
public enum TextTableFormat: String, CaseIterable, Sendable {
    case json, jsonLines, markdown, html, sql, fixedWidth, csv, tsv

    public var title: String {
        switch self {
        case .json: String(localized: "JSON (array of objects)")
        case .jsonLines: String(localized: "JSON Lines")
        case .markdown: String(localized: "Markdown table")
        case .html: String(localized: "HTML table")
        case .sql: String(localized: "SQL (CREATE TABLE + INSERT)")
        case .fixedWidth: String(localized: "Text with fixed width")
        case .csv: "CSV"
        case .tsv: "TSV"
        }
    }
}

public struct TableEncoder {
    public let format: TextTableFormat
    public let headers: [String]
    let np: NumberParser
    let tableName: String
    /// Columns typed as numbers (JSON/SQL write them unquoted; Markdown aligns them right).
    let numeric: [Bool]
    /// Fixed width / Markdown: column widths in characters.
    let widths: [Int]
    private var count = 0

    /// `sample`: some rows to decide the number columns and (fixed width) the column widths —
    /// for fixed width pass all rows, otherwise wider values are cut.
    public init(format: TextTableFormat, headers: [String], sample: [[String]], numbers: NumberParser, tableName: String = "data") {
        self.format = format
        self.headers = headers
        np = numbers
        self.tableName = tableName
        numeric = headers.indices.map { c in
            let vals = sample.compactMap { c < $0.count && !$0[c].isEmpty ? $0[c] : nil }
            return !vals.isEmpty && vals.allSatisfy { NumberText.plain($0, numbers) != nil }
        }
        widths = headers.indices.map { c in
            max(headers[c].count, sample.map { c < $0.count ? $0[c].count : 0 }.max() ?? 0, format == .markdown ? 3 : 1)
        }
    }

    // MARK: Escaping

    static func json(_ s: String) -> String {
        var out = "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if u.value < 0x20 { out += String(format: "\\u%04x", u.value) } else { out.unicodeScalars.append(u) }
            }
        }
        return out + "\""
    }

    static func html(_ s: String) -> String {
        var out = ""
        for c in s {
            switch c {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "\n", "\r\n": out += "<br>"
            default: out.append(c)
            }
        }
        return out
    }

    static func markdown(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "|", with: "\\|")
            .replacingOccurrences(of: "\r\n", with: "<br>").replacingOccurrences(of: "\n", with: "<br>")
    }

    public static func sqlIdentifier(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
    public static func sqlString(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "''") + "'" }

    static func trimEnd(_ s: String) -> String {
        var s = s
        while s.last == " " { s.removeLast() }
        return s
    }

    static func delimited(_ fields: [String], _ sep: Character) -> String {
        fields.map { f in
            f.contains(sep) || f.contains("\"") || f.contains("\n") || f.contains("\r")
                ? "\"" + f.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : f
        }.joined(separator: String(sep))
    }

    func pad(_ s: String, _ w: Int, right: Bool) -> String {
        let n = s.count
        if n >= w { return n > w ? String(s.prefix(w)) : s }
        let fill = String(repeating: " ", count: w - n)
        return right ? fill + s : s + fill
    }

    // MARK: Encoding

    public mutating func begin() -> String {
        switch format {
        case .json: return "["
        case .jsonLines: return ""
        case .markdown:
            let head = "| " + headers.enumerated().map { pad(Self.markdown($0.element), widths[$0.offset], right: false) }.joined(separator: " | ") + " |\n"
            let rule = "| " + widths.enumerated().map { i, w in
                numeric[i] ? String(repeating: "-", count: max(1, w - 1)) + ":" : String(repeating: "-", count: w)
            }.joined(separator: " | ") + " |\n"
            return head + rule
        case .html:
            return "<table>\n<thead>\n<tr>" + headers.map { "<th>\(Self.html($0))</th>" }.joined() + "</tr>\n</thead>\n<tbody>\n"
        case .sql:
            let cols = headers.enumerated().map { "  \(Self.sqlIdentifier($0.element)) \(numeric[$0.offset] ? "NUMERIC" : "TEXT")" }
            return "CREATE TABLE \(Self.sqlIdentifier(tableName)) (\n" + cols.joined(separator: ",\n") + "\n);\n"
        case .fixedWidth:
            return Self.trimEnd(headers.enumerated().map { pad($0.element, widths[$0.offset], right: false) }.joined(separator: "  ")) + "\n"
        case .csv: return Self.delimited(headers, ",") + "\n"
        case .tsv: return Self.delimited(headers, "\t") + "\n"
        }
    }

    public mutating func row(_ values: [String]) -> String {
        defer { count += 1 }
        let v = headers.indices.map { $0 < values.count ? values[$0] : "" }
        func object() -> String {
            "{" + headers.enumerated().map { i, h in
                let value: String
                if v[i].isEmpty { value = "null" } else if numeric[i], let n = NumberText.plain(v[i], np) { value = n } else { value = Self.json(v[i]) }
                return Self.json(h) + ":" + value
            }.joined(separator: ",") + "}"
        }
        switch format {
        case .json: return (count == 0 ? "\n" : ",\n") + object()
        case .jsonLines: return object() + "\n"
        case .markdown:
            return "| " + v.enumerated().map { pad(Self.markdown($0.element), widths[$0.offset], right: numeric[$0.offset]) }.joined(separator: " | ") + " |\n"
        case .html:
            return "<tr>" + v.map { "<td>\(Self.html($0))</td>" }.joined() + "</tr>\n"
        case .sql:
            let vals = v.enumerated().map { i, s -> String in
                if s.isEmpty { return "NULL" }
                if numeric[i], let n = NumberText.plain(s, np) { return n }
                return Self.sqlString(s)
            }
            return "INSERT INTO \(Self.sqlIdentifier(tableName)) VALUES (" + vals.joined(separator: ", ") + ");\n"
        case .fixedWidth:
            return Self.trimEnd(v.enumerated().map { pad($0.element.replacingOccurrences(of: "\n", with: " "), widths[$0.offset], right: numeric[$0.offset]) }
                .joined(separator: "  ")) + "\n"
        case .csv: return Self.delimited(v, ",") + "\n"
        case .tsv: return Self.delimited(v, "\t") + "\n"
        }
    }

    public mutating func end() -> String {
        switch format {
        case .json: return count == 0 ? "]\n" : "\n]\n"
        case .html: return "</tbody>\n</table>\n"
        default: return ""
        }
    }

    /// Whole table as text (clipboard).
    public static func string(_ format: TextTableFormat, headers: [String], rows: [[String]], numbers: NumberParser,
                              tableName: String = "data") -> String {
        var e = TableEncoder(format: format, headers: headers, sample: rows, numbers: numbers, tableName: tableName)
        var out = e.begin()
        for r in rows { out += e.row(r) }
        return out + e.end()
    }

    /// One column as an SQL `IN` list: `('a', 'b', 3)` — distinct values in order.
    public static func sqlInList(_ values: [String], numbers: NumberParser) -> String {
        var seen = Set<String>()
        let distinct = values.filter { !$0.isEmpty && seen.insert($0).inserted }
        let allNumbers = !distinct.isEmpty && distinct.allSatisfy { NumberText.plain($0, numbers) != nil }
        return "(" + distinct.map { allNumbers ? NumberText.plain($0, numbers)! : sqlString($0) }.joined(separator: ", ") + ")"
    }
}

/// Streams a table snapshot in one of the text formats into a file (UTF-8).
public enum TextFormatWriter {
    public static func write(_ t: TableSnapshot, format: TextTableFormat, numbers: NumberParser, tableName: String,
                             to url: URL, progress: ((Double) -> Void)? = nil) throws {
        let headers = t.headers ?? t.columns.map(SourceTable.columnLetter)
        let n = t.rowCount
        // fixed width needs every value for the widths; the others decide types on a sample
        let sampleCount = format == .fixedWidth ? n : min(n, 1000)
        let sample = (0..<sampleCount).map { t.rowValues($0) }
        var e = TableEncoder(format: format, headers: headers, sample: sample, numbers: numbers, tableName: tableName)
        let sink = try OutputSink(url: url, encoding: .utf8, bom: false)
        if format == .html {
            sink.append("<!DOCTYPE html>\n<html>\n<head>\n<meta charset=\"utf-8\">\n<title>\(TableEncoder.html(tableName))</title>\n</head>\n<body>\n")
        }
        sink.append(e.begin())
        let step = max(1, n / 100)
        for i in 0..<n {
            sink.append(e.row(i < sample.count ? sample[i] : t.rowValues(i)))
            try sink.flushIfNeeded()
            if i % step == 0 { progress?(Double(i) / Double(max(1, n))) }
        }
        sink.append(e.end())
        if format == .html { sink.append("</body>\n</html>\n") }
        try sink.close()
    }
}

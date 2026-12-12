import Foundation

/// Value of a GREL expression. Dates are seconds since 1970 (UTC-naive, like `DateParser`); numbers
/// are always Double.
public indirect enum GValue {
    case null
    case string(String)
    case number(Double)
    case bool(Bool)
    case date(Double)
    case array([GValue])
    case regex(NSRegularExpression)
    case error(String)
    /// `cells` or `row.cells`: access to other columns of the same row.
    case cells
    /// `row`
    case row
    /// `cell` or `cells["Column"]`: object with `.value`.
    case cell(GValue)

    public var isError: Bool { if case .error = self { true } else { false } }

    public var typeName: String {
        switch self {
        case .null: "null"
        case .string: "string"
        case .number: "number"
        case .bool: "boolean"
        case .date: "date"
        case .array: "array"
        case .regex: "regex"
        case .error: "error"
        case .cells, .row, .cell: "object"
        }
    }
}

/// Syntaxbaum.
indirect enum GNode {
    case literal(GValue)
    case variable(String)
    /// Kurzform `[Spaltenname]` = `cells["Spaltenname"].value` (Erweiterung).
    case column(String)
    case array([GNode])
    case unary(String, GNode)
    case binary(String, GNode, GNode)
    /// Function; with `x.f(a)`, `x` is the first argument.
    case call(String, [GNode])
    case member(GNode, String)
    case index(GNode, GNode, GNode?, Bool)
}

public struct GRELError: Error, LocalizedError, Equatable {
    public let message: String
    /// Zeichenposition im Ausdruck.
    public let position: Int
    public var errorDescription: String? { String(localized: "\(message) (character \(position + 1))") }
}

/// Parsed expression — immutable, can be evaluated from several threads.
public struct GRELProgram: @unchecked Sendable, Equatable {
    public static func == (a: GRELProgram, b: GRELProgram) -> Bool { a.source == b.source }

    let root: GNode
    public let source: String
    /// Columns referenced via `[…]`, `cells["…"]` or `cells.…`.
    public let referencedColumns: [String]
}

public enum GREL {
    /// `columns`: column titles of the table — only for the short form `[Title]` (otherwise `[x]`
    /// would be a list containing the variable x).
    public static func parse(_ source: String, columns: [String] = []) throws -> GRELProgram {
        var p = Parser(source, columns: Set(columns))
        let root = try p.parseExpression()
        p.skipSpace()
        if !p.atEnd { throw p.error(String(localized: "Unexpected “\(p.peekChar.map(String.init) ?? "")”")) }
        // Evaluation recurses on background threads (512 KB stack): long chains like 1+1+1+… would
        // blow it.
        if exceedsDepth(root, maxTreeDepth) { throw GRELError(message: String(localized: "Expression is nested too deeply"), position: 0) }
        return GRELProgram(root: root, source: source, referencedColumns: p.referenced)
    }
}

/// Maximum nesting (parentheses, function arguments, signs) while parsing.
private let maxNesting = 100
/// Maximum depth of the syntax tree (also chains like a + b + c …).
private let maxTreeDepth = 200

/// Recursion at most `budget` deep, no matter how deep the tree is.
private func exceedsDepth(_ n: GNode, _ budget: Int) -> Bool {
    if budget == 0 { return true }
    switch n {
    case .literal, .variable, .column: return false
    case .array(let xs), .call(_, let xs): return xs.contains { exceedsDepth($0, budget - 1) }
    case .unary(_, let a), .member(let a, _): return exceedsDepth(a, budget - 1)
    case .binary(_, let a, let b): return exceedsDepth(a, budget - 1) || exceedsDepth(b, budget - 1)
    case .index(let a, let b, let c, _):
        return exceedsDepth(a, budget - 1) || exceedsDepth(b, budget - 1) || (c.map { exceedsDepth($0, budget - 1) } ?? false)
    }
}

private struct Parser {
    let chars: [Character]
    let columns: Set<String>
    var i = 0
    var referenced: [String] = []
    var nesting = 0

    init(_ s: String, columns: Set<String>) {
        chars = Array(s)
        self.columns = columns
    }

    var atEnd: Bool { i >= chars.count }
    var peekChar: Character? { i < chars.count ? chars[i] : nil }

    func error(_ m: String) -> GRELError { GRELError(message: m, position: min(i, chars.count)) }

    mutating func skipSpace() {
        while i < chars.count, chars[i].isWhitespace { i += 1 }
    }

    mutating func eat(_ s: String) -> Bool {
        skipSpace()
        let a = Array(s)
        guard i + a.count <= chars.count, Array(chars[i..<(i + a.count)]) == a else { return false }
        // don't mistake “=” for part of “==” etc.
        if s == "<" || s == ">" || s == "!", i + 1 < chars.count, chars[i + 1] == "=" { return false }
        i += a.count
        return true
    }

    mutating func expect(_ s: String) throws {
        if !eat(s) { throw error(String(localized: "“\(s)” expected")) }
    }

    mutating func parseExpression() throws -> GNode {
        try nest { try $0.parseOr() }
    }

    mutating func nest(_ body: (inout Parser) throws -> GNode) throws -> GNode {
        nesting += 1
        defer { nesting -= 1 }
        if nesting > maxNesting { throw error(String(localized: "Expression is nested too deeply")) }
        return try body(&self)
    }

    mutating func parseOr() throws -> GNode {
        var l = try parseAnd()
        while eat("||") { l = .binary("||", l, try parseAnd()) }
        return l
    }

    mutating func parseAnd() throws -> GNode {
        var l = try parseComparison()
        while eat("&&") { l = .binary("&&", l, try parseComparison()) }
        return l
    }

    mutating func parseComparison() throws -> GNode {
        var l = try parseAdditive()
        while true {
            if eat("==") { l = .binary("==", l, try parseAdditive()) }
            else if eat("!=") { l = .binary("!=", l, try parseAdditive()) }
            else if eat("<=") { l = .binary("<=", l, try parseAdditive()) }
            else if eat(">=") { l = .binary(">=", l, try parseAdditive()) }
            else if eat("<") { l = .binary("<", l, try parseAdditive()) }
            else if eat(">") { l = .binary(">", l, try parseAdditive()) }
            else { return l }
        }
    }

    mutating func parseAdditive() throws -> GNode {
        var l = try parseMultiplicative()
        while true {
            if eat("+") { l = .binary("+", l, try parseMultiplicative()) }
            else if eat("-") { l = .binary("-", l, try parseMultiplicative()) }
            else { return l }
        }
    }

    mutating func parseMultiplicative() throws -> GNode {
        var l = try parseUnary()
        while true {
            if eat("*") { l = .binary("*", l, try parseUnary()) }
            else if eat("/") { l = .binary("/", l, try parseUnary()) }
            else if eat("%") { l = .binary("%", l, try parseUnary()) }
            else { return l }
        }
    }

    mutating func parseUnary() throws -> GNode {
        if eat("!") { return .unary("!", try nest { try $0.parseUnary() }) }
        if eat("-") { return .unary("-", try nest { try $0.parseUnary() }) }
        return try parsePostfix()
    }

    mutating func parsePostfix() throws -> GNode {
        var n = try parsePrimary()
        while true {
            skipSpace()
            if eat(".") {
                skipSpace()
                guard let name = identifier() else { throw error(String(localized: "Name expected after “.”")) }
                if eat("(") {
                    n = .call(name, [n] + (try arguments()))
                } else {
                    if case .variable("cells") = n { referenced.append(name) }
                    n = .member(n, name)
                }
            } else if peekChar == "[" {
                i += 1
                let a = try parseExpression()
                if case .variable("cells") = n, case .literal(.string(let s)) = a { referenced.append(s) }
                if eat(",") {
                    skipSpace()
                    if peekChar == "]" { i += 1; n = .index(n, a, nil, true); continue }
                    let b = try parseExpression()
                    try expect("]")
                    n = .index(n, a, b, true)
                } else {
                    try expect("]")
                    n = .index(n, a, nil, false)
                }
            } else {
                return n
            }
        }
    }

    mutating func arguments() throws -> [GNode] {
        var args: [GNode] = []
        if eat(")") { return args }
        repeat { args.append(try parseExpression()) } while eat(",")
        try expect(")")
        return args
    }

    mutating func identifier() -> String? {
        let start = i
        while i < chars.count, chars[i].isLetter || chars[i].isNumber || chars[i] == "_" {
            if i == start && chars[i].isNumber { break }
            i += 1
        }
        return i > start ? String(chars[start..<i]) : nil
    }

    mutating func parsePrimary() throws -> GNode {
        skipSpace()
        guard let c = peekChar else { throw error(String(localized: "Incomplete expression")) }
        if c == "(" {
            i += 1
            let e = try parseExpression()
            try expect(")")
            return e
        }
        if c == "\"" || c == "'" { return .literal(.string(try stringLiteral(c))) }
        if c == "/" { return .literal(.regex(try regexLiteral())) }
        if c.isNumber { return .literal(.number(try number())) }
        if c == "[" {
            // short form [Column] if the text up to “]” is a column title
            if let close = chars[(i + 1)...].firstIndex(of: "]") {
                let raw = String(chars[(i + 1)..<close]).trimmingCharacters(in: .whitespaces)
                if columns.contains(raw) {
                    i = close + 1
                    referenced.append(raw)
                    return .column(raw)
                }
            }
            i += 1
            var items: [GNode] = []
            if !eat("]") {
                repeat { items.append(try parseExpression()) } while eat(",")
                try expect("]")
            }
            return .array(items)
        }
        guard let name = identifier() else { throw error(String(localized: "Unexpected “\(String(c))”")) }
        switch name {
        case "true": return .literal(.bool(true))
        case "false": return .literal(.bool(false))
        case "null": return .literal(.null)
        default: break
        }
        if eat("(") { return .call(name, try arguments()) }
        return .variable(name)
    }

    mutating func number() throws -> Double {
        let start = i
        while i < chars.count, chars[i].isNumber { i += 1 }
        if i + 1 < chars.count, chars[i] == ".", chars[i + 1].isNumber {
            i += 1
            while i < chars.count, chars[i].isNumber { i += 1 }
        }
        if i < chars.count, chars[i] == "e" || chars[i] == "E" {
            var j = i + 1
            if j < chars.count, chars[j] == "+" || chars[j] == "-" { j += 1 }
            if j < chars.count, chars[j].isNumber {
                i = j
                while i < chars.count, chars[i].isNumber { i += 1 }
            }
        }
        guard let d = Double(String(chars[start..<i])) else { throw error(String(localized: "Invalid number")) }
        return d
    }

    mutating func stringLiteral(_ q: Character) throws -> String {
        i += 1
        var out = ""
        while i < chars.count {
            let c = chars[i]
            if c == q { i += 1; return out }
            if c == "\\", i + 1 < chars.count {
                i += 1
                switch chars[i] {
                case "n": out.append("\n")
                case "t": out.append("\t")
                case "r": out.append("\r")
                case "u":
                    let hex = String(chars[(i + 1)..<min(i + 5, chars.count)])
                    guard hex.count == 4, let v = UInt32(hex, radix: 16), let u = Unicode.Scalar(v) else {
                        throw error(String(localized: "Invalid \\u character"))
                    }
                    out.unicodeScalars.append(u)
                    i += 4
                default: out.append(chars[i])
                }
                i += 1
                continue
            }
            out.append(c)
            i += 1
        }
        throw error(String(localized: "Text without closing \(String(q))"))
    }

    mutating func regexLiteral() throws -> NSRegularExpression {
        i += 1
        var pat = ""
        while i < chars.count, chars[i] != "/" {
            if chars[i] == "\\", i + 1 < chars.count {
                // “\/” is a slash, everything else stays for the regex
                if chars[i + 1] == "/" { pat.append("/") } else { pat.append(chars[i]); pat.append(chars[i + 1]) }
                i += 2
                continue
            }
            pat.append(chars[i])
            i += 1
        }
        guard i < chars.count else { throw error(String(localized: "Regular expression without closing /")) }
        i += 1
        var opts: NSRegularExpression.Options = []
        if i < chars.count, chars[i] == "i" { opts.insert(.caseInsensitive); i += 1 }
        do {
            return try NSRegularExpression(pattern: pat, options: opts)
        } catch {
            throw self.error(String(localized: "Invalid regular expression /\(pat)/"))
        }
    }
}

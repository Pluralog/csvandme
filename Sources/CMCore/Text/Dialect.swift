import Foundation

public enum QuoteChar: String, CaseIterable, Codable, Sendable {
    case double = "\""
    case single = "'"
    case none = ""

    public var byte: UInt8? {
        switch self {
        case .double: 0x22
        case .single: 0x27
        case .none: nil
        }
    }
}

public enum LineEnding: String, CaseIterable, Codable, Sendable {
    case lf, crlf, cr

    public var bytes: [UInt8] {
        switch self {
        case .lf: [0x0A]
        case .crlf: [0x0D, 0x0A]
        case .cr: [0x0D]
        }
    }

    public var displayName: String {
        switch self {
        case .lf: String(localized: "LF (macOS/Unix)")
        case .crlf: String(localized: "CRLF (Windows)")
        case .cr: String(localized: "CR (classic Mac)")
        }
    }
}

/// All options of LibreOffice's text import — and at the same time the format used when writing
/// back (encoding, BOM, separator, line ending).
public struct Dialect: Equatable, Codable, Sendable {
    public enum Mode: String, Codable, Sendable { case separated, fixedWidth }

    public var encoding: TextEncoding = .utf8
    public var hasBOM = false
    public var mode: Mode = .separated

    public var tab = false
    public var comma = true
    public var semicolon = false
    public var space = false
    /// Additional separators (only ASCII is considered).
    public var other = ""

    public var mergeDelimiters = false
    public var trimSpaces = false
    public var quote: QuoteChar = .double
    /// Column breaks (character positions) for fixed width.
    public var fixedBreaks: [Int] = []

    /// 1-based as in LibreOffice.
    public var fromRow = 1
    public var hasHeader = true
    public var localeIdentifier = "de_DE"

    public var quotedAsText = false
    public var detectSpecialNumbers = true
    public var detectScientific = true

    public var lineEnding: LineEnding = .lf

    public init() {}

    // MARK: Defaults for writing

    public static var csv: Dialect { Dialect() }

    /// What German Excel opens cleanly by double-click.
    public static var excelGerman: Dialect {
        var d = Dialect()
        d.comma = false
        d.semicolon = true
        d.hasBOM = true
        d.lineEnding = .crlf
        d.localeIdentifier = "de_DE"
        return d
    }

    public static var tsv: Dialect {
        var d = Dialect()
        d.comma = false
        d.tab = true
        return d
    }

    // MARK: Abgeleitetes

    /// All active separators as ASCII bytes.
    public var separatorBytes: [UInt8] {
        var s: [UInt8] = []
        if tab { s.append(0x09) }
        if comma { s.append(0x2C) }
        if semicolon { s.append(0x3B) }
        if space { s.append(0x20) }
        for b in other.utf8 where b < 0x80 && !s.contains(b) { s.append(b) }
        return s
    }

    /// The separator used when writing.
    public var primarySeparator: UInt8 {
        separatorBytes.first ?? 0x2C
    }

    /// Lookup table for the parser.
    public var separatorTable: [Bool] {
        var t = [Bool](repeating: false, count: 256)
        for b in separatorBytes { t[Int(b)] = true }
        return t
    }

    public var separatorName: String {
        if mode == .fixedWidth { return String(localized: "Fixed width") }
        let names = separatorBytes.map { b -> String in
            switch b {
            case 0x09: String(localized: "Tab")
            case 0x2C: String(localized: "Comma")
            case 0x3B: String(localized: "Semicolon")
            case 0x20: String(localized: "Space")
            default: "“\(Character(Unicode.Scalar(b)))”"
            }
        }
        return names.isEmpty ? String(localized: "no separator") : names.joined(separator: "+")
    }

    /// “UTF-16 · Tab · Header row” for the status bar.
    public var summary: String {
        var parts = [encoding.shortName, separatorName]
        if hasHeader { parts.append(String(localized: "Header row")) }
        if fromRow > 1 { parts.append(String(localized: "from row \(fromRow)")) }
        return parts.joined(separator: " · ")
    }

    public var locale: Locale { Locale(identifier: localeIdentifier) }

    /// If these fields change, the file must be read/indexed again.
    public func needsReindex(comparedTo other: Dialect) -> Bool {
        encoding != other.encoding || mode != other.mode || quote != other.quote
            || separatorBytes != other.separatorBytes
    }
}

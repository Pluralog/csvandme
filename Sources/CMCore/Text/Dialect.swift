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
        case .lf: "LF (macOS/Unix)"
        case .crlf: "CRLF (Windows)"
        case .cr: "CR (klassisch)"
        }
    }
}

/// Alle Optionen des LibreOffice-Textimports — und gleichzeitig das Format
/// beim Zurückschreiben (Kodierung, BOM, Trennzeichen, Zeilenende).
public struct Dialect: Equatable, Codable, Sendable {
    public enum Mode: String, Codable, Sendable { case separated, fixedWidth }

    public var encoding: TextEncoding = .utf8
    public var hasBOM = false
    public var mode: Mode = .separated

    public var tab = false
    public var comma = true
    public var semicolon = false
    public var space = false
    /// Weitere Trennzeichen (nur ASCII wird berücksichtigt).
    public var other = ""

    public var mergeDelimiters = false
    public var trimSpaces = false
    public var quote: QuoteChar = .double
    /// Spaltengrenzen (Zeichenpositionen) für feste Breite.
    public var fixedBreaks: [Int] = []

    /// 1-basiert wie in LibreOffice.
    public var fromRow = 1
    public var hasHeader = true
    public var localeIdentifier = "de_DE"

    public var quotedAsText = false
    public var detectSpecialNumbers = true
    public var detectScientific = true

    public var lineEnding: LineEnding = .lf

    public init() {}

    // MARK: Vorgaben zum Schreiben

    public static var csv: Dialect { Dialect() }

    /// Was ein deutsches Excel per Doppelklick sauber öffnet.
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

    /// Alle aktiven Trennzeichen als ASCII-Bytes.
    public var separatorBytes: [UInt8] {
        var s: [UInt8] = []
        if tab { s.append(0x09) }
        if comma { s.append(0x2C) }
        if semicolon { s.append(0x3B) }
        if space { s.append(0x20) }
        for b in other.utf8 where b < 0x80 && !s.contains(b) { s.append(b) }
        return s
    }

    /// Das Trennzeichen, das beim Schreiben verwendet wird.
    public var primarySeparator: UInt8 {
        separatorBytes.first ?? 0x2C
    }

    /// Lookup-Tabelle für den Parser.
    public var separatorTable: [Bool] {
        var t = [Bool](repeating: false, count: 256)
        for b in separatorBytes { t[Int(b)] = true }
        return t
    }

    public var separatorName: String {
        if mode == .fixedWidth { return "Feste Breite" }
        let names = separatorBytes.map { b -> String in
            switch b {
            case 0x09: "Tab"
            case 0x2C: "Komma"
            case 0x3B: "Semikolon"
            case 0x20: "Leerzeichen"
            default: "„\(Character(Unicode.Scalar(b)))“"
            }
        }
        return names.isEmpty ? "ohne Trennzeichen" : names.joined(separator: "+")
    }

    /// „UTF-16 · Tab · Kopfzeile“ für die Statusleiste.
    public var summary: String {
        var parts = [encoding.shortName, separatorName]
        if hasHeader { parts.append("Kopfzeile") }
        if fromRow > 1 { parts.append("ab Zeile \(fromRow)") }
        return parts.joined(separator: " · ")
    }

    public var locale: Locale { Locale(identifier: localeIdentifier) }

    /// Ändern diese Felder, muss die Datei neu gelesen/indiziert werden.
    public func needsReindex(comparedTo other: Dialect) -> Bool {
        encoding != other.encoding || mode != other.mode || quote != other.quote
            || separatorBytes != other.separatorBytes
    }
}

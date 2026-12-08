import Foundation

/// Eine Datei mit (evtl. mehreren) Tabellenblättern. Geladen wird je Blatt;
/// Zahlen werden mit dem Dezimaltrenner der Locale als Text dargestellt.
public protocol Workbook: AnyObject {
    var sheetNames: [String] { get }
    func loadSheet(_ index: Int, numbers: NumberParser) throws -> [[String]]
}

public enum WorkbookError: Error, LocalizedError {
    case unreadable(String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let s): s
        }
    }
}

/// Gemeinsamer SAX-Unterbau: Elementnamen ohne Präfix, Attribute per lokalem Namen.
class SAXHandler: NSObject, XMLParserDelegate {
    func run(_ data: Data) throws {
        let p = XMLParser(data: data)
        p.shouldProcessNamespaces = true
        p.shouldResolveExternalEntities = false
        p.delegate = self
        if !p.parse(), let e = p.parserError {
            throw WorkbookError.unreadable("XML-Fehler: \(e.localizedDescription)")
        }
    }

    static func attr(_ a: [String: String], _ local: String) -> String? {
        if let v = a[local] { return v }
        for (k, v) in a where k.hasSuffix(":" + local) { return v }
        return nil
    }
}

extension Array where Element == [String] {
    /// Leere Zeilen/Spalten am Ende entfernen.
    func trimmedGrid() -> [[String]] {
        var rows = self.map { r -> [String] in
            var r = r
            while let l = r.last, l.isEmpty { r.removeLast() }
            return r
        }
        while let l = rows.last, l.isEmpty { rows.removeLast() }
        return rows
    }
}

/// Spaltenbuchstaben eines Zellbezugs („BC12“ → 54) — 0-basiert.
func columnIndex(fromReference ref: String) -> Int? {
    var n = 0
    var any = false
    for u in ref.utf8 {
        if u >= 65 && u <= 90 { n = n * 26 + Int(u - 64); any = true }
        else if u >= 97 && u <= 122 { n = n * 26 + Int(u - 96); any = true }
        else { break }
    }
    return any ? n - 1 : nil
}

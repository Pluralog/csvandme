import Foundation

/// A file with (possibly several) sheets. Loaded per sheet; numbers are rendered as text with the
/// locale's decimal separator.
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

/// Shared SAX base: element names without prefix, attributes by local name.
class SAXHandler: NSObject, XMLParserDelegate {
    func run(_ data: Data) throws {
        let p = XMLParser(data: data)
        p.shouldProcessNamespaces = true
        p.shouldResolveExternalEntities = false
        p.delegate = self
        if !p.parse(), let e = p.parserError {
            throw WorkbookError.unreadable(String(localized: "XML error: \(e.localizedDescription)"))
        }
    }

    static func attr(_ a: [String: String], _ local: String) -> String? {
        if let v = a[local] { return v }
        for (k, v) in a where k.hasSuffix(":" + local) { return v }
        return nil
    }
}

extension Array where Element == [String] {
    /// Remove empty rows/columns at the end.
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

/// Column letters of a cell reference (“BC12” → 54) — 0-based.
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

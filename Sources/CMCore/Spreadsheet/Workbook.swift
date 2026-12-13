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
    /// Without empty rows/columns at the edges — spreadsheets often start a table at C4 or have a
    /// title row with empty rows below it. Leading empty rows and columns are removed only if they
    /// are completely empty.
    func trimmedGrid() -> [[String]] {
        var rows = self.map { r -> [String] in
            var r = r
            while let l = r.last, l.isEmpty { r.removeLast() }
            return r
        }
        while let l = rows.last, l.isEmpty { rows.removeLast() }
        while let f = rows.first, f.isEmpty { rows.removeFirst() }
        let lead = rows.map { r in r.firstIndex { !$0.isEmpty } ?? Int.max }.min() ?? 0
        if lead > 0 && lead != Int.max {
            rows = rows.map { (r: [String]) -> [String] in r.count > lead ? [String](r[lead...]) : [] }
        }
        return rows
    }

    /// Copies the value of the top-left cell of merged ranges into the other cells of the range
    /// (empty ones only) — a merged “Region” cell over five rows means all five rows belong to it.
    mutating func fillMerged(_ ranges: [MergedRange]) {
        for m in ranges where m.r1 >= m.r0 && m.c1 >= m.c0 && (m.r1 - m.r0 + 1) * (m.c1 - m.c0 + 1) <= 100_000 {
            guard m.r0 < count, m.c0 < self[m.r0].count else { continue }
            let v = self[m.r0][m.c0]
            guard !v.isEmpty else { continue }
            for r in m.r0...m.r1 where r < count {
                if self[r].count <= m.c1 { self[r] += [String](repeating: "", count: m.c1 + 1 - self[r].count) }
                for c in m.c0...m.c1 where self[r][c].isEmpty { self[r][c] = v }
            }
        }
    }
}

/// Merged cell range (0-based, inclusive).
public struct MergedRange: Equatable, Sendable {
    public let r0, c0, r1, c1: Int
    public init(r0: Int, c0: Int, r1: Int, c1: Int) {
        self.r0 = r0; self.c0 = c0; self.r1 = r1; self.c1 = c1
    }

    /// “B2:D3” → rows 1…2, columns 1…3.
    public init?(reference: String) {
        let parts = reference.split(separator: ":")
        guard parts.count == 2, let a = Self.cell(parts[0]), let b = Self.cell(parts[1]) else { return nil }
        self.init(r0: min(a.0, b.0), c0: min(a.1, b.1), r1: max(a.0, b.0), c1: max(a.1, b.1))
    }

    static func cell(_ s: Substring) -> (Int, Int)? {
        guard let c = columnIndex(fromReference: String(s)),
              let r = Int(s.drop(while: { $0.isLetter })), r > 0 else { return nil }
        return (r - 1, c)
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

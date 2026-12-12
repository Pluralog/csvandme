import Foundation

/// Splits a table into several files: one per value of a column, or parts of N rows (uploads with
/// size limits). Each part is written like an export of the same table.
public enum FileSplit {
    public enum Mode: Equatable, Sendable {
        case byColumn(Int)
        case everyRows(Int)
    }

    public struct Part: Sendable {
        /// File name without extension.
        public let name: String
        public let rows: [Int32]
    }

    /// At most this many files (a column with 100,000 different values would flood a folder).
    public static let maxParts = 10_000

    public enum SplitError: Error, LocalizedError {
        case tooManyParts(Int)
        public var errorDescription: String? {
            switch self {
            case .tooManyParts(let n): String(localized: "That would create \(n.formatted()) files (at most \(FileSplit.maxParts.formatted())).")
            }
        }
    }

    /// Parts in table order; `base` = name of the table (prefix of the file names).
    public static func parts(_ t: TableSnapshot, rows: [Int32], mode: Mode, base: String) throws -> [Part] {
        switch mode {
        case .everyRows(let size):
            let size = max(1, size)
            let count = (rows.count + size - 1) / size
            if count > maxParts { throw SplitError.tooManyParts(count) }
            let width = String(count).count
            return (0..<count).map { i in
                let num = String(repeating: "0", count: width - String(i + 1).count) + String(i + 1)
                return Part(name: "\(base) \(num)", rows: Array(rows[(i * size)..<min(rows.count, (i + 1) * size)]))
            }
        case .byColumn(let c):
            var order: [String] = []
            var groups: [String: [Int32]] = [:]
            for r in rows {
                let v = CellDisplay.text(t.value(Int(r), c)).trimmingCharacters(in: .whitespaces)
                if groups[v] == nil {
                    order.append(v)
                    if order.count > maxParts { throw SplitError.tooManyParts(order.count) }
                }
                groups[v, default: []].append(r)
            }
            var used = Set<String>()
            return order.map { v in
                var name = "\(base) – \(safeName(v.isEmpty ? String(localized: "(empty)") : v))"
                // values that differ only in characters not allowed in file names or in case
                var i = 2
                let stem = name
                while !used.insert(name.lowercased()).inserted {
                    name = "\(stem) \(i)"
                    i += 1
                }
                return Part(name: name, rows: groups[v]!)
            }
        }
    }

    /// A value as part of a file name: no path separators or control characters, not too long.
    static func safeName(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters).union(.newlines)
        var out = String(String.UnicodeScalarView(s.unicodeScalars.map { bad.contains($0) ? "_" : $0 }))
        out = out.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ".")))
        if out.count > 80 { out = String(out.prefix(80)) }
        return out.isEmpty ? "_" : out
    }

    /// Writes all parts into `folder`; returns the written files. Existing files are not
    /// overwritten unless `overwrite`.
    public static func write(_ t: TableSnapshot, parts: [Part], to folder: URL, format: OutputFormat, dialect: Dialect,
                             overwrite: Bool, cancel: CancelToken? = nil, progress: ((Int) -> Void)? = nil) throws -> [URL] {
        let urls = parts.map { folder.appendingPathComponent($0.name).appendingPathExtension(format.fileExtension) }
        if !overwrite, let existing = urls.first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
            throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: existing.path])
        }
        for (i, p) in parts.enumerated() {
            if cancel?.isCancelled == true { throw StepError.cancelled }
            progress?(i)
            let snap = TableSnapshot(source: t.source, dialect: t.dialect, columns: t.columns, headers: t.headers,
                                     edits: t.edits, rows: p.rows)
            try TableWriter.write(snap, format: format, dialect: dialect, to: urls[i])
        }
        return urls
    }
}

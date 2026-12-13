import Foundation

/// Stacks several table files of the same structure into one CSV file: columns are matched by
/// title (columns missing in a file stay empty, new titles are appended at the right), optionally
/// with a column holding the file name. Streams row by row, so the result may be larger than memory.
public enum TableAppend {
    public struct Part: Sendable {
        public let url: URL
        public let rows: Int
    }

    public struct Result: Sendable {
        public let titles: [String]
        public let parts: [Part]
        public var rows: Int { parts.reduce(0) { $0 + $1.rows } }
    }

    /// Titles of a loaded table (header row, else column letters).
    static func titles(_ src: SourceTable) -> [String] {
        (0..<src.columnCount).map { c in
            if let h = src.headers, c < h.count, !h[c].isEmpty { return h[c] }
            return SourceTable.columnLetter(c)
        }
    }

    /// Files and the table files directly inside folders, in the given order (folders sorted by
    /// name).
    public static func expand(_ urls: [URL]) -> [URL] {
        urls.flatMap { u -> [URL] in
            var dir: ObjCBool = false
            if FileManager.default.fileExists(atPath: u.path, isDirectory: &dir), dir.boolValue {
                return RecipeBatch.inputFiles(in: u)
            }
            return [u]
        }
    }

    public static func run(files: [URL], to output: URL, sourceColumn: String? = nil, cancel: CancelToken? = nil,
                           progress: ((Int, Int) -> Void)? = nil) throws -> Result {
        // load all (mmap for text files), then the union of the titles
        var loaded: [(URL, SourceTable)] = []
        for (i, f) in files.enumerated() {
            if cancel?.isCancelled == true { throw StepError.cancelled }
            progress?(i, files.count * 2)
            loaded.append((f, try Converter.load(f).0))
        }
        var union: [String] = []
        var known = Set<String>()
        for (_, src) in loaded {
            for t in titles(src) where known.insert(t).inserted { union.append(t) }
        }
        let header = (sourceColumn.map { [$0] } ?? []) + union

        let w = try CSVStreamWriter(url: output)
        try w.write(header)
        var parts: [Part] = []
        for (fi, (url, src)) in loaded.enumerated() {
            progress?(files.count + fi, files.count * 2)
            let t = titles(src)
            var pos: [String: Int] = [:]
            for (c, title) in t.enumerated() where pos[title] == nil { pos[title] = c }
            // per union column the source column (or -1)
            let map = union.map { pos[$0] ?? -1 }
            let name = url.lastPathComponent
            for r in 0..<src.rowCount {
                if r & 0xFFF == 0 && cancel?.isCancelled == true { throw StepError.cancelled }
                let raw = src.row(r)
                var fields = sourceColumn == nil ? [] : [name]
                fields.reserveCapacity(header.count)
                for c in map { fields.append(c >= 0 && c < raw.count ? raw[c] : "") }
                try w.write(fields)
            }
            parts.append(Part(url: url, rows: src.rowCount))
        }
        try w.close()
        progress?(files.count * 2, files.count * 2)
        return Result(titles: header, parts: parts)
    }
}

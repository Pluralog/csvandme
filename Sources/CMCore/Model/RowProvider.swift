import Foundation

/// Delivers records (all rows of the file or sheet, including the header row).
public protocol RowProvider: AnyObject, Sendable {
    var recordCount: Int { get }
    var columnCount: Int { get }
    func fields(_ record: Int) -> [String]
    func field(_ record: Int, _ column: Int) -> String
    /// Was the field quoted in the source? (for “as text”)
    func isQuoted(_ record: Int, _ column: Int) -> Bool
}

/// Rows of a text file — parsed only on access.
public final class CSVRowProvider: RowProvider, @unchecked Sendable {
    public let buffer: TextBuffer
    public let dialect: Dialect
    public let parser: RowParser
    private let lock = NSLock()
    private var _index: RecordIndex
    /// Two generations instead of clearing everything: when `cache` is full it becomes `older` —
    /// rows currently visible stay while scrolling.
    private var cache: [Int: [String]] = [:]
    private var older: [Int: [String]] = [:]
    private static let cacheLimit = 4096

    public init(buffer: TextBuffer, dialect: Dialect, index: RecordIndex) {
        self.buffer = buffer
        self.dialect = dialect
        parser = RowParser(dialect: dialect)
        _index = index
    }

    public var index: RecordIndex {
        lock.lock(); defer { lock.unlock() }
        return _index
    }

    /// Replaces the preliminary index with the complete one.
    public func replaceIndex(_ index: RecordIndex) {
        lock.lock()
        _index = index
        cache.removeAll()
        older.removeAll()
        lock.unlock()
    }

    public var recordCount: Int { index.count }
    public var columnCount: Int { max(1, index.maxFields) }
    public var isComplete: Bool { index.isComplete }

    /// Byte range of a record including the line ending.
    public func range(_ record: Int) -> (Int, Int) {
        lock.lock(); defer { lock.unlock() }
        guard record >= 0 && record + 1 < _index.starts.count else { return (0, 0) }
        return (_index.starts[record], _index.starts[record + 1])
    }

    /// Nur unter `lock`.
    private func cached(_ record: Int) -> [String]? {
        if let hit = cache[record] { return hit }
        guard let hit = older[record] else { return nil }
        store(record, hit)
        return hit
    }

    /// Nur unter `lock`.
    private func store(_ record: Int, _ f: [String]) {
        if cache.count >= Self.cacheLimit {
            older = cache
            cache = Dictionary(minimumCapacity: Self.cacheLimit)
        }
        cache[record] = f
    }

    public func fields(_ record: Int) -> [String] {
        lock.lock()
        if let hit = cached(record) { lock.unlock(); return hit }
        guard record >= 0 && record + 1 < _index.starts.count else { lock.unlock(); return [] }
        let s = _index.starts[record], e = _index.starts[record + 1]
        lock.unlock()
        let f = parser.parse(buffer, s, e)
        lock.lock()
        store(record, f)
        lock.unlock()
        return f
    }

    public func field(_ record: Int, _ column: Int) -> String {
        lock.lock()
        if let hit = cached(record) { lock.unlock(); return column < hit.count ? hit[column] : "" }
        lock.unlock()
        let (s, e) = range(record)
        if s == e { return "" }
        return parser.field(buffer, s, e, column: column).0
    }

    /// Without cache — for background runs over all rows (no lock contention).
    public func fieldUncached(_ starts: UnsafeBufferPointer<Int>, _ record: Int, _ column: Int) -> (String, Bool) {
        parser.field(buffer, starts[record], starts[record + 1], column: column)
    }

    public func isQuoted(_ record: Int, _ column: Int) -> Bool {
        let (s, e) = range(record)
        if s == e { return false }
        return parser.field(buffer, s, e, column: column).1
    }
}

/// Fully loaded rows (XLSX, ODS, XML).
public final class ArrayRowProvider: RowProvider, @unchecked Sendable {
    public let rows: [[String]]
    public let columnCount: Int

    public init(rows: [[String]]) {
        self.rows = rows
        columnCount = max(1, rows.map(\.count).max() ?? 0)
    }

    public var recordCount: Int { rows.count }
    public func fields(_ record: Int) -> [String] { record < rows.count ? rows[record] : [] }
    public func field(_ record: Int, _ column: Int) -> String {
        guard record < rows.count else { return "" }
        let r = rows[record]
        return column < r.count ? r[column] : ""
    }
    public func isQuoted(_ record: Int, _ column: Int) -> Bool { false }
}

/// View of the records from “From row”, optionally with a header row.
public final class SourceTable: @unchecked Sendable {
    public let provider: RowProvider
    public let firstRecord: Int
    public let hasHeader: Bool
    /// Rows that together form the column titles (Excel tables with a group row above the titles).
    public let headerRows: Int

    public init(provider: RowProvider, fromRow: Int, hasHeader: Bool, headerRows: Int = 1) {
        self.provider = provider
        firstRecord = max(0, fromRow - 1)
        self.hasHeader = hasHeader
        self.headerRows = max(1, headerRows)
    }

    public var dataStart: Int { firstRecord + (hasHeader ? headerRows : 0) }
    public var rowCount: Int { max(0, provider.recordCount - dataStart) }
    public var columnCount: Int { max(provider.columnCount, headers?.count ?? 0, 1) }

    public var headers: [String]? {
        guard hasHeader, firstRecord < provider.recordCount else { return nil }
        guard headerRows > 1 else { return provider.fields(firstRecord) }
        let rows = (firstRecord..<min(provider.recordCount, firstRecord + headerRows)).map { provider.fields($0) }
        return Self.combinedTitles(rows)
    }

    /// Several title rows → one title per column: “Sales 2024 – Q1”. In upper rows an empty cell
    /// takes the value on its left (a merged group title over several columns), but only where a
    /// lower row has a title.
    public static func combinedTitles(_ rows: [[String]]) -> [String] {
        let width = rows.map(\.count).max() ?? 0
        var grid = rows.map { $0 + [String](repeating: "", count: width - $0.count) }
        for r in 0..<max(0, grid.count - 1) {
            var last = ""
            for c in 0..<width {
                let below = grid[(r + 1)...].contains { !$0[c].trimmingCharacters(in: .whitespaces).isEmpty }
                if !grid[r][c].trimmingCharacters(in: .whitespaces).isEmpty { last = grid[r][c] }
                else if below { grid[r][c] = last }
            }
        }
        return (0..<width).map { c in
            var parts: [String] = []
            for r in grid.indices {
                let v = grid[r][c].trimmingCharacters(in: .whitespaces)
                if !v.isEmpty && parts.last != v { parts.append(v) }
            }
            return parts.joined(separator: " – ")
        }
    }

    @inline(__always) public func record(_ row: Int) -> Int { dataStart + row }
    public func row(_ r: Int) -> [String] { provider.fields(dataStart + r) }
    public func field(_ r: Int, _ c: Int) -> String { provider.field(dataStart + r, c) }
    public func isQuoted(_ r: Int, _ c: Int) -> Bool { provider.isQuoted(dataStart + r, c) }

    /// Like `field`, but without cache for background runs; `starts` must be the complete index
    /// (set only for CSV).
    @inline(__always)
    public func backgroundField(_ starts: UnsafeBufferPointer<Int>?, _ r: Int, _ c: Int) -> String {
        if let starts, let csv = provider as? CSVRowProvider {
            return csv.fieldUncached(starts, dataStart + r, c).0
        }
        return provider.field(dataStart + r, c)
    }

    /// Column letters as in spreadsheets: A … Z, AA …
    public static func columnLetter(_ i: Int) -> String {
        var n = i + 1
        var s = ""
        while n > 0 {
            let r = (n - 1) % 26
            s = String(Character(Unicode.Scalar(65 + r)!)) + s
            n = (n - 1) / 26
        }
        return s
    }
}

import Foundation

/// Liefert Datensätze (alle Zeilen der Datei bzw. des Blatts, inkl. Kopfzeile).
public protocol RowProvider: AnyObject, Sendable {
    var recordCount: Int { get }
    var columnCount: Int { get }
    func fields(_ record: Int) -> [String]
    func field(_ record: Int, _ column: Int) -> String
    /// Stand das Feld in der Quelle in Anführungszeichen? (für „Als Text“)
    func isQuoted(_ record: Int, _ column: Int) -> Bool
}

/// Zeilen einer Textdatei — geparst wird erst beim Zugriff.
public final class CSVRowProvider: RowProvider, @unchecked Sendable {
    public let buffer: TextBuffer
    public let dialect: Dialect
    public let parser: RowParser
    private let lock = NSLock()
    private var _index: RecordIndex
    /// Zwei Generationen statt komplettem Leeren: ist `cache` voll, wird er
    /// zu `older` — gerade sichtbare Zeilen bleiben so beim Scrollen erhalten.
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

    /// Ersetzt den vorläufigen Index durch den vollständigen.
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

    /// Byte-Bereich eines Datensatzes inkl. Zeilenende.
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

    /// Ohne Cache — für Hintergrundläufe über alle Zeilen (kein Lock-Gerangel).
    public func fieldUncached(_ starts: UnsafeBufferPointer<Int>, _ record: Int, _ column: Int) -> (String, Bool) {
        parser.field(buffer, starts[record], starts[record + 1], column: column)
    }

    public func isQuoted(_ record: Int, _ column: Int) -> Bool {
        let (s, e) = range(record)
        if s == e { return false }
        return parser.field(buffer, s, e, column: column).1
    }
}

/// Vollständig geladene Zeilen (XLSX, ODS, XML).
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

/// Sicht auf die Datensätze ab „Ab Zeile“, optional mit Kopfzeile.
public final class SourceTable: @unchecked Sendable {
    public let provider: RowProvider
    public let firstRecord: Int
    public let hasHeader: Bool

    public init(provider: RowProvider, fromRow: Int, hasHeader: Bool) {
        self.provider = provider
        firstRecord = max(0, fromRow - 1)
        self.hasHeader = hasHeader
    }

    public var dataStart: Int { firstRecord + (hasHeader ? 1 : 0) }
    public var rowCount: Int { max(0, provider.recordCount - dataStart) }
    public var columnCount: Int { max(provider.columnCount, headers?.count ?? 0, 1) }

    public var headers: [String]? {
        guard hasHeader, firstRecord < provider.recordCount else { return nil }
        return provider.fields(firstRecord)
    }

    @inline(__always) public func record(_ row: Int) -> Int { dataStart + row }
    public func row(_ r: Int) -> [String] { provider.fields(dataStart + r) }
    public func field(_ r: Int, _ c: Int) -> String { provider.field(dataStart + r, c) }
    public func isQuoted(_ r: Int, _ c: Int) -> Bool { provider.isQuoted(dataStart + r, c) }

    /// Wie `field`, aber ohne Cache für Hintergrundläufe; `starts` muss der
    /// vollständige Index sein (nur bei CSV gesetzt).
    @inline(__always)
    public func backgroundField(_ starts: UnsafeBufferPointer<Int>?, _ r: Int, _ c: Int) -> String {
        if let starts, let csv = provider as? CSVRowProvider {
            return csv.fieldUncached(starts, dataStart + r, c).0
        }
        return provider.field(dataStart + r, c)
    }

    /// Spaltenbuchstaben wie in Tabellenkalkulationen: A … Z, AA …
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

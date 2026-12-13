import Foundation
import SQLite3

/// SQL over open tables with the system's SQLite: every table is a **virtual table**
/// (`sqlite3_create_module`) that reads cells directly from an immutable snapshot — nothing is
/// copied, also with 10 million rows. Columns are named by their titles; empty cells are NULL;
/// number columns deliver numbers (in the file's number format), so `WHERE Amount > 5`,
/// `SUM(Amount)` work. `rowid` is the source row (for “show these rows”). One `SQLDatabase` per query
/// run, on one thread; `interrupt()` may be called from any thread.
public final class SQLDatabase {
    public struct Table: @unchecked Sendable {
        /// SQL name (several names may point to the same table).
        public let names: [String]
        public let snapshot: TableSnapshot
        /// Source rows in table order.
        public let rows: [Int32]
        /// Column names as declared (unique, case-insensitive).
        public let columnNames: [String]

        public init(names: [String], snapshot: TableSnapshot, titles: [String], rows: [Int32]) {
            self.names = names
            self.snapshot = snapshot
            self.rows = rows
            columnNames = SQLDatabase.uniqueNames(titles)
        }
    }

    public struct QueryError: Error, LocalizedError {
        public let message: String
        public var errorDescription: String? { message }
    }

    public struct Result: Sendable {
        public let columns: [String]
        public let rows: [[String]]
        /// More rows exist than `limit`.
        public let truncated: Bool
    }

    /// Per table what the callbacks need (immutable).
    final class Backing {
        let table: Table
        let reader: ValueReader
        let numeric: [Bool]
        let np: NumberParser

        init(_ t: Table) {
            table = t
            let s = t.snapshot
            let input = PipelineInput(source: s.source, rowCount: s.source.rowCount, dialect: s.dialect,
                                      columns: s.columns, edits: s.edits, deleted: IndexSet(), sortKeys: [], filters: [:],
                                      search: nil)
            reader = ValueReader(input)
            np = NumberParser(dialect: s.dialect)
            let sample = t.rows.prefix(500)
            numeric = s.columns.map { c in
                let values = sample.map { CellDisplay.text(s.value(Int($0), c)) }.filter { !$0.isEmpty }
                return !values.isEmpty && ColumnTyper.kind(of: values, dialect: s.dialect) == .number
            }
        }
    }

    private var db: OpaquePointer?
    let backings: [Backing]
    let outputNumbers: NumberParser

    public init(tables: [Table], numberFormat: Dialect = Dialect()) throws {
        backings = tables.map(Backing.init)
        outputNumbers = NumberParser(dialect: numberFormat)
        guard sqlite3_open_v2(":memory:", &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            throw QueryError(message: "SQLite could not be opened.")
        }
        let me = Unmanaged.passUnretained(self).toOpaque()
        guard sqlite3_create_module_v2(db, "csvandme", &SQLDatabase.module, me, nil) == SQLITE_OK else {
            throw QueryError(message: lastError)
        }
        for (i, t) in tables.enumerated() {
            for name in t.names {
                try exec("CREATE VIRTUAL TABLE temp.\(Self.quote(name)) USING csvandme(\(i))")
            }
        }
    }

    deinit { sqlite3_close_v2(db) }

    var lastError: String { db.map { String(cString: sqlite3_errmsg($0)) } ?? "SQLite" }

    func exec(_ sql: String) throws {
        var err: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &err) != SQLITE_OK {
            let m = err.map { String(cString: $0) } ?? lastError
            sqlite3_free(err)
            throw QueryError(message: m)
        }
    }

    /// Stops a running query (from another thread).
    public func interrupt() { if let db { sqlite3_interrupt(db) } }

    /// Runs `sql` and calls `row` for every result row (return false to stop). Returns the column
    /// names.
    @discardableResult
    public func run(_ sql: String, header: ([String]) throws -> Void = { _ in }, row: ([String]) throws -> Bool) throws -> [String] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw QueryError(message: lastError) }
        defer { sqlite3_finalize(stmt) }
        let n = Int(sqlite3_column_count(stmt))
        let names = (0..<n).map { String(cString: sqlite3_column_name(stmt, Int32($0))) }
        try header(names)
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else { throw QueryError(message: lastError) }
            var out: [String] = []
            out.reserveCapacity(n)
            for i in 0..<Int32(n) {
                switch sqlite3_column_type(stmt, i) {
                case SQLITE_NULL: out.append("")
                case SQLITE_INTEGER: out.append(String(sqlite3_column_int64(stmt, i)))
                case SQLITE_FLOAT: out.append(outputNumbers.format(sqlite3_column_double(stmt, i)))
                default: out.append(sqlite3_column_text(stmt, i).map { String(cString: $0) } ?? "")
                }
            }
            if try !row(out) { break }
        }
        return names
    }

    /// The first `limit` rows (preview).
    public func query(_ sql: String, limit: Int = 1000) throws -> Result {
        var rows: [[String]] = []
        var more = false
        let cols = try run(sql) { r in
            if rows.count == limit { more = true; return false }
            rows.append(r)
            return true
        }
        return Result(columns: cols, rows: rows, truncated: more)
    }

    /// All rows into a CSV file (header = column names); returns the number of rows.
    public func export(_ sql: String, to url: URL) throws -> Int {
        let w = try CSVStreamWriter(url: url)
        try run(sql, header: { try w.write($0) }) { r in
            try w.write(r)
            return true
        }
        try w.close()
        return w.rows - 1
    }

    /// Source rows from a query whose first column is `rowid` of a table (“show these rows”).
    public func rowids(_ sql: String) throws -> [Int32] {
        var out: [Int32] = []
        try run(sql) { r in
            if let v = Int32(r.first ?? "") { out.append(v) }
            return true
        }
        return out
    }

    // MARK: Names

    /// `"Name"` with inner quotes doubled.
    public static func quote(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }

    /// SQL table name from a file name: letters, digits, “_”; not starting with a digit.
    public static func tableName(_ s: String) -> String {
        var out = String(s.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) && $0.isASCII ? Character($0) : "_" })
        while out.contains("__") { out = out.replacingOccurrences(of: "__", with: "_") }
        out = out.trimmingCharacters(in: CharacterSet(charactersIn: "_")).lowercased()
        if out.isEmpty || out.first!.isNumber { out = "t_" + out }
        return out
    }

    /// Column names are case-insensitive in SQL: “Name” and “name” become “Name”, “name_2”.
    static func uniqueNames(_ titles: [String]) -> [String] {
        var used = Set<String>()
        return titles.enumerated().map { i, t in
            var base = t.isEmpty ? SourceTable.columnLetter(i) : t
            if base.lowercased() == "rowid" { base += "_" }
            var name = base
            var k = 2
            while !used.insert(name.lowercased()).inserted {
                name = "\(base)_\(k)"
                k += 1
            }
            return name
        }
    }

    // MARK: Virtual table module

    /// vtab: sqlite3_vtab, then the backing index.
    private static let vtabSize = MemoryLayout<sqlite3_vtab>.stride + 2 * MemoryLayout<Int>.stride
    /// cursor: sqlite3_vtab_cursor, then the table index and the current row position.
    private static let cursorSize = MemoryLayout<sqlite3_vtab_cursor>.stride + 2 * MemoryLayout<Int>.stride

    private static func extra(_ p: UnsafeMutableRawPointer, base: Int, _ i: Int) -> UnsafeMutablePointer<Int> {
        (p + base + i * MemoryLayout<Int>.stride).assumingMemoryBound(to: Int.self)
    }

    /// Database of a vtab / cursor (via the backing index stored behind the struct; the database
    /// pointer comes from `pAux` at creation and is stored as the second extra word).
    private static func backing(vtab: UnsafeMutableRawPointer) -> Backing {
        let idx = extra(vtab, base: MemoryLayout<sqlite3_vtab>.stride, 0).pointee
        let dbPtr = UnsafeRawPointer(bitPattern: extra(vtab, base: MemoryLayout<sqlite3_vtab>.stride, 1).pointee)!
        return Unmanaged<SQLDatabase>.fromOpaque(dbPtr).takeUnretainedValue().backings[idx]
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    static var module: sqlite3_module = {
        var m = sqlite3_module()
        m.iVersion = 1
        let create: @convention(c) (OpaquePointer?, UnsafeMutableRawPointer?, Int32, UnsafePointer<UnsafePointer<CChar>?>?,
                                    UnsafeMutablePointer<UnsafeMutablePointer<sqlite3_vtab>?>?,
                                    UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?) -> Int32 = { db, aux, argc, argv, ppVtab, _ in
            guard let aux, argc >= 4, let arg = argv?[3], let idx = Int(String(cString: arg)) else { return SQLITE_ERROR }
            let me = Unmanaged<SQLDatabase>.fromOpaque(aux).takeUnretainedValue()
            guard idx < me.backings.count else { return SQLITE_ERROR }
            let cols = me.backings[idx].table.columnNames.map(SQLDatabase.quote).joined(separator: ", ")
            guard sqlite3_declare_vtab(db, "CREATE TABLE x(\(cols))") == SQLITE_OK else { return SQLITE_ERROR }
            let p = UnsafeMutableRawPointer.allocate(byteCount: vtabSize, alignment: 16)
            p.initializeMemory(as: UInt8.self, repeating: 0, count: vtabSize)
            extra(p, base: MemoryLayout<sqlite3_vtab>.stride, 0).pointee = idx
            extra(p, base: MemoryLayout<sqlite3_vtab>.stride, 1).pointee = Int(bitPattern: aux)
            ppVtab?.pointee = p.assumingMemoryBound(to: sqlite3_vtab.self)
            return SQLITE_OK
        }
        m.xCreate = create
        m.xConnect = create
        m.xBestIndex = { vtab, info in
            guard let vtab, let info else { return SQLITE_ERROR }
            info.pointee.estimatedCost = Double(backing(vtab: UnsafeMutableRawPointer(vtab)).table.rows.count)
            info.pointee.estimatedRows = Int64(backing(vtab: UnsafeMutableRawPointer(vtab)).table.rows.count)
            return SQLITE_OK
        }
        let free: @convention(c) (UnsafeMutablePointer<sqlite3_vtab>?) -> Int32 = { vtab in
            vtab.map { UnsafeMutableRawPointer($0).deallocate() }
            return SQLITE_OK
        }
        m.xDisconnect = free
        m.xDestroy = free
        m.xOpen = { vtab, ppCursor in
            guard let vtab else { return SQLITE_ERROR }
            let p = UnsafeMutableRawPointer.allocate(byteCount: cursorSize, alignment: 16)
            p.initializeMemory(as: UInt8.self, repeating: 0, count: cursorSize)
            p.assumingMemoryBound(to: sqlite3_vtab_cursor.self).pointee.pVtab = vtab
            ppCursor?.pointee = p.assumingMemoryBound(to: sqlite3_vtab_cursor.self)
            return SQLITE_OK
        }
        m.xClose = { cur in
            cur.map { UnsafeMutableRawPointer($0).deallocate() }
            return SQLITE_OK
        }
        m.xFilter = { cur, _, _, _, _ in
            guard let cur else { return SQLITE_ERROR }
            extra(UnsafeMutableRawPointer(cur), base: MemoryLayout<sqlite3_vtab_cursor>.stride, 0).pointee = 0
            return SQLITE_OK
        }
        m.xNext = { cur in
            guard let cur else { return SQLITE_ERROR }
            extra(UnsafeMutableRawPointer(cur), base: MemoryLayout<sqlite3_vtab_cursor>.stride, 0).pointee += 1
            return SQLITE_OK
        }
        m.xEof = { cur in
            guard let cur, let vt = cur.pointee.pVtab else { return 1 }
            let pos = extra(UnsafeMutableRawPointer(cur), base: MemoryLayout<sqlite3_vtab_cursor>.stride, 0).pointee
            return pos >= backing(vtab: UnsafeMutableRawPointer(vt)).table.rows.count ? 1 : 0
        }
        m.xColumn = { cur, ctx, col in
            guard let cur, let vt = cur.pointee.pVtab else { return SQLITE_ERROR }
            let b = backing(vtab: UnsafeMutableRawPointer(vt))
            let pos = extra(UnsafeMutableRawPointer(cur), base: MemoryLayout<sqlite3_vtab_cursor>.stride, 0).pointee
            let c = Int(col)
            guard pos < b.table.rows.count, c < b.table.snapshot.columns.count else { sqlite3_result_null(ctx); return SQLITE_OK }
            let v = CellDisplay.text(b.reader.value(Int(b.table.rows[pos]), b.table.snapshot.columns[c]))
            if v.isEmpty {
                sqlite3_result_null(ctx)
            } else if b.numeric[c], let d = b.np.parse(v), !(v.count > 1 && v.hasPrefix("0") && !v.hasPrefix("0.") && !v.hasPrefix("0,")) {
                if d.rounded() == d && abs(d) < 9e15 { sqlite3_result_int64(ctx, Int64(d)) } else { sqlite3_result_double(ctx, d) }
            } else {
                sqlite3_result_text(ctx, v, -1, transient)
            }
            return SQLITE_OK
        }
        m.xRowid = { cur, pRowid in
            guard let cur, let vt = cur.pointee.pVtab else { return SQLITE_ERROR }
            let b = backing(vtab: UnsafeMutableRawPointer(vt))
            let pos = extra(UnsafeMutableRawPointer(cur), base: MemoryLayout<sqlite3_vtab_cursor>.stride, 0).pointee
            pRowid?.pointee = pos < b.table.rows.count ? Int64(b.table.rows[pos]) : -1
            return SQLITE_OK
        }
        return m
    }()
}

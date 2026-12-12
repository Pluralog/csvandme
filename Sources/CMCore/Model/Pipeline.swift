import Foundation

public enum ColumnKind: Sendable { case number, date, text }

public struct PipelineInput: @unchecked Sendable {
    public let source: SourceTable
    /// Data rows including newly added ones.
    public let rowCount: Int
    public let dialect: Dialect
    public let columns: [Int]
    public let edits: CellEdits
    public let deleted: IndexSet
    public let sortKeys: [SortKey]
    public let filters: [Int: ColumnFilter]
    public let search: SearchSpec?
    /// Show only these source rows (profile issues, file differences).
    public var rowSubset: Set<Int32>? = nil
    /// Base order after inserted rows (`RowState.manual`), without deleted ones.
    public var manualOrder: [Int32]? = nil
    /// Wikidata facets (source column → facet), combined with AND.
    public var wdFacets: [Int: WDFacet] = [:]
    /// Row filter as a GREL expression (true = keep the row).
    public var expression: RowExpression? = nil
}

extension PipelineInput {
    /// The same rows with only this expression as filter, unsorted (counting matches).
    public func onlyExpression(_ e: RowExpression?) -> PipelineInput {
        PipelineInput(source: source, rowCount: rowCount, dialect: dialect, columns: columns, edits: edits, deleted: deleted,
                      sortKeys: [], filters: [:], search: nil, rowSubset: nil, manualOrder: manualOrder, wdFacets: [:],
                      expression: e)
    }
}

/// A GREL expression evaluated per row: `[City] == "Köln" and [Age].toNumber() > 30`. Columns are
/// addressed by title (`[Title]`, `cells["Title"].value`); `value` is empty, `rowIndex` the source
/// row. A row is kept if the result is true (non-empty text, non-zero number); errors drop it.
public struct RowExpression: @unchecked Sendable, Equatable {
    public let program: GRELProgram
    /// Column title → source column.
    public let titles: [String: Int]

    public static func == (a: RowExpression, b: RowExpression) -> Bool { a.program == b.program }

    public var source: String { program.source }

    public init(program: GRELProgram, titles: [String: Int]) {
        self.program = program
        self.titles = titles
    }

    /// Parses `text` against the given (title, source column) pairs; the first column wins for
    /// duplicate titles.
    public init(_ text: String, columns: [(title: String, column: Int)]) throws {
        var t: [String: Int] = [:]
        for c in columns where t[c.title] == nil { t[c.title] = c.column }
        program = try GREL.parse(text, columns: columns.map(\.title))
        titles = t
    }

    /// Evaluator per thread (it caches formatters).
    func matcher(_ reader: ValueReader) -> (Int) -> Bool {
        let ev = GRELEvaluator(dialect: reader.dialect)
        let titles = self.titles, program = self.program
        return { r in
            let ctx = GRELContext(value: "", columnName: "", rowIndex: r) { name in
                titles[name].map { reader.value(r, $0) }
            }
            return ev.truthy(ev.evaluate(program, ctx))
        }
    }

    /// Evaluates the expression for one row of a snapshot (preview, tests).
    public func matches(_ snapshot: TableSnapshot, row r: Int) -> (Bool, String?) {
        let ev = GRELEvaluator(dialect: snapshot.dialect)
        let ctx = GRELContext(value: "", columnName: "", rowIndex: r) { [titles] name in
            titles[name].map { snapshot.value(r, $0) }
        }
        let v = ev.evaluate(program, ctx)
        if case .error(let m) = v { return (false, m) }
        return (ev.truthy(v), nil)
    }
}

/// Sorting and filtering in the background — parallel over row chunks.
public enum Pipeline {
    static let chunk = 1 << 15

    /// Returns (sort order, filtered view); nil = identity.
    public static func run(_ input: PipelineInput, cancel: CancelToken? = nil) -> (order: [Int32]?, visible: [Int32]?)? {
        let reader = ValueReader(input)
        let n = input.rowCount

        var order: [Int32]? = nil
        if !input.sortKeys.isEmpty || !input.deleted.isEmpty || input.manualOrder != nil {
            var base = input.manualOrder ?? TableModel.identity(n, minus: input.deleted)
            if !input.sortKeys.isEmpty {
                guard let sorted = sort(base, n: n, keys: input.sortKeys, reader: reader, cancel: cancel) else { return nil }
                base = sorted
            }
            order = base
        }
        if cancel?.isCancelled == true { return nil }

        let activeFilters = input.filters.filter { $0.value.isActive && input.columns.contains($0.key) }
        let spec = input.search.flatMap { $0.text.isEmpty ? nil : $0 }
        let matcher = spec.flatMap { try? TextMatcher($0) }
        let subset = input.rowSubset
        let facets = input.wdFacets.filter { $0.value.isActive }
        let expression = input.expression
        guard !activeFilters.isEmpty || matcher != nil || subset != nil || !facets.isEmpty || expression != nil else { return (order, nil) }
        let searchColumns = spec?.columns.map { cols in input.columns.filter { cols.contains($0) } } ?? input.columns

        let rows = order ?? TableModel.identity(n, minus: input.deleted)
        let matchers = activeFilters.map { ($0.key, FilterMatcher($0.value, dialect: input.dialect)) }
        // Raw-byte pre-filter only for the simple search across all columns.
        let raw = spec.flatMap { sp in
            !sp.regex && !sp.caseSensitive && sp.columns == nil ? RawSearch(input: input, needle: sp.text) : nil
        }
        let editedRows = input.edits.editedRows
        let visible = parallelFilter(rows, cancel: cancel, local: { expression?.matcher(reader) }) { r, exprMatch in
            if let subset, !subset.contains(Int32(r)) { return false }
            if let exprMatch, !exprMatch(r) { return false }
            for (c, m) in matchers where !m.matches(reader.display(r, c)) { return false }
            for (c, f) in facets where !f.matches(reader.value(r, c)) { return false }
            if let matcher {
                // Fast: ASCII search in the raw bytes; check exactly only for records with umlauts
                // etc. or edited rows.
                if let raw, !editedRows.contains(r) {
                    let m = raw.match(r)
                    if m == .yes { return true }
                    if m == .no { return false }
                }
                for c in searchColumns where matcher.matches(reader.value(r, c)) {
                    return true
                }
                return false
            }
            return true
        }
        guard let visible else { return nil }
        return (order, visible)
    }

    // MARK: Sortieren

    static func sort(_ rows: [Int32], n: Int, keys: [SortKey], reader: ValueReader, cancel: CancelToken?) -> [Int32]? {
        // Key per sort column, indexed by source row.
        var numKeys: [[Double]?] = []
        var textKeys: [[String]?] = []
        for k in keys {
            let kind = ColumnTyper.kind(reader: reader, column: k.column)
            if kind == .text {
                let locale = reader.locale
                guard let t = extract(n, cancel: cancel, empty: "", { r in
                    foldKey(reader.display(r, k.column), locale: locale)
                }) else { return nil }
                textKeys.append(t)
                numKeys.append(nil)
            } else {
                let np = NumberParser(dialect: reader.dialect)
                let dp = DateParser(localeIdentifier: reader.dialect.localeIdentifier)
                guard let d = extract(n, cancel: cancel, empty: Double.nan, { r in
                    let v = reader.display(r, k.column)
                    return (kind == .number ? np.parse(v) : dp.parse(v) ?? np.parse(v)) ?? .nan
                }) else { return nil }
                numKeys.append(d)
                textKeys.append(nil)
            }
        }
        if cancel?.isCancelled == true { return nil }

        if keys.count == 1 {
            return sortSingle(rows, numbers: numKeys[0], texts: textKeys[0], ascending: keys[0].ascending, cancel: cancel)
        }

        // Comparison: empty/non-numbers always at the end, ties → original order.
        func cmp(_ a: Int32, _ b: Int32) -> Bool {
            for (i, k) in keys.enumerated() {
                if let nk = numKeys[i] {
                    let x = nk[Int(a)], y = nk[Int(b)]
                    let xn = x.isNaN, yn = y.isNaN
                    if xn != yn { return yn }
                    if xn { continue }
                    if x != y { return k.ascending ? x < y : x > y }
                } else if let tk = textKeys[i] {
                    let x = tk[Int(a)], y = tk[Int(b)]
                    let xe = x.isEmpty, ye = y.isEmpty
                    if xe != ye { return ye }
                    if x != y { return k.ascending ? x < y : x > y }
                }
            }
            return a < b
        }
        var out = rows
        out.sort(by: cmp)
        return cancel?.isCancelled == true ? nil : out
    }

    /// Fast path for one sort column: sort (key, row) pairs directly; empty/non-numbers stably at
    /// the end.
    static func sortSingle(_ rows: [Int32], numbers: [Double]?, texts: [String]?, ascending: Bool, cancel: CancelToken?) -> [Int32]? {
        var tail: [Int32] = []
        if let nk = numbers {
            var pairs: [(Double, Int32)] = []
            pairs.reserveCapacity(rows.count)
            for r in rows {
                let v = nk[Int(r)]
                if v.isNaN { tail.append(r) } else { pairs.append((ascending ? v : -v, r)) }
            }
            pairs.sort { $0.0 < $1.0 || ($0.0 == $1.0 && $0.1 < $1.1) }
            if cancel?.isCancelled == true { return nil }
            return pairs.map(\.1) + tail
        }
        guard let tk = texts else { return rows }
        var pairs: [(String, Int32)] = []
        pairs.reserveCapacity(rows.count)
        for r in rows {
            let v = tk[Int(r)]
            if v.isEmpty { tail.append(r) } else { pairs.append((v, r)) }
        }
        if ascending {
            pairs.sort { $0.0 < $1.0 || ($0.0 == $1.0 && $0.1 < $1.1) }
        } else {
            pairs.sort { $0.0 > $1.0 || ($0.0 == $1.0 && $0.1 < $1.1) }
        }
        if cancel?.isCancelled == true { return nil }
        return pairs.map(\.1) + tail
    }

    /// Sort key: ignore case; umlauts and accented letters are letters of their own directly after
    /// their base letter (A < Ä < B, O < Ö < P, U < Ü < V); ß counts as “ss”. Implementation:
    /// decompose characters (ä → a + ¨) and replace the accent by a marker that sorts after all
    /// letters — so “az” wins against “äa”, but “ä” < “b”. Pure ASCII without Foundation — that's
    /// the normal case and faster.
    @inline(__always)
    static func foldKey(_ s: String, locale: Locale) -> String {
        var ascii = true
        for b in s.utf8 where b >= 0x80 { ascii = false; break }
        if !ascii { return accentKey(s) }
        var hasUpper = false
        for b in s.utf8 where b >= 0x41 && b <= 0x5A { hasUpper = true; break }
        if !hasUpper { return s }
        return String(decoding: s.utf8.map { $0 >= 0x41 && $0 <= 0x5A ? $0 | 0x20 : $0 }, as: UTF8.self)
    }

    static func accentKey(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for u in s.lowercased().replacingOccurrences(of: "ß", with: "ss").decomposedStringWithCanonicalMapping.unicodeScalars {
            if u.properties.generalCategory == .nonspacingMark {
                // Private-Use-Ebene 15: sortiert hinter jedem Buchstaben,
                // verschiedene Akzente bleiben unterscheidbar.
                out.append(Unicode.Scalar(0xF0000 + (u.value & 0xFFFF))!)
            } else {
                out.append(u)
            }
        }
        return String(out)
    }

    /// Value per source row, computed in parallel.
    static func extract<T>(_ n: Int, cancel: CancelToken?, empty: T, _ f: (Int) -> T) -> [T]? {
        var out = [T](repeating: empty, count: n)
        let chunks = (n + chunk - 1) / chunk
        out.withUnsafeMutableBufferPointer { buf in
            let base = buf.baseAddress!
            DispatchQueue.concurrentPerform(iterations: chunks) { ci in
                if cancel?.isCancelled == true { return }
                let lo = ci * chunk, hi = min(n, lo + chunk)
                for r in lo..<hi { (base + r).pointee = f(r) }
            }
        }
        return cancel?.isCancelled == true ? nil : out
    }

    static func parallelFilter(_ rows: [Int32], cancel: CancelToken?, _ keep: (Int) -> Bool) -> [Int32]? {
        parallelFilter(rows, cancel: cancel, local: { () }) { r, _ in keep(r) }
    }

    /// `local` creates per-chunk state (e.g. a GREL evaluator, which is not thread-safe).
    static func parallelFilter<L>(_ rows: [Int32], cancel: CancelToken?, local: () -> L, _ keep: (Int, L) -> Bool) -> [Int32]? {
        let n = rows.count
        let chunks = (n + chunk - 1) / chunk
        var parts = [[Int32]](repeating: [], count: chunks)
        parts.withUnsafeMutableBufferPointer { pbuf in
            let pbase = pbuf.baseAddress!
            rows.withUnsafeBufferPointer { rbuf in
                DispatchQueue.concurrentPerform(iterations: chunks) { ci in
                    if cancel?.isCancelled == true { return }
                    let lo = ci * chunk, hi = min(n, lo + chunk)
                    let l = local()
                    var part: [Int32] = []
                    for i in lo..<hi where keep(Int(rbuf[i]), l) { part.append(rbuf[i]) }
                    (pbase + ci).pointee = part
                }
            }
        }
        if cancel?.isCancelled == true { return nil }
        return parts.flatMap { $0 }
    }

    // MARK: Value list for the AutoFilter

    public struct DistinctValues: Sendable {
        public var values: [(value: String, count: Int)]
        public var truncated: Bool
    }

    /// Distinct values of a column (over all non-deleted rows), naturally sorted, at most `limit`.
    public static func distinctValues(_ input: PipelineInput, column: Int, limit: Int = 20_000, cancel: CancelToken? = nil) -> DistinctValues? {
        let reader = ValueReader(input)
        let n = input.rowCount
        let chunks = (n + chunk - 1) / chunk
        var parts = [[String: Int]](repeating: [:], count: chunks)
        parts.withUnsafeMutableBufferPointer { pbuf in
            let pbase = pbuf.baseAddress!
            DispatchQueue.concurrentPerform(iterations: chunks) { ci in
                if cancel?.isCancelled == true { return }
                let lo = ci * chunk, hi = min(n, lo + chunk)
                var d: [String: Int] = [:]
                for r in lo..<hi where !input.deleted.contains(r) {
                    d[reader.display(r, column), default: 0] += 1
                }
                (pbase + ci).pointee = d
            }
        }
        if cancel?.isCancelled == true { return nil }
        var all: [String: Int] = [:]
        for p in parts { all.merge(p, uniquingKeysWith: +) }
        var list = all.map { (value: $0.key, count: $0.value) }
        let truncated = list.count > limit
        if truncated {
            list.sort { $0.count > $1.count }
            list = Array(list.prefix(limit))
        }
        list.sort { $0.value.localizedStandardCompare($1.value) == .orderedAscending }
        return DistinctValues(values: list, truncated: truncated)
    }
}

/// Cell values for background runs: edits before source, CSV without cache.
struct ValueReader: @unchecked Sendable {
    let source: SourceTable
    let dialect: Dialect
    let edits: CellEdits
    let locale: Locale
    private let starts: [Int]?
    private let csv: CSVRowProvider?

    init(_ input: PipelineInput) {
        source = input.source
        dialect = input.dialect
        edits = input.edits
        locale = input.dialect.locale
        csv = input.source.provider as? CSVRowProvider
        starts = csv?.index.starts
    }

    @inline(__always)
    func value(_ r: Int, _ c: Int) -> String {
        if let e = edits[r, c] { return e }
        if let csv, let starts {
            let rec = source.dataStart + r
            guard rec + 1 < starts.count else { return "" }
            return csv.parser.field(csv.buffer, starts[rec], starts[rec + 1], column: c).0
        }
        return source.field(r, c)
    }

    /// Value for sorting/filtering/value list: Wikidata cells as labels.
    @inline(__always)
    func display(_ r: Int, _ c: Int) -> String { CellDisplay.text(value(r, c)) }
}

public enum ColumnTyper {
    /// Type of a source column (sample) — e.g. for the sort direction on double-clicking the column
    /// header.
    public static func kind(_ input: PipelineInput, column: Int) -> ColumnKind {
        kind(reader: ValueReader(input), column: column)
    }

    /// Type from an evenly distributed sample of non-empty values.
    static func kind(reader: ValueReader, column: Int) -> ColumnKind {
        let n = reader.source.rowCount
        let step = max(1, n / 2000)
        var samples: [String] = []
        var r = 0
        while r < n && samples.count < 2000 {
            let v = reader.display(r, column).trimmingCharacters(in: .whitespaces)
            if !v.isEmpty { samples.append(v) }
            r += step
        }
        return kind(of: samples, dialect: reader.dialect)
    }

    public static func kind(of samples: [String], dialect: Dialect) -> ColumnKind {
        guard !samples.isEmpty else { return .text }
        let np = NumberParser(dialect: dialect)
        let nums = samples.filter { np.parse($0) != nil }.count
        if Double(nums) >= Double(samples.count) * 0.8 { return .number }
        if dialect.detectSpecialNumbers {
            let dp = DateParser(localeIdentifier: dialect.localeIdentifier)
            let dates = samples.filter { dp.parse($0) != nil }.count
            if Double(dates) >= Double(samples.count) * 0.8 { return .date }
        }
        return .text
    }
}

/// Vorkompilierter Spaltenfilter.
struct FilterMatcher: @unchecked Sendable {
    let filter: ColumnFilter
    let np: NumberParser
    let regex: NSRegularExpression?

    init(_ filter: ColumnFilter, dialect: Dialect) {
        self.filter = filter
        np = NumberParser(dialect: dialect)
        if case .regex(let p) = filter.condition {
            regex = try? NSRegularExpression(pattern: p, options: [.caseInsensitive])
        } else {
            regex = nil
        }
    }

    func matches(_ v: String) -> Bool {
        if !filter.excluded.isEmpty && filter.excluded.contains(v) { return false }
        if let inc = filter.included, !inc.contains(v) { return false }
        let opts: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        switch filter.condition {
        case .none: return true
        case .contains(let s): return s.isEmpty || v.range(of: s, options: opts) != nil
        case .notContains(let s): return s.isEmpty || v.range(of: s, options: opts) == nil
        case .equals(let s): return v.compare(s, options: opts) == .orderedSame
        case .beginsWith(let s): return v.range(of: s, options: opts.union(.anchored)) != nil
        case .endsWith(let s): return v.range(of: s, options: opts.union([.anchored, .backwards])) != nil
        case .regex: return regex.map { $0.firstMatch(in: v, range: NSRange(v.startIndex..., in: v)) != nil } ?? true
        case .greater(let x): return np.parse(v).map { $0 > x } ?? false
        case .greaterOrEqual(let x): return np.parse(v).map { $0 >= x } ?? false
        case .less(let x): return np.parse(v).map { $0 < x } ?? false
        case .lessOrEqual(let x): return np.parse(v).map { $0 <= x } ?? false
        case .empty: return v.trimmingCharacters(in: .whitespaces).isEmpty
        case .notEmpty: return !v.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }
}


/// Case-insensitive ASCII search directly in the CSV buffer.
struct RawSearch: @unchecked Sendable {
    enum Result { case yes, no, unsure }
    let csv: CSVRowProvider
    let starts: [Int]
    let dataStart: Int
    let needle: [UInt8]

    init?(input: PipelineInput, needle: String) {
        guard !needle.isEmpty, needle.utf8.allSatisfy({ $0 < 0x80 && $0 != 0x22 }),
              let csv = input.source.provider as? CSVRowProvider,
              input.columns == Array(0..<input.source.columnCount) else { return nil }
        self.csv = csv
        starts = csv.index.starts
        dataStart = input.source.dataStart
        self.needle = needle.utf8.map { $0 >= 0x41 && $0 <= 0x5A ? $0 | 0x20 : $0 }
    }

    func match(_ r: Int) -> Result {
        let rec = dataStart + r
        guard rec + 1 < starts.count else { return .no }
        let p = csv.buffer.base
        let s = starts[rec], e = starts[rec + 1]
        let n = needle.count
        var nonASCII = false
        if e - s >= n {
            let first = needle[0]
            var i = s
            let last = e - n
            while i <= last {
                var b = p[i]
                if b >= 0x80 { nonASCII = true }
                if b >= 0x41 && b <= 0x5A { b |= 0x20 }
                if b == first {
                    var k = 1
                    while k < n {
                        var c = p[i + k]
                        if c >= 0x41 && c <= 0x5A { c |= 0x20 }
                        if c != needle[k] { break }
                        k += 1
                    }
                    if k == n { return .yes }
                }
                i += 1
            }
            if !nonASCII { for j in (last + 1)..<e where p[j] >= 0x80 { nonASCII = true; break } }
        } else {
            for j in s..<e where p[j] >= 0x80 { nonASCII = true; break }
        }
        return nonASCII ? .unsure : .no
    }
}

extension Pipeline {
    /// Status counts of a Wikidata column over all non-deleted rows; nil = not a Wikidata column
    /// (the first non-empty cells aren't) or cancelled.
    public static func wikidataStats(_ input: PipelineInput, column: Int, cancel: CancelToken? = nil) -> WDColumnStats? {
        let reader = ValueReader(input)
        let n = input.rowCount
        guard isWikidataColumn(reader: reader, column: column, rows: n) else { return nil }
        let chunks = (n + chunk - 1) / chunk
        var parts = [WDColumnStats](repeating: WDColumnStats(), count: chunks)
        parts.withUnsafeMutableBufferPointer { pbuf in
            let pbase = pbuf.baseAddress!
            DispatchQueue.concurrentPerform(iterations: chunks) { ci in
                if cancel?.isCancelled == true { return }
                let lo = ci * chunk, hi = min(n, lo + chunk)
                var st = WDColumnStats()
                for r in lo..<hi where !input.deleted.contains(r) {
                    if let s = WDCell.quickStatus(reader.value(r, column)) { st.add(s) }
                }
                (pbase + ci).pointee = st
            }
        }
        if cancel?.isCancelled == true { return nil }
        return parts.reduce(WDColumnStats(), +)
    }

    /// Are the first non-empty cells (up to 20) mostly Wikidata cells?
    public static func isWikidataColumn(_ input: PipelineInput, column: Int) -> Bool {
        isWikidataColumn(reader: ValueReader(input), column: column, rows: input.rowCount)
    }

    static func isWikidataColumn(reader: ValueReader, column: Int, rows n: Int) -> Bool {
        var seen = 0, wd = 0, r = 0
        while r < n && seen < 20 && r < 200_000 {
            let v = reader.value(r, column)
            if !v.isEmpty {
                seen += 1
                if WDCell.isCell(v) { wd += 1 }
            }
            r += 1
        }
        return wd > 0 && wd * 2 >= seen
    }
}

import Foundation

/// Cell in source coordinates (data row without header row, source column).
public struct CellKey: Hashable, Sendable {
    public var row: Int32
    public var col: Int32
    public init(_ row: Int, _ col: Int) {
        self.row = Int32(row)
        self.col = Int32(col)
    }
}

public struct SortKey: Equatable, Sendable {
    public var column: Int
    public var ascending: Bool
    public init(column: Int, ascending: Bool) {
        self.column = column
        self.ascending = ascending
    }
}

public enum FilterCondition: Equatable, Sendable {
    case none
    case contains(String)
    case notContains(String)
    case equals(String)
    case beginsWith(String)
    case endsWith(String)
    case regex(String)
    case greater(Double)
    case greaterOrEqual(Double)
    case less(Double)
    case lessOrEqual(Double)
    case empty
    case notEmpty
}

public struct ColumnFilter: Equatable, Sendable {
    /// Values that are hidden (value list with check marks).
    public var excluded: Set<String> = []
    /// Show only these values (after “None” + check marks). Needed because the value list is
    /// truncated for very many different values — an exclusion list would then never cover all of
    /// them.
    public var included: Set<String>? = nil
    public var condition: FilterCondition = .none

    public init(excluded: Set<String> = [], included: Set<String>? = nil, condition: FilterCondition = .none) {
        self.excluded = excluded
        self.included = included
        self.condition = condition
    }

    public var isActive: Bool { !excluded.isEmpty || included != nil || condition != .none }

    /// Hide a value via the value list (in both modes).
    public mutating func hide(_ v: String) {
        if included != nil { included?.remove(v) } else { excluded.insert(v) }
    }
}

/// Row state — saved as a whole for undo (arrays are copy-on-write).
public struct RowState: Sendable {
    public var deleted: IndexSet
    public var order: [Int32]?
    public var visible: [Int32]?
    /// Rows newly added at the end (source rows from `source.rowCount`).
    public var added = 0
    /// Base order without sorting once rows were inserted in the middle of the table (otherwise nil
    /// = source order). Without deleted rows.
    public var manual: [Int32]?
}

/// The table as the user sees it: source + edits + sort + filter. The source stays unchanged. Use
/// from the main thread only; background work runs via `snapshot()` / `pipelineInput()`.
public final class TableModel {
    public let source: SourceTable
    public let dialect: Dialect
    /// Visible source columns in display order (derived from `columnOrder` without
    /// `hiddenColumns`).
    public private(set) var columns: [Int]
    /// All columns in the order in which they are saved — hidden ones included.
    public private(set) var columnOrder: [Int]
    /// Only hidden (view): kept when saving.
    public private(set) var hiddenColumns: Set<Int> = []
    /// Show only these source rows (in addition to filters); `rowSubsetTitle` explains why.
    public var rowSubset: Set<Int32>?
    public var rowSubsetTitle: String?
    public private(set) var headerEdits: [Int: String] = [:]
    public private(set) var edits = CellEdits()
    public private(set) var rows = RowState(deleted: IndexSet(), order: nil, visible: nil)

    public var sortKeys: [SortKey] = []
    public var filters: [Int: ColumnFilter] = [:]
    public var search: SearchSpec?
    /// Row filter as a GREL expression (view only, like `search`).
    public var rowExpression: RowExpression?
    /// Wikidata facets of the sidebar (view only).
    public var wdFacets: [Int: WDFacet] = [:]

    public init(source: SourceTable, dialect: Dialect) {
        self.source = source
        self.dialect = dialect
        columns = Array(0..<source.columnCount)
        columnOrder = columns
    }

    /// The column count can grow after complete indexing.
    public func sourceDidGrow() {
        let n = source.columnCount
        if let maxCol = columnOrder.max(), maxCol + 1 < n, !hasStructuralChanges {
            columnOrder.append(contentsOf: (maxCol + 1)..<n)
            refreshColumns()
        }
    }

    public var hasStructuralChanges: Bool {
        columnOrder != Array(0..<columnOrder.count) || !rows.deleted.isEmpty || rows.added > 0
    }

    /// All data rows including newly added ones (source indices 0..<dataRowCount).
    public var dataRowCount: Int { source.rowCount + rows.added }

    public var isFiltered: Bool { rows.visible != nil }

    /// Any view filter set (AutoFilter, search, expression, row subset, facets)?
    public var hasViewFilters: Bool {
        filters.contains { $0.value.isActive } || !(search?.text.isEmpty ?? true) || rowExpression != nil
            || rowSubset != nil || wdFacets.contains { $0.value.isActive }
    }

    private func refreshColumns() {
        columns = hiddenColumns.isEmpty ? columnOrder : columnOrder.filter { !hiddenColumns.contains($0) }
    }

    /// All non-deleted source rows in table order (without filters).
    public var allRowsInOrder: [Int32] { rows.order ?? Self.identity(dataRowCount, minus: rows.deleted) }

    /// Filtered view (nil = no filter).
    public var visibleRows: [Int32]? { rows.visible }

    // MARK: Lesen

    public var rowCount: Int { rows.visible?.count ?? rows.order?.count ?? max(0, dataRowCount - rows.deleted.count) }
    public var totalRowCount: Int { rows.order?.count ?? max(0, dataRowCount - rows.deleted.count) }
    public var columnCount: Int { columns.count }

    @inline(__always)
    public func sourceRow(_ viewRow: Int) -> Int {
        if let v = rows.visible { return Int(v[viewRow]) }
        if let o = rows.order { return Int(o[viewRow]) }
        return viewRow
    }

    public func sourceColumn(_ viewCol: Int) -> Int { columns[viewCol] }

    public func viewColumn(forSource c: Int) -> Int? { columns.firstIndex(of: c) }

    public func value(_ viewRow: Int, _ viewCol: Int) -> String {
        sourceValue(sourceRow(viewRow), columns[viewCol])
    }

    public func sourceValue(_ r: Int, _ c: Int) -> String {
        if let e = edits[r, c] { return e }
        return source.field(r, c)
    }

    public func isEdited(_ viewRow: Int, _ viewCol: Int) -> Bool {
        edits.isEdited(sourceRow(viewRow), columns[viewCol])
    }

    /// Column title: edited header, header row or letter.
    public func header(_ viewCol: Int) -> String { title(forSource: columns[viewCol]) }

    /// Title of a source column (also hidden).
    public func title(forSource c: Int) -> String {
        if let h = headerEdits[c] { return h }
        if let hs = source.headers, c < hs.count, !hs[c].isEmpty { return hs[c] }
        return SourceTable.columnLetter(c)
    }

    /// The source has no header row, but the user gave a column a title: saving then writes a
    /// header row (titles of unnamed columns are their letters). Set by `CSVDocument.setHeader`.
    public var addsHeaderRow = false

    /// Whether the table has (or will be saved with) a header row.
    public var hasHeaderRow: Bool { source.hasHeader || addsHeaderRow }

    public var headerTitles: [String]? {
        hasHeaderRow ? columnOrder.map(title(forSource:)) : nil
    }

    /// Numeric value of a cell (for statistics) — respects “Quoted fields as text”.
    public func number(_ viewRow: Int, _ viewCol: Int, parser: NumberParser) -> Double? {
        let r = sourceRow(viewRow), c = columns[viewCol]
        if let e = edits[r, c] { return parser.parse(e) }
        if dialect.quotedAsText && source.isQuoted(r, c) { return nil }
        return parser.parse(source.field(r, c))
    }

    // MARK: Changes (the caller handles undo)

    /// Sets a cell value; returns the edit's old value (nil = original value).
    @discardableResult
    public func setSourceValue(_ r: Int, _ c: Int, _ value: String?) -> String? {
        edits.set(r, c, value, sourceValue: source.field(r, c))
    }

    /// Whole edit state — for undo of bulk changes.
    public func restoreEdits(_ e: CellEdits) { edits = e }

    /// Many changes at once (GREL, AI, replace all): columns with at least `minPerColumn` changes
    /// become dense column overlays, the rest single cell edits. The caller snapshots `edits` for
    /// undo.
    public func applyBulk(_ changes: [(row: Int, col: Int, value: String?)], minPerColumn: Int = CellEdits.overlayThreshold) {
        var perColumn: [Int: Int] = [:]
        for ch in changes { perColumn[ch.col, default: 0] += 1 }
        let overlayCols = Set(perColumn.filter { $0.value >= minPerColumn }.keys)
        let n = dataRowCount
        for c in overlayCols {
            // start from the current effective edits of the column, then apply the changes
            var values = [String?](repeating: nil, count: n)
            for r in 0..<n { values[r] = edits[r, c] }
            var touched = [Bool](repeating: false, count: n)
            for ch in changes where ch.col == c && ch.row < n {
                values[ch.row] = ch.value
                touched[ch.row] = true
            }
            var b = ColumnValues.Builder(capacity: n)
            for r in 0..<n {
                // a change back to the original value is no edit
                if touched[r], let v = values[r], v == source.field(r, c) {
                    b.append(nil)
                } else {
                    b.append(values[r])
                }
            }
            let col = b.build()
            edits.setColumn(c, col.changedCount > 0 ? col : nil)
        }
        for ch in changes where !overlayCols.contains(ch.col) {
            setSourceValue(ch.row, ch.col, ch.value)
        }
    }

    @discardableResult
    public func setHeader(_ sourceCol: Int, _ value: String?) -> String? {
        let old = headerEdits[sourceCol]
        headerEdits[sourceCol] = value
        return old
    }

    /// Deletes view rows; returns the old row state for undo.
    @discardableResult
    public func deleteRows(_ viewRows: IndexSet) -> RowState {
        var srcSet = IndexSet()
        for v in viewRows where v < rowCount { srcSet.insert(sourceRow(v)) }
        return deleteSourceRows(srcSet)
    }

    /// Deletes source rows (e.g. duplicates); returns the old row state for undo.
    @discardableResult
    public func deleteSourceRows(_ srcSet: IndexSet) -> RowState {
        let old = rows
        guard !srcSet.isEmpty else { return old }
        var state = rows
        state.deleted.formUnion(srcSet)
        let base = state.order ?? Self.identity(dataRowCount, minus: old.deleted)
        state.order = base.filter { !srcSet.contains(Int($0)) }
        if let m = state.manual { state.manual = m.filter { !srcSet.contains(Int($0)) } }
        if let vis = state.visible { state.visible = vis.filter { !srcSet.contains(Int($0)) } }
        rows = state
        return old
    }

    public func restoreRows(_ state: RowState) { rows = state }

    /// Appends an empty row (visible at the end even when sorted/filtered); returns its source
    /// index. The caller sets values via `setSourceValue`.
    @discardableResult
    public func appendRow() -> Int {
        let r = dataRowCount
        rows.added += 1
        rows.order?.append(Int32(r))
        rows.visible?.append(Int32(r))
        rows.manual?.append(Int32(r))
        return r
    }

    /// Inserts `count` empty rows before or after the view row `viewRow`; returns their source
    /// indices. They stay there even after filtering and “Clear Sort” (`RowState.manual`); a new
    /// sort orders them in.
    @discardableResult
    public func insertRows(_ count: Int, at viewRow: Int, below: Bool) -> [Int] {
        guard count > 0, viewRow >= 0, viewRow < rowCount else { return [] }
        let anchor = Int32(sourceRow(viewRow))
        let first = dataRowCount
        let new = (first..<(first + count)).map { Int32($0) }
        func inserted(into list: [Int32]) -> [Int32] {
            var list = list
            let i = list.firstIndex(of: anchor).map { below ? $0 + 1 : $0 } ?? list.count
            list.insert(contentsOf: new, at: i)
            return list
        }
        rows.added += count
        let manual = inserted(into: rows.manual ?? Self.identity(first, minus: rows.deleted))
        rows.manual = manual
        rows.order = sortKeys.isEmpty ? manual : inserted(into: rows.order ?? manual)
        if let v = rows.visible { rows.visible = inserted(into: v) }
        return new.map(Int.init)
    }

    @discardableResult
    public func deleteColumns(_ viewCols: IndexSet) -> [Int] {
        let old = columns
        restoreColumns(columns.enumerated().filter { !viewCols.contains($0.offset) }.map(\.element))
        return old
    }

    /// Sets the visible columns (delete, insert, move, undo). Hidden ones stay behind the column
    /// they followed before; visible ones that no longer occur are deleted.
    public func restoreColumns(_ cols: [Int]) {
        let keep = Set(cols)
        hiddenColumns.subtract(keep)
        var after: [Int?: [Int]] = [:]
        var anchor: Int?
        for c in columnOrder {
            if keep.contains(c) { anchor = c } else if hiddenColumns.contains(c) { after[anchor, default: []].append(c) }
        }
        var order = after[nil] ?? []
        for c in cols { order.append(c); order += after[c] ?? [] }
        columnOrder = order
        refreshColumns()
    }

    /// View: hide columns (at least one stays visible).
    public func hideColumns(_ sourceCols: Set<Int>) {
        let remaining = columns.filter { !sourceCols.contains($0) }
        guard !remaining.isEmpty else { return }
        hiddenColumns.formUnion(sourceCols.intersection(columnOrder))
        refreshColumns()
    }

    public func showColumns(_ sourceCols: Set<Int>) {
        hiddenColumns.subtract(sourceCols)
        refreshColumns()
    }

    private var nextNewColumn = 0

    /// Source index for a new, empty column beyond the source (never reused, so undo/redo stays
    /// unambiguous). The caller inserts it into `columns` via `restoreColumns`.
    public func reserveColumn() -> Int {
        let c = max(source.columnCount, (columnOrder.max() ?? -1) + 1, nextNewColumn)
        nextNewColumn = c + 1
        return c
    }

    public func moveColumn(from: Int, to: Int) {
        var cols = columns
        let c = cols.remove(at: from)
        cols.insert(c, at: to)
        restoreColumns(cols)
    }

    // MARK: Whole state (recipes, history)

    /// Everything a data change can touch — for undo of operations that change several aspects at
    /// once (applying a recipe). Cheap: arrays/dictionaries are copy-on-write, overlays shared.
    public struct EditState {
        var columnOrder: [Int]
        var hiddenColumns: Set<Int>
        var headerEdits: [Int: String]
        var edits: CellEdits
        var rows: RowState
        var sortKeys: [SortKey]
        var addsHeaderRow: Bool
        var nextNewColumn: Int
    }

    public var editState: EditState {
        EditState(columnOrder: columnOrder, hiddenColumns: hiddenColumns, headerEdits: headerEdits, edits: edits,
                  rows: rows, sortKeys: sortKeys, addsHeaderRow: addsHeaderRow, nextNewColumn: nextNewColumn)
    }

    public func restore(_ s: EditState) {
        columnOrder = s.columnOrder
        hiddenColumns = s.hiddenColumns
        headerEdits = s.headerEdits
        edits = s.edits
        rows = s.rows
        sortKeys = s.sortKeys
        addsHeaderRow = s.addsHeaderRow
        nextNewColumn = max(nextNewColumn, s.nextNewColumn)
        refreshColumns()
    }

    /// `base`, or “base 2”, “base 3” … if a column (hidden ones included) already has that title.
    public func uniqueTitle(_ base: String) -> String {
        let used = Set(columnOrder.map(title(forSource:)))
        if !used.contains(base) { return base }
        var i = 2
        while used.contains("\(base) \(i)") { i += 1 }
        return "\(base) \(i)"
    }

    /// Source column of a title (first match, hidden columns included).
    public func sourceColumn(titled t: String) -> Int? {
        columnOrder.first { title(forSource: $0) == t }
    }

    /// Adopt the result of a background pipeline run.
    public func applyPipeline(order: [Int32]?, visible: [Int32]?) {
        rows.order = order
        rows.visible = visible
    }

    static func identity(_ n: Int, minus deleted: IndexSet) -> [Int32] {
        var out = [Int32]()
        out.reserveCapacity(n - deleted.count)
        if deleted.isEmpty {
            for i in 0..<n { out.append(Int32(i)) }
        } else {
            for i in 0..<n where !deleted.contains(i) { out.append(Int32(i)) }
        }
        return out
    }

    // MARK: Snapshots for background work

    public func pipelineInput() -> PipelineInput {
        PipelineInput(
            source: source, rowCount: dataRowCount, dialect: dialect, columns: columns, edits: edits,
            deleted: rows.deleted, sortKeys: sortKeys, filters: filters, search: search, rowSubset: rowSubset,
            manualOrder: rows.manual, wdFacets: wdFacets, expression: rowExpression)
    }

    /// State for writing: all non-deleted rows in sort order (`onlyVisible` = only the filtered
    /// ones).
    public func snapshot(onlyVisible: Bool = false) -> TableSnapshot {
        let rowList: [Int32]? = onlyVisible ? (rows.visible ?? rows.order) : rows.order
        let needsList = rowList == nil && (!rows.deleted.isEmpty || rows.added > 0)
        return TableSnapshot(
            source: source, dialect: dialect, columns: columnOrder, headers: headerTitles, edits: edits,
            rows: needsList ? Self.identity(dataRowCount, minus: rows.deleted) : rowList)
    }
}

/// Immutable table state for writers and background runs.
public struct TableSnapshot: @unchecked Sendable {
    public let source: SourceTable
    public let dialect: Dialect
    public let columns: [Int]
    public let headers: [String]?
    public let edits: CellEdits
    /// Quellzeilen in Ausgabereihenfolge; nil = alle in Originalreihenfolge.
    public let rows: [Int32]?

    public init(source: SourceTable, dialect: Dialect, columns: [Int], headers: [String]?,
                edits: CellEdits, rows: [Int32]?) {
        self.source = source
        self.dialect = dialect
        self.columns = columns
        self.headers = headers
        self.edits = edits
        self.rows = rows
    }

    /// A simple table from rows (e.g. for tests/clipboard).
    public static func from(rows: [[String]], hasHeader: Bool, dialect: Dialect = Dialect()) -> TableSnapshot {
        let src = SourceTable(provider: ArrayRowProvider(rows: rows), fromRow: 1, hasHeader: hasHeader)
        return TableSnapshot(source: src, dialect: dialect, columns: Array(0..<src.columnCount),
                             headers: src.headers.map { h in (0..<src.columnCount).map { $0 < h.count ? h[$0] : "" } },
                             edits: CellEdits(), rows: nil)
    }

    public var rowCount: Int { rows?.count ?? source.rowCount }

    @inline(__always)
    public func sourceRow(_ i: Int) -> Int { rows.map { Int($0[i]) } ?? i }

    public func rowValues(_ i: Int) -> [String] {
        let r = sourceRow(i)
        let raw = source.row(r)
        return columns.map { c in
            if let e = edits[r, c] { return e }
            return c < raw.count ? raw[c] : ""
        }
    }

    /// Value of a source cell (edit before source) — thread-safe.
    public func value(_ r: Int, _ c: Int) -> String {
        if let e = edits[r, c] { return e }
        return source.field(r, c)
    }

    public var columnsAreIdentity: Bool { columns == Array(0..<source.columnCount) }
}

extension TableModel {
    /// Immutable read access to the current view — for statistics in the background while the main
    /// thread keeps working.
    public func reader() -> CellReader {
        CellReader(source: source, dialect: dialect, columns: columns, edits: edits,
                   map: rows.visible ?? rows.order)
    }
}

public struct CellReader: @unchecked Sendable {
    public let source: SourceTable
    public let dialect: Dialect
    public let columns: [Int]
    public let edits: CellEdits
    let map: [Int32]?

    @inline(__always) func sourceRow(_ v: Int) -> Int { map.map { Int($0[v]) } ?? v }

    public func value(_ viewRow: Int, _ viewCol: Int) -> String {
        let r = sourceRow(viewRow), c = columns[viewCol]
        if let e = edits[r, c] { return e }
        return source.field(r, c)
    }

    /// (text, number) of a cell; respects “Quoted fields as text”.
    public func cell(_ viewRow: Int, _ viewCol: Int, parser: NumberParser) -> (String, Double?) {
        let r = sourceRow(viewRow), c = columns[viewCol]
        if let e = edits[r, c] {
            let d = CellDisplay.text(e)
            return (d, parser.parse(d))
        }
        let raw = source.field(r, c)
        if dialect.quotedAsText && !raw.isEmpty && source.isQuoted(r, c) && !WDCell.isCell(raw) { return (raw, nil) }
        let v = CellDisplay.text(raw)
        return (v, parser.parse(v))
    }
}

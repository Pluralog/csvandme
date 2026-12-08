import Foundation

/// Zelle in Quellkoordinaten (Datenzeile ohne Kopfzeile, Quellspalte).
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
    /// Werte, die ausgeblendet werden (Werteliste mit Häkchen).
    public var excluded: Set<String> = []
    /// Nur diese Werte zeigen (nach „Keine“ + Häkchen). Nötig, weil die
    /// Werteliste bei sehr vielen verschiedenen Werten gekürzt ist — eine
    /// Ausschlussliste erfasst dann nie alle.
    public var included: Set<String>? = nil
    public var condition: FilterCondition = .none

    public init(excluded: Set<String> = [], included: Set<String>? = nil, condition: FilterCondition = .none) {
        self.excluded = excluded
        self.included = included
        self.condition = condition
    }

    public var isActive: Bool { !excluded.isEmpty || included != nil || condition != .none }

    /// Wert über die Werteliste ausblenden (in beiden Modi).
    public mutating func hide(_ v: String) {
        if included != nil { included?.remove(v) } else { excluded.insert(v) }
    }
}

/// Zeilenzustand — für Undo als Ganzes gesichert (Arrays sind Copy-on-Write).
public struct RowState: Sendable {
    public var deleted: IndexSet
    public var order: [Int32]?
    public var visible: [Int32]?
    /// Am Ende neu angelegte Zeilen (Quellzeilen ab `source.rowCount`).
    public var added = 0
    /// Grundreihenfolge ohne Sortierung, sobald Zeilen mitten in der Tabelle
    /// eingefügt wurden (sonst nil = Quellreihenfolge). Ohne gelöschte Zeilen.
    public var manual: [Int32]?
}

/// Die Tabelle, wie der Nutzer sie sieht: Quelle + Bearbeitungen + Sortierung
/// + Filter. Die Quelle bleibt unverändert. Nur vom Main-Thread benutzen;
/// Hintergrundarbeit läuft über `snapshot()` / `pipelineInput()`.
public final class TableModel {
    public let source: SourceTable
    public let dialect: Dialect
    /// Sichtbare Quellspalten in Anzeigereihenfolge (abgeleitet aus
    /// `columnOrder` ohne `hiddenColumns`).
    public private(set) var columns: [Int]
    /// Alle Spalten in der Reihenfolge, in der sie gesichert werden —
    /// ausgeblendete eingeschlossen.
    public private(set) var columnOrder: [Int]
    /// Nur ausgeblendet (Ansicht): bleiben beim Sichern erhalten.
    public private(set) var hiddenColumns: Set<Int> = []
    /// Nur diese Quellzeilen zeigen (zusätzlich zu Filtern); `rowSubsetTitle` erklärt, warum.
    public var rowSubset: Set<Int32>?
    public var rowSubsetTitle: String?
    public private(set) var headerEdits: [Int: String] = [:]
    public private(set) var edits: [CellKey: String] = [:]
    public private(set) var rows = RowState(deleted: IndexSet(), order: nil, visible: nil)

    public var sortKeys: [SortKey] = []
    public var filters: [Int: ColumnFilter] = [:]
    public var search: SearchSpec?
    /// Wikidata-Facetten der Seitenleiste (nur Ansicht).
    public var wdFacets: [Int: WDFacet] = [:]

    public init(source: SourceTable, dialect: Dialect) {
        self.source = source
        self.dialect = dialect
        columns = Array(0..<source.columnCount)
        columnOrder = columns
    }

    /// Nach dem vollständigen Indizieren kann die Spaltenzahl wachsen.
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

    /// Alle Datenzeilen inkl. neu angelegter (Quellindizes 0..<dataRowCount).
    public var dataRowCount: Int { source.rowCount + rows.added }

    public var isFiltered: Bool { rows.visible != nil }

    private func refreshColumns() {
        columns = hiddenColumns.isEmpty ? columnOrder : columnOrder.filter { !hiddenColumns.contains($0) }
    }

    /// Alle nicht gelöschten Quellzeilen in Tabellenreihenfolge (ohne Filter).
    public var allRowsInOrder: [Int32] { rows.order ?? Self.identity(dataRowCount, minus: rows.deleted) }

    /// Gefilterte Sicht (nil = kein Filter).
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
        if !edits.isEmpty, let e = edits[CellKey(r, c)] { return e }
        return source.field(r, c)
    }

    public func isEdited(_ viewRow: Int, _ viewCol: Int) -> Bool {
        edits[CellKey(sourceRow(viewRow), columns[viewCol])] != nil
    }

    /// Spaltentitel: bearbeiteter Kopf, Kopfzeile oder Buchstabe.
    public func header(_ viewCol: Int) -> String { title(forSource: columns[viewCol]) }

    /// Titel einer Quellspalte (auch ausgeblendet).
    public func title(forSource c: Int) -> String {
        if let h = headerEdits[c] { return h }
        if let hs = source.headers, c < hs.count, !hs[c].isEmpty { return hs[c] }
        return SourceTable.columnLetter(c)
    }

    public var headerTitles: [String]? {
        source.hasHeader ? columnOrder.map(title(forSource:)) : nil
    }

    /// Zahlwert einer Zelle (für Statistik) — beachtet „Felder in Anführung als Text“.
    public func number(_ viewRow: Int, _ viewCol: Int, parser: NumberParser) -> Double? {
        let r = sourceRow(viewRow), c = columns[viewCol]
        if let e = edits[CellKey(r, c)] { return parser.parse(e) }
        if dialect.quotedAsText && source.isQuoted(r, c) { return nil }
        return parser.parse(source.field(r, c))
    }

    // MARK: Ändern (Undo regelt der Aufrufer)

    /// Setzt einen Zellwert; liefert den alten Wert der Bearbeitung (nil = Originalwert).
    @discardableResult
    public func setSourceValue(_ r: Int, _ c: Int, _ value: String?) -> String? {
        let key = CellKey(r, c)
        let old = edits[key]
        if let value, value != source.field(r, c) {
            edits[key] = value
        } else {
            edits[key] = nil
        }
        return old
    }

    @discardableResult
    public func setHeader(_ sourceCol: Int, _ value: String?) -> String? {
        let old = headerEdits[sourceCol]
        headerEdits[sourceCol] = value
        return old
    }

    /// Löscht Ansichtszeilen; liefert den alten Zeilenzustand für Undo.
    @discardableResult
    public func deleteRows(_ viewRows: IndexSet) -> RowState {
        var srcSet = IndexSet()
        for v in viewRows where v < rowCount { srcSet.insert(sourceRow(v)) }
        return deleteSourceRows(srcSet)
    }

    /// Löscht Quellzeilen (z. B. Duplikate); liefert den alten Zeilenzustand für Undo.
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

    /// Hängt eine leere Zeile an (auch in Sortierung/Filter sichtbar am Ende);
    /// liefert ihren Quellindex. Werte setzt der Aufrufer über `setSourceValue`.
    @discardableResult
    public func appendRow() -> Int {
        let r = dataRowCount
        rows.added += 1
        rows.order?.append(Int32(r))
        rows.visible?.append(Int32(r))
        rows.manual?.append(Int32(r))
        return r
    }

    /// Fügt `count` leere Zeilen vor bzw. nach der Ansichtszeile `viewRow` ein;
    /// liefert ihre Quellindizes. Sie bleiben dort auch nach Filtern und
    /// „Sortierung aufheben“ (`RowState.manual`); eine neue Sortierung ordnet sie ein.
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

    /// Setzt die sichtbaren Spalten (Löschen, Einfügen, Verschieben, Undo).
    /// Ausgeblendete bleiben hinter der Spalte, hinter der sie vorher standen;
    /// sichtbare, die nicht mehr vorkommen, sind gelöscht.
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

    /// Ansicht: Spalten ausblenden (mindestens eine bleibt sichtbar).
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

    /// Quellindex für eine neue, leere Spalte jenseits der Quelle (wird nie
    /// wiederverwendet, damit Widerrufen/Wiederholen eindeutig bleibt). Einfügen
    /// in `columns` übernimmt der Aufrufer über `restoreColumns`.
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

    /// Ergebnis eines Hintergrund-Pipeline-Laufs übernehmen.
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

    // MARK: Snapshots für Hintergrundarbeit

    public func pipelineInput() -> PipelineInput {
        PipelineInput(
            source: source, rowCount: dataRowCount, dialect: dialect, columns: columns, edits: edits,
            deleted: rows.deleted, sortKeys: sortKeys, filters: filters, search: search, rowSubset: rowSubset,
            manualOrder: rows.manual, wdFacets: wdFacets)
    }

    /// Stand zum Schreiben: alle nicht gelöschten Zeilen in Sortierreihenfolge
    /// (`onlyVisible` = nur die gefilterten).
    public func snapshot(onlyVisible: Bool = false) -> TableSnapshot {
        let rowList: [Int32]? = onlyVisible ? (rows.visible ?? rows.order) : rows.order
        let needsList = rowList == nil && (!rows.deleted.isEmpty || rows.added > 0)
        return TableSnapshot(
            source: source, dialect: dialect, columns: columnOrder, headers: headerTitles, edits: edits,
            rows: needsList ? Self.identity(dataRowCount, minus: rows.deleted) : rowList)
    }
}

/// Unveränderlicher Tabellenstand für Writer und Hintergrundläufe.
public struct TableSnapshot: @unchecked Sendable {
    public let source: SourceTable
    public let dialect: Dialect
    public let columns: [Int]
    public let headers: [String]?
    public let edits: [CellKey: String]
    /// Quellzeilen in Ausgabereihenfolge; nil = alle in Originalreihenfolge.
    public let rows: [Int32]?

    public init(source: SourceTable, dialect: Dialect, columns: [Int], headers: [String]?,
                edits: [CellKey: String], rows: [Int32]?) {
        self.source = source
        self.dialect = dialect
        self.columns = columns
        self.headers = headers
        self.edits = edits
        self.rows = rows
    }

    /// Eine einfache Tabelle aus Zeilen (z. B. für Tests/Zwischenablage).
    public static func from(rows: [[String]], hasHeader: Bool, dialect: Dialect = Dialect()) -> TableSnapshot {
        let src = SourceTable(provider: ArrayRowProvider(rows: rows), fromRow: 1, hasHeader: hasHeader)
        return TableSnapshot(source: src, dialect: dialect, columns: Array(0..<src.columnCount),
                             headers: src.headers.map { h in (0..<src.columnCount).map { $0 < h.count ? h[$0] : "" } },
                             edits: [:], rows: nil)
    }

    public var rowCount: Int { rows?.count ?? source.rowCount }

    @inline(__always)
    public func sourceRow(_ i: Int) -> Int { rows.map { Int($0[i]) } ?? i }

    public func rowValues(_ i: Int) -> [String] {
        let r = sourceRow(i)
        let raw = source.row(r)
        return columns.map { c in
            if !edits.isEmpty, let e = edits[CellKey(r, c)] { return e }
            return c < raw.count ? raw[c] : ""
        }
    }

    /// Wert einer Quellzelle (Bearbeitung vor Quelle) — threadsicher.
    public func value(_ r: Int, _ c: Int) -> String {
        if !edits.isEmpty, let e = edits[CellKey(r, c)] { return e }
        return source.field(r, c)
    }

    public var columnsAreIdentity: Bool { columns == Array(0..<source.columnCount) }
}

extension TableModel {
    /// Unveränderlicher Lesezugriff auf die aktuelle Ansicht — für Statistik
    /// im Hintergrund, während der Main-Thread weiterarbeitet.
    public func reader() -> CellReader {
        CellReader(source: source, dialect: dialect, columns: columns, edits: edits,
                   map: rows.visible ?? rows.order)
    }
}

public struct CellReader: @unchecked Sendable {
    public let source: SourceTable
    public let dialect: Dialect
    public let columns: [Int]
    public let edits: [CellKey: String]
    let map: [Int32]?

    @inline(__always) func sourceRow(_ v: Int) -> Int { map.map { Int($0[v]) } ?? v }

    public func value(_ viewRow: Int, _ viewCol: Int) -> String {
        let r = sourceRow(viewRow), c = columns[viewCol]
        if !edits.isEmpty, let e = edits[CellKey(r, c)] { return e }
        return source.field(r, c)
    }

    /// (Text, Zahl) einer Zelle; beachtet „Felder in Anführung als Text“.
    public func cell(_ viewRow: Int, _ viewCol: Int, parser: NumberParser) -> (String, Double?) {
        let r = sourceRow(viewRow), c = columns[viewCol]
        if !edits.isEmpty, let e = edits[CellKey(r, c)] {
            let d = CellDisplay.text(e)
            return (d, parser.parse(d))
        }
        let raw = source.field(r, c)
        if dialect.quotedAsText && !raw.isEmpty && source.isQuoted(r, c) && !WDCell.isCell(raw) { return (raw, nil) }
        let v = CellDisplay.text(raw)
        return (v, parser.parse(v))
    }
}

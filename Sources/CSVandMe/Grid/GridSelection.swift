import Foundation

struct CellPos: Equatable {
    var row: Int
    var col: Int
}

/// Rechteck in Ansichtskoordinaten.
struct CellRect: Equatable {
    var rows: ClosedRange<Int>
    var cols: ClosedRange<Int>

    init(_ a: CellPos, _ b: CellPos) {
        rows = min(a.row, b.row)...max(a.row, b.row)
        cols = min(a.col, b.col)...max(a.col, b.col)
    }

    init(rows: ClosedRange<Int>, cols: ClosedRange<Int>) {
        self.rows = rows
        self.cols = cols
    }

    func contains(_ r: Int, _ c: Int) -> Bool { rows.contains(r) && cols.contains(c) }
    var count: Int { rows.count * cols.count }
}

/// Cell-based multiple selection as in spreadsheets: anchor + cursor define the current rectangle,
/// ⌘ adds more.
struct GridSelection: Equatable {
    private(set) var ranges: [CellRect] = []
    private(set) var anchor: CellPos?
    private(set) var cursor: CellPos?

    var isEmpty: Bool { ranges.isEmpty }

    func contains(_ r: Int, _ c: Int) -> Bool {
        for rr in ranges where rr.contains(r, c) { return true }
        return false
    }

    var cellCount: Int { ranges.reduce(0) { $0 + $1.count } }

    var rowSet: IndexSet {
        var s = IndexSet()
        for r in ranges { s.insert(integersIn: r.rows) }
        return s
    }

    var columnSet: IndexSet {
        var s = IndexSet()
        for r in ranges { s.insert(integersIn: r.cols) }
        return s
    }

    /// Whole rows or columns selected?
    func coversFullColumns(rowCount: Int) -> Bool {
        // ≥: a keyboard selection down to the end (⇧⌘↓) also covers the empty new row
        !ranges.isEmpty && ranges.allSatisfy { $0.rows.lowerBound == 0 && $0.rows.upperBound >= max(0, rowCount - 1) }
    }

    mutating func clear() {
        ranges = []
        anchor = nil
        cursor = nil
    }

    mutating func select(_ p: CellPos, adding: Bool = false) {
        if !adding { ranges = [] }
        ranges.append(CellRect(p, p))
        anchor = p
        cursor = p
    }

    /// ⇧-Klick / ⇧-Pfeil: letztes Rechteck vom Anker bis p.
    mutating func extend(to p: CellPos) {
        guard let a = anchor else { select(p); return }
        if ranges.isEmpty { ranges = [CellRect(a, p)] } else { ranges[ranges.count - 1] = CellRect(a, p) }
        cursor = p
    }

    mutating func selectRows(_ rows: ClosedRange<Int>, columnCount: Int, adding: Bool = false, anchorRow: Int? = nil) {
        guard columnCount > 0 else { return }
        if !adding { ranges = [] }
        ranges.append(CellRect(rows: rows, cols: 0...(columnCount - 1)))
        let a = anchorRow ?? rows.lowerBound
        anchor = CellPos(row: a, col: 0)
        cursor = CellPos(row: a, col: 0)
    }

    mutating func selectColumns(_ cols: ClosedRange<Int>, rowCount: Int, adding: Bool = false) {
        guard rowCount > 0 else {
            if !adding { ranges = [] }
            anchor = CellPos(row: 0, col: cols.lowerBound)
            cursor = anchor
            return
        }
        if !adding { ranges = [] }
        ranges.append(CellRect(rows: 0...(rowCount - 1), cols: cols))
        anchor = CellPos(row: 0, col: cols.lowerBound)
        cursor = anchor
    }

    mutating func selectAll(rowCount: Int, columnCount: Int) {
        guard rowCount > 0, columnCount > 0 else { return }
        ranges = [CellRect(rows: 0...(rowCount - 1), cols: 0...(columnCount - 1))]
        anchor = CellPos(row: 0, col: 0)
        cursor = anchor
    }

    /// Bring into valid bounds after structural changes.
    mutating func clamp(rowCount: Int, columnCount: Int) {
        guard rowCount > 0, columnCount > 0 else { clear(); return }
        let rMax = rowCount - 1, cMax = columnCount - 1
        ranges = ranges.compactMap { r in
            guard r.rows.lowerBound <= rMax, r.cols.lowerBound <= cMax else { return nil }
            return CellRect(rows: r.rows.lowerBound...min(r.rows.upperBound, rMax),
                            cols: r.cols.lowerBound...min(r.cols.upperBound, cMax))
        }
        func fix(_ p: CellPos?) -> CellPos? {
            p.map { CellPos(row: min($0.row, rMax), col: min($0.col, cMax)) }
        }
        anchor = fix(anchor)
        cursor = fix(cursor)
        if ranges.isEmpty, let c = cursor { ranges = [CellRect(c, c)] }
    }
}

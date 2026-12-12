import Foundation

/// Edits over the (unchanged) source: single cells in a dictionary plus dense whole-column overlays.
/// Transforming a whole column (GREL, AI instruction, replace all) would otherwise put millions of
/// entries into the dictionary — memory, hashing and undo snapshots grow with it. A column overlay
/// stores the values as one UTF-8 byte arena with offsets. Lookup order: cell edit, column overlay,
/// source.
public struct CellEdits: Sendable {
    public private(set) var cells: [CellKey: String] = [:]
    public private(set) var columns: [Int: ColumnValues] = [:]

    /// From this many changes in one column on, `TableModel.applyBulk` stores a column overlay.
    public static let overlayThreshold = 10_000

    public init() {}

    public init(_ cells: [CellKey: String]) { self.cells = cells }

    public var isEmpty: Bool { cells.isEmpty && columns.isEmpty }

    /// Number of edited cells.
    public var count: Int { cells.count + columns.values.reduce(0) { $0 + $1.changedCount } }

    /// Edited value of a source cell; nil = unchanged.
    @inline(__always)
    public subscript(r: Int, c: Int) -> String? {
        if !cells.isEmpty, let e = cells[CellKey(r, c)] { return e }
        if !columns.isEmpty, let col = columns[c] { return col[r] }
        return nil
    }

    public func isEdited(_ r: Int, _ c: Int) -> Bool {
        if !cells.isEmpty, cells[CellKey(r, c)] != nil { return true }
        return columns[c]?.isChanged(r) ?? false
    }

    /// Sets a single cell; `sourceValue` is the original value (an edit equal to it is dropped
    /// unless a column overlay would show something else). nil = back to the underlying value.
    /// Returns the previous cell edit.
    @discardableResult
    public mutating func set(_ r: Int, _ c: Int, _ value: String?, sourceValue: @autoclosure () -> String) -> String? {
        let key = CellKey(r, c)
        let old = cells[key]
        guard let value else {
            cells[key] = nil
            return old
        }
        let underlying = columns[c]?[r]
        if underlying == nil && value == sourceValue() {
            cells[key] = nil
        } else {
            cells[key] = value
        }
        return old
    }

    /// Replaces the overlay of a column (nil removes it) and folds that column's cell edits into
    /// it, so lookups stay simple.
    public mutating func setColumn(_ c: Int, _ values: ColumnValues?) {
        columns[c] = values
        if !cells.isEmpty {
            cells = cells.filter { $0.key.col != Int32(c) }
        }
    }

    /// Rows with at least one edit (writers copy the others raw; raw search skips them).
    public var editedRows: EditedRows {
        EditedRows(cellRows: Set(cells.keys.map { Int($0.row) }), overlays: Array(columns.values))
    }

    public struct EditedRows: Sendable {
        let cellRows: Set<Int>
        let overlays: [ColumnValues]

        @inline(__always)
        public func contains(_ r: Int) -> Bool {
            if cellRows.contains(r) { return true }
            for o in overlays where o.isChanged(r) { return true }
            return false
        }
    }
}

/// Values of one column for source rows 0..<count; rows that were not changed have no value.
/// Immutable, so undo snapshots share it.
public final class ColumnValues: @unchecked Sendable {
    public let count: Int
    public let changedCount: Int
    private let bytes: [UInt8]
    /// count + 1 byte offsets
    private let offsets: [Int]
    /// Bit per row: changed?
    private let changed: [UInt64]

    private init(count: Int, changedCount: Int, bytes: [UInt8], offsets: [Int], changed: [UInt64]) {
        self.count = count
        self.changedCount = changedCount
        self.bytes = bytes
        self.offsets = offsets
        self.changed = changed
    }

    @inline(__always)
    public func isChanged(_ r: Int) -> Bool {
        r >= 0 && r < count && changed[r >> 6] & (1 << UInt64(r & 63)) != 0
    }

    @inline(__always)
    public subscript(r: Int) -> String? {
        guard isChanged(r) else { return nil }
        let s = offsets[r], e = offsets[r + 1]
        if s == e { return "" }
        return bytes.withUnsafeBufferPointer { String(decoding: UnsafeBufferPointer(rebasing: $0[s..<e]), as: UTF8.self) }
    }

    /// Appends values row by row (nil = unchanged).
    public struct Builder {
        private var bytes: [UInt8] = []
        private var offsets: [Int] = [0]
        private var changed: [UInt64] = []
        private var n = 0
        private var changedCount = 0

        public init(capacity: Int = 0) {
            offsets.reserveCapacity(capacity + 1)
            changed.reserveCapacity(capacity / 64 + 1)
        }

        public mutating func append(_ value: String?) {
            if n & 63 == 0 { changed.append(0) }
            if let value {
                changed[n >> 6] |= 1 << UInt64(n & 63)
                bytes.append(contentsOf: value.utf8)
                changedCount += 1
            }
            offsets.append(bytes.count)
            n += 1
        }

        public func build() -> ColumnValues {
            ColumnValues(count: n, changedCount: changedCount, bytes: bytes, offsets: offsets, changed: changed)
        }
    }
}

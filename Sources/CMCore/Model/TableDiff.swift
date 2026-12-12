import Foundation

/// Column compared in both tables (source columns).
public struct DiffColumn: Sendable, Equatable {
    public let title: String
    public let a: Int
    public let b: Int
    public init(title: String, a: Int, b: Int) {
        self.title = title
        self.a = a
        self.b = b
    }
}

public struct DiffOptions: Equatable, Sendable {
    public var trim = true
    public var ignoreCase = false
    public init(trim: Bool = true, ignoreCase: Bool = false) {
        self.trim = trim
        self.ignoreCase = ignoreCase
    }
}

public struct ChangedRow: Sendable {
    public let a: Int32
    public let b: Int32
    /// Indices into `columns` with different values.
    public let columns: [Int]
}

public struct TableDiffResult: Sendable {
    /// Only in B (the other file) — source rows of B.
    public let added: [Int32]
    /// Only in A (this file) — source rows of A.
    public let removed: [Int32]
    public let changed: [ChangedRow]
    public let unchanged: Int
    /// Keys that occur several times in A or B (paired in order).
    public let duplicateKeysA: Int
    public let duplicateKeysB: Int

    public var changedCells: Int { changed.reduce(0) { $0 + $1.columns.count } }
    public var isEqual: Bool { added.isEmpty && removed.isEmpty && changed.isEmpty }
}

/// Compares two tables: via key columns (empty = row position).
public enum TableDiff {
    public static func compare(a: TableSnapshot, aRows: [Int32], b: TableSnapshot, bRows: [Int32],
                               keys: [DiffColumn], columns: [DiffColumn], options: DiffOptions = DiffOptions(),
                               cancel: CancelToken? = nil) -> TableDiffResult? {
        func norm(_ s: String) -> String {
            // Wikidata cells: equal if the QIDs are equal
            let s = CellDisplay.compareKey(s)
            var v = options.trim ? s.trimmingCharacters(in: .whitespacesAndNewlines) : s
            if options.ignoreCase { v = v.lowercased() }
            return v
        }
        var pairs: [(Int32, Int32)] = []
        var removed: [Int32] = []
        var added: [Int32] = []
        var dupA = 0, dupB = 0

        if keys.isEmpty {
            let m = min(aRows.count, bRows.count)
            for i in 0..<m { pairs.append((aRows[i], bRows[i])) }
            removed = Array(aRows[m...])
            added = Array(bRows[m...])
        } else {
            func key(_ t: TableSnapshot, _ r: Int32, _ cols: [Int]) -> String {
                cols.map { norm(t.value(Int(r), $0)) }.joined(separator: "\u{1F}")
            }
            var index: [String: [Int32]] = [:]
            index.reserveCapacity(bRows.count)
            for (i, r) in bRows.enumerated() {
                if i & 0xFFFF == 0 && cancel?.isCancelled == true { return nil }
                let k = key(b, r, keys.map(\.b))
                if index[k] != nil { dupB += 1 }
                index[k, default: []].append(r)
            }
            var seenA = Set<String>()
            for (i, r) in aRows.enumerated() {
                if i & 0xFFFF == 0 && cancel?.isCancelled == true { return nil }
                let k = key(a, r, keys.map(\.a))
                if !seenA.insert(k).inserted { dupA += 1 }
                if var list = index[k], !list.isEmpty {
                    pairs.append((r, list.removeFirst()))
                    index[k] = list
                } else {
                    removed.append(r)
                }
            }
            let used = Set(pairs.map(\.1))
            added = bRows.filter { !used.contains($0) }
        }

        // compare values — in parallel over chunks
        let n = pairs.count
        let chunk = 16_384
        let chunks = max(1, (n + chunk - 1) / chunk)
        var parts = [[ChangedRow]](repeating: [], count: chunks)
        parts.withUnsafeMutableBufferPointer { buf in
            let base = buf.baseAddress!
            DispatchQueue.concurrentPerform(iterations: chunks) { ci in
                var out: [ChangedRow] = []
                for i in (ci * chunk)..<min(n, (ci + 1) * chunk) {
                    if i & 0xFFF == 0 && cancel?.isCancelled == true { return }
                    let (ra, rb) = pairs[i]
                    var diff: [Int] = []
                    for (j, c) in columns.enumerated() where norm(a.value(Int(ra), c.a)) != norm(b.value(Int(rb), c.b)) {
                        diff.append(j)
                    }
                    if !diff.isEmpty { out.append(ChangedRow(a: ra, b: rb, columns: diff)) }
                }
                (base + ci).pointee = out
            }
        }
        if cancel?.isCancelled == true { return nil }
        let changed = parts.flatMap { $0 }
        return TableDiffResult(added: added, removed: removed, changed: changed, unchanged: n - changed.count,
                               duplicateKeysA: dupA, duplicateKeysB: dupB)
    }

    /// Report with one row per differing row: status, key, then for each compared column the
    /// value here and in the other file side by side (changed rows show both, rows only here or
    /// only there one side).
    public static func wideReport(_ r: TableDiffResult, a: TableSnapshot, b: TableSnapshot,
                                  keys: [DiffColumn], columns: [DiffColumn]) -> [[String]] {
        var header = [String(localized: "Status")]
        header += keys.isEmpty ? [String(localized: "Row")] : keys.map(\.title)
        for c in columns {
            header.append(c.title)
            header.append(String(localized: "\(c.title) (other file)"))
        }
        var out = [header]
        func keyFields(_ t: TableSnapshot, _ row: Int32, _ useA: Bool) -> [String] {
            keys.isEmpty ? [String(row + 1)] : keys.map { t.value(Int(row), useA ? $0.a : $0.b) }
        }
        for c in r.changed {
            var line = [String(localized: "changed")] + keyFields(a, c.a, true)
            for col in columns {
                line.append(a.value(Int(c.a), col.a))
                line.append(b.value(Int(c.b), col.b))
            }
            out.append(line)
        }
        for row in r.removed {
            var line = [String(localized: "only here")] + keyFields(a, row, true)
            for col in columns { line += [a.value(Int(row), col.a), ""] }
            out.append(line)
        }
        for row in r.added {
            var line = [String(localized: "only in other file")] + keyFields(b, row, false)
            for col in columns { line += ["", b.value(Int(row), col.b)] }
            out.append(line)
        }
        return out
    }

    /// Report as a table: one row per difference.
    public static func report(_ r: TableDiffResult, a: TableSnapshot, b: TableSnapshot,
                              keys: [DiffColumn], columns: [DiffColumn]) -> [[String]] {
        func keyText(_ t: TableSnapshot, _ row: Int32, _ useA: Bool) -> String {
            if keys.isEmpty { return String(localized: "Row \(row + 1)") }
            return keys.map { t.value(Int(row), useA ? $0.a : $0.b) }.joined(separator: " | ")
        }
        var out: [[String]] = [[String(localized: "Status"), String(localized: "Key"), String(localized: "Column"), String(localized: "Value here"), String(localized: "Value in other file")]]
        for c in r.changed {
            for j in c.columns {
                let col = columns[j]
                out.append([String(localized: "changed"), keyText(a, c.a, true), col.title, a.value(Int(c.a), col.a), b.value(Int(c.b), col.b)])
            }
        }
        for row in r.removed { out.append([String(localized: "only here"), keyText(a, row, true), "", "", ""]) }
        for row in r.added { out.append([String(localized: "only in other file"), keyText(b, row, false), "", "", ""]) }
        return out
    }
}

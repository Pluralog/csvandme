import Foundation

/// Spalte, die in beiden Tabellen verglichen wird (Quellspalten).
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
    /// Indizes in `columns` mit unterschiedlichem Wert.
    public let columns: [Int]
}

public struct TableDiffResult: Sendable {
    /// Nur in B (der anderen Datei) — Quellzeilen von B.
    public let added: [Int32]
    /// Nur in A (diese Datei) — Quellzeilen von A.
    public let removed: [Int32]
    public let changed: [ChangedRow]
    public let unchanged: Int
    /// Schlüssel, die in A bzw. B mehrfach vorkommen (in Reihenfolge gepaart).
    public let duplicateKeysA: Int
    public let duplicateKeysB: Int

    public var changedCells: Int { changed.reduce(0) { $0 + $1.columns.count } }
    public var isEqual: Bool { added.isEmpty && removed.isEmpty && changed.isEmpty }
}

/// Vergleicht zwei Tabellen: über Schlüsselspalten (leer = Zeilenposition).
public enum TableDiff {
    public static func compare(a: TableSnapshot, aRows: [Int32], b: TableSnapshot, bRows: [Int32],
                               keys: [DiffColumn], columns: [DiffColumn], options: DiffOptions = DiffOptions(),
                               cancel: CancelToken? = nil) -> TableDiffResult? {
        func norm(_ s: String) -> String {
            // Wikidata-Zellen: gleich, wenn die QIDs gleich sind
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

        // Werte vergleichen — parallel über Blöcke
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

    /// Bericht als Tabelle: eine Zeile je Unterschied.
    public static func report(_ r: TableDiffResult, a: TableSnapshot, b: TableSnapshot,
                              keys: [DiffColumn], columns: [DiffColumn]) -> [[String]] {
        func keyText(_ t: TableSnapshot, _ row: Int32, _ useA: Bool) -> String {
            if keys.isEmpty { return "Zeile \(row + 1)" }
            return keys.map { t.value(Int(row), useA ? $0.a : $0.b) }.joined(separator: " | ")
        }
        var out: [[String]] = [["Status", "Schlüssel", "Spalte", "Wert hier", "Wert in anderer Datei"]]
        for c in r.changed {
            for j in c.columns {
                let col = columns[j]
                out.append(["geändert", keyText(a, c.a, true), col.title, a.value(Int(c.a), col.a), b.value(Int(c.b), col.b)])
            }
        }
        for row in r.removed { out.append(["nur hier", keyText(a, row, true), "", "", ""]) }
        for row in r.added { out.append(["nur in anderer Datei", keyText(b, row, false), "", "", ""]) }
        return out
    }
}

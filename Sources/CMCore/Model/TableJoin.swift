import Foundation

/// Looking up values in another table (VLOOKUP for professionals, a hash join): rows of this table
/// are paired with rows of the other one via one or more key columns; values of chosen columns of
/// the other table are taken over.
public enum TableJoin {
    /// Several rows of the other table with the same key.
    public enum Multiple: String, CaseIterable, Sendable {
        /// the first one (table order)
        case first
        /// all values, joined with “; ” (distinct, in order)
        case joinAll
    }

    public struct Result: Sendable {
        /// Per row of `aRows`: the values of the taken columns (empty without match).
        public let values: [[String]]
        /// Rows of `aRows` without a match.
        public let unmatched: [Int32]
        public let matched: Int
        /// Rows of A whose key occurs several times in B.
        public let ambiguous: Int
        /// Rows of A with an all-empty key (never matched).
        public let emptyKeys: Int
    }

    /// The most likely key pair: the columns whose values overlap most in a sample (ties: same title,
    /// then table order). nil if no values are shared.
    public static func guessKey(a: TableSnapshot, aRows: [Int32], aColumns: [(Int, String)],
                                b: TableSnapshot, bRows: [Int32], bColumns: [(Int, String)], sample: Int = 500) -> (Int, Int)? {
        let o = DuplicateOptions(ignoreCase: true)
        func values(_ t: TableSnapshot, _ rows: [Int32], _ c: Int) -> Set<String> {
            var s = Set<String>()
            for r in rows.prefix(sample) {
                let v = Duplicates.normalize(CellDisplay.compareKey(t.value(Int(r), c)), o)
                if !v.isEmpty { s.insert(v) }
            }
            return s
        }
        let bSets = bColumns.map { values(b, bRows, $0.0) }
        var best: (score: Int, a: Int, b: Int)?
        for (ac, at) in aColumns {
            let av = values(a, aRows, ac)
            guard !av.isEmpty else { continue }
            for (j, (bc, bt)) in bColumns.enumerated() {
                let hits = av.intersection(bSets[j]).count
                guard hits > 0 else { continue }
                // share of A's values found in B, plus a small bonus for the same title
                let score = hits * 1000 / av.count + (at.lowercased() == bt.lowercased() ? 1 : 0)
                if best == nil || score > best!.score { best = (score, ac, bc) }
            }
        }
        return best.map { ($0.a, $0.b) }
    }

    /// `aKeys`/`bKeys`: source columns, paired by position; `take`: source columns of B.
    public static func lookup(a: TableSnapshot, aRows: [Int32], aKeys: [Int], b: TableSnapshot, bRows: [Int32], bKeys: [Int],
                              take: [Int], options: DuplicateOptions = DuplicateOptions(), multiple: Multiple = .first,
                              cancel: CancelToken? = nil) -> Result? {
        precondition(aKeys.count == bKeys.count && !aKeys.isEmpty)
        func key(_ t: TableSnapshot, _ r: Int32, _ cols: [Int]) -> String? {
            var parts: [String] = []
            var empty = true
            for c in cols {
                let v = Duplicates.normalize(CellDisplay.compareKey(t.value(Int(r), c)), options)
                if !v.isEmpty { empty = false }
                parts.append(v)
            }
            return empty ? nil : parts.joined(separator: "\u{1F}")
        }
        // index of B (sequential: dictionary building doesn't parallelize well)
        var index: [String: [Int32]] = [:]
        index.reserveCapacity(bRows.count)
        for (i, r) in bRows.enumerated() {
            if i & 0xFFFF == 0 && cancel?.isCancelled == true { return nil }
            if let k = key(b, r, bKeys) { index[k, default: []].append(r) }
        }
        // look up A in parallel
        let n = aRows.count
        var values = [[String]](repeating: [], count: n)
        var flags = [UInt8](repeating: 0, count: n) // 0 none, 1 match, 2 ambiguous match, 3 empty key
        let chunk = 16_384
        let chunks = max(1, (n + chunk - 1) / chunk)
        values.withUnsafeMutableBufferPointer { vbuf in
            flags.withUnsafeMutableBufferPointer { fbuf in
                let vb = vbuf.baseAddress!, fb = fbuf.baseAddress!
                DispatchQueue.concurrentPerform(iterations: chunks) { ci in
                    for i in (ci * chunk)..<min(n, (ci + 1) * chunk) {
                        if i & 0xFFF == 0 && cancel?.isCancelled == true { return }
                        guard let k = key(a, aRows[i], aKeys) else {
                            (vb + i).pointee = [String](repeating: "", count: take.count)
                            (fb + i).pointee = 3
                            continue
                        }
                        guard let hits = index[k], let first = hits.first else {
                            (vb + i).pointee = [String](repeating: "", count: take.count)
                            continue
                        }
                        (fb + i).pointee = hits.count > 1 ? 2 : 1
                        if multiple == .first || hits.count == 1 {
                            (vb + i).pointee = take.map { b.value(Int(first), $0) }
                        } else {
                            (vb + i).pointee = take.map { c in
                                var seen = Set<String>()
                                return hits.map { b.value(Int($0), c) }.filter { !$0.isEmpty && seen.insert($0).inserted }
                                    .joined(separator: "; ")
                            }
                        }
                    }
                }
            }
        }
        if cancel?.isCancelled == true { return nil }
        var unmatched: [Int32] = []
        var matched = 0, ambiguous = 0, empty = 0
        for i in 0..<n {
            switch flags[i] {
            case 1: matched += 1
            case 2: matched += 1; ambiguous += 1
            case 3: empty += 1; unmatched.append(aRows[i])
            default: unmatched.append(aRows[i])
            }
        }
        return Result(values: values, unmatched: unmatched, matched: matched, ambiguous: ambiguous, emptyKeys: empty)
    }
}

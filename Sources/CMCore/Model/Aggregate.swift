import Foundation

/// Group & aggregate (pivot light): one result row per combination of the group columns' values,
/// one result column per measure; optionally a cross table where the values of one column become
/// columns.
public enum Aggregate {
    public enum Function: String, CaseIterable, Codable, Sendable {
        case count, countValues, distinct, sum, mean, median, min, max, first, last, joined

        public var title: String {
            switch self {
            case .count: String(localized: "Number of rows")
            case .countValues: String(localized: "Number of values")
            case .distinct: String(localized: "Number of different values")
            case .sum: String(localized: "Sum")
            case .mean: String(localized: "Mean")
            case .median: String(localized: "Median")
            case .min: String(localized: "Minimum")
            case .max: String(localized: "Maximum")
            case .first: String(localized: "First value")
            case .last: String(localized: "Last value")
            case .joined: String(localized: "All values (joined)")
            }
        }

        /// Needs a column (“Number of rows” doesn't).
        public var needsColumn: Bool { self != .count }
        var isNumeric: Bool { [.sum, .mean, .median, .min, .max].contains(self) }
    }

    public struct Measure: Equatable, Sendable {
        public var function: Function
        /// Source column (ignored for `.count`).
        public var column: Int
        public init(_ function: Function, column: Int = -1) {
            self.function = function
            self.column = column
        }
    }

    /// Accumulator of one measure in one group.
    struct Acc {
        var count = 0
        var values = 0
        var sum = 0.0
        var numbers = 0
        var min = Double.infinity
        var max = -Double.infinity
        var all: [Double] = []
        var distinct: Set<String> = []
        var first: String?
        var last: String?
        var joined: [String] = []

        mutating func merge(_ o: Acc) {
            count += o.count
            values += o.values
            sum += o.sum
            numbers += o.numbers
            min = Swift.min(min, o.min)
            max = Swift.max(max, o.max)
            all += o.all
            distinct.formUnion(o.distinct)
            if first == nil { first = o.first }
            if o.last != nil { last = o.last }
            for v in o.joined where joined.count < Aggregate.joinLimit && !joined.contains(v) { joined.append(v) }
        }
    }

    /// At most this many distinct values in “All values (joined)”.
    static let joinLimit = 1000
    /// At most this many columns from the cross-table column.
    public static let pivotLimit = 500

    public struct Result: Sendable {
        public let rows: [[String]]
        /// Cross table: more distinct values than `pivotLimit` (the rest is left out).
        public let truncatedPivot: Bool
        public var groupCount: Int { rows.count - 1 }
    }

    /// `rows`: source rows to include (table order); `titles`: source column → title.
    public static func run(_ input: PipelineInput, rows: [Int32], groupBy: [Int], measures: [Measure], pivot: Int? = nil,
                           titles: (Int) -> String, cancel: CancelToken? = nil) -> Result? {
        let reader = ValueReader(input)
        let np = NumberParser(dialect: input.dialect)
        let n = rows.count
        let chunk = 32_768
        let chunks = max(1, (n + chunk - 1) / chunk)
        typealias Groups = [String: (order: Int, values: [String], accs: [[Acc]])]
        // pivot values per chunk too (column order = first appearance)
        var parts = [(groups: Groups, pivots: [String])](repeating: ([:], []), count: chunks)
        parts.withUnsafeMutableBufferPointer { buf in
            let base = buf.baseAddress!
            DispatchQueue.concurrentPerform(iterations: chunks) { ci in
                var groups: Groups = [:]
                var pivots: [String] = []
                var pivotIndex: [String: Int] = [:]
                for i in (ci * chunk)..<min(n, (ci + 1) * chunk) {
                    if i & 0xFFF == 0 && cancel?.isCancelled == true { return }
                    let r = Int(rows[i])
                    let gv = groupBy.map { reader.display(r, $0) }
                    let key = gv.joined(separator: "\u{1F}")
                    var p = 0
                    if let pivot {
                        let pv = reader.display(r, pivot)
                        if let k = pivotIndex[pv] { p = k } else {
                            p = pivots.count
                            pivotIndex[pv] = p
                            pivots.append(pv)
                        }
                    }
                    var g = groups[key] ?? (order: i, values: gv, accs: [])
                    while g.accs.count <= p { g.accs.append([Acc](repeating: Acc(), count: measures.count)) }
                    for (m, measure) in measures.enumerated() {
                        var a = g.accs[p][m]
                        a.count += 1
                        if measure.function.needsColumn {
                            let v = reader.display(r, measure.column)
                            if !v.trimmingCharacters(in: .whitespaces).isEmpty {
                                a.values += 1
                                switch measure.function {
                                case .distinct: a.distinct.insert(v)
                                case .first: if a.first == nil { a.first = v }
                                case .last: a.last = v
                                case .joined: if a.joined.count < joinLimit && !a.joined.contains(v) { a.joined.append(v) }
                                case .sum, .mean, .median, .min, .max:
                                    if let d = np.parse(v) {
                                        a.numbers += 1
                                        a.sum += d
                                        a.min = Swift.min(a.min, d)
                                        a.max = Swift.max(a.max, d)
                                        if measure.function == .median { a.all.append(d) }
                                    }
                                default: break
                                }
                            }
                        }
                        g.accs[p][m] = a
                    }
                    groups[key] = g
                }
                (base + ci).pointee = (groups, pivots)
            }
        }
        if cancel?.isCancelled == true { return nil }

        // merge in chunk order; pivot indices are mapped to a global order
        var pivotOrder: [String] = []
        var pivotPos: [String: Int] = [:]
        var merged: Groups = [:]
        for part in parts {
            let map = part.pivots.map { pv -> Int in
                if let k = pivotPos[pv] { return k }
                pivotPos[pv] = pivotOrder.count
                pivotOrder.append(pv)
                return pivotOrder.count - 1
            }
            for (key, g) in part.groups {
                var m = merged[key] ?? (order: g.order, values: g.values, accs: [])
                for (lp, accs) in g.accs.enumerated() {
                    let gp = pivot == nil ? 0 : map[lp]
                    while m.accs.count <= gp { m.accs.append([Acc](repeating: Acc(), count: measures.count)) }
                    for k in 0..<measures.count { m.accs[gp][k].merge(accs[k]) }
                }
                merged[key] = m
            }
        }
        let truncated = pivotOrder.count > pivotLimit
        let pivotCount = pivot == nil ? 1 : min(pivotOrder.count, pivotLimit)

        func text(_ a: Acc, _ f: Function) -> String {
            switch f {
            case .count: return String(a.count)
            case .countValues: return String(a.values)
            case .distinct: return String(a.distinct.count)
            case .sum: return a.numbers == 0 ? "" : np.format(a.sum)
            case .mean: return a.numbers == 0 ? "" : np.format(a.sum / Double(a.numbers))
            case .min: return a.numbers == 0 ? "" : np.format(a.min)
            case .max: return a.numbers == 0 ? "" : np.format(a.max)
            case .median:
                guard !a.all.isEmpty else { return "" }
                let s = a.all.sorted()
                let m = s.count / 2
                return np.format(s.count % 2 == 1 ? s[m] : (s[m - 1] + s[m]) / 2)
            case .first: return a.first ?? ""
            case .last: return a.last ?? ""
            case .joined: return a.joined.joined(separator: "; ")
            }
        }
        func measureTitle(_ m: Measure) -> String {
            m.function.needsColumn ? "\(m.function.title): \(titles(m.column))" : m.function.title
        }

        var header = groupBy.map(titles)
        for p in 0..<pivotCount {
            for m in measures {
                if pivot == nil {
                    header.append(measureTitle(m))
                } else {
                    let pv = pivotOrder[p].isEmpty ? String(localized: "(empty)") : pivotOrder[p]
                    header.append(measures.count == 1 ? pv : "\(pv) – \(measureTitle(m))")
                }
            }
        }
        let groups = merged.values.sorted { x, y in
            for (a, b) in zip(x.values, y.values) where a != b {
                // empty values last, as when sorting
                if a.isEmpty != b.isEmpty { return b.isEmpty }
                return a.localizedStandardCompare(b) == .orderedAscending
            }
            return x.order < y.order
        }
        var out = [header]
        out.reserveCapacity(groups.count + 1)
        for g in groups {
            var line = g.values
            for p in 0..<pivotCount {
                for (k, m) in measures.enumerated() {
                    if p < g.accs.count {
                        let a = g.accs[p][k]
                        // empty cell in a cross table where the combination doesn't occur
                        line.append(a.count == 0 ? "" : text(a, m.function))
                    } else {
                        line.append("")
                    }
                }
            }
            out.append(line)
        }
        return Result(rows: out, truncatedPivot: truncated)
    }
}

import Foundation

/// Facet of a Wikidata column (like OpenRefine's “judgment” and “best candidate's score”). Several
/// facets (also of several columns) are combined with AND.
public struct WDFacet: Equatable, Sendable {
    /// Judgment of a cell; “blank” = empty or not a Wikidata cell.
    public enum Judgment: String, CaseIterable, Sendable, Identifiable {
        case matched = "m", candidates = "c", none = "n", new = "new", pending = "e", blank = ""
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .matched: String(localized: "Confirmed")
            case .candidates: String(localized: "Candidates")
            case .none: String(localized: "No match")
            case .new: String(localized: "New item")
            case .pending: String(localized: "Not queried")
            case .blank: String(localized: "(empty)")
            }
        }
        public var status: WDCell.Status? { WDCell.Status(rawValue: rawValue) }
    }

    /// nil = alle Urteile
    public var judgments: Set<Judgment>?
    /// nil = alle Scores
    public var scoreRange: ClosedRange<Double>?
    /// Show cells without a score (no candidates) while a score range is active?
    public var includeNoScore: Bool

    public init(judgments: Set<Judgment>? = nil, scoreRange: ClosedRange<Double>? = nil, includeNoScore: Bool = true) {
        self.judgments = judgments
        self.scoreRange = scoreRange
        self.includeNoScore = includeNoScore
    }

    public var isActive: Bool { judgments != nil || scoreRange != nil }

    public func matches(_ raw: String) -> Bool {
        let cell = WDCell.isCell(raw) ? WDCell.parse(raw) : nil
        if let judgments {
            let j = cell.flatMap { Judgment(rawValue: $0.status.rawValue) } ?? .blank
            if !judgments.contains(j) { return false }
        }
        if let scoreRange {
            guard let s = cell?.bestScore else { return includeNoScore }
            if !scoreRange.contains(s) { return false }
        }
        return true
    }
}

extension WDCell {
    /// Score like “best candidate's score”: for the confirmed value its candidate score, otherwise
    /// that of the best candidate; nil without candidates.
    public var bestScore: Double? {
        if let id = values.first?.id, let c = candidates.first(where: { $0.id == id }), let s = c.score { return s }
        return candidates.first?.score
    }
}

/// Counts for a facet: judgments and score histogram (0…100 in steps of 1).
public struct WDFacetCounts: Equatable, Sendable {
    public var judgments: [WDFacet.Judgment: Int] = [:]
    /// 101 bins: score 0…100 (larger values go into 100)
    public var histogram = [Int](repeating: 0, count: 101)
    public var noScore = 0
    public init() {}

    mutating func add(_ raw: String) {
        let cell = WDCell.isCell(raw) ? WDCell.parse(raw) : nil
        let j = cell.flatMap { WDFacet.Judgment(rawValue: $0.status.rawValue) } ?? .blank
        judgments[j, default: 0] += 1
        if let s = cell?.bestScore, s.isFinite {
            histogram[min(100, max(0, Int(s.rounded(.down))))] += 1
        } else {
            noScore += 1
        }
    }

    static func + (a: WDFacetCounts, b: WDFacetCounts) -> WDFacetCounts {
        var r = a
        r.judgments.merge(b.judgments, uniquingKeysWith: +)
        for i in 0..<101 { r.histogram[i] += b.histogram[i] }
        r.noScore += b.noScore
        return r
    }
}

extension Pipeline {
    /// Counts per facet column as in OpenRefine: every facet counts over the rows that satisfy all
    /// *other* Wikidata facets (not deleted; AutoFilter and search are left out).
    public static func wikidataFacetCounts(_ input: PipelineInput, columns: [Int], facets: [Int: WDFacet],
                                           cancel: CancelToken? = nil) -> [Int: WDFacetCounts]? {
        let reader = ValueReader(input)
        let n = input.rowCount
        let active = facets.filter { $0.value.isActive }
        let chunks = (n + chunk - 1) / chunk
        var parts = [[Int: WDFacetCounts]](repeating: [:], count: chunks)
        parts.withUnsafeMutableBufferPointer { pbuf in
            let pbase = pbuf.baseAddress!
            DispatchQueue.concurrentPerform(iterations: chunks) { ci in
                if cancel?.isCancelled == true { return }
                let lo = ci * chunk, hi = min(n, lo + chunk)
                var out: [Int: WDFacetCounts] = [:]
                for c in columns { out[c] = WDFacetCounts() }
                for r in lo..<hi where !input.deleted.contains(r) {
                    var failed: [Int] = []
                    for (c, f) in active where !f.matches(reader.value(r, c)) {
                        failed.append(c)
                        if failed.count > 1 { break }
                    }
                    if failed.count > 1 { continue }
                    for c in columns where failed.isEmpty || failed[0] == c {
                        out[c]!.add(reader.value(r, c))
                    }
                }
                (pbase + ci).pointee = out
            }
        }
        if cancel?.isCancelled == true { return nil }
        var total: [Int: WDFacetCounts] = [:]
        for c in columns { total[c] = parts.reduce(WDFacetCounts()) { $0 + ($1[c] ?? WDFacetCounts()) } }
        return total
    }
}

extension Pipeline {
    /// Rows with open candidates (status `c`) or without a match (`n`, 0 candidates) in the given
    /// columns: source row → largest number of candidates (at most `cap`). For tall rows in the
    /// grid (candidates or “New item” below each other).
    public static func wikidataCandidateRows(_ input: PipelineInput, columns: [Int], cap: Int,
                                             cancel: CancelToken? = nil) -> [Int32: Int]? {
        guard !columns.isEmpty else { return [:] }
        let reader = ValueReader(input)
        let n = input.rowCount
        let chunks = (n + chunk - 1) / chunk
        var parts = [[Int32: Int]](repeating: [:], count: chunks)
        parts.withUnsafeMutableBufferPointer { pbuf in
            let pbase = pbuf.baseAddress!
            DispatchQueue.concurrentPerform(iterations: chunks) { ci in
                if cancel?.isCancelled == true { return }
                let lo = ci * chunk, hi = min(n, lo + chunk)
                var out: [Int32: Int] = [:]
                for r in lo..<hi where !input.deleted.contains(r) {
                    for c in columns {
                        let v = reader.value(r, c)
                        let st = WDCell.quickStatus(v)
                        if st == .none {
                            out[Int32(r)] = max(out[Int32(r)] ?? 0, 0)
                            continue
                        }
                        guard st == .candidates, let cell = WDCell.parse(v), !cell.candidates.isEmpty else { continue }
                        out[Int32(r)] = max(out[Int32(r)] ?? 0, min(cap, cell.candidates.count))
                    }
                }
                (pbase + ci).pointee = out
            }
        }
        if cancel?.isCancelled == true { return nil }
        var all: [Int32: Int] = [:]
        for p in parts { all.merge(p) { max($0, $1) } }
        return all
    }
}

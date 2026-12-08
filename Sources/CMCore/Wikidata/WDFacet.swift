import Foundation

/// Facette einer Wikidata-Spalte (wie OpenRefine „judgment“ und
/// „best candidate's score“). Mehrere Facetten (auch mehrerer Spalten)
/// werden mit UND kombiniert.
public struct WDFacet: Equatable, Sendable {
    /// Urteil einer Zelle; „blank“ = leere oder keine Wikidata-Zelle.
    public enum Judgment: String, CaseIterable, Sendable, Identifiable {
        case matched = "m", candidates = "c", none = "n", new = "new", pending = "e", blank = ""
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .matched: "Bestätigt"
            case .candidates: "Kandidaten"
            case .none: "Kein Treffer"
            case .new: "Neues Item"
            case .pending: "Nicht abgefragt"
            case .blank: "(leer)"
            }
        }
        public var status: WDCell.Status? { WDCell.Status(rawValue: rawValue) }
    }

    /// nil = alle Urteile
    public var judgments: Set<Judgment>?
    /// nil = alle Scores
    public var scoreRange: ClosedRange<Double>?
    /// Zellen ohne Score (keine Kandidaten) bei aktivem Score-Bereich zeigen?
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
    /// Score wie „best candidate's score“: beim bestätigten Wert dessen
    /// Kandidaten-Score, sonst der des besten Kandidaten; nil ohne Kandidaten.
    public var bestScore: Double? {
        if let id = values.first?.id, let c = candidates.first(where: { $0.id == id }), let s = c.score { return s }
        return candidates.first?.score
    }
}

/// Zählung für eine Facette: Urteile und Score-Histogramm (0…100 in 1er-Schritten).
public struct WDFacetCounts: Equatable, Sendable {
    public var judgments: [WDFacet.Judgment: Int] = [:]
    /// 101 Fächer: Score 0…100 (größere Werte landen in 100)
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
    /// Zählungen je Facetten-Spalte wie in OpenRefine: jede Facette zählt über
    /// die Zeilen, die alle *anderen* Wikidata-Facetten erfüllen (nicht gelöscht;
    /// AutoFilter und Suche bleiben außen vor).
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
    /// Zeilen mit offenen Kandidaten (Status `c`) oder ohne Treffer (`n`, 0 Kandidaten)
    /// in den angegebenen Spalten: Quellzeile → größte Kandidatenzahl (höchstens `cap`).
    /// Für hohe Zeilen im Raster (Kandidaten bzw. „Neues Item“ untereinander).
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

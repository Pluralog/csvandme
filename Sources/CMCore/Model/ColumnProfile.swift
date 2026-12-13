import Foundation

/// Issue in a column; `rows` are source rows (to show them via the row filter).
public struct ProfileIssue: Sendable, Identifiable {
    public enum Kind: Int, CaseIterable, Sendable { case notNumber, notDate, edgeSpace, doubleSpace, lineBreak, email, url, postalCode, variant }
    public var id: Kind { kind }
    public let kind: Kind
    public let title: String
    public let explanation: String
    public let rows: [Int32]
    /// Example values (at most 3).
    public let examples: [String]
    /// `postalCode`: the usual number of digits in this column.
    public var digits: Int? = nil
}

/// A bar of a distribution chart.
public struct ProfileBin: Sendable, Equatable, Identifiable {
    public var id: Int { index }
    public let index: Int
    public let label: String
    public let count: Int
}

public struct ColumnProfile: Sendable {
    public let title: String
    public let rows: Int
    public let empty: Int
    public let distinct: Int
    public let kind: ColumnKind
    /// Share (0…1) of the filled cells readable as a number or date.
    public let numberShare: Double
    public let dateShare: Double
    public let min: Double?
    public let max: Double?
    public let sum: Double?
    public let mean: Double?
    public let median: Double?
    public let lengthMin: Int
    public let lengthMax: Int
    public let lengthMean: Double
    /// Most frequent values (at most 15).
    public let top: [(value: String, count: Int)]
    public let issues: [ProfileIssue]
    /// Number columns: histogram over min…max.
    public var histogram: [ProfileBin] = []
    /// Distribution of the text lengths (characters) of filled cells.
    public var lengths: [ProfileBin] = []
    /// Date columns: earliest/latest date (seconds since 1970, UTC) and a histogram by day, month
    /// or year.
    public var dateMin: Double? = nil
    public var dateMax: Double? = nil
    public var dateHistogram: [ProfileBin] = []

    public var filled: Int { rows - empty }
    public var isUnique: Bool { distinct == filled && filled > 0 }
}

/// Column profile: type, fill level, key figures, most frequent values and issues.
public enum ColumnProfiler {
    static let emailRegex = try! NSRegularExpression(pattern: "^[^@\\s]+@[^@\\s]+\\.[A-Za-z]{2,}$")
    static let urlRegex = try! NSRegularExpression(pattern: "^(https?|ftp)://[^\\s/$.?#][^\\s]*$", options: .caseInsensitive)

    private struct Pass1 {
        var empty = 0
        var counts: [String: Int] = [:]
        var numbers: [Double] = []
        var dates = 0
        var lenMin = Int.max, lenMax = 0, lenSum = 0
        /// Count per length (last entry: longer).
        var lengthCounts = [Int](repeating: 0, count: ColumnProfiler.lengthCap + 1)
        var dateValues: [Double] = []
        var at = 0, http = 0
        /// Values of only ASCII digits, by length (index 0 = longer than 9).
        var digitLengths = [Int](repeating: 0, count: 10)
    }

    public static func profile(_ input: PipelineInput, rows: [Int32], column: Int, title: String,
                               cancel: CancelToken? = nil) -> ColumnProfile? {
        let reader = ValueReader(input)
        let np = NumberParser(dialect: input.dialect)
        let dp = DateParser(localeIdentifier: input.dialect.localeIdentifier)
        let n = rows.count
        let chunks = Swift.max(1, (n + Pipeline.chunk - 1) / Pipeline.chunk)

        // Pass 1: count and determine the type
        var parts = [Pass1](repeating: Pass1(), count: chunks)
        parts.withUnsafeMutableBufferPointer { buf in
            let base = buf.baseAddress!
            DispatchQueue.concurrentPerform(iterations: chunks) { ci in
                var p = Pass1()
                for i in (ci * Pipeline.chunk)..<Swift.min(n, (ci + 1) * Pipeline.chunk) {
                    if i & 0xFFF == 0 && cancel?.isCancelled == true { return }
                    let v = CellDisplay.text(reader.value(Int(rows[i]), column))
                    let t = v.trimmingCharacters(in: .whitespaces)
                    if t.isEmpty { p.empty += 1; continue }
                    p.counts[v, default: 0] += 1
                    let len = v.count
                    p.lenMin = Swift.min(p.lenMin, len); p.lenMax = Swift.max(p.lenMax, len); p.lenSum += len
                    p.lengthCounts[Swift.min(len, lengthCap)] += 1
                    if let d = np.parse(t) { p.numbers.append(d) } else if let d = dp.parse(t) { p.dates += 1; p.dateValues.append(d) }
                    if t.contains("@") { p.at += 1 }
                    if t.hasPrefix("http://") || t.hasPrefix("https://") { p.http += 1 }
                    if t.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }) { p.digitLengths[t.utf8.count < 10 ? t.utf8.count : 0] += 1 }
                }
                (base + ci).pointee = p
            }
        }
        if cancel?.isCancelled == true { return nil }
        var all = Pass1()
        for p in parts {
            all.empty += p.empty
            all.counts.merge(p.counts, uniquingKeysWith: +)
            all.numbers += p.numbers
            all.dates += p.dates
            all.lenMin = Swift.min(all.lenMin, p.lenMin); all.lenMax = Swift.max(all.lenMax, p.lenMax); all.lenSum += p.lenSum
            for i in all.lengthCounts.indices { all.lengthCounts[i] += p.lengthCounts[i] }
            all.dateValues += p.dateValues
            all.at += p.at; all.http += p.http
            for i in all.digitLengths.indices { all.digitLengths[i] += p.digitLengths[i] }
        }
        let filled = n - all.empty
        let numberShare = filled > 0 ? Double(all.numbers.count) / Double(filled) : 0
        let dateShare = filled > 0 ? Double(all.dates) / Double(filled) : 0
        // expected format from title or content
        let lowerTitle = title.lowercased()
        let isEmail = filled > 0 && (lowerTitle.contains("mail") || Double(all.at) / Double(filled) >= 0.8)
        let isURL = filled > 0 && (lowerTitle == "url" || lowerTitle == "loc" || lowerTitle.contains("website")
                                   || Double(all.http) / Double(filled) >= 0.8)
        // Postal codes (title in one of the languages of `ColumnTitleWords.postalCode`) are
        // identifiers, not quantities — no sum/mean. Their length differs by country (DE/US/FR 5,
        // AT/CH/DK 4 digits, UK letters), so the check takes the usual length from the column:
        // only if most values are digits of one length (3–9) do the others count as issues.
        let isPostal = filled > 0 && ColumnTitleWords.contains(title, ColumnTitleWords.postalCode)
        let postalDigits: Int? = {
            guard isPostal, let best = (3...9).max(by: { all.digitLengths[$0] < all.digitLengths[$1] }),
                  Double(all.digitLengths[best]) / Double(filled) >= 0.5 else { return nil }
            return best
        }()
        let kind: ColumnKind = isPostal ? .text : numberShare >= 0.9 ? .number : (dateShare >= 0.9 ? .date : .text)

        // Schreibvarianten: gleicher Fingerprint, verschiedene Schreibung → Minderheiten
        var variants: [String: String] = [:] // minority value → most frequent spelling
        if kind == .text {
            var groups: [String: [(String, Int)]] = [:]
            for (v, c) in all.counts { groups[TextKeys.fingerprint(v), default: []].append((v, c)) }
            for (k, g) in groups where g.count > 1 && !k.isEmpty {
                let best = g.max { $0.1 < $1.1 }!.0
                for (v, _) in g where v != best { variants[v] = best }
            }
        }

        // Pass 2: affected rows of the issues
        typealias Kind = ProfileIssue.Kind
        var hits = [[[Int32]]](repeating: Array(repeating: [], count: Kind.allCases.count), count: chunks)
        hits.withUnsafeMutableBufferPointer { buf in
            let base = buf.baseAddress!
            DispatchQueue.concurrentPerform(iterations: chunks) { ci in
                var h = Array(repeating: [Int32](), count: Kind.allCases.count)
                for i in (ci * Pipeline.chunk)..<Swift.min(n, (ci + 1) * Pipeline.chunk) {
                    if i & 0xFFF == 0 && cancel?.isCancelled == true { return }
                    let r = rows[i]
                    let v = CellDisplay.text(reader.value(Int(r), column))
                    let t = v.trimmingCharacters(in: .whitespaces)
                    if t.isEmpty { continue }
                    if t.count != v.count { h[Kind.edgeSpace.rawValue].append(r) }
                    if t.contains("  ") { h[Kind.doubleSpace.rawValue].append(r) }
                    if v.contains(where: \.isNewline) { h[Kind.lineBreak.rawValue].append(r) }
                    switch kind {
                    case .number: if np.parse(t) == nil { h[Kind.notNumber.rawValue].append(r) }
                    case .date: if dp.parse(t) == nil { h[Kind.notDate.rawValue].append(r) }
                    case .text: break
                    }
                    let range = NSRange(t.startIndex..., in: t)
                    if isEmail, emailRegex.firstMatch(in: t, range: range) == nil { h[Kind.email.rawValue].append(r) }
                    if isURL, urlRegex.firstMatch(in: t, range: range) == nil { h[Kind.url.rawValue].append(r) }
                    if let d = postalDigits, !(t.utf8.count == d && t.utf8.allSatisfy { $0 >= 0x30 && $0 <= 0x39 }) {
                        h[Kind.postalCode.rawValue].append(r)
                    }
                    if variants[v] != nil { h[Kind.variant.rawValue].append(r) }
                }
                (base + ci).pointee = h
            }
        }
        if cancel?.isCancelled == true { return nil }
        func rowsOf(_ k: Kind) -> [Int32] { hits.flatMap { $0[k.rawValue] } }
        func examples(_ rs: [Int32]) -> [String] {
            var seen = Set<String>()
            var out: [String] = []
            for r in rs {
                let v = CellDisplay.text(reader.value(Int(r), column))
                if seen.insert(v).inserted { out.append(v) }
                if out.count == 3 { break }
            }
            return out
        }
        var issues: [ProfileIssue] = []
        func add(_ k: Kind, _ title: String, _ explanation: String, digits: Int? = nil) {
            let rs = rowsOf(k)
            guard !rs.isEmpty else { return }
            issues.append(ProfileIssue(kind: k, title: title, explanation: explanation, rows: rs, examples: examples(rs), digits: digits))
        }
        add(.notNumber, String(localized: "Not a number"), String(localized: "The column contains almost only numbers; these values cannot be read as a number."))
        add(.notDate, String(localized: "No readable date"), String(localized: "The column contains almost only dates; these are not readable."))
        add(.email, String(localized: "Invalid email address"), String(localized: "Expected: name@domain.tld"))
        add(.url, String(localized: "Invalid URL"), String(localized: "Expected: https://…"))
        if let d = postalDigits {
            add(.postalCode, String(localized: "Postal code not in the usual format"),
                String(localized: "Most postal codes in this column have \(d) digits (leading zero missing?)."), digits: d)
        }
        add(.variant, String(localized: "Different spelling"), String(localized: "Same value with different spelling, case or punctuation — most common spelling: ")
            + (variants.first.map { "“\($0.value)”" } ?? ""))
        add(.edgeSpace, String(localized: "Spaces at start/end"), String(localized: "Invisible, but disturbs filters, sorting and duplicate search."))
        add(.doubleSpace, String(localized: "Double spaces"), String(localized: "Several spaces in a row."))
        add(.lineBreak, String(localized: "Line break in cell"), String(localized: "Multi-line values — other programs often read them incorrectly."))

        var nums = all.numbers
        var stats: (Double, Double, Double, Double, Double)?
        if kind == .number, !nums.isEmpty {
            nums.sort()
            let sum = nums.reduce(0, +)
            let mid = nums.count / 2
            let median = nums.count % 2 == 0 ? (nums[mid - 1] + nums[mid]) / 2 : nums[mid]
            stats = (nums.first!, nums.last!, sum, sum / Double(nums.count), median)
        }
        let top = all.counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(15).map { (value: $0.key, count: $0.value) }
        var profile = ColumnProfile(
            title: title, rows: n, empty: all.empty, distinct: all.counts.count, kind: kind,
            numberShare: numberShare, dateShare: dateShare,
            min: stats?.0, max: stats?.1, sum: stats?.2, mean: stats?.3, median: stats?.4,
            lengthMin: filled > 0 ? all.lenMin : 0, lengthMax: all.lenMax,
            lengthMean: filled > 0 ? Double(all.lenSum) / Double(filled) : 0,
            top: Array(top), issues: issues)
        if kind == .number { profile.histogram = numberBins(nums, format: np.format) }
        profile.lengths = lengthBins(all.lengthCounts)
        if kind == .date, !all.dateValues.isEmpty {
            profile.dateMin = all.dateValues.min()
            profile.dateMax = all.dateValues.max()
            profile.dateHistogram = dateBins(all.dateValues)
        }
        return profile
    }

    /// Longer texts are counted together.
    static let lengthCap = 500

    /// Equal-width bins over min…max of sorted values (at most `count`).
    static func numberBins(_ sorted: [Double], count: Int = 12, format: (Double) -> String) -> [ProfileBin] {
        guard let lo = sorted.first, let hi = sorted.last, lo.isFinite, hi.isFinite else { return [] }
        if lo == hi { return [ProfileBin(index: 0, label: format(lo), count: sorted.count)] }
        // whole numbers over a small range: one bar per number (no “1.25” bins)
        if hi - lo < Double(count * 2), sorted.allSatisfy({ $0.rounded() == $0 }) {
            let n = Int(hi - lo) + 1
            var counts = [Int](repeating: 0, count: n)
            for v in sorted { counts[Int(v - lo)] += 1 }
            return counts.enumerated().map { ProfileBin(index: $0.offset, label: format(lo + Double($0.offset)), count: $0.element) }
        }
        let w = (hi - lo) / Double(count)
        var counts = [Int](repeating: 0, count: count)
        for v in sorted { counts[Swift.min(count - 1, Int((v - lo) / w))] += 1 }
        return counts.enumerated().map { ProfileBin(index: $0.offset, label: format(lo + w * Double($0.offset)), count: $0.element) }
    }

    /// One bar per length when the range is small, otherwise ranges.
    static func lengthBins(_ counts: [Int]) -> [ProfileBin] {
        guard let first = counts.firstIndex(where: { $0 > 0 }), let last = counts.lastIndex(where: { $0 > 0 }) else { return [] }
        func label(_ a: Int, _ b: Int) -> String {
            let upper = b >= lengthCap ? "\(lengthCap)+" : String(b)
            return a == b ? upper : "\(a)–\(upper)"
        }
        let span = last - first + 1
        let width = span <= 30 ? 1 : Int((Double(span) / 15).rounded(.up))
        var bins: [ProfileBin] = []
        var a = first
        while a <= last {
            let b = Swift.min(last, a + width - 1)
            bins.append(ProfileBin(index: bins.count, label: label(a, b), count: counts[a...b].reduce(0, +)))
            a = b + 1
        }
        return bins
    }

    /// By day (≤ 2 months), month (≤ 5 years) or year; at most 60 bars.
    static func dateBins(_ values: [Double]) -> [ProfileBin] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        guard let lo = values.min(), let hi = values.max() else { return [] }
        let days = (hi - lo) / 86400
        let unit: Calendar.Component = days <= 62 ? .day : days <= 5 * 366 ? .month : .year
        func key(_ t: Double) -> DateComponents {
            let c = cal.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: t))
            switch unit {
            case .day: return DateComponents(year: c.year, month: c.month, day: c.day)
            case .month: return DateComponents(year: c.year, month: c.month)
            default: return DateComponents(year: c.year)
            }
        }
        var counts: [DateComponents: Int] = [:]
        for v in values { counts[key(v), default: 0] += 1 }
        // every step between first and last, also empty ones
        var keys: [DateComponents] = []
        var d = cal.date(from: key(lo))!
        let end = cal.date(from: key(hi))!
        while d <= end && keys.count < 2000 {
            keys.append(key(d.timeIntervalSince1970))
            d = cal.date(byAdding: unit, value: 1, to: d)!
        }
        func label(_ k: DateComponents) -> String {
            switch unit {
            case .day: return String(format: "%04d-%02d-%02d", k.year!, k.month!, k.day!)
            case .month: return String(format: "%04d-%02d", k.year!, k.month!)
            default: return String(k.year!)
            }
        }
        var bins = keys.enumerated().map { ProfileBin(index: $0.offset, label: label($0.element), count: counts[$0.element] ?? 0) }
        // too many bars: merge neighbours
        if bins.count > 60 {
            let group = Int((Double(bins.count) / 60).rounded(.up))
            bins = stride(from: 0, to: bins.count, by: group).enumerated().map { i, s in
                let part = bins[s..<Swift.min(bins.count, s + group)]
                return ProfileBin(index: i, label: "\(part.first!.label)–\(part.last!.label)", count: part.reduce(0) { $0 + $1.count })
            }
        }
        return bins
    }
}

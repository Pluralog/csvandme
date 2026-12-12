import Foundation

/// Issue in a column; `rows` are source rows (to show them via the row filter).
public struct ProfileIssue: Sendable, Identifiable {
    public enum Kind: Int, CaseIterable, Sendable { case notNumber, notDate, edgeSpace, doubleSpace, lineBreak, email, url, plz, variant }
    public var id: Kind { kind }
    public let kind: Kind
    public let title: String
    public let explanation: String
    public let rows: [Int32]
    /// Example values (at most 3).
    public let examples: [String]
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
        var at = 0, http = 0, fourFiveDigits = 0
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
                    if let d = np.parse(t) { p.numbers.append(d) } else if dp.parse(t) != nil { p.dates += 1 }
                    if t.contains("@") { p.at += 1 }
                    if t.hasPrefix("http://") || t.hasPrefix("https://") { p.http += 1 }
                    if (t.count == 4 || t.count == 5), t.allSatisfy(\.isASCII), t.allSatisfy(\.isNumber) { p.fourFiveDigits += 1 }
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
            all.at += p.at; all.http += p.http; all.fourFiveDigits += p.fourFiveDigits
        }
        let filled = n - all.empty
        let numberShare = filled > 0 ? Double(all.numbers.count) / Double(filled) : 0
        let dateShare = filled > 0 ? Double(all.dates) / Double(filled) : 0
        // expected format from title or content
        let lowerTitle = title.lowercased()
        let isEmail = filled > 0 && (lowerTitle.contains("mail") || Double(all.at) / Double(filled) >= 0.8)
        let isURL = filled > 0 && (lowerTitle == "url" || lowerTitle == "loc" || lowerTitle.contains("website")
                                   || Double(all.http) / Double(filled) >= 0.8)
        let isPLZ = filled > 0 && (lowerTitle.contains("plz") || lowerTitle.contains("postleitzahl")
                                   || (lowerTitle.contains("zip") && Double(all.fourFiveDigits) / Double(filled) >= 0.5))
        // postal codes are identifiers, not quantities — no sum/mean
        let kind: ColumnKind = isPLZ ? .text : numberShare >= 0.9 ? .number : (dateShare >= 0.9 ? .date : .text)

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
                    if isPLZ, !(t.count == 5 && t.allSatisfy { $0.isASCII && $0.isNumber }) { h[Kind.plz.rawValue].append(r) }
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
        func add(_ k: Kind, _ title: String, _ explanation: String) {
            let rs = rowsOf(k)
            guard !rs.isEmpty else { return }
            issues.append(ProfileIssue(kind: k, title: title, explanation: explanation, rows: rs, examples: examples(rs)))
        }
        add(.notNumber, String(localized: "Not a number"), String(localized: "The column contains almost only numbers; these values cannot be read as a number."))
        add(.notDate, String(localized: "No readable date"), String(localized: "The column contains almost only dates; these are not readable."))
        add(.email, String(localized: "Invalid email address"), String(localized: "Expected: name@domain.tld"))
        add(.url, String(localized: "Invalid URL"), String(localized: "Expected: https://…"))
        add(.plz, String(localized: "Not a 5-digit postal code"), String(localized: "German postal codes have 5 digits (leading zero missing?)."))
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
        return ColumnProfile(
            title: title, rows: n, empty: all.empty, distinct: all.counts.count, kind: kind,
            numberShare: numberShare, dateShare: dateShare,
            min: stats?.0, max: stats?.1, sum: stats?.2, mean: stats?.3, median: stats?.4,
            lengthMin: filled > 0 ? all.lenMin : 0, lengthMax: all.lenMax,
            lengthMean: filled > 0 ? Double(all.lenSum) / Double(filled) : 0,
            top: Array(top), issues: issues)
    }
}

import Foundation

/// How values are compared.
public enum DuplicateMatch: String, CaseIterable, Sendable {
    /// Exactly equal (with the options case and spaces).
    case exact
    /// OpenRefine fingerprint: case, accents, punctuation and word order don't matter.
    case fingerprint
    /// Cologne phonetics per word: German spellings that sound alike (Meier/Mayr).
    case phonetic
    /// Soundex per word: English spellings that sound alike (Smith/Smyth).
    case soundex

    public var title: String {
        switch self {
        case .exact: String(localized: "Exact")
        case .fingerprint: String(localized: "Fuzzy (fingerprint)")
        case .phonetic: String(localized: "Same sound (Cologne phonetics, German)")
        case .soundex: String(localized: "Same sound (Soundex, English)")
        }
    }

    /// For pickers: the sound key of the UI language first.
    public static var ordered: [DuplicateMatch] {
        UILanguage.isGerman ? [.exact, .fingerprint, .phonetic, .soundex] : [.exact, .fingerprint, .soundex, .phonetic]
    }
}

public struct DuplicateOptions: Equatable, Sendable {
    public var match = DuplicateMatch.exact
    /// Ignore case (“Köln” = “KÖLN”).
    public var ignoreCase = false
    /// Ignore surrounding and repeated spaces.
    public var trim = true
    /// Don't count rows whose compared columns are all empty as duplicates.
    public var skipEmpty = true

    public init(match: DuplicateMatch = .exact, ignoreCase: Bool = false, trim: Bool = true, skipEmpty: Bool = true) {
        self.match = match
        self.ignoreCase = ignoreCase
        self.trim = trim
        self.skipEmpty = skipEmpty
    }
}

public struct DuplicateGroup: Sendable {
    /// Values of the first row in the compared columns.
    public let values: [String]
    public let count: Int
}

public struct DuplicateResult: Sendable {
    /// Groups with at least two equal rows.
    public let groupCount: Int
    /// Repetitions: every row of a group except the first (to delete).
    public let repeats: [Int32]
    /// All rows belonging to a group (in table order).
    public let members: [Int32]
    /// The largest groups (at most 50) for display.
    public let largest: [DuplicateGroup]
}

public enum Duplicates {
    /// Finds equal rows in `rows` (source rows in table order), compared via the source columns
    /// `columns`.
    public static func find(_ input: PipelineInput, rows: [Int32], columns: [Int], options: DuplicateOptions,
                            cancel: CancelToken? = nil) -> DuplicateResult? {
        guard !columns.isEmpty else { return DuplicateResult(groupCount: 0, repeats: [], members: [], largest: []) }
        let reader = ValueReader(input)
        let n = rows.count
        // Build keys in parallel (reading fields is the expensive part), then count.
        var keys = [String?](repeating: nil, count: n)
        let chunks = (n + Pipeline.chunk - 1) / Pipeline.chunk
        keys.withUnsafeMutableBufferPointer { buf in
            let base = buf.baseAddress!
            DispatchQueue.concurrentPerform(iterations: chunks) { ci in
                let lo = ci * Pipeline.chunk, hi = min(n, lo + Pipeline.chunk)
                for i in lo..<hi {
                    if i & 0xFFF == 0 && cancel?.isCancelled == true { return }
                    (base + i).pointee = key(reader, Int(rows[i]), columns, options)
                }
            }
        }
        if cancel?.isCancelled == true { return nil }

        var first: [String: Int] = [:]
        first.reserveCapacity(n)
        var count = [Int](repeating: 0, count: n)
        var repeats: [Int32] = []
        for i in 0..<n {
            guard let k = keys[i] else { continue }
            if let f = first[k] {
                count[f] += 1
                repeats.append(rows[i])
            } else {
                first[k] = i
                count[i] = 1
            }
        }
        if cancel?.isCancelled == true { return nil }

        var members: [Int32] = []
        members.reserveCapacity(repeats.count * 2)
        var groups: [(Int, Int)] = []
        for i in 0..<n {
            guard let k = keys[i], let f = first[k], count[f] > 1 else { continue }
            members.append(rows[i])
            if f == i { groups.append((i, count[i])) }
        }
        groups.sort { $0.1 > $1.1 }
        let largest = groups.prefix(50).map { g in
            DuplicateGroup(values: columns.map { reader.value(Int(rows[g.0]), $0) }, count: g.1)
        }
        return DuplicateResult(groupCount: groups.count, repeats: repeats, members: members, largest: largest)
    }

    /// Comparison form of one value (also the key normalization of lookups/joins).
    public static func normalize(_ value: String, _ o: DuplicateOptions) -> String {
        switch o.match {
        case .exact:
            var v = value
            if o.trim { v = v.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            if o.ignoreCase { v = v.lowercased() }
            return v
        case .fingerprint:
            return TextKeys.fingerprint(value)
        case .phonetic:
            return TextKeys.fingerprint(value).split(separator: " ").map { TextKeys.cologne(String($0)) }.sorted().joined(separator: " ")
        case .soundex:
            return TextKeys.fingerprint(value).split(separator: " ").map { TextKeys.soundex(String($0)) }.sorted().joined(separator: " ")
        }
    }

    @inline(__always)
    static func key(_ reader: ValueReader, _ r: Int, _ columns: [Int], _ o: DuplicateOptions) -> String? {
        var parts: [String] = []
        parts.reserveCapacity(columns.count)
        var allEmpty = true
        for c in columns {
            let v = normalize(reader.value(r, c), o)
            if !v.isEmpty { allEmpty = false }
            parts.append(v)
        }
        if o.skipEmpty && allEmpty { return nil }
        // Separator that practically never occurs in cell texts.
        return parts.joined(separator: "\u{1F}")
    }
}

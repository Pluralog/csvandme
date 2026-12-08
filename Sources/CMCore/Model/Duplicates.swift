import Foundation

/// Wie Werte verglichen werden.
public enum DuplicateMatch: String, CaseIterable, Sendable {
    /// Genau gleich (mit den Optionen Groß/klein, Leerzeichen).
    case exact
    /// OpenRefine-Fingerprint: Groß/klein, Akzente, Satzzeichen und Wortreihenfolge egal.
    case fingerprint
    /// Kölner Phonetik je Wort: gleich klingende Schreibweisen (Meier/Mayr).
    case phonetic

    public var title: String {
        switch self {
        case .exact: "Genau"
        case .fingerprint: "Unscharf (Fingerprint)"
        case .phonetic: "Gleicher Klang (Kölner Phonetik)"
        }
    }
}

public struct DuplicateOptions: Equatable, Sendable {
    public var match = DuplicateMatch.exact
    /// Groß-/Kleinschreibung egal („Köln“ = „KÖLN“).
    public var ignoreCase = false
    /// Leerzeichen am Rand und mehrfache Leerzeichen egal.
    public var trim = true
    /// Zeilen, deren Vergleichsspalten alle leer sind, nicht als Duplikate zählen.
    public var skipEmpty = true

    public init(match: DuplicateMatch = .exact, ignoreCase: Bool = false, trim: Bool = true, skipEmpty: Bool = true) {
        self.match = match
        self.ignoreCase = ignoreCase
        self.trim = trim
        self.skipEmpty = skipEmpty
    }
}

public struct DuplicateGroup: Sendable {
    /// Werte der ersten Zeile in den Vergleichsspalten.
    public let values: [String]
    public let count: Int
}

public struct DuplicateResult: Sendable {
    /// Gruppen mit mindestens zwei gleichen Zeilen.
    public let groupCount: Int
    /// Wiederholungen: jede Zeile einer Gruppe außer der ersten (zum Löschen).
    public let repeats: [Int32]
    /// Alle Zeilen, die zu einer Gruppe gehören (in Tabellenreihenfolge).
    public let members: [Int32]
    /// Die größten Gruppen (höchstens 50) für die Anzeige.
    public let largest: [DuplicateGroup]
}

public enum Duplicates {
    /// Sucht gleiche Zeilen in `rows` (Quellzeilen in Tabellenreihenfolge),
    /// verglichen über die Quellspalten `columns`.
    public static func find(_ input: PipelineInput, rows: [Int32], columns: [Int], options: DuplicateOptions,
                            cancel: CancelToken? = nil) -> DuplicateResult? {
        guard !columns.isEmpty else { return DuplicateResult(groupCount: 0, repeats: [], members: [], largest: []) }
        let reader = ValueReader(input)
        let n = rows.count
        // Schlüssel parallel bauen (Feld lesen ist der teure Teil), dann zählen.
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

    @inline(__always)
    static func key(_ reader: ValueReader, _ r: Int, _ columns: [Int], _ o: DuplicateOptions) -> String? {
        var parts: [String] = []
        parts.reserveCapacity(columns.count)
        var allEmpty = true
        for c in columns {
            var v = reader.value(r, c)
            switch o.match {
            case .exact:
                if o.trim { v = v.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
                if o.ignoreCase { v = v.lowercased() }
            case .fingerprint:
                v = TextKeys.fingerprint(v)
            case .phonetic:
                v = TextKeys.fingerprint(v).split(separator: " ").map { TextKeys.cologne(String($0)) }.sorted().joined(separator: " ")
            }
            if !v.isEmpty { allEmpty = false }
            parts.append(v)
        }
        if o.skipEmpty && allEmpty { return nil }
        // Trenner, der in Zelltexten praktisch nie vorkommt.
        return parts.joined(separator: "\u{1F}")
    }
}

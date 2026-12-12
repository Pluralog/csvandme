import Foundation

/// Translation table for “Replace with IDs”: every value combination of the replaced columns gets a
/// random ID. Saved as CSV: first column = ID (title = title of the ID column), then the original
/// columns.
public struct PseudonymKey: Sendable {
    /// Title of the ID column in the table that is passed on.
    public var idTitle: String
    /// Titles of the replaced original columns.
    public var titles: [String]
    /// IDs in order of assignment.
    public private(set) var ids: [String] = []
    /// ID → Originalwerte.
    public private(set) var values: [String: [String]] = [:]
    /// Value combination (joined with U+001F) → ID.
    private var byKey: [String: String] = [:]

    public init(idTitle: String, titles: [String]) {
        self.idTitle = idTitle
        self.titles = titles
    }

    public var count: Int { ids.count }

    public func id(for values: [String]) -> String? { byKey[Self.join(values)] }

    /// Original values for an ID; surrounding spaces and case don't matter (in case the recipient
    /// touched the IDs).
    public func values(for id: String) -> [String]? {
        let t = id.trimmingCharacters(in: .whitespaces)
        return values[t] ?? values[t.uppercased()]
    }

    mutating func add(id: String, values v: [String]) {
        guard values[id] == nil else { return }
        ids.append(id)
        values[id] = v
        byKey[Self.join(v)] = id
    }

    static func join(_ v: [String]) -> String { v.joined(separator: "\u{1F}") }

    // MARK: File

    /// As a table for writing (CSV via `TableWriter`).
    public func snapshot(dialect: Dialect = Dialect()) -> TableSnapshot {
        TableSnapshot.from(rows: [[idTitle] + titles] + ids.map { [$0] + values[$0]! }, hasHeader: true, dialect: dialect)
    }

    /// From a loaded key file (first row = titles, first column = ID).
    public static func read(_ src: SourceTable) throws -> PseudonymKey {
        let table = src.hasHeader ? src : SourceTable(provider: src.provider, fromRow: src.firstRecord + 1, hasHeader: true)
        guard let header = table.headers, header.count >= 2 else { throw PseudonymError.notAKeyFile }
        let width = header.count
        var key = PseudonymKey(idTitle: header[0], titles: Array(header[1...]))
        for r in 0..<table.rowCount {
            let id = table.field(r, 0)
            guard !id.isEmpty else { continue }
            key.add(id: id, values: (1..<width).map { table.field(r, $0) })
        }
        guard key.count > 0 else { throw PseudonymError.notAKeyFile }
        return key
    }
}

public enum PseudonymError: LocalizedError {
    case notAKeyFile
    case columnMismatch(expected: [String])

    public var errorDescription: String? {
        switch self {
        case .notAKeyFile:
            String(localized: "The file is not a key file (expected: first column ID, then the original columns, with a header row).")
        case .columnMismatch(let t):
            String(localized: "The key file belongs to other columns (\(t.joined(separator: ", "))).")
        }
    }
}

public struct PseudonymizeResult: Sendable {
    /// ID per row of `rows` ("" for rows whose columns are all empty).
    public let ids: [String]
    public let key: PseudonymKey
    /// Newly assigned IDs (with a continued key file).
    public let added: Int
}

public struct ResolveResult: Sendable {
    /// Original values per row of `rows` (empty for an empty or unknown ID).
    public let values: [[String]]
    /// Rows with an ID that is not in the key file.
    public let unknown: [Int32]
    public let resolved: Int
}

public enum Pseudonyms {
    /// Without 0/O and 1/I so IDs can be typed; with letters so Excel doesn't reformat them as
    /// numbers.
    static let alphabet = Array("23456789ABCDEFGHJKLMNPQRSTUVWXYZ")
    public static let idPrefix = "ID-"
    static let idLength = 8   // 32^8 ≈ 10^12 — collisions are checked anyway

    static func randomID<G: RandomNumberGenerator>(_ g: inout G) -> String {
        var s = idPrefix
        for _ in 0..<idLength { s.append(alphabet[Int.random(in: 0..<alphabet.count, using: &g)]) }
        return s
    }

    /// Assigns IDs for the columns `columns` over `rows` (source rows). Values stay unchanged (no
    /// trimming) so “Resolve” returns them exactly.
    public static func pseudonymize(_ input: PipelineInput, rows: [Int32], columns: [Int], titles: [String],
                                    idTitle: String, extending existing: PseudonymKey? = nil,
                                    cancel: CancelToken? = nil) throws -> PseudonymizeResult? {
        var g = SystemRandomNumberGenerator()
        return try pseudonymize(input, rows: rows, columns: columns, titles: titles, idTitle: idTitle,
                                extending: existing, cancel: cancel, using: &g)
    }

    static func pseudonymize<G: RandomNumberGenerator>(_ input: PipelineInput, rows: [Int32], columns: [Int], titles: [String],
                                                       idTitle: String, extending existing: PseudonymKey?,
                                                       cancel: CancelToken?, using g: inout G) throws -> PseudonymizeResult? {
        if let existing, existing.titles.count != columns.count {
            throw PseudonymError.columnMismatch(expected: existing.titles)
        }
        let reader = ValueReader(input)
        let n = rows.count
        var combos = [[String]?](repeating: nil, count: n)
        let chunks = (n + Pipeline.chunk - 1) / Pipeline.chunk
        combos.withUnsafeMutableBufferPointer { buf in
            let base = buf.baseAddress!
            DispatchQueue.concurrentPerform(iterations: chunks) { ci in
                let lo = ci * Pipeline.chunk, hi = min(n, lo + Pipeline.chunk)
                for i in lo..<hi {
                    if i & 0xFFF == 0 && cancel?.isCancelled == true { return }
                    let v = columns.map { reader.value(Int(rows[i]), $0) }
                    (base + i).pointee = v.allSatisfy(\.isEmpty) ? nil : v
                }
            }
        }
        if cancel?.isCancelled == true { return nil }

        var key = existing ?? PseudonymKey(idTitle: idTitle, titles: titles)
        key.idTitle = idTitle
        let before = key.count
        var ids = [String](repeating: "", count: n)
        for i in 0..<n {
            guard let v = combos[i] else { continue }
            if let id = key.id(for: v) {
                ids[i] = id
            } else {
                var id = randomID(&g)
                while key.values[id] != nil { id = randomID(&g) }
                key.add(id: id, values: v)
                ids[i] = id
            }
        }
        return PseudonymizeResult(ids: ids, key: key, added: key.count - before)
    }

    /// Reads the ID column `idColumn` over `rows` and looks up the original values.
    public static func resolve(_ input: PipelineInput, rows: [Int32], idColumn: Int, key: PseudonymKey,
                               cancel: CancelToken? = nil) -> ResolveResult? {
        let reader = ValueReader(input)
        let empty = [String](repeating: "", count: key.titles.count)
        var values = [[String]](repeating: empty, count: rows.count)
        var unknown: [Int32] = []
        var resolved = 0
        for (i, r) in rows.enumerated() {
            if i & 0xFFF == 0 && cancel?.isCancelled == true { return nil }
            let id = reader.value(Int(r), idColumn)
            guard !id.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            if let v = key.values(for: id) {
                values[i] = v
                resolved += 1
            } else {
                unknown.append(r)
            }
        }
        return ResolveResult(values: values, unknown: unknown, resolved: resolved)
    }

    /// How many of the first `sample` rows in column `column` have a known ID (to find the ID
    /// column if it was renamed).
    public static func matchCount(_ input: PipelineInput, rows: [Int32], column: Int, key: PseudonymKey, sample: Int = 200) -> Int {
        let reader = ValueReader(input)
        return rows.prefix(sample).reduce(0) { $0 + (key.values(for: reader.value(Int($1), column)) != nil ? 1 : 0) }
    }
}

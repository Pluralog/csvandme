import Foundation

/// Übersetzungstabelle für „Durch IDs ersetzen“: jede Wertekombination der
/// ersetzten Spalten bekommt eine zufällige ID. Als CSV gespeichert:
/// erste Spalte = ID (Titel = Titel der ID-Spalte), danach die Originalspalten.
public struct PseudonymKey: Sendable {
    /// Titel der ID-Spalte in der weitergegebenen Tabelle.
    public var idTitle: String
    /// Titel der ersetzten Originalspalten.
    public var titles: [String]
    /// IDs in Reihenfolge der Vergabe.
    public private(set) var ids: [String] = []
    /// ID → Originalwerte.
    public private(set) var values: [String: [String]] = [:]
    /// Wertekombination (mit U+001F verbunden) → ID.
    private var byKey: [String: String] = [:]

    public init(idTitle: String, titles: [String]) {
        self.idTitle = idTitle
        self.titles = titles
    }

    public var count: Int { ids.count }

    public func id(for values: [String]) -> String? { byKey[Self.join(values)] }

    /// Originalwerte zu einer ID; Leerzeichen am Rand und Groß/klein egal
    /// (falls die Empfängerseite die IDs angefasst hat).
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

    // MARK: Datei

    /// Als Tabelle zum Schreiben (CSV über `TableWriter`).
    public func snapshot(dialect: Dialect = Dialect()) -> TableSnapshot {
        TableSnapshot.from(rows: [[idTitle] + titles] + ids.map { [$0] + values[$0]! }, hasHeader: true, dialect: dialect)
    }

    /// Aus einer geladenen Schlüsseldatei (erste Zeile = Titel, erste Spalte = ID).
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
            "Die Datei ist keine Schlüsseldatei (erwartet: erste Spalte ID, danach die Originalspalten, mit Kopfzeile)."
        case .columnMismatch(let t):
            "Die Schlüsseldatei gehört zu anderen Spalten (\(t.joined(separator: ", ")))."
        }
    }
}

public struct PseudonymizeResult: Sendable {
    /// ID je Zeile aus `rows` ("" für Zeilen, deren Spalten alle leer sind).
    public let ids: [String]
    public let key: PseudonymKey
    /// Neu vergebene IDs (bei fortgeführter Schlüsseldatei).
    public let added: Int
}

public struct ResolveResult: Sendable {
    /// Originalwerte je Zeile aus `rows` (leer bei leerer oder unbekannter ID).
    public let values: [[String]]
    /// Zeilen mit ID, die nicht in der Schlüsseldatei steht.
    public let unknown: [Int32]
    public let resolved: Int
}

public enum Pseudonyms {
    /// Ohne 0/O und 1/I, damit IDs abgetippt werden können; mit Buchstaben,
    /// damit Excel sie nicht als Zahl umformatiert.
    static let alphabet = Array("23456789ABCDEFGHJKLMNPQRSTUVWXYZ")
    public static let idPrefix = "ID-"
    static let idLength = 8   // 32^8 ≈ 10^12 — Kollisionen werden ohnehin geprüft

    static func randomID<G: RandomNumberGenerator>(_ g: inout G) -> String {
        var s = idPrefix
        for _ in 0..<idLength { s.append(alphabet[Int.random(in: 0..<alphabet.count, using: &g)]) }
        return s
    }

    /// Vergibt IDs für die Spalten `columns` über `rows` (Quellzeilen).
    /// Werte bleiben unverändert (kein Trimmen), damit „Auflösen“ sie exakt zurückgibt.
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

    /// Liest die ID-Spalte `idColumn` über `rows` und schlägt die Originalwerte nach.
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

    /// Wie viele der ersten `sample` Zeilen in Spalte `column` eine bekannte ID haben
    /// (zum Finden der ID-Spalte, falls sie umbenannt wurde).
    public static func matchCount(_ input: PipelineInput, rows: [Int32], column: Int, key: PseudonymKey, sample: Int = 200) -> Int {
        let reader = ValueReader(input)
        return rows.prefix(sample).reduce(0) { $0 + (key.values(for: reader.value(Int($1), column)) != nil ? 1 : 0) }
    }
}

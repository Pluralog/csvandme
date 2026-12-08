import Foundation

public enum CSVWriter {
    /// Streamt die Tabelle als Text. Unveränderte Zeilen einer CSV-Quelle mit
    /// gleichem Trenner/Texttrenner werden byteweise übernommen — schnell und
    /// ohne die Quotierung des Originals zu verändern.
    public static func write(_ t: TableSnapshot, dialect d: Dialect, to url: URL,
                             progress: ((Double) -> Void)? = nil) throws {
        let sink = try OutputSink(url: url, encoding: d.encoding, bom: d.hasBOM && d.encoding.supportsBOM)
        let sep = d.primarySeparator
        let q = d.quote.byte ?? 0x22
        let eol = d.lineEnding.bytes

        func needsQuote(_ s: String) -> Bool {
            if s.isEmpty { return false }
            for b in s.utf8 where b == sep || b == q || b == 0x0A || b == 0x0D { return true }
            if d.quote == .none { return false }
            return s.utf8.first == 0x20 || s.utf8.last == 0x20
        }

        func writeField(_ s: String) {
            if needsQuote(s) {
                sink.append(q)
                for b in s.utf8 {
                    if b == q { sink.append(q) }
                    sink.append(b)
                }
                sink.append(q)
            } else {
                sink.append(s)
            }
        }

        func writeRow(_ fields: [String]) {
            for (i, f) in fields.enumerated() {
                if i > 0 { sink.append(sep) }
                writeField(f)
            }
            sink.append(eol)
        }

        if let h = t.headers { writeRow(h) }

        // Rohkopie möglich?
        let csv = t.source.provider as? CSVRowProvider
        let src = csv?.dialect
        let rawOK = csv != nil && src!.mode == .separated && src!.separatorBytes == [sep]
            && src!.quote == d.quote && !src!.trimSpaces && !src!.mergeDelimiters
            && t.columnsAreIdentity
        let editedRows = Set(t.edits.keys.map { Int($0.row) })
        let starts = rawOK ? csv!.index.starts : []
        let n = t.rowCount
        let step = max(1, n / 100)

        for i in 0..<n {
            let r = t.sourceRow(i)
            if rawOK && r < t.source.rowCount && !editedRows.contains(r) {
                let rec = t.source.dataStart + r
                let s = starts[rec]
                let e = RowParser.trimLineEnd(csv!.buffer.base, s, starts[rec + 1])
                sink.append(csv!.buffer.bytes(s, e))
                sink.append(eol)
            } else {
                writeRow(t.rowValues(i))
            }
            try sink.flushIfNeeded()
            if i % step == 0 { progress?(Double(i) / Double(max(1, n))) }
        }
        try sink.close()
    }

    /// Zellen als Text (für die Zwischenablage).
    public static func string(_ rows: [[String]], separator: Character = "\t") -> String {
        var out = ""
        for r in rows {
            out += r.map { f -> String in
                if f.contains(separator) || f.contains("\"") || f.contains("\n") || f.contains("\r") {
                    return "\"" + f.replacingOccurrences(of: "\"", with: "\"\"") + "\""
                }
                return f
            }.joined(separator: String(separator))
            out += "\n"
        }
        return out
    }
}

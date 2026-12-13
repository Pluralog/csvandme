import Foundation

public enum CSVWriter {
    /// Streams the table as text. Unchanged rows of a CSV source with the same separator/quote
    /// character are copied byte for byte — fast and without altering the original's quoting.
    public static func write(_ t: TableSnapshot, dialect d: Dialect, options o: CSVOptions = CSVOptions(), to url: URL,
                             progress: ((Double) -> Void)? = nil) throws {
        let sink = try OutputSink(url: url, encoding: d.encoding, bom: d.hasBOM && d.encoding.supportsBOM)
        let sep = d.primarySeparator
        let q = d.quote.byte ?? 0x22
        let eol = d.lineEnding.bytes

        let np = NumberParser(dialect: t.dialect)
        let targetDecimal: Character? = o.decimal == .point ? "." : o.decimal == .comma ? "," : nil

        func needsQuote(_ s: String) -> Bool {
            switch o.quoting {
            case .never: return false
            case .all: return true
            case .nonNumeric: if !s.isEmpty && np.parse(s) == nil { return true }
            case .minimal: break
            }
            if s.isEmpty { return false }
            for b in s.utf8 where b == sep || b == q || b == 0x0A || b == 0x0D { return true }
            if d.quote == .none { return false }
            return s.utf8.first == 0x20 || s.utf8.last == 0x20
        }

        func writeField(_ raw: String) {
            let s = targetDecimal.map { NumberText.convert(raw, from: np, decimal: $0) } ?? raw
            if needsQuote(s) {
                sink.append(q)
                for b in s.utf8 {
                    if b == q { sink.append(o.escape == .backslash ? 0x5C : q) }
                    else if b == 0x5C && o.escape == .backslash { sink.append(0x5C) }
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

        // raw copy possible?
        let csv = t.source.provider as? CSVRowProvider
        let src = csv?.dialect
        let rawOK = csv != nil && src!.mode == .separated && src!.separatorBytes == [sep]
            && src!.quote == d.quote && !src!.trimSpaces && !src!.mergeDelimiters
            && t.columnsAreIdentity && o.isDefault
        let editedRows = t.edits.editedRows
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

    /// Cells as text (for the clipboard).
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

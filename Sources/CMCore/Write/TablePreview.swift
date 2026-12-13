import Foundation

/// HTML preview of a text table (Quick Look extension): the first rows with the detected dialect —
/// separator, character set and header row as csv|and|me would open the file.
public enum TablePreview {
    public static let maxRows = 1000

    static func escape(_ s: String) -> String {
        var out = ""
        for c in s {
            switch c {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            default: out.append(c)
            }
        }
        return out
    }

    public static func html(for url: URL, maxRows: Int = TablePreview.maxRows) throws -> String {
        let src = try TextSource(url: url)
        let d = src.sniffed
        let p = src.provider(for: d, quickLimit: maxRows + 2)
        let table = SourceTable(provider: p, fromRow: d.fromRow, hasHeader: d.hasHeader)
        let shown = min(table.rowCount, maxRows)
        let width = max(table.columnCount, 1)
        let headers = table.headers ?? (0..<width).map(SourceTable.columnLetter)
        let np = NumberParser(dialect: d)
        var rows = ""
        rows.reserveCapacity(shown * width * 16)
        for r in 0..<shown {
            let f = table.row(r)
            rows += "<tr><th class=n>\(r + 1)</th>"
            for c in 0..<width {
                let v = c < f.count ? f[c] : ""
                let num = !v.isEmpty && np.parse(v) != nil
                rows += num ? "<td class=r>\(escape(v))</td>" : "<td>\(escape(v))</td>"
            }
            rows += "</tr>\n"
        }
        let more = table.rowCount > shown || !p.isComplete
        let size = ByteCountFormatter.string(fromByteCount: Int64(src.raw.length), countStyle: .file)
        let info = more
            ? String(localized: "First \(shown.formatted()) rows · \(size)")
            : String(localized: "\(shown.formatted()) rows")
        return """
        <!DOCTYPE html><html><head><meta charset="utf-8"><style>
        :root { color-scheme: light dark; }
        body { margin: 0; font: 12px -apple-system, sans-serif; }
        header { position: sticky; top: 0; padding: 6px 10px; background: Canvas; color: GrayText; border-bottom: 1px solid #8884; }
        table { border-collapse: collapse; font-variant-numeric: tabular-nums; }
        th, td { padding: 3px 8px; border-right: 1px solid #8883; border-bottom: 1px solid #8882; white-space: nowrap;
                 max-width: 28em; overflow: hidden; text-overflow: ellipsis; text-align: left; }
        thead th { position: sticky; top: 27px; background: Canvas; border-bottom: 1px solid #8886; }
        th.n { color: GrayText; font-weight: normal; text-align: right; background: Canvas; }
        td.r { text-align: right; }
        tbody tr:nth-child(even) { background: #8881; }
        </style></head><body>
        <header>\(escape(info)) · \(escape(d.summary))</header>
        <table><thead><tr><th class=n></th>\(headers.map { "<th>\(escape($0))</th>" }.joined())</tr></thead>
        <tbody>
        \(rows)</tbody></table></body></html>
        """
    }
}

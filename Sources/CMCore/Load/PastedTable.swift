import Foundation

/// Turns clipboard contents into text the regular CSV pipeline (`TextSource` + `DialectSniffer`)
/// can read: “New from Clipboard”.
public enum PastedTable {
    /// Picks the best representation. Order: tab-separated values (Excel, Numbers,
    /// LibreOffice), plain text with tabs, an HTML table (browsers), any other plain text.
    /// Returns nil if there is nothing usable.
    public static func text(tsv: String?, html: String?, plain: String?) -> String? {
        if let tsv, !isBlank(tsv) { return tsv }
        if let plain, plain.contains("\t"), !isBlank(plain) { return plain }
        if let html, let rows = HTMLTable.rows(html), !rows.isEmpty,
           rows.count > 1 || (rows.first?.count ?? 0) > 1 {
            return tabSeparated(rows)
        }
        if let plain, !isBlank(plain) { return plain }
        return nil
    }

    /// Rows as tab-separated text; fields with tab, line break or quote are quoted.
    public static func tabSeparated(_ rows: [[String]]) -> String {
        var out = ""
        for row in rows {
            out += row.map { f -> String in
                guard f.contains(where: { $0 == "\t" || $0 == "\"" || $0.isNewline }) else { return f }
                return "\"" + f.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }.joined(separator: "\t")
            out += "\n"
        }
        return out
    }

    private static func isBlank(_ s: String) -> Bool {
        s.allSatisfy { $0.isWhitespace }
    }
}

/// Tolerant reader for the first `<table>` in an HTML fragment (browsers put real HTML, not
/// XHTML, on the clipboard, so `XMLParser` is no option). Handles `td`/`th`, `colspan`,
/// `<br>`, entities; nested tables are flattened into the outer cell's text.
public enum HTMLTable {
    public static func rows(_ html: String) -> [[String]]? {
        let s = Array(html.unicodeScalars)
        var i = 0
        var rows: [[String]] = []
        var row: [String]? = nil
        var cell: String? = nil
        var colspan = 1
        var inTable = false
        var depth = 0  // nested tables

        func finishCell() {
            guard let c = cell else { return }
            let text = normalize(c)
            row = (row ?? []) + [text] + Array(repeating: "", count: max(0, min(colspan, 1000) - 1))
            cell = nil
        }
        func finishRow() {
            finishCell()
            if let r = row { rows.append(r) }
            row = nil
        }

        while i < s.count {
            if s[i] == "<" {
                // tag or comment
                if i + 3 < s.count, s[i + 1] == "!", s[i + 2] == "-", s[i + 3] == "-" {
                    i = skipComment(s, from: i + 4)
                    continue
                }
                var j = i + 1
                while j < s.count, s[j] != ">" { j += 1 }
                let tag = String(String.UnicodeScalarView(s[(i + 1)..<min(j, s.count)]))
                i = j + 1
                let (name, closing) = tagName(tag)
                switch name {
                case "table":
                    if closing {
                        if depth > 0 { depth -= 1 } else if inTable { finishRow(); return rows }
                    } else if inTable {
                        depth += 1
                    } else {
                        inTable = true
                    }
                case "tr" where inTable && depth == 0:
                    finishRow()
                    if !closing { row = [] }
                case "td", "th":
                    guard inTable, depth == 0 else { break }
                    finishCell()
                    if !closing {
                        if row == nil { row = [] }
                        cell = ""
                        colspan = attribute("colspan", in: tag).flatMap { Int($0) } ?? 1
                    }
                case "br":
                    if cell != nil { cell! += "\n" }
                case "p", "div", "li":
                    if closing, cell != nil { cell! += "\n" }
                case "script", "style":
                    if !closing { i = skipElement(s, from: i, name: name) }
                default:
                    break
                }
            } else {
                var j = i
                while j < s.count, s[j] != "<" { j += 1 }
                if cell != nil {
                    cell! += decodeEntities(String(String.UnicodeScalarView(s[i..<j])))
                }
                i = j
            }
        }
        if inTable { finishRow() }
        return inTable ? rows : nil
    }

    /// Lowercased element name and whether it is a closing tag.
    static func tagName(_ tag: String) -> (String, Bool) {
        var t = Substring(tag)
        let closing = t.hasPrefix("/")
        if closing { t = t.dropFirst() }
        let name = t.prefix { $0.isLetter || $0.isNumber }
        return (name.lowercased(), closing)
    }

    static func attribute(_ name: String, in tag: String) -> String? {
        let lower = tag.lowercased()
        guard let r = lower.range(of: name + "=") else { return nil }
        var v = lower[r.upperBound...]
        if let q = v.first, q == "\"" || q == "'" {
            v = v.dropFirst()
            return String(v.prefix { $0 != q })
        }
        return String(v.prefix { !$0.isWhitespace && $0 != ">" })
    }

    private static func skipComment(_ s: [Unicode.Scalar], from start: Int) -> Int {
        var i = start
        while i + 2 < s.count {
            if s[i] == "-", s[i + 1] == "-", s[i + 2] == ">" { return i + 3 }
            i += 1
        }
        return s.count
    }

    private static func skipElement(_ s: [Unicode.Scalar], from start: Int, name: String) -> Int {
        let end = Array("</\(name)".unicodeScalars)
        var i = start
        while i + end.count <= s.count {
            var match = true
            for k in 0..<end.count where Character(s[i + k]).lowercased() != Character(end[k]).lowercased() {
                match = false
                break
            }
            if match {
                while i < s.count, s[i] != ">" { i += 1 }
                return i + 1
            }
            i += 1
        }
        return s.count
    }

    /// Collapses HTML whitespace like a browser, but keeps line breaks from `<br>`/`</p>`.
    static func normalize(_ text: String) -> String {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            // NBSP counts as a space (browsers render “&nbsp;” as a space; empty cells often
            // contain only that).
            line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\r" || $0 == "\u{A0}" })
                .joined(separator: " ")
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static let named: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}",
        "auml": "ä", "ouml": "ö", "uuml": "ü", "Auml": "Ä", "Ouml": "Ö", "Uuml": "Ü", "szlig": "ß",
        "euro": "€", "ndash": "–", "mdash": "—", "hellip": "…", "copy": "©", "reg": "®",
    ]

    static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = ""
        var i = s.startIndex
        while i < s.endIndex {
            let ch = s[i]
            if ch == "&", let semi = s[i...].prefix(12).firstIndex(of: ";") {
                let name = String(s[s.index(after: i)..<semi])
                var repl: String?
                if name.hasPrefix("#x") || name.hasPrefix("#X") {
                    repl = UInt32(name.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String($0) }
                } else if name.hasPrefix("#") {
                    repl = UInt32(name.dropFirst()).flatMap(Unicode.Scalar.init).map { String($0) }
                } else {
                    repl = named[name]
                }
                if let repl {
                    out += repl
                    i = s.index(after: semi)
                    continue
                }
            }
            out.append(ch)
            i = s.index(after: i)
        }
        return out
    }
}

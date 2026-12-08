import Foundation

/// Rät aus den ersten ~64 KB alles, was der LibreOffice-Dialog sonst abfragt:
/// Kodierung, Trennzeichen, Texttrenner, feste Breite, Kopfzeile, Locale.
public enum DialectSniffer {
    static let sampleSize = 64 * 1024

    public static func sniff(raw: NSData, fallbackLocale: String = Locale.current.identifier,
                             fallbackEncoding: TextEncoding = .windows1252) -> Dialect {
        var d = Dialect()
        d.localeIdentifier = normalizedLocale(fallbackLocale)
        let n = min(raw.length, sampleSize)
        let p = raw.length > 0 ? raw.bytes.assumingMemoryBound(to: UInt8.self) : nil
        let sample = p.map { Array(UnsafeBufferPointer(start: $0, count: n)) } ?? []

        (d.encoding, d.hasBOM) = detectEncoding(sample, isTruncated: raw.length > n, fallback: fallbackEncoding)
        let text = decodeSample(sample, encoding: d.encoding)
        d.lineEnding = detectLineEnding(text)
        sniffStructure(text, into: &d)
        return d
    }

    /// Nur Struktur (Trenner, Kopfzeile, Locale) für bereits dekodierten Text —
    /// z. B. für eingefügten Text aus der Zwischenablage.
    public static func sniffStructure(_ text: String, into d: inout Dialect) {
        let lines = sampleLines(text, max: 200)
        guard !lines.isEmpty else { return }

        // Texttrenner: ' nur, wenn deutlich häufiger an Feldgrenzen als "
        let dq = text.filter { $0 == "\"" }.count
        let sq = countBoundaryQuotes(lines, quote: "'")
        d.quote = (sq > 4 && sq > dq * 2) ? .single : .double

        let candidates: [UInt8] = [0x09, 0x3B, 0x2C, 0x7C, 0x3A]
        var best: (sep: UInt8, score: Double, fields: Int)? = nil
        for c in candidates {
            let counts = lines.map { fieldCount($0, sep: c, quote: d.quote.byte) }
            let (mode, freq) = modeOf(counts)
            guard mode > 1 else { continue }
            let consistency = Double(freq) / Double(counts.count)
            // Konsistenz zählt am meisten, mehr Felder brechen Gleichstände.
            let score = consistency * 100 + min(Double(mode), 50) * 0.1
            if consistency >= 0.5, best == nil || score > best!.score {
                best = (c, score, mode)
            }
        }
        d.tab = false; d.comma = false; d.semicolon = false; d.space = false; d.other = ""
        d.mergeDelimiters = false
        if let best {
            d.mode = .separated
            switch best.sep {
            case 0x09: d.tab = true
            case 0x3B: d.semicolon = true
            case 0x2C: d.comma = true
            default: d.other = String(Character(Unicode.Scalar(best.sep)))
            }
        } else if let breaks = fixedWidthBreaks(lines) {
            d.mode = .fixedWidth
            d.fixedBreaks = breaks
        } else if lines.contains(where: { $0.contains(" ") }) && lines.count > 1 {
            // Leerzeichen-getrennt (mehrere Leerzeichen zusammenfassen)
            let counts = lines.map { $0.split(separator: " ", omittingEmptySubsequences: true).count }
            let (mode, freq) = modeOf(counts)
            if mode > 1 && Double(freq) / Double(counts.count) >= 0.8 {
                d.space = true
                d.mergeDelimiters = true
            } else {
                d.comma = true
            }
        } else {
            d.comma = true
        }

        let rows = lines.prefix(50).map { RowParser(dialect: d).parse(lineBuffer($0), 0, $0.utf8.count) }
        d.hasHeader = detectHeader(Array(rows), dialect: d)
        if let loc = detectLocale(Array(rows), separatorIsComma: d.comma) { d.localeIdentifier = loc }
    }

    // MARK: Kodierung

    static func detectEncoding(_ s: [UInt8], isTruncated: Bool, fallback: TextEncoding = .windows1252) -> (TextEncoding, Bool) {
        if s.count >= 3 && s[0] == 0xEF && s[1] == 0xBB && s[2] == 0xBF { return (.utf8, true) }
        if s.count >= 2 && s[0] == 0xFF && s[1] == 0xFE { return (.utf16LE, true) }
        if s.count >= 2 && s[0] == 0xFE && s[1] == 0xFF { return (.utf16BE, true) }
        if s.count >= 4 {
            var evenZero = 0, oddZero = 0
            let m = min(s.count, 4096) & ~1
            for i in stride(from: 0, to: m, by: 2) {
                if s[i] == 0 { evenZero += 1 }
                if s[i + 1] == 0 { oddZero += 1 }
            }
            let pairs = m / 2
            if oddZero > pairs / 3 && evenZero < pairs / 20 { return (.utf16LE, false) }
            if evenZero > pairs / 3 && oddZero < pairs / 20 { return (.utf16BE, false) }
        }
        // UTF-8 validieren; eine am Probenende abgeschnittene Sequenz ist kein Fehler.
        var bytes = s
        if isTruncated {
            var cut = 0
            while cut < 3 && !bytes.isEmpty && (bytes[bytes.count - 1] & 0xC0) == 0x80 {
                bytes.removeLast(); cut += 1
            }
            if let last = bytes.last, last >= 0xC0 { bytes.removeLast() }
        }
        if String(data: Data(bytes), encoding: .utf8) != nil { return (.utf8, false) }
        // Kein gültiges UTF-8: Einstellung (Standard Windows-1252, das häufigste).
        return (fallback.isUTF16 || fallback == .utf8 ? .windows1252 : fallback, false)
    }

    static func decodeSample(_ s: [UInt8], encoding: TextEncoding) -> String {
        let data = NSData(bytes: s, length: s.count)
        let buf = TextBuffer.make(raw: data, encoding: encoding)
        return buf.string(buf.start, buf.end)
    }

    static func detectLineEnding(_ text: String) -> LineEnding {
        for u in text.utf8 {
            if u == 0x0A { return .lf }
            if u == 0x0D {
                return text.utf8.contains(0x0A) && text.contains("\r\n") ? .crlf : .cr
            }
        }
        return .lf
    }

    // MARK: Struktur

    /// Erste Zeilen, ohne die letzte (evtl. abgeschnittene) und ohne Leerzeilen am Ende.
    static func sampleLines(_ text: String, max: Int) -> [String] {
        var lines: [String] = []
        var current = ""
        var inQuotes = false
        for ch in text {
            if ch == "\"" { inQuotes.toggle() }
            if !inQuotes && (ch == "\n" || ch == "\r\n" || ch == "\r") {
                lines.append(current)
                current = ""
                if lines.count >= max { break }
            } else {
                current.append(ch)
            }
        }
        if lines.count < max && !current.isEmpty && lines.count < 2 { lines.append(current) }
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeLast() }
        return lines
    }

    static func fieldCount(_ line: String, sep: UInt8, quote: UInt8?) -> Int {
        var n = 1
        var inQ = false
        var atStart = true
        let u = Array(line.utf8)
        var i = 0
        while i < u.count {
            let b = u[i]
            i += 1
            if let q = quote, b == q {
                if inQ {
                    // „""“ im Feld ist ein maskiertes Anführungszeichen, kein Feldende
                    if i < u.count && u[i] == q { i += 1; continue }
                    inQ = false
                } else if atStart {
                    inQ = true
                }
                atStart = false
                continue
            }
            if inQ { continue }
            if b == sep { n += 1; atStart = true } else if b != 0x20 { atStart = false }
        }
        return n
    }

    static func countBoundaryQuotes(_ lines: [String], quote: Character) -> Int {
        var n = 0
        for l in lines {
            let chars = Array(l)
            for (i, c) in chars.enumerated() where c == quote {
                let prev = i > 0 ? chars[i - 1] : ","
                let next = i + 1 < chars.count ? chars[i + 1] : ","
                if ",;\t".contains(prev) || ",;\t".contains(next) { n += 1 }
            }
        }
        return n
    }

    static func modeOf(_ xs: [Int]) -> (Int, Int) {
        var counts: [Int: Int] = [:]
        for x in xs { counts[x, default: 0] += 1 }
        let best = counts.max { a, b in a.value == b.value ? a.key < b.key : a.value < b.value }
        return best.map { ($0.key, $0.value) } ?? (0, 0)
    }

    /// Spalten, in denen jede Zeile ein Leerzeichen hat und danach Text beginnt.
    static func fixedWidthBreaks(_ lines: [String]) -> [Int]? {
        let rows = lines.filter { !$0.isEmpty }.map { Array($0) }
        guard rows.count >= 3, let width = rows.map(\.count).max(), width > 2 else { return nil }
        var breaks: [Int] = []
        for col in 1..<width {
            var ok = true
            var starts = 0
            for r in rows {
                let prev: Character = col - 1 < r.count ? r[col - 1] : " "
                let cur: Character = col < r.count ? r[col] : " "
                if prev != " " && cur != " " { ok = false; break }
                if prev == " " && cur != " " { starts += 1 }
            }
            if ok && starts >= rows.count / 2 { breaks.append(col) }
        }
        return breaks.isEmpty ? nil : breaks
    }

    static func lineBuffer(_ s: String) -> TextBuffer {
        let d = NSData(data: Data(s.utf8))
        return TextBuffer(storage: d, start: 0)
    }

    /// Kopfzeile, wenn die erste Zeile vollständig, eindeutig und zahlenfrei ist
    /// und sich von den folgenden Zeilen abhebt (bzw. alles Text ist).
    public static func detectHeader(_ rows: [[String]], dialect: Dialect) -> Bool {
        guard let first = rows.first, rows.count >= 2 else { return rows.count == 1 ? false : false }
        let np = NumberParser(dialect: dialect)
        let dp = DateParser(localeIdentifier: dialect.localeIdentifier)
        let nonEmpty = first.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard nonEmpty.count >= max(1, (first.count * 3) / 4) else { return false }
        if first.contains(where: { np.parse($0) != nil || dp.parse($0) != nil }) { return false }
        if Set(nonEmpty).count != nonEmpty.count { return false }
        // Gibt es Spalten mit Zahlen darunter, ist es sicher eine Kopfzeile.
        let body = rows.dropFirst()
        for c in 0..<first.count {
            let vals = body.compactMap { c < $0.count ? $0[c] : nil }.filter { !$0.isEmpty }
            guard !vals.isEmpty else { continue }
            let numeric = vals.filter { np.parse($0) != nil || dp.parse($0) != nil }.count
            if numeric * 2 > vals.count { return true }
        }
        // Reine Textspalten: Kopfzeile, wenn ihre Werte unten nicht wieder vorkommen.
        for (c, h) in first.enumerated() where !h.isEmpty {
            if body.contains(where: { c < $0.count && $0[c] == h }) { return false }
        }
        return true
    }

    /// Dezimalkomma vs. Dezimalpunkt anhand eindeutiger Zahlenmuster.
    /// „18.992“ / „1,234“ (eine Dreiergruppe) sind mehrdeutig und zählen nicht —
    /// sonst kippte eine deutsche Datei mit Tausenderpunkten nach en_US.
    /// Eindeutig sind: Gruppen *und* Dezimaltrenner, ≥ 2 Gruppen, ≠ 3
    /// Nachkommastellen, mehr als 3 Vorkommastellen, führende 0.
    static func detectLocale(_ rows: [[String]], separatorIsComma: Bool) -> String? {
        var de = 0, en = 0
        let deRx = try! NSRegularExpression(pattern: #"^-?\d{1,3}(\.\d{3})+,\d+$|^-?\d{1,3}(\.\d{3}){2,}$|^-?\d+,(\d{1,2}|\d{4,})$|^-?(\d{4,}|0),\d{3}$"#)
        let enRx = try! NSRegularExpression(pattern: #"^-?\d{1,3}(,\d{3})+\.\d+$|^-?\d{1,3}(,\d{3}){2,}$|^-?\d+\.(\d{1,2}|\d{4,})$|^-?(\d{4,}|0)\.\d{3}$"#)
        let edges = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "€$%\u{A0}"))
        for r in rows.dropFirst() {
            for v in r {
                let s = v.trimmingCharacters(in: edges)
                let range = NSRange(s.startIndex..., in: s)
                if !separatorIsComma && deRx.firstMatch(in: s, range: range) != nil { de += 1 }
                if enRx.firstMatch(in: s, range: range) != nil { en += 1 }
            }
        }
        if de > en { return "de_DE" }
        if en > de { return "en_US" }
        return nil
    }

    static func normalizedLocale(_ id: String) -> String {
        let l = Locale(identifier: id)
        if let lang = l.language.languageCode?.identifier, let region = l.region?.identifier {
            return "\(lang)_\(region)"
        }
        return id.isEmpty ? "de_DE" : id
    }
}

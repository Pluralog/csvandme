import Foundation

/// Zerlegt einen Datensatz (Byte-Bereich im UTF-8-Puffer) in Felder.
public struct RowParser: Sendable {
    public let dialect: Dialect
    private let sep: [Bool]
    private let q: Int
    private let fixed: Bool
    private let trim: Bool
    private let merge: Bool

    public init(dialect: Dialect) {
        self.dialect = dialect
        sep = dialect.separatorTable
        q = dialect.quote.byte.map(Int.init) ?? -1
        fixed = dialect.mode == .fixedWidth
        trim = dialect.trimSpaces
        merge = dialect.mergeDelimiters
    }

    /// Lage eines Felds im Puffer — ohne Allokation, dekodiert wird erst bei Bedarf.
    struct Span {
        var start = 0
        var end = 0
        /// Bytes nach dem schließenden Anführungszeichen bis zum Trenner.
        var tailStart = 0
        var tailEnd = 0
        var quoted = false
        var escaped = false
    }

    /// Bereich ohne Zeilenende.
    @inline(__always)
    static func trimLineEnd(_ p: UnsafePointer<UInt8>, _ s: Int, _ e: Int) -> Int {
        var e = e
        while e > s && (p[e - 1] == 0x0A || p[e - 1] == 0x0D) { e -= 1 }
        return e
    }

    /// Alle Felder eines Datensatzes; `quoted` (falls übergeben) markiert
    /// Felder, die in Anführungszeichen standen.
    public func parse(_ buffer: TextBuffer, _ start: Int, _ end: Int, quoted: inout [Bool]) -> [String] {
        let p = buffer.base
        let e = Self.trimLineEnd(p, start, end)
        quoted.removeAll(keepingCapacity: true)
        if fixed {
            let f = parseFixed(buffer.string(start, e))
            quoted = [Bool](repeating: false, count: f.count)
            return f
        }
        var out: [String] = []
        var i = start
        var span = Span()
        while true {
            let next = nextField(p, i, e, &span)
            out.append(decode(buffer, span))
            quoted.append(span.quoted)
            guard let n = next else { break }
            i = n
        }
        return out
    }

    public func parse(_ buffer: TextBuffer, _ start: Int, _ end: Int) -> [String] {
        var q: [Bool] = []
        return parse(buffer, start, end, quoted: &q)
    }

    /// Nur ein Feld — für Sortier-/Filterschlüssel über Millionen Zeilen,
    /// ohne die übrigen Felder zu dekodieren.
    public func field(_ buffer: TextBuffer, _ start: Int, _ end: Int, column: Int) -> (String, Bool) {
        let p = buffer.base
        let e = Self.trimLineEnd(p, start, end)
        if fixed {
            let f = parseFixed(buffer.string(start, e))
            return (column < f.count ? f[column] : "", false)
        }
        var i = start
        var idx = 0
        var span = Span()
        while true {
            let next = nextField(p, i, e, &span)
            if idx == column { return (decode(buffer, span), span.quoted) }
            guard let n = next else { return ("", false) }
            i = n
            idx += 1
        }
    }

    /// Liest ein Feld ab `i`; liefert den Anfang des nächsten Felds oder nil,
    /// wenn dies das letzte war.
    @inline(__always)
    func nextField(_ p: UnsafePointer<UInt8>, _ i: Int, _ e: Int, _ span: inout Span) -> Int? {
        var k = i
        // Leerzeichen vor einem öffnenden Anführungszeichen tolerieren.
        while k < e && p[k] == 0x20 && !sep[0x20] { k += 1 }
        var j: Int
        if k < e && Int(p[k]) == q {
            j = k + 1
            span.start = j
            span.quoted = true
            span.escaped = false
            var closed = false
            while j < e {
                if Int(p[j]) == q {
                    if j + 1 < e && Int(p[j + 1]) == q {
                        span.escaped = true
                        j += 2
                        continue
                    }
                    closed = true
                    break
                }
                j += 1
            }
            span.end = j
            if closed { j += 1 }
            span.tailStart = j
            while j < e && !sep[Int(p[j])] { j += 1 }
            span.tailEnd = j
        } else {
            j = i
            while j < e && !sep[Int(p[j])] { j += 1 }
            span.start = i
            span.end = j
            span.tailStart = j
            span.tailEnd = j
            span.quoted = false
            span.escaped = false
        }
        if j >= e { return nil }
        j += 1 // Trenner
        if merge {
            while j < e && sep[Int(p[j])] { j += 1 }
            if j >= e { return nil }
        }
        return j
    }

    @inline(__always)
    func decode(_ buffer: TextBuffer, _ span: Span) -> String {
        var s: String
        if span.escaped {
            var bytes: [UInt8] = []
            bytes.reserveCapacity(span.end - span.start)
            var j = span.start
            let p = buffer.base
            while j < span.end {
                bytes.append(p[j])
                if Int(p[j]) == q && j + 1 < span.end && Int(p[j + 1]) == q { j += 2 } else { j += 1 }
            }
            s = String(decoding: bytes, as: UTF8.self)
        } else {
            s = buffer.string(span.start, span.end)
        }
        if span.tailEnd > span.tailStart { s += buffer.string(span.tailStart, span.tailEnd) }
        if trim { s = s.trimmingCharacters(in: .whitespaces) }
        return s
    }

    /// Feste Breite: Grenzen sind Zeichenpositionen; Felder werden getrimmt.
    func parseFixed(_ line: String) -> [String] {
        let chars = Array(line)
        var out: [String] = []
        var prev = 0
        for b in dialect.fixedBreaks.sorted() + [Int.max] {
            let lo = min(prev, chars.count)
            let hi = min(b, chars.count)
            let s = hi > lo ? String(chars[lo..<hi]) : ""
            out.append(s.trimmingCharacters(in: .whitespaces))
            prev = b
        }
        return out
    }
}

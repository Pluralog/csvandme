import CryptoKit
import Foundation

public enum GRELCategory: String, CaseIterable, Sendable {
    case text = "Text"
    case split = "Teilen & Verbinden"
    case search = "Suchen & Ersetzen"
    case number = "Zahlen"
    case date = "Datum & Zeit"
    case array = "Listen"
    case logic = "Prüfen & Steuern"
    case convert = "Umwandeln & Kodieren"
    case wikidata = "Wikidata"
}

/// Beschreibung einer Funktion für die Hilfe. `example` wird in den Tests
/// ausgewertet und muss `result` ergeben (Zahlformat: deutsch).
public struct GRELFunctionDoc: Identifiable, Sendable {
    public var id: String { name }
    public let name: String
    public let category: GRELCategory
    public let signature: String
    public let summary: String
    public let example: String
    public let result: String
    /// Nicht in OpenRefine, nur in csv|and|me.
    public let isExtension: Bool
}

struct GRELFunction {
    let minArgs: Int
    let maxArgs: Int
    let body: (GRELEvaluator, [GValue]) -> GValue
}

public enum GRELLibrary {
    public static let docs: [GRELFunctionDoc] = entries.map(\.doc)
    static let functions: [String: GRELFunction] = Dictionary(
        entries.compactMap { e in e.body.map { (e.doc.name, GRELFunction(minArgs: e.min, maxArgs: e.max, body: $0)) } },
        uniquingKeysWith: { a, _ in a })

    public static var functionNames: [String] { docs.map(\.name) }

    struct Entry {
        let doc: GRELFunctionDoc
        let min: Int, max: Int
        let body: ((GRELEvaluator, [GValue]) -> GValue)?
    }

    static func f(_ name: String, _ cat: GRELCategory, _ sig: String, _ summary: String,
                  _ example: String, _ result: String, ext: Bool = false, args: ClosedRange<Int>,
                  _ body: ((GRELEvaluator, [GValue]) -> GValue)?) -> Entry {
        Entry(doc: GRELFunctionDoc(name: name, category: cat, signature: sig, summary: summary,
                                   example: example, result: result, isExtension: ext),
              min: args.lowerBound, max: args.upperBound, body: body)
    }

    // MARK: Hilfsfunktionen

    static func str(_ ev: GRELEvaluator, _ v: GValue) -> String {
        if case .string(let s) = v { return s }
        return ev.text(v)
    }

    static func int(_ ev: GRELEvaluator, _ v: GValue) -> Int? {
        guard let d = ev.number(v), d.isFinite, abs(d) < 1e15 else { return nil }
        return Int(d)
    }

    static func err(_ m: String) -> GValue { .error(m) }

    /// Obergrenze für padLeft/padRight — ein Tippfehler wie 100000000000
    /// würde sonst in der Live-Vorschau den Speicher füllen.
    static let maxPadLength = 100_000

    /// Index bzw. Bereich auf Text oder Liste; negative Indizes zählen vom Ende.
    /// `to == nil`: einzelnes Element; `to == .null`: bis zum Ende.
    static func get(_ ev: GRELEvaluator, _ v: GValue, _ fromV: GValue, _ to: GValue?) -> GValue {
        if case .cell(let c) = v { return get(ev, c, fromV, to) }
        func norm(_ i: Int, _ n: Int) -> Int { min(max(i < 0 ? n + i : i, 0), n) }
        switch v {
        case .array(let a):
            guard let from = int(ev, fromV) else { return err("Index muss eine Zahl sein") }
            if to == nil {
                let i = from < 0 ? a.count + from : from
                return i >= 0 && i < a.count ? a[i] : .null
            }
            let lo = norm(from, a.count)
            let hi: Int
            if case .null = to! { hi = a.count } else if let t = int(ev, to!) { hi = norm(t, a.count) } else { return err("Index muss eine Zahl sein") }
            return .array(lo < hi ? Array(a[lo..<hi]) : [])
        case .null:
            return .null
        default:
            let s = Array(str(ev, v))
            guard let from = int(ev, fromV) else { return err("Index muss eine Zahl sein") }
            if to == nil {
                let i = from < 0 ? s.count + from : from
                return i >= 0 && i < s.count ? .string(String(s[i])) : .null
            }
            let lo = norm(from, s.count)
            let hi: Int
            if case .null = to! { hi = s.count } else if let t = int(ev, to!) { hi = norm(t, s.count) } else { return err("Index muss eine Zahl sein") }
            return .string(lo < hi ? String(s[lo..<hi]) : "")
        }
    }

    static func sliceArgs(_ ev: GRELEvaluator, _ a: [GValue]) -> GValue {
        get(ev, a[0], a[1], a.count > 2 ? a[2] : .null)
    }

    static func regexOrNil(_ v: GValue) -> NSRegularExpression? {
        if case .regex(let r) = v { return r }
        return nil
    }

    static func range(_ s: String) -> NSRange { NSRange(s.startIndex..., in: s) }

    static func substrings(_ s: String, _ m: NSTextCheckingResult) -> [GValue] {
        (1..<max(1, m.numberOfRanges)).map { i in
            let r = m.range(at: i)
            guard r.location != NSNotFound, let rr = Range(r, in: s) else { return .null }
            return .string(String(s[rr]))
        }
    }

    static let dateUnits = "years, months, weeks, days, hours, minutes, seconds"

    static func component(_ unit: String) -> Calendar.Component? {
        switch unit.lowercased() {
        case "year", "years": .year
        case "month", "months": .month
        case "week", "weeks": .weekOfYear
        case "day", "days": .day
        case "hour", "hours", "h": .hour
        case "minute", "minutes", "min": .minute
        case "second", "seconds", "s", "sec": .second
        default: nil
        }
    }

    static func date(_ ev: GRELEvaluator, _ v: GValue) -> Double? {
        switch v {
        case .date(let t): return t
        case .string(let s): return ev.dates.parse(s.trimmingCharacters(in: .whitespaces))
        case .cell(let c): return date(ev, c)
        default: return nil
        }
    }

    static func hex(_ d: some Sequence<UInt8>) -> String { d.map { String(format: "%02x", $0) }.joined() }

    static let entities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}",
        "auml": "ä", "ouml": "ö", "uuml": "ü", "Auml": "Ä", "Ouml": "Ö", "Uuml": "Ü", "szlig": "ß",
        "euro": "€", "copy": "©", "reg": "®", "trade": "™", "ndash": "–", "mdash": "—", "hellip": "…",
        "laquo": "«", "raquo": "»", "bdquo": "„", "ldquo": "“", "rdquo": "”", "lsquo": "‘", "rsquo": "’",
        "eacute": "é", "egrave": "è", "aacute": "á", "agrave": "à", "ccedil": "ç", "deg": "°", "sect": "§",
    ]

    static func unescapeHTML(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = ""
        var i = s.startIndex
        while i < s.endIndex {
            if s[i] == "&", let semi = s[i...].firstIndex(of: ";"), s.distance(from: i, to: semi) <= 10 {
                let name = String(s[s.index(after: i)..<semi])
                var rep: String?
                if name.hasPrefix("#x") || name.hasPrefix("#X") {
                    rep = UInt32(name.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
                } else if name.hasPrefix("#") {
                    rep = UInt32(name.dropFirst()).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
                } else {
                    rep = entities[name]
                }
                if let rep {
                    out += rep
                    i = s.index(after: semi)
                    continue
                }
            }
            out.append(s[i])
            i = s.index(after: i)
        }
        return out
    }

    // MARK: Funktionen

    static let entries: [Entry] = [
        // Text
        f("length", .text, "length(s)", "Anzahl der Zeichen eines Texts bzw. der Elemente einer Liste.",
          "\"Köln\".length()", "4", args: 1...1) { ev, a in
            if case .array(let x) = a[0] { return .number(Double(x.count)) }
            return .number(Double(str(ev, a[0]).count))
        },
        f("toUppercase", .text, "toUppercase(s)", "Großbuchstaben.", "\"Straße\".toUppercase()", "STRASSE", args: 1...1) { ev, a in
            .string(str(ev, a[0]).uppercased())
        },
        f("toLowercase", .text, "toLowercase(s)", "Kleinbuchstaben.", "\"KÖLN\".toLowercase()", "köln", args: 1...1) { ev, a in
            .string(str(ev, a[0]).lowercased())
        },
        f("toTitlecase", .text, "toTitlecase(s)", "Jedes Wort mit großem Anfangsbuchstaben, der Rest klein.",
          "\"anna MÜLLER\".toTitlecase()", "Anna Müller", args: 1...1) { ev, a in
            .string(str(ev, a[0]).capitalized(with: ev.locale))
        },
        f("trim", .text, "trim(s)", "Entfernt Leerzeichen, Tabs und Zeilenumbrüche am Anfang und Ende.",
          "\"  Bonn \".trim()", "Bonn", args: 1...1) { ev, a in
            .string(str(ev, a[0]).trimmingCharacters(in: .whitespacesAndNewlines))
        },
        f("strip", .text, "strip(s)", "Wie trim().", "\" Bonn\".strip()", "Bonn", args: 1...1) { ev, a in
            .string(str(ev, a[0]).trimmingCharacters(in: .whitespacesAndNewlines))
        },
        f("chomp", .text, "chomp(s, ende)", "Entfernt `ende`, wenn der Text damit endet.",
          "\"Bericht.pdf\".chomp(\".pdf\")", "Bericht", args: 2...2) { ev, a in
            let s = str(ev, a[0]), e = str(ev, a[1])
            return .string(!e.isEmpty && s.hasSuffix(e) ? String(s.dropLast(e.count)) : s)
        },
        f("substring", .text, "substring(s, von, bis?)",
          "Teil eines Texts ab Position `von` (0 = erstes Zeichen) bis vor `bis`; negative Werte zählen vom Ende.",
          "\"Hamburg\".substring(0, 3)", "Ham", args: 2...3) { ev, a in sliceArgs(ev, a) },
        f("slice", .text, "slice(s, von, bis?)", "Wie substring(), auch für Listen.", "\"Hamburg\".slice(-4)", "burg",
          args: 2...3) { ev, a in sliceArgs(ev, a) },
        f("get", .text, "get(s, von, bis?)", "Ein Zeichen/Element (nur `von`) oder ein Bereich. Kurzform: s[von] bzw. s[von, bis].",
          "\"Hamburg\"[0]", "H", args: 2...3) { ev, a in get(ev, a[0], a[1], a.count > 2 ? a[2] : nil) },
        f("indexOf", .text, "indexOf(s, teil)", "Position des ersten Vorkommens (0 = Anfang), -1 wenn nicht enthalten.",
          "\"a,b,c\".indexOf(\",\")", "1", args: 2...2) { ev, a in
            let s = str(ev, a[0]), t = str(ev, a[1])
            guard let r = s.range(of: t) else { return .number(-1) }
            return .number(Double(s.distance(from: s.startIndex, to: r.lowerBound)))
        },
        f("lastIndexOf", .text, "lastIndexOf(s, teil)", "Position des letzten Vorkommens, -1 wenn nicht enthalten.",
          "\"a,b,c\".lastIndexOf(\",\")", "3", args: 2...2) { ev, a in
            let s = str(ev, a[0]), t = str(ev, a[1])
            guard let r = s.range(of: t, options: .backwards) else { return .number(-1) }
            return .number(Double(s.distance(from: s.startIndex, to: r.lowerBound)))
        },
        f("replaceChars", .text, "replaceChars(s, zeichen, ersatz)",
          "Ersetzt Zeichen einzeln: das n-te Zeichen aus `zeichen` durch das n-te aus `ersatz` (fehlt es, wird gelöscht).",
          "\"Ärger\".replaceChars(\"Ää\", \"Aa\")", "Arger", args: 3...3) { ev, a in
            let from = Array(str(ev, a[1])), to = Array(str(ev, a[2]))
            var map: [Character: Character?] = [:]
            for (i, c) in from.enumerated() { map[c] = i < to.count ? to[i] : nil }
            var out = ""
            for c in str(ev, a[0]) {
                if let m = map[c] { if let m { out.append(m) } } else { out.append(c) }
            }
            return .string(out)
        },
        f("reverse", .text, "reverse(s)", "Kehrt Text oder Liste um.", "\"abc\".reverse()", "cba", args: 1...1) { ev, a in
            if case .array(let x) = a[0] { return .array(x.reversed()) }
            return .string(String(str(ev, a[0]).reversed()))
        },
        f("padLeft", .text, "padLeft(s, länge, zeichen?)", "Füllt links bis zur Länge auf (Standard: \"0\") — z. B. Postleitzahlen.",
          "\"1067\".padLeft(5)", "01067", ext: true, args: 2...3) { ev, a in
            let s = str(ev, a[0]), p = a.count > 2 ? str(ev, a[2]) : "0"
            guard let n = int(ev, a[1]), !p.isEmpty else { return err("padLeft(s, länge, zeichen)") }
            if n > maxPadLength { return err("padLeft: höchstens \(maxPadLength) Zeichen") }
            return .string(s.count >= n ? s : String(String(repeating: p, count: n - s.count).prefix(n - s.count)) + s)
        },
        f("padRight", .text, "padRight(s, länge, zeichen?)", "Füllt rechts bis zur Länge auf (Standard: Leerzeichen).",
          "\"ab\".padRight(4, \".\")", "ab..", ext: true, args: 2...3) { ev, a in
            let s = str(ev, a[0]), p = a.count > 2 ? str(ev, a[2]) : " "
            guard let n = int(ev, a[1]), !p.isEmpty else { return err("padRight(s, länge, zeichen)") }
            if n > maxPadLength { return err("padRight: höchstens \(maxPadLength) Zeichen") }
            return .string(s.count >= n ? s : s + String(String(repeating: p, count: n - s.count).prefix(n - s.count)))
        },

        // Teilen & Verbinden
        f("split", .split, "split(s, trenner, alleBehalten?)",
          "Teilt Text in eine Liste — am Text `trenner` oder an einem /regulären Ausdruck/. Leere Teile fallen weg, außer `alleBehalten` ist true.",
          "\"Köln; Bonn;;Aachen\".split(/;\\s*/)", "Köln, Bonn, Aachen", args: 2...3) { ev, a in
            let s = str(ev, a[0])
            let keep = a.count > 2 && ev.truthy(a[2])
            var parts: [String]
            if let r = regexOrNil(a[1]) {
                parts = []
                var last = s.startIndex
                for m in r.matches(in: s, range: range(s)) {
                    guard let rr = Range(m.range, in: s), !rr.isEmpty else { continue }
                    parts.append(String(s[last..<rr.lowerBound]))
                    last = rr.upperBound
                }
                parts.append(String(s[last...]))
            } else {
                let sep = str(ev, a[1])
                parts = sep.isEmpty ? s.map(String.init) : s.components(separatedBy: sep)
            }
            if !keep { parts = parts.filter { !$0.isEmpty } }
            return .array(parts.map { .string($0) })
        },
        f("splitByLengths", .split, "splitByLengths(s, n1, n2, …)", "Teilt in Stücke fester Länge.",
          "\"20240312\".splitByLengths(4, 2, 2)", "2024, 03, 12", args: 2...Int.max) { ev, a in
            var chars = Array(str(ev, a[0])[...])
            var out: [GValue] = []
            for v in a.dropFirst() {
                guard let n = int(ev, v), n >= 0 else { return err("splitByLengths braucht Längen") }
                if chars.isEmpty { break }
                out.append(.string(String(chars.prefix(n))))
                chars = Array(chars.dropFirst(n))
            }
            return .array(out)
        },
        f("partition", .split, "partition(s, teil, ohneTeil?)",
          "Teilt am ersten Vorkommen von `teil` (Text oder /Regex/) in [davor, teil, danach].",
          "\"Max Muster\".partition(\" \")[2]", "Muster", args: 2...3) { ev, a in
            partition(ev, a, last: false)
        },
        f("rpartition", .split, "rpartition(s, teil, ohneTeil?)", "Wie partition(), aber am letzten Vorkommen.",
          "\"a.b.c\".rpartition(\".\")[0]", "a.b", args: 2...3) { ev, a in
            partition(ev, a, last: true)
        },
        f("join", .split, "join(liste, trenner)", "Verbindet die Elemente einer Liste zu Text.",
          "[\"Köln\", \"Bonn\"].join(\" / \")", "Köln / Bonn", args: 2...2) { ev, a in
            guard case .array(let x) = a[0] else { return err("join braucht eine Liste") }
            return .string(x.filter { if case .null = $0 { false } else { true } }.map { ev.text($0) }.joined(separator: str(ev, a[1])))
        },
        f("ngram", .split, "ngram(s, n)", "Liste der Wortgruppen aus n aufeinanderfolgenden Wörtern.",
          "\"a b c\".ngram(2)", "a b, b c", args: 2...2) { ev, a in
            let words = str(ev, a[0]).split(whereSeparator: \.isWhitespace).map(String.init)
            guard let n = int(ev, a[1]), n > 0 else { return err("ngram braucht n > 0") }
            if words.count <= n { return .array([.string(words.joined(separator: " "))]) }
            return .array((0...(words.count - n)).map { .string(words[$0..<($0 + n)].joined(separator: " ")) })
        },

        // Suchen & Ersetzen
        f("contains", .search, "contains(s, teil)", "true, wenn der Text `teil` (Text oder /Regex/) enthält.",
          "\"Köln-Ehrenfeld\".contains(\"Köln\")", "true", args: 2...2) { ev, a in
            let s = str(ev, a[0])
            if let r = regexOrNil(a[1]) { return .bool(r.firstMatch(in: s, range: range(s)) != nil) }
            return .bool(s.contains(str(ev, a[1])))
        },
        f("startsWith", .search, "startsWith(s, anfang)", "true, wenn der Text so beginnt.",
          "\"https://x.de\".startsWith(\"https\")", "true", args: 2...2) { ev, a in
            .bool(str(ev, a[0]).hasPrefix(str(ev, a[1])))
        },
        f("endsWith", .search, "endsWith(s, ende)", "true, wenn der Text so endet.",
          "\"bild.png\".endsWith(\".png\")", "true", args: 2...2) { ev, a in
            .bool(str(ev, a[0]).hasSuffix(str(ev, a[1])))
        },
        f("replace", .search, "replace(s, suche, ersatz)",
          "Ersetzt alle Vorkommen von `suche` (Text oder /Regex/). Bei Regex stehen Gruppen als $1, $2 … im Ersatz.",
          "\"2024-03-12\".replace(/(\\d+)-(\\d+)-(\\d+)/, \"$3.$2.$1\")", "12.03.2024", args: 3...3) { ev, a in
            let s = str(ev, a[0]), rep = str(ev, a[2])
            if let r = regexOrNil(a[1]) { return .string(r.stringByReplacingMatches(in: s, range: range(s), withTemplate: rep)) }
            let find = str(ev, a[1])
            return .string(find.isEmpty ? s : s.replacingOccurrences(of: find, with: rep))
        },
        f("match", .search, "match(s, /regex/)",
          "Passt der ganze Text auf den Ausdruck, die Liste seiner Gruppen (…), sonst null.",
          "\"PLZ 50667\".match(/(\\D+) (\\d+)/)[1]", "50667", args: 2...2) { ev, a in
            let s = str(ev, a[0])
            guard let r = regexOrNil(a[1]) else { return err("match braucht einen /regulären Ausdruck/") }
            guard let m = r.firstMatch(in: s, options: [.anchored], range: range(s)), m.range.length == (s as NSString).length else {
                return .null
            }
            return .array(substrings(s, m))
        },
        f("find", .search, "find(s, teil)", "Liste aller Treffer von `teil` (Text oder /Regex/).",
          "\"Tel. 0221 123, 0228 456\".find(/\\d{4}/).join(\"+\")", "0221+0228", args: 2...2) { ev, a in
            let s = str(ev, a[0])
            if let r = regexOrNil(a[1]) {
                return .array(r.matches(in: s, range: range(s)).compactMap { Range($0.range, in: s).map { .string(String(s[$0])) } })
            }
            let t = str(ev, a[1])
            guard !t.isEmpty else { return .array([]) }
            return .array(Array(repeating: GValue.string(t), count: s.components(separatedBy: t).count - 1))
        },
        f("fingerprint", .search, "fingerprint(s)",
          "Vergleichsschlüssel wie in OpenRefine: klein, ohne Akzente und Satzzeichen, Wörter sortiert — „Müller, Anna“ = „anna MÜLLER“.",
          "\"Müller, Anna\".fingerprint()", "anna muller", args: 1...1) { ev, a in
            .string(TextKeys.fingerprint(str(ev, a[0])))
        },
        f("ngramFingerprint", .search, "ngramFingerprint(s, n?)",
          "Schlüssel aus Zeichengruppen (Standard n = 2) — findet auch Varianten ohne Leerzeichen.",
          "\"ab-c\".ngramFingerprint(2)", "abbc", args: 1...2) { ev, a in
            .string(TextKeys.ngramFingerprint(str(ev, a[0]), a.count > 1 ? int(ev, a[1]) ?? 2 : 2))
        },
        f("phonetic", .search, "phonetic(s, verfahren)",
          "Lautschlüssel: \"cologne\" (Kölner Phonetik, für Deutsch) oder \"soundex\".",
          "\"Meier\".phonetic(\"cologne\") == \"Mayr\".phonetic(\"cologne\")", "true", args: 2...2) { ev, a in
            switch str(ev, a[1]).lowercased() {
            case "cologne", "koelner", "kölner": return .string(TextKeys.cologne(str(ev, a[0])))
            case "soundex": return .string(TextKeys.soundex(str(ev, a[0])))
            default: return err("phonetic: Verfahren \"cologne\" oder \"soundex\"")
            }
        },

        // Zahlen
        f("toNumber", .number, "toNumber(s)",
          "Text als Zahl — im Zahlformat der Datei (deutsch: 1.234,56), ein Punkt als Dezimalzeichen geht auch.",
          "\"1.234,5\".toNumber() * 2", "2469", args: 1...1) { ev, a in
            if case .number = a[0] { return a[0] }
            return ev.number(a[0]).map { .number($0) } ?? err("„\(str(ev, a[0]))“ ist keine Zahl")
        },
        f("round", .number, "round(n, stellen?)", "Rundet kaufmännisch; mit `stellen` auf Nachkommastellen (Erweiterung).",
          "round(2.345, 2)", "2,35", args: 1...2) { ev, a in
            guard let x = ev.number(a[0]) else { return err("round braucht eine Zahl") }
            let digits = a.count > 1 ? int(ev, a[1]) ?? 0 : 0
            // dezimal runden: 2.345 ist binär 2.34499… und ergäbe sonst 2.34
            var d = Decimal(string: ev.plainNumbers.format(x)) ?? Decimal(x)
            var r = Decimal()
            NSDecimalRound(&r, &d, digits, .plain)
            return .number(NSDecimalNumber(decimal: r).doubleValue)
        },
        f("floor", .number, "floor(n)", "Abrunden.", "floor(2.7)", "2", args: 1...1) { ev, a in
            ev.number(a[0]).map { .number($0.rounded(.down)) } ?? err("floor braucht eine Zahl")
        },
        f("ceil", .number, "ceil(n)", "Aufrunden.", "ceil(2.1)", "3", args: 1...1) { ev, a in
            ev.number(a[0]).map { .number($0.rounded(.up)) } ?? err("ceil braucht eine Zahl")
        },
        f("abs", .number, "abs(n)", "Betrag.", "abs(-4)", "4", args: 1...1) { ev, a in
            ev.number(a[0]).map { .number(Swift.abs($0)) } ?? err("abs braucht eine Zahl")
        },
        f("min", .number, "min(a, b)", "Kleinere Zahl.", "min(3, 7)", "3", args: 2...2) { ev, a in
            guard let x = ev.number(a[0]), let y = ev.number(a[1]) else { return err("min braucht Zahlen") }
            return .number(Swift.min(x, y))
        },
        f("max", .number, "max(a, b)", "Größere Zahl.", "max(3, 7)", "7", args: 2...2) { ev, a in
            guard let x = ev.number(a[0]), let y = ev.number(a[1]) else { return err("max braucht Zahlen") }
            return .number(Swift.max(x, y))
        },
        f("mod", .number, "mod(a, b)", "Rest der Division (wie a % b).", "mod(17, 5)", "2", args: 2...2) { ev, a in
            guard let x = ev.number(a[0]), let y = ev.number(a[1]), y != 0 else { return err("mod braucht Zahlen, b ≠ 0") }
            return .number(x.truncatingRemainder(dividingBy: y))
        },
        f("pow", .number, "pow(a, b)", "a hoch b.", "pow(2, 10)", "1024", args: 2...2) { ev, a in
            guard let x = ev.number(a[0]), let y = ev.number(a[1]) else { return err("pow braucht Zahlen") }
            return .number(Foundation.pow(x, y))
        },
        f("exp", .number, "exp(n)", "e hoch n.", "round(exp(1), 3)", "2,718", args: 1...1) { ev, a in
            ev.number(a[0]).map { .number(Foundation.exp($0)) } ?? err("exp braucht eine Zahl")
        },
        f("ln", .number, "ln(n)", "Natürlicher Logarithmus.", "round(ln(10), 2)", "2,3", args: 1...1) { ev, a in
            ev.number(a[0]).map { .number(Foundation.log($0)) } ?? err("ln braucht eine Zahl")
        },
        f("log", .number, "log(n)", "Zehnerlogarithmus.", "log(1000)", "3", args: 1...1) { ev, a in
            ev.number(a[0]).map { .number(Foundation.log10($0)) } ?? err("log braucht eine Zahl")
        },
        f("sum", .number, "sum(liste)", "Summe der Zahlen einer Liste.", "sum(\"1;2;3,5\".split(\";\"))", "6,5",
          ext: true, args: 1...1) { ev, a in
            guard case .array(let x) = a[0] else { return err("sum braucht eine Liste") }
            var t = 0.0
            for v in x { guard let d = ev.number(v) else { return err("sum: „\(ev.text(v))“ ist keine Zahl") }; t += d }
            return .number(t)
        },
        f("randomNumber", .number, "randomNumber(von, bis)", "Zufällige ganze Zahl von … bis (einschließlich).",
          "randomNumber(5, 5)", "5", args: 2...2) { ev, a in
            guard let lo = int(ev, a[0]), let hi = int(ev, a[1]), lo <= hi else { return err("randomNumber(von, bis)") }
            return .number(Double(Int.random(in: lo...hi)))
        },
        f("formatNumber", .number, "formatNumber(n, stellen, sprache?)",
          "Zahl als Text mit festen Nachkommastellen und Tausenderpunkten; Sprache \"de\" (Standard) oder \"en\".",
          "formatNumber(1234.5, 2)", "1.234,50", ext: true, args: 2...3) { ev, a in
            guard let x = ev.number(a[0]), let d = int(ev, a[1]) else { return err("formatNumber(n, stellen)") }
            guard (0...20).contains(d) else { return err("formatNumber: 0 bis 20 Nachkommastellen") }
            let en = a.count > 2 && str(ev, a[2]).lowercased().hasPrefix("en")
            return .string(ev.numberFormatter(digits: d, english: en).string(from: NSNumber(value: x)) ?? "")
        },

        // Datum & Zeit
        f("toDate", .date, "toDate(s, format?, …)",
          "Text als Datum. Ohne Format werden 2024-03-12, 12.03.2024, 12/03/2024 und Zeitangaben erkannt; sonst Formate wie \"dd.MM.yyyy\" (mehrere möglich).",
          "\"12.3.2024\".toDate().toString(\"yyyy-MM-dd\")", "2024-03-12", args: 1...Int.max) { ev, a in
            if case .date = a[0] { return a[0] }
            let s = str(ev, a[0]).trimmingCharacters(in: .whitespaces)
            var formats = Array(a.dropFirst())
            var parser = ev.dates
            if case .bool(let monthFirst)? = formats.first {
                parser = DateParser(localeIdentifier: monthFirst ? "en_US" : "de_DE")
                formats.removeFirst()
            }
            if formats.isEmpty {
                return parser.parse(s).map { .date($0) } ?? err("„\(s)“ ist kein Datum")
            }
            for fv in formats {
                let pattern = str(ev, fv)
                for posix in [false, true] {
                    if let d = ev.formatter(pattern, posix: posix).date(from: s) { return .date(d.timeIntervalSince1970) }
                }
            }
            return err("„\(s)“ passt zu keinem der Formate")
        },
        f("now", .date, "now()", "Aktuelles Datum und Uhrzeit.", "now() > \"2020-01-01\".toDate()", "true", args: 0...0) { _, _ in
            .date((Date().timeIntervalSince1970 + Double(TimeZone.current.secondsFromGMT())).rounded(.down))
        },
        f("datePart", .date, "datePart(d, teil)",
          "Teil eines Datums: \"years\", \"months\", \"weeks\", \"days\", \"weekday\" (Name), \"hours\", \"minutes\", \"seconds\".",
          "\"2024-03-12\".toDate().datePart(\"weekday\")", "Dienstag", args: 2...2) { ev, a in
            guard let t = date(ev, a[0]) else { return err("datePart braucht ein Datum") }
            let d = Date(timeIntervalSince1970: t)
            let unit = str(ev, a[1]).lowercased()
            if unit == "weekday" { return .string(ev.formatter("EEEE").string(from: d)) }
            guard let c = component(unit) else { return err("datePart: Teil \(dateUnits) oder weekday") }
            return .number(Double(ev.calendar.component(c, from: d)))
        },
        f("diff", .date, "diff(d1, d2, einheit)", "d1 minus d2 in der Einheit (\(dateUnits)).",
          "diff(\"2024-12-24\".toDate(), \"2024-12-01\".toDate(), \"days\")", "23", args: 3...3) { ev, a in
            guard let x = date(ev, a[0]), let y = date(ev, a[1]) else { return err("diff braucht zwei Datumswerte") }
            guard let c = component(str(ev, a[2])) else { return err("diff: Einheit \(dateUnits)") }
            let comps = ev.calendar.dateComponents([c], from: Date(timeIntervalSince1970: y), to: Date(timeIntervalSince1970: x))
            return .number(Double(comps.value(for: c) ?? 0))
        },
        f("inc", .date, "inc(d, n, einheit)", "Datum um n Einheiten (\(dateUnits)) verschieben.",
          "inc(\"2024-01-31\".toDate(), 1, \"months\").toString(\"dd.MM.yyyy\")", "29.02.2024", args: 3...3) { ev, a in
            guard let t = date(ev, a[0]), let n = int(ev, a[1]) else { return err("inc(datum, zahl, einheit)") }
            guard let c = component(str(ev, a[2])) else { return err("inc: Einheit \(dateUnits)") }
            guard let d = ev.calendar.date(byAdding: c, value: n, to: Date(timeIntervalSince1970: t)) else { return err("inc: ungültig") }
            return .date(d.timeIntervalSince1970)
        },

        // Listen
        f("sort", .array, "sort(liste)", "Sortiert eine Liste (Zahlen nach Wert, Text alphabetisch).",
          "[3, 1, 2].sort().join(\",\")", "1,2,3", args: 1...1) { ev, a in
            guard case .array(let x) = a[0] else { return err("sort braucht eine Liste") }
            return .array(x.sorted { (ev.compare($0, $1) ?? 0) < 0 })
        },
        f("uniques", .array, "uniques(liste)", "Liste ohne doppelte Elemente (erste bleiben).",
          "[\"a\", \"b\", \"a\"].uniques().join(\",\")", "a,b", args: 1...1) { ev, a in
            guard case .array(let x) = a[0] else { return err("uniques braucht eine Liste") }
            var seen = Set<String>()
            return .array(x.filter { seen.insert($0.typeName + "|" + ev.text($0)).inserted })
        },
        f("inArray", .array, "inArray(liste, wert)", "true, wenn der Wert in der Liste vorkommt.",
          "inArray([\"Köln\", \"Bonn\"], \"Bonn\")", "true", args: 2...2) { ev, a in
            guard case .array(let x) = a[0] else { return err("inArray braucht eine Liste") }
            return .bool(x.contains { ev.compare($0, a[1]) == 0 })
        },

        // Prüfen & Steuern (Auswertung im Evaluator)
        f("if", .logic, "if(bedingung, dann, sonst)", "Wählt je nach Bedingung einen von zwei Werten.",
          "if(\"\".length() == 0, \"leer\", \"voll\")", "leer", args: 3...3, nil),
        f("with", .logic, "with(ausdruck, name, ergebnis)", "Speichert einen Zwischenwert unter `name`.",
          "with(\"a-b\".split(\"-\"), t, t[1] + t[0])", "ba", args: 3...3, nil),
        f("forEach", .logic, "forEach(liste, name, ausdruck)", "Wendet den Ausdruck auf jedes Element an.",
          "forEach(\"a, b\".split(\",\"), x, x.trim().toUppercase()).join(\"|\")", "A|B", args: 3...3, nil),
        f("forEachIndex", .logic, "forEachIndex(liste, i, name, ausdruck)", "Wie forEach, mit Position i (ab 0).",
          "forEachIndex([\"a\", \"b\"], i, x, i + x).join(\",\")", "0a,1b", args: 4...4, nil),
        f("forRange", .logic, "forRange(von, bis, schritt, name, ausdruck)", "Wiederholt für Zahlen von … bis vor `bis`.",
          "forRange(1, 4, 1, n, n * n).join(\",\")", "1,4,9", args: 5...5, nil),
        f("filter", .logic, "filter(liste, name, bedingung)", "Behält nur die Elemente, für die die Bedingung gilt.",
          "filter([1, 5, 9], x, x > 3).join(\",\")", "5,9", args: 3...3, nil),
        f("isBlank", .logic, "isBlank(x)", "true bei null oder leerem/nur Leerzeichen enthaltendem Text.",
          "isBlank(\"  \")", "true", args: 1...1) { ev, a in
            switch a[0] {
            case .null: .bool(true)
            case .string(let s): .bool(s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            default: .bool(false)
            }
        },
        f("isNonBlank", .logic, "isNonBlank(x)", "Gegenteil von isBlank.", "isNonBlank(\"x\")", "true", args: 1...1) { ev, a in
            switch a[0] {
            case .null: .bool(false)
            case .string(let s): .bool(!s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            default: .bool(true)
            }
        },
        f("isEmptyString", .logic, "isEmptyString(x)", "true bei genau \"\".", "isEmptyString(\"\")", "true", args: 1...1) { _, a in
            if case .string(let s) = a[0] { return .bool(s.isEmpty) }
            return .bool(false)
        },
        f("isNull", .logic, "isNull(x)", "true bei null (z. B. kein Treffer bei match).", "isNull(\"x\".match(/\\d/))", "true",
          args: 1...1) { _, a in
            if case .null = a[0] { return .bool(true) }
            return .bool(false)
        },
        f("isNotNull", .logic, "isNotNull(x)", "Gegenteil von isNull.", "isNotNull(\"x\")", "true", args: 1...1) { _, a in
            if case .null = a[0] { return .bool(false) }
            return .bool(true)
        },
        f("isNumeric", .logic, "isNumeric(x)", "true, wenn x eine Zahl ist oder sich als Zahl lesen lässt.",
          "isNumeric(\"12,5\")", "true", args: 1...1) { ev, a in
            if case .null = a[0] { return .bool(false) }
            return .bool(ev.number(a[0]) != nil)
        },
        f("isError", .logic, "isError(ausdruck)", "true, wenn der Ausdruck einen Fehler ergibt.",
          "isError(\"abc\".toNumber())", "true", args: 1...1, nil),
        f("coalesce", .logic, "coalesce(a, b, …)", "Erster Wert, der nicht leer, null oder ein Fehler ist.",
          "coalesce(\"\", \"Ersatz\")", "Ersatz", args: 1...Int.max, nil),
        f("type", .logic, "type(x)", "Typ des Werts: string, number, boolean, date, array, null.",
          "type(\"5\".toNumber())", "number", args: 1...1) { _, a in .string(a[0].typeName) },

        // Umwandeln & Kodieren
        f("toString", .convert, "toString(x, format?)",
          "Als Text. Datum mit Format (z. B. \"dd.MM.yyyy\", \"EEEE, d. MMMM yyyy\"); Zahlen immer mit Punkt.",
          "\"2024-03-12\".toDate().toString(\"d. MMMM yyyy\")", "12. März 2024", args: 1...2) { ev, a in
            switch a[0] {
            case .date(let t):
                let f = a.count > 1 ? ev.formatter(str(ev, a[1])) : nil
                return .string(f?.string(from: Date(timeIntervalSince1970: t)) ?? ev.dateText(t))
            case .number(let d): return .string(ev.plainNumbers.format(d))
            case .array(let x): return .string("[" + x.map { ev.text($0) }.joined(separator: ", ") + "]")
            default: return .string(str(ev, a[0]))
            }
        },
        f("escape", .convert, "escape(s, art)", "Maskieren für \"html\", \"xml\", \"csv\", \"url\" oder \"javascript\".",
          "\"a & b\".escape(\"html\")", "a &amp; b", args: 2...2) { ev, a in
            let s = str(ev, a[0])
            switch str(ev, a[1]).lowercased() {
            case "html", "xml":
                return .string(s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                    .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
                    .replacingOccurrences(of: "'", with: "&#39;"))
            case "csv":
                guard s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return .string(s) }
                return .string("\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"")
            case "url":
                var allowed = CharacterSet.alphanumerics
                allowed.insert(charactersIn: "-._*")
                return .string((s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s).replacingOccurrences(of: "%20", with: "+"))
            case "javascript":
                return .string(s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
                    .replacingOccurrences(of: "'", with: "\\'").replacingOccurrences(of: "\n", with: "\\n")
                    .replacingOccurrences(of: "\t", with: "\\t"))
            default: return err("escape: Art html, xml, csv, url oder javascript")
            }
        },
        f("unescape", .convert, "unescape(s, art)", "Rückgängig machen von escape — z. B. HTML-Entities wie &amp;auml; auflösen.",
          "\"M&uuml;ller &amp; Co\".unescape(\"html\")", "Müller & Co", args: 2...2) { ev, a in
            let s = str(ev, a[0])
            switch str(ev, a[1]).lowercased() {
            case "html", "xml": return .string(unescapeHTML(s))
            case "csv":
                guard s.hasPrefix("\""), s.hasSuffix("\""), s.count >= 2 else { return .string(s) }
                return .string(String(s.dropFirst().dropLast()).replacingOccurrences(of: "\"\"", with: "\""))
            case "url": return .string(s.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? s)
            case "javascript":
                return .string(s.replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\t", with: "\t")
                    .replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\'", with: "'")
                    .replacingOccurrences(of: "\\\\", with: "\\"))
            default: return err("unescape: Art html, xml, csv, url oder javascript")
            }
        },
        f("md5", .convert, "md5(s)", "MD5-Prüfsumme (hex).", "md5(\"a\").substring(0, 8)", "0cc175b9", args: 1...1) { ev, a in
            .string(hex(Insecure.MD5.hash(data: Data(str(ev, a[0]).utf8))))
        },
        f("sha1", .convert, "sha1(s)", "SHA-1-Prüfsumme (hex).", "sha1(\"a\").substring(0, 8)", "86f7e437", args: 1...1) { ev, a in
            .string(hex(Insecure.SHA1.hash(data: Data(str(ev, a[0]).utf8))))
        },
        f("unicode", .convert, "unicode(s)", "Liste der Unicode-Nummern der Zeichen.", "unicode(\"Ä\").join(\",\")", "196",
          args: 1...1) { ev, a in
            .array(str(ev, a[0]).unicodeScalars.map { .number(Double($0.value)) })
        },

        // MARK: Wikidata (Erweiterungen)

        f("wdIds", .wikidata, "wdIds(s)", "QIDs einer Wikidata-Zelle als Liste (bestätigte Werte); bei normalem Text die enthaltenen QIDs.",
          "wdIds('{\"wd\":1,\"s\":\"m\",\"m\":[{\"id\":\"Q64\",\"l\":\"Berlin\"},{\"id\":\"Q1055\",\"l\":\"Hamburg\"}]}').join(\", \")",
          "Q64, Q1055", ext: true, args: 1...1) { ev, a in
            let s = str(ev, a[0])
            let ids = WDCell.parse(s)?.ids ?? WDIDs.items(in: s)
            return .array(ids.map { .string($0) })
        },
        f("wdLabels", .wikidata, "wdLabels(s)", "Labels bzw. Werte einer Wikidata-Zelle als Liste.",
          "wdLabels('{\"wd\":1,\"s\":\"m\",\"m\":[{\"id\":\"Q64\",\"l\":\"Berlin\"},{\"id\":\"Q1055\",\"l\":\"Hamburg\"}]}').join(\"; \")",
          "Berlin; Hamburg", ext: true, args: 1...1) { ev, a in
            guard let c = WDCell.parse(str(ev, a[0])) else { return .array([]) }
            return .array(c.values.map { .string($0.displayText) })
        },
        f("wdStatus", .wikidata, "wdStatus(s)",
          "Status einer Wikidata-Zelle: `m` bestätigt, `c` Kandidaten, `n` kein Treffer, `new` neues Item, `e` nicht abgefragt; leer bei normalem Text.",
          "wdStatus('{\"wd\":1,\"q\":\"Frankfurt\",\"s\":\"c\"}')", "c", ext: true, args: 1...1) { ev, a in
            .string(WDCell.parse(str(ev, a[0]))?.status.rawValue ?? "")
        },
        f("wdQualifier", .wikidata, "wdQualifier(s, property)", "Werte eines Qualifikators (z. B. P580 Startzeitpunkt) über alle Werte der Zelle als Liste.",
          "wdQualifier('{\"wd\":1,\"p\":\"P31\",\"s\":\"m\",\"m\":[{\"id\":\"Q133442\",\"l\":\"Stadtstaat\",\"q\":{\"P580\":[{\"t\":\"+1990-10-03T00:00:00Z/11\"}]}}]}', \"P580\").join(\", \")",
          "03.10.1990", ext: true, args: 2...2) { ev, a in
            guard let c = WDCell.parse(str(ev, a[0])) else { return .array([]) }
            let p = str(ev, a[1]).uppercased()
            return .array(c.values.flatMap { v in
                v.qualifiers.filter { $0.property == p }.flatMap { $0.values.map { GValue.string($0.displayText) } }
            })
        },
        f("wdValue", .wikidata, "wdValue(qid, label?)", "Erzeugt eine bestätigte Wikidata-Zelle aus einer QID (z. B. aus einer ID-Spalte).",
          "wdValue(\"Q64\", \"Berlin\")", "{\"wd\":1,\"s\":\"m\",\"m\":[{\"id\":\"Q64\",\"l\":\"Berlin\"}]}",
          ext: true, args: 1...2) { ev, a in
            let id = str(ev, a[0]).trimmingCharacters(in: .whitespaces).uppercased()
            guard WDIDs.isItemID(id) || WDIDs.isPropertyID(id) else { return err("„\(id)“ ist keine QID") }
            let label = a.count > 1 ? str(ev, a[1]) : nil
            return .string(WDCell(status: .matched, values: [.item(id, label?.isEmpty == true ? nil : label)]).encoded())
        },
    ]

    static func partition(_ ev: GRELEvaluator, _ a: [GValue], last: Bool) -> GValue {
        let s = str(ev, a[0])
        let omit = a.count > 2 && ev.truthy(a[2])
        var r: Range<String.Index>?
        if let re = regexOrNil(a[1]) {
            let ms = re.matches(in: s, range: range(s))
            r = (last ? ms.last : ms.first).flatMap { Range($0.range, in: s) }
        } else {
            r = s.range(of: str(ev, a[1]), options: last ? .backwards : [])
        }
        guard let r else { return .array(omit ? [.string(s), .string("")] : [.string(s), .string(""), .string("")]) }
        let parts = [String(s[..<r.lowerBound]), String(s[r]), String(s[r.upperBound...])]
        return .array((omit ? [parts[0], parts[2]] : parts).map { .string($0) })
    }
}

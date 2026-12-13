import CryptoKit
import Foundation

public enum GRELCategory: String, CaseIterable, Sendable {
    case text, split, search, number, date, array, logic, convert, wikidata

    /// Localized title for the help.
    public var title: String {
        switch self {
        case .text: String(localized: "Text")
        case .split: String(localized: "Split & Join")
        case .search: String(localized: "Find & Replace")
        case .number: String(localized: "Numbers")
        case .date: String(localized: "Date & Time")
        case .array: String(localized: "Lists")
        case .logic: String(localized: "Test & Control")
        case .convert: String(localized: "Convert & Encode")
        case .wikidata: String(localized: "Wikidata")
        }
    }
}

/// Description of a function for the help. `example` is evaluated in the tests and must yield
/// `result` with an en_US file locale; the German examples (`GRELLibrary.germanExamples`) with de_DE,
/// the French ones with fr_FR, the Spanish ones with es_ES.
public struct GRELFunctionDoc: Identifiable, Sendable {
    public var id: String { name }
    public let name: String
    public let category: GRELCategory
    public let signature: String
    public let summary: String
    public let example: String
    public let result: String
    /// Not in OpenRefine, CSVandMe only.
    public let isExtension: Bool

    /// Signature/description in the UI language (English source, the others from
    /// `GRELLibrary.germanDocs`, `frenchDocs`, `spanishDocs`).
    public var localizedSignature: String { GRELLibrary.localizedDocs[name]?.signature ?? signature }
    public var localizedSummary: String { GRELLibrary.localizedDocs[name]?.summary ?? summary }
    public var localizedExample: String { GRELLibrary.localizedExamples[name]?.example ?? example }
    public var localizedResult: String { GRELLibrary.localizedExamples[name]?.result ?? result }
}

struct GRELFunction {
    let minArgs: Int
    let maxArgs: Int
    let body: (GRELEvaluator, [GValue]) -> GValue
}

public enum GRELLibrary {
    public static let docs: [GRELFunctionDoc] = entries.map(\.doc)

    /// Translated signatures/descriptions for the UI language (empty for English, the source).
    static var localizedDocs: [String: (signature: String, summary: String)] {
        switch UILanguage.current {
        case .en: [:]
        case .de: germanDocs
        case .fr: frenchDocs
        case .es: spanishDocs
        }
    }

    /// Examples in the UI language — with its names and number format.
    public static var localizedExamples: [String: (example: String, result: String)] {
        examples(for: UILanguage.current)
    }

    /// Examples per language; English is the source (`docs`). Tested with the matching locale.
    public static func examples(for language: UILanguage.Language) -> [String: (example: String, result: String)] {
        switch language {
        case .en: Dictionary(uniqueKeysWithValues: docs.map { ($0.name, ($0.example, $0.result)) })
        case .de: germanExamples
        case .fr: frenchExamples
        case .es: spanishExamples
        }
    }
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

    /// Upper limit for padLeft/padRight — a typo like 100000000000 would otherwise fill the memory
    /// in the live preview.
    static let maxPadLength = 100_000

    /// Index or range on text or a list; negative indices count from the end. `to == nil`: single
    /// element; `to == .null`: up to the end.
    static func get(_ ev: GRELEvaluator, _ v: GValue, _ fromV: GValue, _ to: GValue?) -> GValue {
        if case .cell(let c) = v { return get(ev, c, fromV, to) }
        func norm(_ i: Int, _ n: Int) -> Int { min(max(i < 0 ? n + i : i, 0), n) }
        switch v {
        case .array(let a):
            guard let from = int(ev, fromV) else { return err(String(localized: "Index must be a number")) }
            if to == nil {
                let i = from < 0 ? a.count + from : from
                return i >= 0 && i < a.count ? a[i] : .null
            }
            let lo = norm(from, a.count)
            let hi: Int
            if case .null = to! { hi = a.count } else if let t = int(ev, to!) { hi = norm(t, a.count) } else { return err(String(localized: "Index must be a number")) }
            return .array(lo < hi ? Array(a[lo..<hi]) : [])
        case .null:
            return .null
        default:
            let s = Array(str(ev, v))
            guard let from = int(ev, fromV) else { return err(String(localized: "Index must be a number")) }
            if to == nil {
                let i = from < 0 ? s.count + from : from
                return i >= 0 && i < s.count ? .string(String(s[i])) : .null
            }
            let lo = norm(from, s.count)
            let hi: Int
            if case .null = to! { hi = s.count } else if let t = int(ev, to!) { hi = norm(t, s.count) } else { return err(String(localized: "Index must be a number")) }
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
                    rep = HTMLEntities.named[name]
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
        f("length", .text, "length(s)", "Number of characters of a text or of elements of a list.",
          "\"London\".length()", "6", args: 1...1) { ev, a in
            if case .array(let x) = a[0] { return .number(Double(x.count)) }
            return .number(Double(str(ev, a[0]).count))
        },
        f("toUppercase", .text, "toUppercase(s)", "Uppercase.", "\"Main Street\".toUppercase()", "MAIN STREET", args: 1...1) { ev, a in
            .string(str(ev, a[0]).uppercased())
        },
        f("toLowercase", .text, "toLowercase(s)", "Lowercase.", "\"LONDON\".toLowercase()", "london", args: 1...1) { ev, a in
            .string(str(ev, a[0]).lowercased())
        },
        f("toTitlecase", .text, "toTitlecase(s)", "Every word with a capital first letter, the rest lowercase.",
          "\"anna SMITH\".toTitlecase()", "Anna Smith", args: 1...1) { ev, a in
            .string(str(ev, a[0]).capitalized(with: ev.locale))
        },
        f("trim", .text, "trim(s)", "Removes spaces, tabs and line breaks at the start and end.",
          "\"  Leeds \".trim()", "Leeds", args: 1...1) { ev, a in
            .string(str(ev, a[0]).trimmingCharacters(in: .whitespacesAndNewlines))
        },
        f("strip", .text, "strip(s)", "Like trim().", "\" Leeds\".strip()", "Leeds", args: 1...1) { ev, a in
            .string(str(ev, a[0]).trimmingCharacters(in: .whitespacesAndNewlines))
        },
        f("chomp", .text, "chomp(s, end)", "Removes `end` if the text ends with it.",
          "\"report.pdf\".chomp(\".pdf\")", "report", args: 2...2) { ev, a in
            let s = str(ev, a[0]), e = str(ev, a[1])
            return .string(!e.isEmpty && s.hasSuffix(e) ? String(s.dropLast(e.count)) : s)
        },
        f("substring", .text, "substring(s, from, to?)",
          "Part of a text from position `from` (0 = first character) up to before `to`; negative values count from the end.",
          "\"Manchester\".substring(0, 3)", "Man", args: 2...3) { ev, a in sliceArgs(ev, a) },
        f("slice", .text, "slice(s, from, to?)", "Like substring(), also for lists.", "\"Manchester\".slice(-6)", "hester",
          args: 2...3) { ev, a in sliceArgs(ev, a) },
        f("get", .text, "get(s, from, to?)", "One character/element (only `from`) or a range. Short form: s[from] or s[from, to].",
          "\"Manchester\"[0]", "M", args: 2...3) { ev, a in get(ev, a[0], a[1], a.count > 2 ? a[2] : nil) },
        f("indexOf", .text, "indexOf(s, part)", "Position of the first occurrence (0 = start), -1 if not contained.",
          "\"a,b,c\".indexOf(\",\")", "1", args: 2...2) { ev, a in
            let s = str(ev, a[0]), t = str(ev, a[1])
            guard let r = s.range(of: t) else { return .number(-1) }
            return .number(Double(s.distance(from: s.startIndex, to: r.lowerBound)))
        },
        f("lastIndexOf", .text, "lastIndexOf(s, part)", "Position of the last occurrence, -1 if not contained.",
          "\"a,b,c\".lastIndexOf(\",\")", "3", args: 2...2) { ev, a in
            let s = str(ev, a[0]), t = str(ev, a[1])
            guard let r = s.range(of: t, options: .backwards) else { return .number(-1) }
            return .number(Double(s.distance(from: s.startIndex, to: r.lowerBound)))
        },
        f("replaceChars", .text, "replaceChars(s, chars, replacement)",
          "Replaces characters one by one: the n-th character of `chars` by the n-th of `replacement` (if missing, it is deleted).",
          "\"café\".replaceChars(\"é\", \"e\")", "cafe", args: 3...3) { ev, a in
            let from = Array(str(ev, a[1])), to = Array(str(ev, a[2]))
            var map: [Character: Character?] = [:]
            for (i, c) in from.enumerated() { map[c] = i < to.count ? to[i] : nil }
            var out = ""
            for c in str(ev, a[0]) {
                if let m = map[c] { if let m { out.append(m) } } else { out.append(c) }
            }
            return .string(out)
        },
        f("reverse", .text, "reverse(s)", "Reverses text or list.", "\"abc\".reverse()", "cba", args: 1...1) { ev, a in
            if case .array(let x) = a[0] { return .array(x.reversed()) }
            return .string(String(str(ev, a[0]).reversed()))
        },
        f("fixMojibake", .text, "fixMojibake(s)",
          "Repairs text whose UTF-8 was read as Windows-1252 (“cafÃ©” → “café”); other text stays unchanged.",
          "\"cafÃ©\".fixMojibake()", "café", ext: true, args: 1...1) { ev, a in
            .string(TextRepair.fixMojibake(str(ev, a[0])))
        },
        f("cleanInvisible", .text, "cleanInvisible(s)",
          "Removes invisible characters (zero-width space, soft hyphen, BOM, direction marks); non-breaking and other special spaces become normal spaces.",
          "\"New\\u00A0York\\u200B\".cleanInvisible()", "New York", ext: true, args: 1...1) { ev, a in
            .string(TextRepair.cleanInvisible(str(ev, a[0])))
        },
        f("padLeft", .text, "padLeft(s, length, char?)", "Pads on the left up to the length (default: \"0\") — e.g. postal codes.",
          "\"2134\".padLeft(5)", "02134", ext: true, args: 2...3) { ev, a in
            let s = str(ev, a[0]), p = a.count > 2 ? str(ev, a[2]) : "0"
            guard let n = int(ev, a[1]), !p.isEmpty else { return err(String(localized: "padLeft(s, length, char)")) }
            if n > maxPadLength { return err(String(localized: "padLeft: at most \(maxPadLength) characters")) }
            return .string(s.count >= n ? s : String(String(repeating: p, count: n - s.count).prefix(n - s.count)) + s)
        },
        f("padRight", .text, "padRight(s, length, char?)", "Pads on the right up to the length (default: space).",
          "\"ab\".padRight(4, \".\")", "ab..", ext: true, args: 2...3) { ev, a in
            let s = str(ev, a[0]), p = a.count > 2 ? str(ev, a[2]) : " "
            guard let n = int(ev, a[1]), !p.isEmpty else { return err(String(localized: "padRight(s, length, char)")) }
            if n > maxPadLength { return err(String(localized: "padRight: at most \(maxPadLength) characters")) }
            return .string(s.count >= n ? s : s + String(String(repeating: p, count: n - s.count).prefix(n - s.count)))
        },

        // Teilen & Verbinden
        f("split", .split, "split(s, separator, keepAll?)",
          "Splits text into a list — at the text `separator` or at a /regular expression/. Empty parts are dropped unless `keepAll` is true.",
          "\"York; Leeds;;Bath\".split(/;\\s*/)", "York, Leeds, Bath", args: 2...3) { ev, a in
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
        f("splitByLengths", .split, "splitByLengths(s, n1, n2, …)", "Splits into pieces of fixed length.",
          "\"20240312\".splitByLengths(4, 2, 2)", "2024, 03, 12", args: 2...Int.max) { ev, a in
            var chars = Array(str(ev, a[0])[...])
            var out: [GValue] = []
            for v in a.dropFirst() {
                guard let n = int(ev, v), n >= 0 else { return err(String(localized: "splitByLengths needs lengths")) }
                if chars.isEmpty { break }
                out.append(.string(String(chars.prefix(n))))
                chars = Array(chars.dropFirst(n))
            }
            return .array(out)
        },
        f("partition", .split, "partition(s, part, omitPart?)",
          "Splits at the first occurrence of `part` (text or /regex/) into [before, part, after].",
          "\"John Smith\".partition(\" \")[2]", "Smith", args: 2...3) { ev, a in
            partition(ev, a, last: false)
        },
        f("rpartition", .split, "rpartition(s, part, omitPart?)", "Like partition(), but at the last occurrence.",
          "\"a.b.c\".rpartition(\".\")[0]", "a.b", args: 2...3) { ev, a in
            partition(ev, a, last: true)
        },
        f("join", .split, "join(list, separator)", "Joins the elements of a list into text.",
          "[\"York\", \"Leeds\"].join(\" / \")", "York / Leeds", args: 2...2) { ev, a in
            guard case .array(let x) = a[0] else { return err(String(localized: "join needs a list")) }
            return .string(x.filter { if case .null = $0 { false } else { true } }.map { ev.text($0) }.joined(separator: str(ev, a[1])))
        },
        f("ngram", .split, "ngram(s, n)", "List of word groups of n consecutive words.",
          "\"a b c\".ngram(2)", "a b, b c", args: 2...2) { ev, a in
            let words = str(ev, a[0]).split(whereSeparator: \.isWhitespace).map(String.init)
            guard let n = int(ev, a[1]), n > 0 else { return err(String(localized: "ngram needs n > 0")) }
            if words.count <= n { return .array([.string(words.joined(separator: " "))]) }
            return .array((0...(words.count - n)).map { .string(words[$0..<($0 + n)].joined(separator: " ")) })
        },

        // Suchen & Ersetzen
        f("contains", .search, "contains(s, part)", "true if the text contains `part` (text or /regex/).",
          "\"New York City\".contains(\"York\")", "true", args: 2...2) { ev, a in
            let s = str(ev, a[0])
            if let r = regexOrNil(a[1]) { return .bool(r.firstMatch(in: s, range: range(s)) != nil) }
            return .bool(s.contains(str(ev, a[1])))
        },
        f("startsWith", .search, "startsWith(s, prefix)", "true if the text starts like this.",
          "\"https://example.org\".startsWith(\"https\")", "true", args: 2...2) { ev, a in
            .bool(str(ev, a[0]).hasPrefix(str(ev, a[1])))
        },
        f("endsWith", .search, "endsWith(s, suffix)", "true if the text ends like this.",
          "\"bild.png\".endsWith(\".png\")", "true", args: 2...2) { ev, a in
            .bool(str(ev, a[0]).hasSuffix(str(ev, a[1])))
        },
        f("replace", .search, "replace(s, find, replacement)",
          "Replaces all occurrences of `find` (text or /regex/). With a regex, groups are available as $1, $2 … in the replacement.",
          "\"2024-03-12\".replace(/(\\d+)-(\\d+)-(\\d+)/, \"$2/$3/$1\")", "03/12/2024", args: 3...3) { ev, a in
            let s = str(ev, a[0]), rep = str(ev, a[2])
            if let r = regexOrNil(a[1]) { return .string(r.stringByReplacingMatches(in: s, range: range(s), withTemplate: rep)) }
            let find = str(ev, a[1])
            return .string(find.isEmpty ? s : s.replacingOccurrences(of: find, with: rep))
        },
        f("match", .search, "match(s, /regex/)",
          "If the whole text matches the expression, the list of its groups (…), otherwise null.",
          "\"ZIP 02134\".match(/(\\D+) (\\d+)/)[1]", "02134", args: 2...2) { ev, a in
            let s = str(ev, a[0])
            guard let r = regexOrNil(a[1]) else { return err(String(localized: "match needs a /regular expression/")) }
            guard let m = r.firstMatch(in: s, options: [.anchored], range: range(s)), m.range.length == (s as NSString).length else {
                return .null
            }
            return .array(substrings(s, m))
        },
        f("find", .search, "find(s, part)", "List of all matches of `part` (text or /regex/).",
          "\"Call 0207 123, 0161 456\".find(/\\d{4}/).join(\"+\")", "0207+0161", args: 2...2) { ev, a in
            let s = str(ev, a[0])
            if let r = regexOrNil(a[1]) {
                return .array(r.matches(in: s, range: range(s)).compactMap { Range($0.range, in: s).map { .string(String(s[$0])) } })
            }
            let t = str(ev, a[1])
            guard !t.isEmpty else { return .array([]) }
            return .array(Array(repeating: GValue.string(t), count: s.components(separatedBy: t).count - 1))
        },
        f("fingerprint", .search, "fingerprint(s)",
          "Comparison key as in OpenRefine: lowercase, without accents and punctuation, words sorted — “Müller, Anna” = “anna MÜLLER”.",
          "\"Smith, Anna\".fingerprint()", "anna smith", args: 1...1) { ev, a in
            .string(TextKeys.fingerprint(str(ev, a[0])))
        },
        f("ngramFingerprint", .search, "ngramFingerprint(s, n?)",
          "Key from character groups (default n = 2) — also finds variants without spaces.",
          "\"ab-c\".ngramFingerprint(2)", "abbc", args: 1...2) { ev, a in
            .string(TextKeys.ngramFingerprint(str(ev, a[0]), a.count > 1 ? int(ev, a[1]) ?? 2 : 2))
        },
        f("phonetic", .search, "phonetic(s, method)",
          "Sound key: \"soundex\" (for English) or \"cologne\" (Cologne phonetics, for German).",
          "\"Smith\".phonetic(\"soundex\") == \"Smyth\".phonetic(\"soundex\")", "true", args: 2...2) { ev, a in
            switch str(ev, a[1]).lowercased() {
            case "cologne", "koelner", "kölner": return .string(TextKeys.cologne(str(ev, a[0])))
            case "soundex": return .string(TextKeys.soundex(str(ev, a[0])))
            default: return err(String(localized: "phonetic: method \"cologne\" or \"soundex\""))
            }
        },

        // Zahlen
        f("toNumber", .number, "toNumber(s)",
          "Text as a number — in the file's number format (1,234.56 or 1.234,56); a dot as decimal separator works too.",
          "\"1,234.5\".toNumber() * 2", "2469", args: 1...1) { ev, a in
            if case .number = a[0] { return a[0] }
            return ev.number(a[0]).map { .number($0) } ?? err(String(localized: "“\(str(ev, a[0]))” is not a number"))
        },
        f("round", .number, "round(n, digits?)", "Rounds half up; with `digits` to decimal places (extension).",
          "round(2.345, 2)", "2.35", args: 1...2) { ev, a in
            guard let x = ev.number(a[0]) else { return err(String(localized: "round needs a number")) }
            let digits = a.count > 1 ? int(ev, a[1]) ?? 0 : 0
            // round in decimal: 2.345 is 2.34499… in binary and would otherwise give 2.34
            var d = Decimal(string: ev.plainNumbers.format(x)) ?? Decimal(x)
            var r = Decimal()
            NSDecimalRound(&r, &d, digits, .plain)
            return .number(NSDecimalNumber(decimal: r).doubleValue)
        },
        f("floor", .number, "floor(n)", "Rounds down.", "floor(2.7)", "2", args: 1...1) { ev, a in
            ev.number(a[0]).map { .number($0.rounded(.down)) } ?? err(String(localized: "floor needs a number"))
        },
        f("ceil", .number, "ceil(n)", "Rounds up.", "ceil(2.1)", "3", args: 1...1) { ev, a in
            ev.number(a[0]).map { .number($0.rounded(.up)) } ?? err(String(localized: "ceil needs a number"))
        },
        f("abs", .number, "abs(n)", "Absolute value.", "abs(-4)", "4", args: 1...1) { ev, a in
            ev.number(a[0]).map { .number(Swift.abs($0)) } ?? err(String(localized: "abs needs a number"))
        },
        f("min", .number, "min(a, b)", "Smaller number.", "min(3, 7)", "3", args: 2...2) { ev, a in
            guard let x = ev.number(a[0]), let y = ev.number(a[1]) else { return err(String(localized: "min needs numbers")) }
            return .number(Swift.min(x, y))
        },
        f("max", .number, "max(a, b)", "Larger number.", "max(3, 7)", "7", args: 2...2) { ev, a in
            guard let x = ev.number(a[0]), let y = ev.number(a[1]) else { return err(String(localized: "max needs numbers")) }
            return .number(Swift.max(x, y))
        },
        f("mod", .number, "mod(a, b)", "Remainder of the division (like a % b).", "mod(17, 5)", "2", args: 2...2) { ev, a in
            guard let x = ev.number(a[0]), let y = ev.number(a[1]), y != 0 else { return err(String(localized: "mod needs numbers, b ≠ 0")) }
            return .number(x.truncatingRemainder(dividingBy: y))
        },
        f("pow", .number, "pow(a, b)", "a to the power of b.", "pow(2, 10)", "1024", args: 2...2) { ev, a in
            guard let x = ev.number(a[0]), let y = ev.number(a[1]) else { return err(String(localized: "pow needs numbers")) }
            return .number(Foundation.pow(x, y))
        },
        f("exp", .number, "exp(n)", "e to the power of n.", "round(exp(1), 3)", "2.718", args: 1...1) { ev, a in
            ev.number(a[0]).map { .number(Foundation.exp($0)) } ?? err(String(localized: "exp needs a number"))
        },
        f("ln", .number, "ln(n)", "Natural logarithm.", "round(ln(10), 2)", "2.3", args: 1...1) { ev, a in
            ev.number(a[0]).map { .number(Foundation.log($0)) } ?? err(String(localized: "ln needs a number"))
        },
        f("log", .number, "log(n)", "Base-10 logarithm.", "log(1000)", "3", args: 1...1) { ev, a in
            ev.number(a[0]).map { .number(Foundation.log10($0)) } ?? err(String(localized: "log needs a number"))
        },
        f("sum", .number, "sum(list)", "Sum of the numbers of a list.", "sum(\"1;2;3.5\".split(\";\"))", "6.5",
          ext: true, args: 1...1) { ev, a in
            guard case .array(let x) = a[0] else { return err(String(localized: "sum needs a list")) }
            var t = 0.0
            for v in x { guard let d = ev.number(v) else { return err(String(localized: "sum: “\(ev.text(v))” is not a number")) }; t += d }
            return .number(t)
        },
        f("randomNumber", .number, "randomNumber(from, to)", "Random integer from … to (inclusive).",
          "randomNumber(5, 5)", "5", args: 2...2) { ev, a in
            guard let lo = int(ev, a[0]), let hi = int(ev, a[1]), lo <= hi else { return err(String(localized: "randomNumber(from, to)")) }
            return .number(Double(Int.random(in: lo...hi)))
        },
        f("formatNumber", .number, "formatNumber(n, digits, language?)",
          "Number as text with fixed decimal places and thousands separators — in the file's number format, or for a language/region code (\"en\", \"de\", \"fr_CH\").",
          "formatNumber(1234.5, 2)", "1,234.50", ext: true, args: 2...3) { ev, a in
            guard let x = ev.number(a[0]), let d = int(ev, a[1]) else { return err(String(localized: "formatNumber(n, digits)")) }
            guard (0...20).contains(d) else { return err(String(localized: "formatNumber: 0 to 20 decimal places")) }
            let id = a.count > 2 ? str(ev, a[2]).trimmingCharacters(in: .whitespaces) : ""
            return .string(ev.numberFormatter(digits: d, localeIdentifier: id.isEmpty ? nil : id).string(from: NSNumber(value: x)) ?? "")
        },

        // Datum & Zeit
        f("toDate", .date, "toDate(s, format?, …)",
          "Text as a date. Without a format, 2024-03-12, 12.03.2024, 12/03/2024 and times are recognized; otherwise formats like \"dd.MM.yyyy\" (several possible).",
          "\"12/03/2024\".toDate(\"dd/MM/yyyy\").toString(\"yyyy-MM-dd\")", "2024-03-12", args: 1...Int.max) { ev, a in
            if case .date = a[0] { return a[0] }
            let s = str(ev, a[0]).trimmingCharacters(in: .whitespaces)
            var formats = Array(a.dropFirst())
            var parser = ev.dates
            if case .bool(let monthFirst)? = formats.first {
                parser = DateParser(dayFirst: !monthFirst)
                formats.removeFirst()
            }
            if formats.isEmpty {
                return parser.parse(s).map { .date($0) } ?? err(String(localized: "“\(s)” is not a date"))
            }
            for fv in formats {
                let pattern = str(ev, fv)
                for posix in [false, true] {
                    if let d = ev.formatter(pattern, posix: posix).date(from: s) { return .date(d.timeIntervalSince1970) }
                }
            }
            return err(String(localized: "“\(s)” matches none of the formats"))
        },
        f("now", .date, "now()", "Current date and time.", "now() > \"2020-01-01\".toDate()", "true", args: 0...0) { _, _ in
            .date((Date().timeIntervalSince1970 + Double(TimeZone.current.secondsFromGMT())).rounded(.down))
        },
        f("datePart", .date, "datePart(d, part)",
          "Part of a date: \"years\", \"months\", \"weeks\", \"days\", \"weekday\" (name), \"hours\", \"minutes\", \"seconds\".",
          "\"2024-03-12\".toDate().datePart(\"weekday\")", "Tuesday", args: 2...2) { ev, a in
            guard let t = date(ev, a[0]) else { return err(String(localized: "datePart needs a date")) }
            let d = Date(timeIntervalSince1970: t)
            let unit = str(ev, a[1]).lowercased()
            if unit == "weekday" { return .string(ev.formatter("EEEE").string(from: d)) }
            guard let c = component(unit) else { return err(String(localized: "datePart: part \(dateUnits) or weekday")) }
            return .number(Double(ev.calendar.component(c, from: d)))
        },
        f("diff", .date, "diff(d1, d2, unit)", "d1 minus d2 in the unit (\(dateUnits)).",
          "diff(\"2024-12-24\".toDate(), \"2024-12-01\".toDate(), \"days\")", "23", args: 3...3) { ev, a in
            guard let x = date(ev, a[0]), let y = date(ev, a[1]) else { return err(String(localized: "diff needs two dates")) }
            guard let c = component(str(ev, a[2])) else { return err(String(localized: "diff: unit \(dateUnits)")) }
            let comps = ev.calendar.dateComponents([c], from: Date(timeIntervalSince1970: y), to: Date(timeIntervalSince1970: x))
            return .number(Double(comps.value(for: c) ?? 0))
        },
        f("inc", .date, "inc(d, n, unit)", "Shifts a date by n units (\(dateUnits)).",
          "inc(\"2024-01-31\".toDate(), 1, \"months\").toString(\"MM/dd/yyyy\")", "02/29/2024", args: 3...3) { ev, a in
            guard let t = date(ev, a[0]), let n = int(ev, a[1]) else { return err(String(localized: "inc(date, number, unit)")) }
            guard let c = component(str(ev, a[2])) else { return err(String(localized: "inc: unit \(dateUnits)")) }
            guard let d = ev.calendar.date(byAdding: c, value: n, to: Date(timeIntervalSince1970: t)) else { return err(String(localized: "inc: invalid")) }
            return .date(d.timeIntervalSince1970)
        },

        // Listen
        f("sort", .array, "sort(list)", "Sorts a list (numbers by value, text alphabetically).",
          "[3, 1, 2].sort().join(\",\")", "1,2,3", args: 1...1) { ev, a in
            guard case .array(let x) = a[0] else { return err(String(localized: "sort needs a list")) }
            return .array(x.sorted { (ev.compare($0, $1) ?? 0) < 0 })
        },
        f("uniques", .array, "uniques(list)", "List without duplicate elements (the first ones stay).",
          "[\"a\", \"b\", \"a\"].uniques().join(\",\")", "a,b", args: 1...1) { ev, a in
            guard case .array(let x) = a[0] else { return err(String(localized: "uniques needs a list")) }
            var seen = Set<String>()
            return .array(x.filter { seen.insert($0.typeName + "|" + ev.text($0)).inserted })
        },
        f("inArray", .array, "inArray(list, value)", "true if the value occurs in the list.",
          "inArray([\"York\", \"Leeds\"], \"Leeds\")", "true", args: 2...2) { ev, a in
            guard case .array(let x) = a[0] else { return err(String(localized: "inArray needs a list")) }
            return .bool(x.contains { ev.compare($0, a[1]) == 0 })
        },

        // Test & control (evaluated in the evaluator)
        f("if", .logic, "if(condition, then, else)", "Chooses one of two values depending on the condition.",
          "if(\"\".length() == 0, \"empty\", \"full\")", "empty", args: 3...3, nil),
        f("with", .logic, "with(expression, name, result)", "Stores an intermediate value under `name`.",
          "with(\"a-b\".split(\"-\"), t, t[1] + t[0])", "ba", args: 3...3, nil),
        f("forEach", .logic, "forEach(list, name, expression)", "Applies the expression to every element.",
          "forEach(\"a, b\".split(\",\"), x, x.trim().toUppercase()).join(\"|\")", "A|B", args: 3...3, nil),
        f("forEachIndex", .logic, "forEachIndex(list, i, name, expression)", "Like forEach, with position i (from 0).",
          "forEachIndex([\"a\", \"b\"], i, x, i + x).join(\",\")", "0a,1b", args: 4...4, nil),
        f("forRange", .logic, "forRange(from, to, step, name, expression)", "Repeats for numbers from … up to before `to`.",
          "forRange(1, 4, 1, n, n * n).join(\",\")", "1,4,9", args: 5...5, nil),
        f("filter", .logic, "filter(list, name, condition)", "Keeps only the elements for which the condition holds.",
          "filter([1, 5, 9], x, x > 3).join(\",\")", "5,9", args: 3...3, nil),
        f("isBlank", .logic, "isBlank(x)", "true for null or empty/whitespace-only text.",
          "isBlank(\"  \")", "true", args: 1...1) { ev, a in
            switch a[0] {
            case .null: .bool(true)
            case .string(let s): .bool(s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            default: .bool(false)
            }
        },
        f("isNonBlank", .logic, "isNonBlank(x)", "Opposite of isBlank.", "isNonBlank(\"x\")", "true", args: 1...1) { ev, a in
            switch a[0] {
            case .null: .bool(false)
            case .string(let s): .bool(!s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            default: .bool(true)
            }
        },
        f("isEmptyString", .logic, "isEmptyString(x)", "true for exactly \"\".", "isEmptyString(\"\")", "true", args: 1...1) { _, a in
            if case .string(let s) = a[0] { return .bool(s.isEmpty) }
            return .bool(false)
        },
        f("isNull", .logic, "isNull(x)", "true for null (e.g. no match in match).", "isNull(\"x\".match(/\\d/))", "true",
          args: 1...1) { _, a in
            if case .null = a[0] { return .bool(true) }
            return .bool(false)
        },
        f("isNotNull", .logic, "isNotNull(x)", "Opposite of isNull.", "isNotNull(\"x\")", "true", args: 1...1) { _, a in
            if case .null = a[0] { return .bool(false) }
            return .bool(true)
        },
        f("isNumeric", .logic, "isNumeric(x)", "true if x is a number or can be read as a number.",
          "isNumeric(\"12.5\")", "true", args: 1...1) { ev, a in
            if case .null = a[0] { return .bool(false) }
            return .bool(ev.number(a[0]) != nil)
        },
        f("isError", .logic, "isError(expression)", "true if the expression results in an error.",
          "isError(\"abc\".toNumber())", "true", args: 1...1, nil),
        f("coalesce", .logic, "coalesce(a, b, …)", "First value that is not empty, null or an error.",
          "coalesce(\"\", \"fallback\")", "fallback", args: 1...Int.max, nil),
        f("type", .logic, "type(x)", "Type of the value: string, number, boolean, date, array, null.",
          "type(\"5\".toNumber())", "number", args: 1...1) { _, a in .string(a[0].typeName) },

        // Umwandeln & Kodieren
        f("toString", .convert, "toString(x, format?)",
          "As text. Date with format (e.g. \"dd.MM.yyyy\", \"EEEE, d. MMMM yyyy\"); numbers always with a dot.",
          "\"2024-03-12\".toDate().toString(\"MMMM d, yyyy\")", "March 12, 2024", args: 1...2) { ev, a in
            switch a[0] {
            case .date(let t):
                let f = a.count > 1 ? ev.formatter(str(ev, a[1])) : nil
                return .string(f?.string(from: Date(timeIntervalSince1970: t)) ?? ev.dateText(t))
            case .number(let d): return .string(ev.plainNumbers.format(d))
            case .array(let x): return .string("[" + x.map { ev.text($0) }.joined(separator: ", ") + "]")
            default: return .string(str(ev, a[0]))
            }
        },
        f("escape", .convert, "escape(s, kind)", "Escaping for \"html\", \"xml\", \"csv\", \"url\" or \"javascript\".",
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
            default: return err(String(localized: "escape: kind html, xml, csv, url or javascript"))
            }
        },
        f("unescape", .convert, "unescape(s, kind)", "Reverses escape — e.g. decodes HTML entities like &amp;eacute;.",
          "\"caf&eacute; &amp; bar\".unescape(\"html\")", "café & bar", args: 2...2) { ev, a in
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
            default: return err(String(localized: "unescape: kind html, xml, csv, url or javascript"))
            }
        },
        f("md5", .convert, "md5(s)", "MD5 checksum (hex).", "md5(\"a\").substring(0, 8)", "0cc175b9", args: 1...1) { ev, a in
            .string(hex(Insecure.MD5.hash(data: Data(str(ev, a[0]).utf8))))
        },
        f("sha1", .convert, "sha1(s)", "SHA-1 checksum (hex).", "sha1(\"a\").substring(0, 8)", "86f7e437", args: 1...1) { ev, a in
            .string(hex(Insecure.SHA1.hash(data: Data(str(ev, a[0]).utf8))))
        },
        f("unicode", .convert, "unicode(s)", "List of the Unicode numbers of the characters.", "unicode(\"é\").join(\",\")", "233",
          args: 1...1) { ev, a in
            .array(str(ev, a[0]).unicodeScalars.map { .number(Double($0.value)) })
        },

        // MARK: Wikidata (Erweiterungen)

        f("wdIds", .wikidata, "wdIds(s)", "QIDs of a Wikidata cell as a list (confirmed values); for plain text the QIDs it contains.",
          "wdIds('{\"wd\":1,\"s\":\"m\",\"m\":[{\"id\":\"Q64\",\"l\":\"Berlin\"},{\"id\":\"Q1055\",\"l\":\"Hamburg\"}]}').join(\", \")",
          "Q64, Q1055", ext: true, args: 1...1) { ev, a in
            let s = str(ev, a[0])
            let ids = WDCell.parse(s)?.ids ?? WDIDs.items(in: s)
            return .array(ids.map { .string($0) })
        },
        f("wdLabels", .wikidata, "wdLabels(s)", "Labels or values of a Wikidata cell as a list.",
          "wdLabels('{\"wd\":1,\"s\":\"m\",\"m\":[{\"id\":\"Q64\",\"l\":\"Berlin\"},{\"id\":\"Q1055\",\"l\":\"Hamburg\"}]}').join(\"; \")",
          "Berlin; Hamburg", ext: true, args: 1...1) { ev, a in
            guard let c = WDCell.parse(str(ev, a[0])) else { return .array([]) }
            return .array(c.values.map { .string($0.displayText) })
        },
        f("wdStatus", .wikidata, "wdStatus(s)",
          "Status of a Wikidata cell: `m` confirmed, `c` candidates, `n` no match, `new` new item, `e` not queried; empty for plain text.",
          "wdStatus('{\"wd\":1,\"q\":\"Frankfurt\",\"s\":\"c\"}')", "c", ext: true, args: 1...1) { ev, a in
            .string(WDCell.parse(str(ev, a[0]))?.status.rawValue ?? "")
        },
        f("wdQualifier", .wikidata, "wdQualifier(s, property)", "Values of a qualifier (e.g. P580 start time) across all values of the cell as a list.",
          "wdQualifier('{\"wd\":1,\"p\":\"P31\",\"s\":\"m\",\"m\":[{\"id\":\"Q133442\",\"l\":\"city-state\",\"q\":{\"P580\":[{\"t\":\"+1990-10-03T00:00:00Z/11\"}]}}]}', \"P580\").join(\", \")",
          "10/03/1990", ext: true, args: 2...2) { ev, a in
            guard let c = WDCell.parse(str(ev, a[0])) else { return .array([]) }
            let p = str(ev, a[1]).uppercased()
            return .array(c.values.flatMap { v in
                v.qualifiers.filter { $0.property == p }.flatMap { $0.values.map { q in
                    GValue.string(q.time.map { WDTime.display($0, locale: ev.locale) } ?? q.displayText)
                } }
            })
        },
        f("wdValue", .wikidata, "wdValue(qid, label?)", "Creates a confirmed Wikidata cell from a QID (e.g. from an ID column).",
          "wdValue(\"Q64\", \"Berlin\")", "{\"wd\":1,\"s\":\"m\",\"m\":[{\"id\":\"Q64\",\"l\":\"Berlin\"}]}",
          ext: true, args: 1...2) { ev, a in
            let id = str(ev, a[0]).trimmingCharacters(in: .whitespaces).uppercased()
            guard WDIDs.isItemID(id) || WDIDs.isPropertyID(id) else { return err(String(localized: "“\(id)” is not a QID")) }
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

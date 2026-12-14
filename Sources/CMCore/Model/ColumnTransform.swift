import Foundation

/// Kind of anonymization. Same input → same output (within one run), so relations between rows are
/// kept.
public enum AnonymizeStyle: String, Sendable, CaseIterable {
    /// “Person 1”, “Person 2” … in order of first appearance.
    case pseudonym
    /// Made-up full names (“Jennifer Clark”) from `FakeNames` — equal values get the same name,
    /// different values different names.
    case fakeName
    /// nutzer1@example.com …
    case email
    /// The first letter of each word stays: “Max Muster” → “M** M*****”.
    case mask
    /// Replace digits randomly, the format stays (phone, IBAN, postal code).
    case digits
    /// Kurzer Hashwert.
    case hash
    /// Clear the cell.
    case remove

    public var title: String {
        switch self {
        case .pseudonym: String(localized: "Pseudonym (Person 1, 2 …)")
        case .fakeName: String(localized: "Random names")
        case .email: String(localized: "Placeholder email")
        case .mask: String(localized: "Mask (M*** M***)")
        case .digits: String(localized: "Replace digits randomly")
        case .hash: String(localized: "Hash value")
        case .remove: String(localized: "Clear")
        }
    }
}

extension AnonymizeStyle {
    /// Suitable kind for the sample values of a column: email addresses → placeholder addresses,
    /// mostly digits (phone, IBAN, customer number) → replace digits, otherwise pseudonyms.
    public static func suggested(for samples: [String]) -> AnonymizeStyle {
        let values = samples.filter { !$0.isEmpty }
        guard !values.isEmpty else { return .pseudonym }
        let half = (values.count + 1) / 2
        if values.filter({ $0.contains("@") && !$0.contains(" ") }).count >= half { return .email }
        let digity = values.filter { v in
            let digits = v.unicodeScalars.filter { CharacterSet.decimalDigits.contains($0) }.count
            return digits >= 3 && digits * 2 >= v.unicodeScalars.count
        }
        return digity.count >= half ? .digits : .pseudonym
    }

    /// Explicitly requested kind in an instruction (“mask”, “hash” … in any language of
    /// `InstructionWords`).
    public static func requested(in instruction: String) -> AnonymizeStyle? {
        if InstructionWords.fakeName.occurs(in: instruction) { return .fakeName }
        if InstructionWords.mask.occurs(in: instruction) { return .mask }
        if InstructionWords.hash.occurs(in: instruction) { return .hash }
        if InstructionWords.remove.occurs(in: instruction) { return .remove }
        if InstructionWords.pseudonym.occurs(in: instruction) { return .pseudonym }
        return nil
    }
}

/// Columns an instruction names explicitly — indices into `titles` (user decision: plain words
/// like “name” or “avis” are no reference, they made the AI write into a new column):
/// - after a column word, also as a list: “in Spalte loc”, “from the columns loc and lastmod”,
///   “de la colonne « Avis »”,
/// - before it: “the loc column”,
/// - in quotes anywhere: “Name”, „Name“, « Avis », 'loc'.
/// Titles are matched case-insensitively (single letters exactly), longest first so “url_alt”
/// doesn't also count as “url”.
public func mentionedColumns(in instruction: String, titles: [String]) -> [Int] {
    let text = instruction as NSString
    let len = text.length
    let order = titles.indices.filter { !titles[$0].trimmingCharacters(in: .whitespaces).isEmpty }
        .sorted { titles[$0].count > titles[$1].count }
    let quotes = CharacterSet(charactersIn: "\"'“”„‟«»‹›‘’‚")
    let wordChars = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_"))
    func isWordChar(_ i: Int) -> Bool {
        guard i >= 0, i < len, let u = UnicodeScalar(text.character(at: i)) else { return false }
        return wordChars.contains(u)
    }
    func isQuote(_ i: Int) -> Bool {
        guard i >= 0, i < len, let u = UnicodeScalar(text.character(at: i)) else { return false }
        return quotes.contains(u)
    }
    func skipSpaces(_ i: Int) -> Int {
        var i = i
        while i < len, let u = UnicodeScalar(text.character(at: i)), CharacterSet.whitespaces.contains(u) { i += 1 }
        return i
    }
    /// Title starting exactly at `i` (whole word): its index and end.
    func title(at i: Int) -> (Int, Int)? {
        for t in order {
            let title = titles[t].trimmingCharacters(in: .whitespaces)
            let opts: NSString.CompareOptions = title.count < 2 ? [.anchored] : [.anchored, .caseInsensitive]
            let r = text.range(of: title, options: opts, range: NSRange(location: i, length: len - i))
            if r.location == i, !isWordChar(i - 1), !isWordChar(r.location + r.length) {
                return (t, r.location + r.length)
            }
        }
        return nil
    }
    var found = Set<Int>()
    let columnWords = Set(InstructionWords.column.all)
    let separators = Set(InstructionWords.listSeparators.all)
    // words with their ranges
    var words: [(String, NSRange)] = []
    var i = 0
    while i < len {
        if isWordChar(i) {
            let start = i
            while isWordChar(i) { i += 1 }
            let r = NSRange(location: start, length: i - start)
            words.append((text.substring(with: r).lowercased(), r))
        } else { i += 1 }
    }
    for (w, r) in words where columnWords.contains(w) {
        // after the column word: a title, then possibly “, title”, “and title” …
        var p = skipSpaces(r.location + r.length)
        while p < len {
            if isQuote(p) { p = skipSpaces(p + 1) }
            guard let (t, end) = title(at: p) else { break }
            found.insert(t)
            p = end
            if isQuote(p) { p += 1 }
            p = skipSpaces(p)
            if p < len, text.character(at: p) == 44 { p = skipSpaces(p + 1); continue } // ","
            let rest = words.first { $0.1.location == p }
            if let rest, separators.contains(rest.0) { p = skipSpaces(rest.1.location + rest.1.length); continue }
            break
        }
        // before it: “the loc column”
        var q = r.location - 1
        while q >= 0, let u = UnicodeScalar(text.character(at: q)), CharacterSet.whitespaces.contains(u) { q -= 1 }
        if isQuote(q) { q -= 1 }
        for t in order {
            let title = titles[t].trimmingCharacters(in: .whitespaces) as NSString
            let start = q - title.length + 1
            guard start >= 0 else { continue }
            let opts: NSString.CompareOptions = title.length < 2 ? [] : [.caseInsensitive]
            if text.substring(with: NSRange(location: start, length: title.length)).compare(title as String, options: opts) == .orderedSame,
               !isWordChar(start - 1) {
                found.insert(t)
                break
            }
        }
    }
    // in quotes anywhere
    var k = 0
    while k < len {
        if isQuote(k), let (t, end) = title(at: skipSpaces(k + 1)) {
            let close = skipSpaces(end)
            if isQuote(close) { found.insert(t); k = close + 1; continue }
        }
        k += 1
    }
    return found.sorted()
}

/// Title for a result column from the instruction, by the grammar of the UI language (the
/// instruction is assumed to be written in it); “Result” if nothing fits.
/// - German: the first capitalized word (nouns) that is no command at the start of the sentence
///   (“Erstelle”), no common word and no column title — “Erstelle einen Seitentitel aus loc” →
///   “Seitentitel”.
/// - English: the words between the command (and an article) and a preposition — “Create a page
///   title from loc” → “Page title”.
public func suggestedColumnTitle(from instruction: String, excluding titles: [String],
                                 language: String = UILanguage.code) -> String {
    let excluded = Set(titles.map { $0.lowercased() })
    let words = instruction.split { !($0.isLetter || $0 == "-") }.map(String.init)
    let title: String? = switch String(language.prefix(2)) {
    case "de": germanColumnTitle(words, excluded)
    case "fr": romanceColumnTitle(words, excluded, .french)
    case "es": romanceColumnTitle(words, excluded, .spanish)
    default: englishColumnTitle(words, excluded)
    }
    return title ?? String(localized: "Result")
}

private func germanColumnTitle(_ words: [String], _ excluded: Set<String>) -> String? {
    let stop: Set<String> = ["spalte", "spalten", "zeile", "zeilen", "zelle", "zellen", "wert", "werte",
                             "text", "url", "urls", "ergebnis", "inhalt", "tabelle", "daten", "ki"]
    for (i, w) in words.enumerated() {
        guard w.count >= 3, let f = w.first, f.isUppercase,
              !stop.contains(w.lowercased()), !excluded.contains(w.lowercased()) else { continue }
        // imperative at the start (Erstelle, Fülle, Übersetze, Bilde …)
        if i == 0 && w.hasSuffix("e") { continue }
        return w
    }
    return nil
}

private func englishColumnTitle(_ words: [String], _ excluded: Set<String>) -> String? {
    let skip: Set<String> = ["a", "an", "the", "new", "column", "columns", "short", "each", "every", "all"]
    let ends: Set<String> = ["from", "of", "in", "out", "for", "based", "using", "with", "by", "into", "to", "as", "and"]
    let stop: Set<String> = ["column", "columns", "row", "rows", "cell", "cells", "value", "values", "text",
                             "url", "urls", "result", "content", "table", "data", "ai"]
    // words[0] is the command (“Create”, “Extract”, “Get” …)
    var phrase: [String] = []
    for w in words.dropFirst() {
        let l = w.lowercased()
        if ends.contains(l) { break }
        if phrase.isEmpty && skip.contains(l) { continue }
        phrase.append(l)
        if phrase.count > 3 { return nil }
    }
    guard phrase.count < words.count, !phrase.isEmpty, phrase.joined().count >= 3,
          !phrase.allSatisfy(stop.contains), !excluded.contains(phrase.joined(separator: " ")) else { return nil }
    let t = phrase.joined(separator: " ")
    return t.prefix(1).uppercased() + t.dropFirst()
}

/// Word lists for French and Spanish instructions (“Crée un titre de page à partir de l’URL”,
/// “Crea un título de página a partir de la URL”).
private struct RomanceWords {
    /// Articles and fillers skipped before the noun phrase.
    let skip: Set<String>
    /// Prepositions that end the noun phrase.
    let ends: Set<String>
    /// “de” joins nouns (“titre de page”) unless an article or a stop word follows (“de la colonne”).
    let of: Set<String>
    let articles: Set<String>
    let stop: Set<String>

    static let french = RomanceWords(
        skip: ["un", "une", "le", "la", "les", "l", "nouvelle", "nouveau", "colonne", "courte", "court", "chaque", "tous", "toutes"],
        ends: ["à", "a", "depuis", "avec", "par", "pour", "en", "dans", "selon", "sur", "et", "du", "des", "au", "aux", "comme"],
        of: ["de", "d"],
        articles: ["le", "la", "les", "l", "un", "une", "cette", "ce", "chaque", "colonne", "cellule"],
        stop: ["colonne", "colonnes", "ligne", "lignes", "cellule", "cellules", "valeur", "valeurs", "texte",
               "url", "urls", "résultat", "contenu", "tableau", "données", "ia"])
    static let spanish = RomanceWords(
        skip: ["un", "una", "el", "la", "los", "las", "nueva", "nuevo", "columna", "corta", "corto", "cada", "todos", "todas"],
        ends: ["a", "desde", "con", "por", "para", "en", "según", "sobre", "y", "del", "al", "como"],
        of: ["de"],
        articles: ["el", "la", "los", "las", "un", "una", "esta", "este", "cada", "columna", "celda"],
        stop: ["columna", "columnas", "fila", "filas", "celda", "celdas", "valor", "valores", "texto",
               "url", "urls", "resultado", "contenido", "tabla", "datos", "ia"])
}

private func romanceColumnTitle(_ words: [String], _ excluded: Set<String>, _ w: RomanceWords) -> String? {
    // words[0] is the command (“Crée”, “Extrae” …)
    var phrase: [String] = []
    let rest = Array(words.dropFirst())
    for (i, word) in rest.enumerated() {
        let l = word.lowercased()
        if phrase.isEmpty && w.skip.contains(l) { continue }
        if phrase.isEmpty && w.of.contains(l) { continue }
        if w.ends.contains(l) { break }
        if w.of.contains(l) {
            guard i + 1 < rest.count, !w.articles.contains(rest[i + 1].lowercased()),
                  !w.stop.contains(rest[i + 1].lowercased()), !w.ends.contains(rest[i + 1].lowercased()) else { break }
        }
        phrase.append(l)
        if phrase.count > 4 { return nil }
    }
    while let last = phrase.last, w.of.contains(last) { phrase.removeLast() }
    guard phrase.count < words.count, !phrase.isEmpty, phrase.joined().count >= 3,
          !phrase.allSatisfy(w.stop.contains), !excluded.contains(phrase.joined(separator: " ")) else { return nil }
    let t = phrase.joined(separator: " ")
    return t.prefix(1).uppercased() + t.dropFirst()
}

public enum CaseStyle: String, Sendable {
    case upper, lower, capitalized
}

/// An operation on the cells of a column — planned by the AI, executed deterministically here.
public enum ColumnOperation: Sendable, Equatable {
    case anonymize(AnonymizeStyle, label: String)
    /// Distribute values randomly; `unique` = every value at most once (if the list is too short,
    /// repetitions get a number).
    case fill(values: [String], unique: Bool)
    case constant(String)
    case regexReplace(pattern: String, template: String)
    case changeCase(CaseStyle)
    case trim
    /// Result per input value (generated by the AI per value); missing ones stay.
    case mapping([String: String])
    /// GREL expression on the value (without access to other columns); errors leave the value
    /// unchanged.
    case expression(GRELProgram)
}

/// Applies an operation to the cells of a column in order. Randomness depends only on `seed` and
/// position — so the preview of the first rows matches the later result.
public struct ColumnTransformer {
    public let operation: ColumnOperation
    private let seed: UInt64
    private var index = 0
    private var pseudonyms: [String: String] = [:]
    private var usedNames = Set<String>()
    private lazy var fakeNames = FakeNames.list()
    private var shuffled: [String] = []
    private var regex: NSRegularExpression?
    private var evaluator: GRELEvaluator?

    public init(_ operation: ColumnOperation, seed: UInt64, dialect: Dialect = Dialect()) throws {
        self.operation = operation
        self.seed = seed
        if case .expression = operation { evaluator = GRELEvaluator(dialect: dialect) }
        switch operation {
        case .fill(let values, let unique) where unique:
            var v = values
            for i in stride(from: v.count - 1, to: 0, by: -1) {
                v.swapAt(i, Int(Self.mix(seed &+ UInt64(i)) % UInt64(i + 1)))
            }
            shuffled = v
        case .regexReplace(let pattern, _):
            do {
                regex = try NSRegularExpression(pattern: pattern)
            } catch {
                throw TextMatcherError.invalidRegex((error as NSError).localizedFailureReason ?? pattern)
            }
        default:
            break
        }
    }

    /// New value of the next cell (equal to `value` if nothing changes).
    public mutating func next(_ value: String) -> String {
        defer { index += 1 }
        switch operation {
        case .anonymize(let style, let label):
            guard !value.isEmpty else { return value }
            return anonymize(value, style: style, label: label)
        case .fill(let values, let unique):
            guard !values.isEmpty else { return value }
            if unique {
                let n = shuffled.count
                let v = shuffled[index % n]
                return index < n ? v : "\(v) \(index / n + 1)"
            }
            return values[Int(Self.mix(seed ^ UInt64(index)) % UInt64(values.count))]
        case .constant(let c):
            return c
        case .regexReplace(_, let template):
            guard let regex else { return value }
            let range = NSRange(value.startIndex..., in: value)
            return regex.stringByReplacingMatches(in: value, range: range, withTemplate: template)
        case .changeCase(let style):
            switch style {
            case .upper: return value.uppercased()
            case .lower: return value.lowercased()
            case .capitalized: return value.capitalized
            }
        case .trim:
            return value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        case .mapping(let map):
            return map[value] ?? value
        case .expression(let p):
            guard let evaluator else { return value }
            return evaluator.output(evaluator.evaluate(p, GRELContext(value: value, rowIndex: index))).text ?? value
        }
    }

    private mutating func anonymize(_ value: String, style: AnonymizeStyle, label: String) -> String {
        switch style {
        case .pseudonym, .email:
            if let p = pseudonyms[value] { return p }
            let n = pseudonyms.count + 1
            let name = label.trimmingCharacters(in: .whitespaces)
            let p = style == .email
                ? "\(Self.mailbox(name))\(n)@example.com"
                : "\(name.isEmpty ? String(localized: "Person") : name) \(n)"
            pseudonyms[value] = p
            return p
        case .fakeName:
            if let p = pseudonyms[value] { return p }
            // Random but stable start per value (seeded), then the next unused combination.
            let list = fakeNames
            var k = Int(Self.hash(value, seed: seed) % UInt64(list.count))
            var name = list.name(k)
            var tries = 0
            while usedNames.contains(name) && tries < list.count && usedNames.count < list.count {
                k = (k + 1) % list.count
                name = list.name(k)
                tries += 1
            }
            // all combinations taken: number them (“Mary Smith 2”)
            var n = 2
            let base = name
            while usedNames.contains(name) { name = "\(base) \(n)"; n += 1 }
            usedNames.insert(name)
            pseudonyms[value] = name
            return name
        case .mask:
            var out = ""
            var atWordStart = true
            for ch in value {
                if ch.isLetter || ch.isNumber {
                    out.append(atWordStart ? ch : "*")
                    atWordStart = false
                } else {
                    out.append(ch)
                    atWordStart = true
                }
            }
            return out
        case .digits:
            var h = Self.hash(value, seed: seed)
            var out = ""
            for ch in value {
                if ch.isASCII, ch.isNumber {
                    h = Self.mix(h)
                    out.append(Character(String(h % 10)))
                } else {
                    out.append(ch)
                }
            }
            return out
        case .hash:
            let s = String(Self.hash(value, seed: seed), radix: 16)
            return String(repeating: "0", count: max(0, 16 - s.count)) + s
        case .remove:
            return ""
        }
    }

    /// Mailbox from the pseudonym label: “Kunde” → “kunde”; accents are dropped, other non-ASCII
    /// letters too (then the neutral “user”).
    private static func mailbox(_ label: String) -> String {
        let folded = label.lowercased().replacingOccurrences(of: "ß", with: "ss")
            .folding(options: .diacriticInsensitive, locale: nil)
        let s = String(folded.unicodeScalars.filter { $0.isASCII && CharacterSet.alphanumerics.contains($0) })
        return s.isEmpty || s.contains("mail") ? String(localized: "user", comment: "Mailbox of placeholder email addresses (user1@example.com); ASCII letters only") : s
    }

    /// SplitMix64-Finalizer.
    @inline(__always)
    static func mix(_ x: UInt64) -> UInt64 {
        var z = x &+ 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// FNV-1a over UTF-8, mixed with the seed.
    static func hash(_ s: String, seed: UInt64) -> UInt64 {
        var h: UInt64 = 0xCBF2_9CE4_8422_2325 ^ seed
        for b in s.utf8 {
            h ^= UInt64(b)
            h &*= 0x100_0000_01B3
        }
        return mix(h)
    }
}

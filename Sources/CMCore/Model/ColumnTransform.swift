import Foundation

/// Art der Anonymisierung. Gleiche Eingabe → gleiche Ausgabe (innerhalb eines
/// Laufs), damit Zusammenhänge zwischen Zeilen erhalten bleiben.
public enum AnonymizeStyle: String, Sendable, CaseIterable {
    /// „Person 1“, „Person 2“ … in Reihenfolge des ersten Auftretens.
    case pseudonym
    /// nutzer1@example.com …
    case email
    /// Erster Buchstabe je Wort bleibt: „Max Muster“ → „M** M*****“.
    case mask
    /// Ziffern zufällig ersetzen, Format bleibt (Telefon, IBAN, PLZ).
    case digits
    /// Kurzer Hashwert.
    case hash
    /// Zelle leeren.
    case remove

    public var title: String {
        switch self {
        case .pseudonym: "Pseudonym (Person 1, 2 …)"
        case .email: "Platzhalter-E-Mail"
        case .mask: "Maskieren (M*** M***)"
        case .digits: "Ziffern zufällig ersetzen"
        case .hash: "Hashwert"
        case .remove: "Leeren"
        }
    }
}

extension AnonymizeStyle {
    /// Passende Art für die Beispielwerte einer Spalte: E-Mail-Adressen →
    /// Platzhalter-Adressen, überwiegend Ziffern (Telefon, IBAN, Kundennummer)
    /// → Ziffern ersetzen, sonst Pseudonyme.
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

    /// Ausdrücklich gewünschte Art in einer Anweisung („maskieren“, „hashen“ …).
    public static func requested(in instruction: String) -> AnonymizeStyle? {
        let s = instruction.lowercased()
        if s.contains("mask") || s.contains("anfangsbuchstab") || s.contains("initial") { return .mask }
        if s.contains("hash") { return .hash }
        if s.contains("leeren") || s.contains("löschen") || s.contains("entfernen") { return .remove }
        if s.contains("pseudonym") { return .pseudonym }
        return nil
    }
}

/// Spaltentitel, die in einer Anweisung als eigenes Wort vorkommen
/// („aus der URL in Spalte loc“) — Indizes in `titles`, längste zuerst geprüft,
/// damit „url_alt“ nicht zusätzlich „url“ auslöst.
public func mentionedColumns(in instruction: String, titles: [String]) -> [Int] {
    var text = instruction
    var found: [Int] = []
    for i in titles.indices.sorted(by: { titles[$0].count > titles[$1].count }) {
        let t = titles[i].trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { continue }
        // Einzelne Buchstaben (Spalte „A“ ohne Kopfzeile) nur in exakter Schreibung.
        let opts: NSRegularExpression.Options = t.count < 2 ? [] : [.caseInsensitive]
        let pattern = "(?<![\\p{L}\\p{N}_])" + NSRegularExpression.escapedPattern(for: t) + "(?![\\p{L}\\p{N}_])"
        guard let re = try? NSRegularExpression(pattern: pattern, options: opts) else { continue }
        let range = NSRange(text.startIndex..., in: text)
        if re.firstMatch(in: text, range: range) != nil {
            found.append(i)
            text = re.stringByReplacingMatches(in: text, range: range, withTemplate: " ")
        }
    }
    return found.sorted()
}

/// Titel für eine Ergebnisspalte aus der Anweisung: das erste großgeschriebene
/// Wort, das kein Befehl am Satzanfang („Erstelle“), kein Allerweltswort und
/// kein Spaltentitel ist — „Erstelle einen Seitentitel aus loc“ → „Seitentitel“.
public func suggestedColumnTitle(from instruction: String, excluding titles: [String]) -> String {
    let stop: Set<String> = ["spalte", "spalten", "zeile", "zeilen", "zelle", "zellen", "wert", "werte",
                             "text", "url", "urls", "ergebnis", "inhalt", "tabelle", "daten", "ki"]
    let excluded = Set(titles.map { $0.lowercased() })
    let words = instruction.split { !($0.isLetter || $0 == "-") }.map(String.init)
    for (i, w) in words.enumerated() {
        guard w.count >= 3, let f = w.first, f.isUppercase,
              !stop.contains(w.lowercased()), !excluded.contains(w.lowercased()) else { continue }
        // Imperativ am Anfang (Erstelle, Fülle, Übersetze, Bilde …)
        if i == 0 && w.hasSuffix("e") { continue }
        return w
    }
    return "Ergebnis"
}

public enum CaseStyle: String, Sendable {
    case upper, lower, capitalized
}

/// Eine Operation auf Zellen einer Spalte — von der KI geplant, hier
/// deterministisch ausgeführt.
public enum ColumnOperation: Sendable, Equatable {
    case anonymize(AnonymizeStyle, label: String)
    /// Werte zufällig verteilen; `unique` = jeder Wert höchstens einmal
    /// (reicht die Liste nicht, bekommen Wiederholungen eine Nummer).
    case fill(values: [String], unique: Bool)
    case constant(String)
    case regexReplace(pattern: String, template: String)
    case changeCase(CaseStyle)
    case trim
    /// Ergebnis je Ausgangswert (von der KI pro Wert erzeugt); fehlende bleiben.
    case mapping([String: String])
    /// GREL-Ausdruck auf den Wert (ohne Zugriff auf andere Spalten); Fehler
    /// lassen den Wert unverändert.
    case expression(GRELProgram)
}

/// Wendet eine Operation der Reihe nach auf die Zellen einer Spalte an.
/// Zufall hängt nur von `seed` und Position ab — die Vorschau der ersten
/// Zeilen stimmt daher mit dem späteren Ergebnis überein.
public struct ColumnTransformer {
    public let operation: ColumnOperation
    private let seed: UInt64
    private var index = 0
    private var pseudonyms: [String: String] = [:]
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

    /// Neuer Wert der nächsten Zelle (gleich `value`, wenn sich nichts ändert).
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
                : "\(name.isEmpty ? "Person" : name) \(n)"
            pseudonyms[value] = p
            return p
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

    /// „Kunde“ → „kunde“; Umlaute/Sonderzeichen fallen weg.
    private static func mailbox(_ label: String) -> String {
        let folded = label.lowercased().replacingOccurrences(of: "ß", with: "ss")
            .folding(options: .diacriticInsensitive, locale: nil)
        let s = String(folded.unicodeScalars.filter { $0.isASCII && CharacterSet.alphanumerics.contains($0) })
        return s.isEmpty || s.contains("mail") ? "nutzer" : s
    }

    /// SplitMix64-Finalizer.
    @inline(__always)
    static func mix(_ x: UInt64) -> UInt64 {
        var z = x &+ 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// FNV-1a über UTF-8, mit Seed gemischt.
    static func hash(_ s: String, seed: UInt64) -> UInt64 {
        var h: UInt64 = 0xCBF2_9CE4_8422_2325 ^ seed
        for b in s.utf8 {
            h ^= UInt64(b)
            h &*= 0x100_0000_01B3
        }
        return mix(h)
    }
}

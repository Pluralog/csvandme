import Foundation

/// Vergleichsschlüssel wie in OpenRefine — für GREL und die unscharfe
/// Duplikatsuche.
public enum TextKeys {
    /// OpenRefine-„Fingerprint“: trimmen, klein, Akzente weg, Satz- und
    /// Steuerzeichen entfernen, Wörter sortieren und doppelte streichen.
    /// „Müller, Anna“ und „anna MÜLLER“ → „anna muller“.
    public static func fingerprint(_ s: String) -> String {
        // Ein Durchlauf über die Unicode-Zeichen: ASCII direkt, lateinische
        // Akzente über eine Tabelle, nur Exoten über Foundation (8 s → <1 s
        // für 500.000 Zeilen).
        var words: [String] = []
        var cur = ""
        func flush() {
            if !cur.isEmpty { words.append(cur); cur = "" }
        }
        for u in s.unicodeScalars {
            let v = u.value
            if v < 0x80 {
                switch v {
                case 0x30...0x39, 0x61...0x7A: cur.unicodeScalars.append(u)
                case 0x41...0x5A: cur.unicodeScalars.append(Unicode.Scalar(v + 32)!)
                case 0x09, 0x0A, 0x0D, 0x20: flush()
                default: break // Satz-, Steuer- und Sonderzeichen
                }
            } else if let folded = latinFold[v] {
                cur += folded
            } else if u.properties.isWhitespace {
                flush()
            } else if CharacterSet.punctuationCharacters.contains(u) || CharacterSet.symbols.contains(u)
                        || CharacterSet.controlCharacters.contains(u) {
                continue
            } else {
                cur += String(u).lowercased().folding(options: .diacriticInsensitive, locale: nil)
            }
        }
        flush()
        return Set(words).sorted().joined(separator: " ")
    }

    /// U+00C0–U+024F klein und ohne Akzente (ß → ss, æ → ae, ø → o); einmal berechnet.
    static let latinFold: [UInt32: String] = {
        var m: [UInt32: String] = [:]
        for v in UInt32(0xC0)...0x24F {
            guard let u = Unicode.Scalar(v), v != 0xD7, v != 0xF7 else { continue } // × ÷
            m[v] = asciify(String(u).lowercased())
        }
        return m
    }()

    /// Zeichen-n-Gramm-Fingerprint (ohne Leer- und Satzzeichen) — fängt
    /// auch Tippfehler wie „Muster GmbH“/„MusterGmbH“.
    public static func ngramFingerprint(_ s: String, _ n: Int) -> String {
        let t = asciify(s.lowercased()).unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
        let chars = Array(String(String.UnicodeScalarView(t)))
        guard n > 0, chars.count >= n else { return String(chars) }
        var grams = Set<String>()
        for i in 0...(chars.count - n) { grams.insert(String(chars[i..<(i + n)])) }
        return grams.sorted().joined()
    }

    /// Akzente entfernen; ß → ss, æ → ae, ø → o.
    public static func asciify(_ s: String) -> String {
        s.replacingOccurrences(of: "ß", with: "ss").replacingOccurrences(of: "æ", with: "ae")
            .replacingOccurrences(of: "Æ", with: "AE").replacingOccurrences(of: "ø", with: "o")
            .replacingOccurrences(of: "Ø", with: "O")
            .folding(options: .diacriticInsensitive, locale: nil)
    }

    /// Kölner Phonetik (für deutsche Namen): „Müller“, „Mueller“, „Miller“ → „657“.
    public static func cologne(_ s: String) -> String {
        let up = s.uppercased().replacingOccurrences(of: "Ä", with: "A").replacingOccurrences(of: "Ö", with: "O")
            .replacingOccurrences(of: "Ü", with: "U").replacingOccurrences(of: "ß", with: "S")
        let letters = Array(up.filter { $0.isASCII && $0.isLetter })
        var raw: [Character] = []
        for (i, c) in letters.enumerated() {
            let prev: Character? = i > 0 ? letters[i - 1] : nil
            let next: Character? = i + 1 < letters.count ? letters[i + 1] : nil
            func nextIn(_ set: String) -> Bool { next.map { set.contains($0) } ?? false }
            func prevIn(_ set: String) -> Bool { prev.map { set.contains($0) } ?? false }
            let code: String
            switch c {
            case "A", "E", "I", "J", "O", "U", "Y": code = "0"
            case "H": code = ""
            case "B": code = "1"
            case "P": code = nextIn("H") ? "3" : "1"
            case "D", "T": code = nextIn("CSZ") ? "8" : "2"
            case "F", "V", "W": code = "3"
            case "G", "K", "Q": code = "4"
            case "C":
                if i == 0 { code = nextIn("AHKLOQRUX") ? "4" : "8" }
                else if prevIn("SZ") { code = "8" }
                else { code = nextIn("AHKOQUX") ? "4" : "8" }
            case "X": code = prevIn("CKQ") ? "8" : "48"
            case "L": code = "5"
            case "M", "N": code = "6"
            case "R": code = "7"
            case "S", "Z": code = "8"
            default: code = ""
            }
            raw.append(contentsOf: code)
        }
        var out: [Character] = []
        for c in raw where out.last != c { out.append(c) }
        guard let first = out.first else { return "" }
        return String(first) + String(out.dropFirst().filter { $0 != "0" })
    }

    /// Amerikanisches Soundex: „Robert“ → „R163“.
    public static func soundex(_ s: String) -> String {
        let letters = Array(asciify(s).uppercased().filter { $0.isASCII && $0.isLetter })
        guard let first = letters.first else { return "" }
        func code(_ c: Character) -> Character? {
            switch c {
            case "B", "F", "P", "V": "1"
            case "C", "G", "J", "K", "Q", "S", "X", "Z": "2"
            case "D", "T": "3"
            case "L": "4"
            case "M", "N": "5"
            case "R": "6"
            default: nil
            }
        }
        var out = String(first)
        var last = code(first)
        for c in letters.dropFirst() {
            let k = code(c)
            if let k, k != last { out.append(k) }
            // H und W trennen gleiche Codes nicht, Vokale schon
            if c != "H" && c != "W" { last = k }
            if out.count == 4 { break }
        }
        return out.padding(toLength: 4, withPad: "0", startingAt: 0)
    }
}

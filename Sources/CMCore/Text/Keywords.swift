import Foundation

/// Words the heuristics look for in text the user wrote (AI instructions, column titles) — one list
/// per language. Lookups use every language: people don't always write in the UI language and
/// column titles come with the file. Nothing here is ever shown. A new UI language adds its words
/// here.
public struct Keywords: Sendable {
    public let byLanguage: [String: [String]]

    public init(_ byLanguage: [String: [String]]) { self.byLanguage = byLanguage }

    public var all: [String] { byLanguage.values.flatMap { $0 } }

    /// Some word occurs in `text` (lowercased substring match).
    public func occurs(in text: String) -> Bool {
        let t = text.lowercased()
        return all.contains { t.contains($0) }
    }

    /// Some word occurs in `text` as a whole word (for short words like “and”, “en”).
    public func occursAsWord(in text: String) -> Bool { countAsWords(in: text) > 0 }

    /// How many words of `text` are one of these words (whole words; “with … with …” counts 2).
    public func countAsWords(in text: String) -> Int {
        let set = Set(all)
        return text.lowercased().split { !($0.isLetter || $0.isNumber) }.filter { set.contains(String($0)) }.count
    }
}

/// Words in AI instructions.
public enum InstructionWords {
    public static let mask = Keywords(["en": ["mask", "initial"], "de": ["mask", "anfangsbuchstab", "initial"],
                                       "fr": ["masqu", "initiale"], "es": ["enmascar", "inicial"]])
    public static let hash = Keywords(["en": ["hash"], "de": ["hash"], "fr": ["hach"], "es": ["hash"]])
    public static let remove = Keywords(["en": ["clear", "delete", "remove", "blank out"],
                                         "de": ["leeren", "löschen", "entfernen"],
                                         "fr": ["vider", "supprimer", "effacer", "enlever"],
                                         "es": ["vaciar", "borrar", "eliminar", "quitar"]])
    /// Words that add something to an instruction (“anonymize *using* …”, “uppercase *and* …”) —
    /// whole words only.
    public static let qualifiers = Keywords(["en": ["using", "with", "as", "into", "by", "and", "but", "except", "only", "then", "keep", "keeping"],
                                             "de": ["mit", "als", "durch", "und", "aber", "außer", "nur", "dann", "behalte", "beibehalten"],
                                             "fr": ["avec", "comme", "par", "et", "mais", "sauf", "seulement", "puis", "garder", "gardant"],
                                             "es": ["con", "como", "por", "y", "pero", "excepto", "solo", "sólo", "luego", "mantener", "manteniendo"]])
    /// Words that make the following (or, in English, preceding) title a column reference.
    public static let column = Keywords(["en": ["column", "columns", "col"], "de": ["spalte", "spalten"],
                                         "fr": ["colonne", "colonnes"], "es": ["columna", "columnas"]])
    /// Words joining column titles in a list after a column word (“columns loc and lastmod”).
    public static let listSeparators = Keywords(["en": ["and", "or"], "de": ["und", "oder", "sowie"],
                                                 "fr": ["et", "ou"], "es": ["y", "e", "o", "u"]])
    /// Made-up names instead of “Person 1”.
    public static let fakeName = Keywords(["en": ["random name", "fake name", "fictional name", "fictitious name",
                                                  "made-up name", "realistic name", "invented name"],
                                           "de": ["zufällige namen", "zufälligen namen", "zufallsnamen", "fiktive namen",
                                                  "fiktiven namen", "erfundene namen", "erfundenen namen", "falsche namen"],
                                           "fr": ["noms aléatoires", "nom aléatoire", "faux noms", "noms fictifs",
                                                  "nom fictif", "noms inventés"],
                                           "es": ["nombres aleatorios", "nombre aleatorio", "nombres falsos",
                                                  "nombres ficticios", "nombre ficticio", "nombres inventados"]])
    public static let pseudonym = Keywords(["en": ["pseudonym"], "de": ["pseudonym"], "fr": ["pseudonym"],
                                            "es": ["seudónim", "pseudónim"]])
    /// The model reads “random” as “unique” — only these make values unique.
    public static let unique = Keywords(["en": ["unique", "distinct", "different", "once", "no duplicate"],
                                         "de": ["eindeutig", "einmal", "unterschiedlich", "verschieden"],
                                         "fr": ["unique", "distinct", "différent", "une seule fois", "sans doublon"],
                                         "es": ["únic", "distint", "diferente", "una vez", "sin duplicad"]])
}

/// Words in column titles.
public enum ColumnTitleWords {
    /// Key columns for comparing files (whole title or a `_`/space-separated part).
    public static let key = Keywords(["en": ["id", "no", "number", "key", "code", "identifier"],
                                      "de": ["id", "nr", "nummer", "schlüssel", "kennung", "ags", "code"],
                                      "fr": ["id", "n°", "numéro", "clé", "identifiant", "code"],
                                      "es": ["id", "nº", "número", "clave", "identificador", "código"]])
    /// Name columns (Wikidata quick reconciliation).
    public static let name = Keywords(["en": ["name", "title", "label"], "de": ["name", "bezeichnung", "titel"],
                                       "fr": ["nom", "titre", "libellé", "intitulé"],
                                       "es": ["nombre", "título", "etiqueta", "denominación"]])
    /// Postal codes — identifiers, not quantities. Substrings, so “Postleitzahl”, “zip_code” match.
    public static let postalCode = Keywords(["en": ["zip", "postal", "postcode", "post code"],
                                             "de": ["plz", "postleitzahl"],
                                             "fr": ["code postal", "codepostal"],
                                             "es": ["código postal", "codigo postal"],
                                             "it": ["cap", "codice postale"],
                                             "nl": ["postcode"]])

    /// Title equals a word or has it as a `_`/space-separated part (“kunden_nr”, “Customer ID”).
    public static func matches(_ title: String, _ words: Keywords) -> Bool {
        let t = title.lowercased()
        return words.all.contains { w in t == w || t.hasSuffix("_" + w) || t.hasSuffix(" " + w) || t.hasPrefix(w + "_") || t.hasPrefix(w + " ") }
    }

    /// Short words (≤ 3 letters: “plz”, “zip”, “cap”) only as a word of their own (“cap” must not
    /// hit “capacity”), longer ones anywhere (“Postleitzahl”, “zip_code”).
    public static func contains(_ title: String, _ words: Keywords) -> Bool {
        let t = title.lowercased()
        let tokens = Set(t.split { !$0.isLetter }.map(String.init))
        return words.all.contains { $0.count <= 3 ? tokens.contains($0) : t.contains($0) }
    }
}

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

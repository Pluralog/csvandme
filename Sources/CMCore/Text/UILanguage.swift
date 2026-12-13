import Foundation

/// The language the app's UI runs in. Most texts are localized through the String Catalog
/// (`Resources/Localizable.xcstrings`); long help texts exist once per language and are picked
/// with this. The UI language follows the system unless chosen in Settings → General (stored as
/// `AppleLanguages` in the app's defaults, which `Bundle.preferredLocalizations` respects).
///
/// Language ≠ region: number and date formats come from `Locale.current` (the region in System
/// Settings) or the file's detected locale, never from the UI language.
public enum UILanguage {
    /// The app's localizations. A new one needs: the String Catalog, `Resources/<code>.lproj`,
    /// `CFBundleLocalizations`, help pages, GREL docs/examples, a sample table and keywords.
    public enum Language: String, CaseIterable, Sendable {
        case en, de, fr, es
    }

    /// First of the app's localizations the user prefers (`en`, `de`, `fr`, `es`).
    public static var code: String { Bundle.main.preferredLocalizations.first ?? "en" }
    public static var current: Language { Language(rawValue: String(code.prefix(2))) ?? .en }
    public static var isGerman: Bool { current == .de }

    /// Code of the user's first preferred language (`en`, `de`, `fr` …), not limited to the app's
    /// localizations — default for content languages (Wikidata labels, monolingual text).
    public static var preferredContentLanguage: String {
        let first = Locale.preferredLanguages.first ?? "en"
        return Locale(identifier: first).language.languageCode?.identifier.lowercased() ?? "en"
    }

    /// Name of a language in the UI language (“German” / “Deutsch”).
    public static func name(of languageCode: String) -> String {
        Locale(identifier: code).localizedString(forLanguageCode: languageCode) ?? languageCode
    }
}

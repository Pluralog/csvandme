import Foundation

/// The language the app's UI runs in. Most texts are localized through the String Catalog
/// (`Resources/Localizable.xcstrings`); long help texts exist once per language and are picked
/// with this. The UI language follows the system unless chosen in Settings → General (stored as
/// `AppleLanguages` in the app's defaults, which `Bundle.preferredLocalizations` respects).
///
/// Language ≠ region: number and date formats come from `Locale.current` (the region in System
/// Settings) or the file's detected locale, never from the UI language.
public enum UILanguage {
    /// First of the app's localizations the user prefers (`en` or `de`).
    public static var code: String { Bundle.main.preferredLocalizations.first ?? "en" }
    public static var isGerman: Bool { code.hasPrefix("de") }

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

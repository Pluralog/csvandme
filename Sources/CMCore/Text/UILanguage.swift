import Foundation

/// The language the app's UI runs in. Most texts are localized through the
/// String Catalog (`Resources/Localizable.xcstrings`); long help texts exist
/// once per language and are picked with this.
public enum UILanguage {
    /// First of the app's localizations the user prefers (`en` or `de`).
    public static var code: String { Bundle.main.preferredLocalizations.first ?? "en" }
    public static var isGerman: Bool { code.hasPrefix("de") }
}

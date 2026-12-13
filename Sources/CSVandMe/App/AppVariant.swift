/// Which variant was built (see Package.swift): CSVandMe (App Store, without Wikidata) or CSVandMe+
/// (`CSVANDME_PLUS=1`, with Wikidata).
enum AppVariant {
    /// Product subtitle (a brand line, not translated).
    static let tagline = "Advanced CSV Editor & Viewer"
    #if WIKIDATA
    static let name = "CSVandMe+"
    static let hasWikidata = true
    #else
    static let name = "CSVandMe"
    static let hasWikidata = false
    #endif
}

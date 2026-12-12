/// Which variant was built (see Package.swift): CSVandMe (App Store, without Wikidata) or CSVandME+
/// (`CSVANDME_PLUS=1`, with Wikidata).
enum AppVariant {
    #if WIKIDATA
    static let name = "csv|and|me+"
    static let hasWikidata = true
    #else
    static let name = "csv|and|me"
    static let hasWikidata = false
    #endif
}

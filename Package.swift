// swift-tools-version: 6.2
import PackageDescription

// Two variants from one codebase:
// - CSVandMe (default, App Store): without Wikidata — no network code in the binary.
// - CSVandME+ (`CSVANDME_PLUS=1`): with Wikidata reconciliation and QuickStatements.
// `make app` / `make app-plus` set the variable and separate build directories.
let plus = Context.environment["CSVANDME_PLUS"] == "1"
// `make app` extracts the App Intents metadata (Shortcuts actions) like Xcode does: the compiler
// writes the “const values” of the intent types, `appintentsmetadataprocessor` turns them into
// Metadata.appintents in the bundle. Set by the Makefile only.
let constValues = Context.environment["CSVANDME_CONST_VALUES"]
let intentFlags: [SwiftSetting] = constValues.map { path in
    [.unsafeFlags(["-emit-const-values-path", path,
                   "-Xfrontend", "-const-gather-protocols-file", "-Xfrontend", path + ".protocols.json"])]
} ?? []

let package = Package(
    name: "CSVandMe",
    platforms: [.macOS(.v26)],
    targets: [
        .target(
            name: "CMCore",
            path: "Sources/CMCore"
        ),
        // Network side for Wikidata (reconciliation, fetching values) — CMCore stays offline.
        .target(
            name: "CMWikidata",
            dependencies: ["CMCore"],
            path: "Sources/CMWikidata"
        ),
        .executableTarget(
            name: "CSVandMe",
            dependencies: ["CMCore"] + (plus ? ["CMWikidata"] : []),
            path: "Sources/CSVandMe",
            exclude: plus ? [] : ["Wikidata"],
            swiftSettings: (plus ? [.define("WIKIDATA")] : []) + intentFlags
        ),
        // Quick Look extension (Finder space bar) for CSV/TSV — packaged as an .appex by the Makefile.
        .executableTarget(
            name: "CSVandMeQuickLook",
            dependencies: ["CMCore"],
            path: "Sources/QuickLook",
            linkerSettings: [.linkedFramework("QuickLookUI")]
        ),
        .testTarget(
            name: "CMCoreTests",
            dependencies: ["CMCore"],
            path: "Tests/CMCoreTests",
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "CMWikidataTests",
            dependencies: ["CMWikidata", "CMCore"],
            path: "Tests/CMWikidataTests",
            resources: [.copy("Fixtures")]
        ),
    ],
    // AppKit/NSDocument and GCD background work — Swift 5 mode saves
    // Sendable ceremony at every AppKit boundary.
    swiftLanguageModes: [.v5]
)
